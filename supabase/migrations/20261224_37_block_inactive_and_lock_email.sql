-- APPLIED TO PRODUCTION on 2026-12-24.
--
-- Deactivated accounts, and profile email.
--
-- 1. A deactivated account of any role is blocked from all school data and
--    actions. auth_has_role() and is_verified_parent_of() already honoured
--    profiles.is_active; current_staff_id() and the own-row policies did not,
--    so a deactivated teacher could still read assigned students and write
--    marks. Still readable: the account's own profile and role rows, which
--    the app needs to sign in and route.
-- 2. Users cannot change the email on their profile or parent record. Staff
--    screens identify people by it. Both are set from the login at signup.
--
-- Rollback:
--   restore current_staff_id() from migration 02;
--   alter the five policies below back to the same expressions without
--   is_account_active(), then drop function public.is_account_active();
--   grant update (email) on public.profiles to authenticated;
--   grant update on public.parents to authenticated;

create function public.is_account_active()
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select exists (select 1 from public.profiles where id = auth.uid() and is_active);
$$;
revoke execute on function public.is_account_active() from public, anon;
grant execute on function public.is_account_active() to authenticated;

create or replace function public.current_staff_id()
returns uuid
language sql
security definer
stable
set search_path = public
as $$
  select s.id
  from public.staff s
  join public.profiles p on p.id = s.profile_id
  where s.profile_id = auth.uid() and p.is_active;
$$;

alter policy profiles_update_own on public.profiles
  using ((id = auth.uid() and public.is_account_active()) or public.auth_has_role('principal'));

alter policy staff_select on public.staff
  using (
    public.auth_has_role('principal')
    or public.auth_has_role('accountant')
    or (profile_id = auth.uid() and public.is_account_active())
  );

alter policy parents_select on public.parents
  using (
    (profile_id = auth.uid() and public.is_account_active())
    or public.auth_has_role('principal')
    or public.auth_has_role('accountant')
  );

alter policy parents_update_own on public.parents
  using (profile_id = auth.uid() and public.is_account_active())
  with check (profile_id = auth.uid() and public.is_account_active());

alter policy parent_student_links_insert_own on public.parent_student_links
  with check (
    verification_status = 'pending'
    and public.is_account_active()
    and exists (
      select 1 from public.parents p
      where p.id = parent_student_links.parent_id and p.profile_id = auth.uid()
    )
  );

revoke update on public.profiles from anon, authenticated;
grant update (full_name, phone) on public.profiles to authenticated;

revoke update on public.parents from anon, authenticated;
grant update (phone) on public.parents to authenticated;
