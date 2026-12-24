-- APPLIED TO PRODUCTION on 2026-12-24.
--
-- Staff record for every teacher.
--
-- assign_role only ever wrote user_roles, so a teacher who signed up first and
-- was granted the role afterwards had no staff record, and could not be picked
-- in Teacher Assignments. Only invited signups got one (handle_new_user).
--
-- 1. A trigger on user_roles creates the record whenever the teacher role is
--    granted, by any path. An existing record is left exactly as it is,
--    including the designation an invitation just gave it.
-- 2. Creates the missing records for active accounts that already have the
--    teacher role. No role and no existing record is changed.
--
-- Revoking the role keeps the record: payroll, marks and assignments point at it.
--
-- Rollback:
--   drop trigger user_roles_teacher_staff_record on public.user_roles;
--   drop function public.ensure_teacher_staff_record();
--   The records step 2 created are the 'staff.insert' rows in audit_log dated
--   when this ran; delete those from public.staff only while nothing refers to
--   them.

create function public.ensure_teacher_staff_record()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.staff (profile_id, designation)
  values (new.user_id, 'Teacher')
  on conflict (profile_id) do nothing;
  return new;
end;
$$;

-- Trigger-only, never RPC-callable.
revoke execute on function public.ensure_teacher_staff_record() from public, anon, authenticated;

create trigger user_roles_teacher_staff_record
  after insert on public.user_roles
  for each row when (new.role = 'teacher')
  execute function public.ensure_teacher_staff_record();

insert into public.staff (profile_id, designation)
select p.id, 'Teacher'
from public.profiles p
join public.user_roles r on r.user_id = p.id and r.role = 'teacher'
where p.is_active
on conflict (profile_id) do nothing;
