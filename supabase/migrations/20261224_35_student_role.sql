-- APPLIED TO PRODUCTION on 2026-12-24.
--
-- Student role.
--
-- 1. 'student' becomes a fifth role, and the default for a NEW account that
--    is granted nothing else (not an invited staff member, not a parent from
--    "Create an account"). Accounts that already exist are not touched.
-- 2. The role alone grants no access to any school data: no existing RLS
--    policy names it, and this migration adds no read policy to any existing
--    table. A student login sees data only after the principal links it to a
--    student record, and then only its own, through
--    get_my_student_record().
-- 3. Granting any other role replaces the default 'student' role. Granting
--    'parent' also creates the parents row that "Create an account" would have,
--    without which that account could not request a child link.
--
-- Rollback:
--   drop function public.get_my_student_record();
--   drop function public.link_student_account(uuid, uuid);
--   drop function public.unlink_student_account(uuid);
--   drop table public.student_accounts;
--   delete from public.user_roles where role = 'student';
--   alter table public.user_roles drop constraint user_roles_role_check;
--   alter table public.user_roles add constraint user_roles_role_check
--     check (role in ('principal', 'accountant', 'teacher', 'parent'));
--   then re-run handle_new_user from migration 29 and assign_role from
--   migration 03.

alter table public.user_roles drop constraint user_roles_role_check;
alter table public.user_roles add constraint user_roles_role_check
  check (role in ('principal', 'accountant', 'teacher', 'parent', 'student'));

-- Which login belongs to which student: at most one each way. No write
-- policy for anyone; the two principal-only RPCs below are the only writers.
create table public.student_accounts (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null unique references public.profiles (id) on delete cascade,
  student_id uuid not null unique references public.students (id) on delete cascade,
  created_at timestamptz not null default now()
);

alter table public.student_accounts enable row level security;
revoke all on public.student_accounts from anon;
revoke insert, update, delete, truncate on public.student_accounts from authenticated;

create policy student_accounts_select_principal on public.student_accounts
  for select using (public.auth_has_role('principal'));

create trigger student_accounts_audit after insert or delete on public.student_accounts
  for each row execute function public.audit_row_change();

-- Same as migration 29's version plus the final default. CREATE OR REPLACE
-- keeps the existing revokes (trigger-only, never RPC-callable).
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_invitation record;
begin
  insert into public.profiles (id, full_name, email)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'full_name', ''), new.email);

  if new.raw_user_meta_data ->> 'signup_source' = 'portal' then
    insert into public.parents (profile_id, email)
    values (new.id, new.email);

    insert into public.user_roles (user_id, role)
    values (new.id, 'parent')
    on conflict (user_id, role) do nothing;
  end if;

  select * into v_invitation
  from public.staff_invitations
  where lower(email) = lower(new.email) and status = 'pending'
  limit 1;

  if found then
    insert into public.staff (profile_id, designation)
    values (new.id, v_invitation.designation);

    insert into public.user_roles (user_id, role)
    values (new.id, v_invitation.role)
    on conflict (user_id, role) do nothing;

    update public.staff_invitations
    set status = 'accepted', accepted_at = now()
    where id = v_invitation.id;
  end if;

  if not exists (select 1 from public.user_roles where user_id = new.id) then
    insert into public.user_roles (user_id, role) values (new.id, 'student');
  end if;

  return new;
end;
$$;

create or replace function public.assign_role(target_user_id uuid, new_role text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.auth_has_role('principal') then
    raise exception 'only the principal may assign roles';
  end if;
  if new_role not in ('principal', 'accountant', 'teacher', 'parent', 'student') then
    raise exception 'invalid role: %', new_role;
  end if;
  insert into public.user_roles (user_id, role)
  values (target_user_id, new_role)
  on conflict (user_id, role) do nothing;
  if new_role <> 'student' then
    delete from public.user_roles where user_id = target_user_id and role = 'student';
  end if;
  if new_role = 'parent' then
    insert into public.parents (profile_id, email)
    select p.id, p.email from public.profiles p
    where p.id = target_user_id
      and not exists (select 1 from public.parents x where x.profile_id = p.id);
  end if;
end;
$$;

revoke execute on function public.assign_role(uuid, text) from public, anon;
grant execute on function public.assign_role(uuid, text) to authenticated;

create function public.link_student_account(p_profile_id uuid, p_student_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.auth_has_role('principal') then
    raise exception 'only the principal may link a student login';
  end if;
  if not exists (select 1 from public.user_roles where user_id = p_profile_id and role = 'student') then
    raise exception 'this account does not have the student role';
  end if;
  if exists (select 1 from public.student_accounts where profile_id = p_profile_id) then
    raise exception 'this login is already linked to a student record; unlink it first';
  end if;
  if exists (select 1 from public.student_accounts where student_id = p_student_id) then
    raise exception 'that student record is already linked to another login';
  end if;
  insert into public.student_accounts (profile_id, student_id) values (p_profile_id, p_student_id);
end;
$$;

create function public.unlink_student_account(p_profile_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.auth_has_role('principal') then
    raise exception 'only the principal may unlink a student login';
  end if;
  delete from public.student_accounts where profile_id = p_profile_id;
end;
$$;

-- The only way a student login reads school data. Takes no arguments, so a
-- caller cannot ask for anyone else's record. Returns null unless the caller
-- is an active student account linked to a student.
create function public.get_my_student_record()
returns jsonb
language sql
security definer
stable
set search_path = public
as $$
  select jsonb_build_object(
    'full_name', s.full_name,
    'admission_no', s.admission_no,
    'class_name', c.name,
    'section_name', sec.name,
    'results', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id,
        'term_name', t.name,
        'total_obtained', r.total_obtained,
        'total_max', r.total_max,
        'percentage', r.percentage,
        'overall_grade', r.overall_grade
      ) order by r.created_at desc)
      from public.results r
      join public.exam_terms t on t.id = r.exam_term_id
      where r.student_id = s.id and r.status = 'published'
    ), '[]'::jsonb),
    'dues', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', f.id,
        'period_month', f.period_month,
        'amount_due_minor', f.amount_due_minor,
        'status', f.status
      ) order by f.period_month)
      from public.fee_schedules f
      where f.student_id = s.id and f.status <> 'paid'
    ), '[]'::jsonb)
  )
  from public.student_accounts a
  join public.students s on s.id = a.student_id
  join public.sections sec on sec.id = s.current_section_id
  join public.classes c on c.id = sec.class_id
  where a.profile_id = auth.uid() and public.auth_has_role('student');
$$;

revoke execute on function public.link_student_account(uuid, uuid) from public, anon;
grant execute on function public.link_student_account(uuid, uuid) to authenticated;
revoke execute on function public.unlink_student_account(uuid) from public, anon;
grant execute on function public.unlink_student_account(uuid) to authenticated;
revoke execute on function public.get_my_student_record() from public, anon;
grant execute on function public.get_my_student_record() to authenticated;
