-- APPLIED TO PRODUCTION on 2027-01-02.
--
-- A class teacher can read and enter marks for every subject of their own
-- section. Subject teachers keep exactly their assigned section + subject.
-- Approved and published results stay locked to both.
--
-- The lock moves into result_is_locked(), which sees every results row. The
-- inline check it replaces ran under the caller's own RLS on results, so it
-- passed for anyone who could not see the result, as a class teacher without a
-- subject assignment cannot.
--
-- Two checks are added to teacher writes, because two teachers can now write
-- the same mark:
--   - the student must currently be in the section named on the mark (before
--     this, a teacher could name their own section for any student);
--   - the author recorded on the write (updated_by, else entered_by) must be
--     the caller, so marks_audit names the right person.
--
-- No row is changed. Principal writes (marks_write_principal) are untouched.
--
-- Rollback:
--   alter marks_select and marks_write_teacher back to their definitions in
--   migration 39 (20261224_39_revoked_teacher_access.sql), then
--   drop function public.result_is_locked(uuid, uuid);

create function public.result_is_locked(p_student_id uuid, p_exam_term_id uuid)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select exists (
    select 1 from public.results r
    where r.student_id = p_student_id
      and r.exam_term_id = p_exam_term_id
      and r.status in ('approved', 'published')
  );
$$;
revoke execute on function public.result_is_locked(uuid, uuid) from public, anon;
grant execute on function public.result_is_locked(uuid, uuid) to authenticated;

alter policy marks_select on public.marks
  using (
    public.auth_has_role('principal') or public.auth_has_role('accountant')
    or exists (
      select 1 from public.teacher_subject_assignments tsa
      where tsa.section_id = marks.section_id
        and tsa.subject_id = marks.subject_id
        and tsa.teacher_staff_id = public.current_teacher_staff_id()
        and tsa.effective_to is null
    )
    or exists (
      select 1 from public.sections s
      where s.id = marks.section_id
        and s.class_teacher_staff_id = public.current_teacher_staff_id()
    )
  );

alter policy marks_write_teacher on public.marks
  using (
    (
      exists (
        select 1 from public.teacher_subject_assignments tsa
        where tsa.section_id = marks.section_id
          and tsa.subject_id = marks.subject_id
          and tsa.teacher_staff_id = public.current_teacher_staff_id()
          and tsa.effective_to is null
      )
      or exists (
        select 1 from public.sections s
        where s.id = marks.section_id
          and s.class_teacher_staff_id = public.current_teacher_staff_id()
      )
    )
    and not public.result_is_locked(marks.student_id, marks.exam_term_id)
  )
  with check (
    (
      exists (
        select 1 from public.teacher_subject_assignments tsa
        where tsa.section_id = marks.section_id
          and tsa.subject_id = marks.subject_id
          and tsa.teacher_staff_id = public.current_teacher_staff_id()
          and tsa.effective_to is null
      )
      or exists (
        select 1 from public.sections s
        where s.id = marks.section_id
          and s.class_teacher_staff_id = public.current_teacher_staff_id()
      )
    )
    and exists (
      select 1 from public.students st
      where st.id = marks.student_id
        and st.current_section_id = marks.section_id
    )
    and coalesce(marks.updated_by, marks.entered_by) = public.current_teacher_staff_id()
    and not public.result_is_locked(marks.student_id, marks.exam_term_id)
  );
