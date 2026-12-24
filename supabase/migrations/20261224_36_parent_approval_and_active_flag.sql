-- APPLIED TO PRODUCTION on 2026-12-24.
--
-- Two access fixes.
--
-- 1. A parent sees nothing about a child until the link is approved.
--    students_select_parent (migration 23) did not check verification_status,
--    so a pending request was enough to read the student row. The parent's
--    own pending/rejected link rows are hidden too: their presence confirmed
--    that an admission number exists. Principal and accountant are unaffected.
-- 2. Users cannot change their own profiles.is_active. Migration 34's
--    "revoke update (is_active)" had no effect, because a column revoke does
--    nothing while a table-wide UPDATE grant exists. UPDATE is now granted per
--    column; deactivate/reactivate_staff_account are unaffected.
--
-- Rollback:
--   drop policy students_select_parent on public.students;
--   drop policy parent_student_links_select on public.parent_student_links;
--   then recreate both from migrations 23 and 22, and:
--   grant update on public.profiles to authenticated;

drop policy students_select_parent on public.students;
create policy students_select_parent on public.students
  for select using (public.is_verified_parent_of(id));

drop policy parent_student_links_select on public.parent_student_links;
create policy parent_student_links_select on public.parent_student_links
  for select using (
    public.auth_has_role('principal')
    or public.auth_has_role('accountant')
    or (
      verification_status = 'verified'
      and public.is_verified_parent_of(student_id)
      and exists (
        select 1 from public.parents p
        where p.id = parent_student_links.parent_id and p.profile_id = auth.uid()
      )
    )
  );

revoke update on public.profiles from anon, authenticated;
grant update (full_name, phone, email) on public.profiles to authenticated;
