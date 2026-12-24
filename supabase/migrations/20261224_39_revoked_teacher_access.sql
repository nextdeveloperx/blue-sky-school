-- APPLIED TO PRODUCTION on 2026-12-24.
--
-- Revoking the teacher role cuts off teacher access.
--
-- The rules that let a teacher see students, marks, results and fees matched
-- their assignment or class-teacher post against current_staff_id() and never
-- checked the role, so revoking it changed nothing while an assignment stayed.
-- current_teacher_staff_id() is the staff id only while the caller holds the
-- teacher role (and is active, which auth_has_role checks). The eight rules
-- use it; each expression is otherwise unchanged.
--
-- No row is changed: assignments, class-teacher posts, staff records and marks
-- stay as history, and granting the role again restores access. A person still
-- reads their own payslips, salary adjustments and assignment rows.
--
-- Rollback:
--   alter the eight policies below back with current_staff_id() in place of
--   current_teacher_staff_id(), then
--   drop function public.current_teacher_staff_id();

create function public.current_teacher_staff_id()
returns uuid
language sql
security definer
stable
set search_path = public
as $$
  select public.current_staff_id() where public.auth_has_role('teacher');
$$;
revoke execute on function public.current_teacher_staff_id() from public, anon;
grant execute on function public.current_teacher_staff_id() to authenticated;

alter policy students_select on public.students
  using (
    public.auth_has_role('principal') or public.auth_has_role('accountant')
    or exists (
      select 1 from public.sections s
      where s.id = students.current_section_id
        and s.class_teacher_staff_id = public.current_teacher_staff_id()
    )
  );

alter policy students_select_via_subject_assignment on public.students
  using (
    exists (
      select 1 from public.teacher_subject_assignments tsa
      where tsa.section_id = students.current_section_id
        and tsa.teacher_staff_id = public.current_teacher_staff_id()
        and tsa.effective_to is null
    )
  );

alter policy student_section_history_select on public.student_section_history
  using (
    public.auth_has_role('principal') or public.auth_has_role('accountant')
    or exists (
      select 1 from public.students st
      join public.sections s on s.id = st.current_section_id
      where st.id = student_section_history.student_id
        and s.class_teacher_staff_id = public.current_teacher_staff_id()
    )
  );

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
  );

alter policy marks_write_teacher on public.marks
  using (
    exists (
      select 1 from public.teacher_subject_assignments tsa
      where tsa.section_id = marks.section_id
        and tsa.subject_id = marks.subject_id
        and tsa.teacher_staff_id = public.current_teacher_staff_id()
        and tsa.effective_to is null
    )
    and not exists (
      select 1 from public.results r
      where r.student_id = marks.student_id
        and r.exam_term_id = marks.exam_term_id
        and r.status in ('approved', 'published')
    )
  )
  with check (
    exists (
      select 1 from public.teacher_subject_assignments tsa
      where tsa.section_id = marks.section_id
        and tsa.subject_id = marks.subject_id
        and tsa.teacher_staff_id = public.current_teacher_staff_id()
        and tsa.effective_to is null
    )
    and not exists (
      select 1 from public.results r
      where r.student_id = marks.student_id
        and r.exam_term_id = marks.exam_term_id
        and r.status in ('approved', 'published')
    )
  );

alter policy results_select on public.results
  using (
    public.auth_has_role('principal') or public.auth_has_role('accountant')
    or exists (
      select 1 from public.teacher_subject_assignments tsa
      join public.students st on st.current_section_id = tsa.section_id
      where st.id = results.student_id
        and tsa.teacher_staff_id = public.current_teacher_staff_id()
        and tsa.effective_to is null
    )
  );

alter policy fee_structures_select on public.fee_structures
  using (
    public.auth_has_role('principal') or public.auth_has_role('accountant')
    or exists (
      select 1 from public.teacher_subject_assignments tsa
      join public.sections sec on sec.id = tsa.section_id
      where sec.class_id = fee_structures.class_id
        and tsa.teacher_staff_id = public.current_teacher_staff_id()
        and tsa.effective_to is null
    )
  );

alter policy fee_schedules_select on public.fee_schedules
  using (
    public.auth_has_role('principal') or public.auth_has_role('accountant')
    or exists (
      select 1 from public.teacher_subject_assignments tsa
      join public.students st on st.current_section_id = tsa.section_id
      where st.id = fee_schedules.student_id
        and tsa.teacher_staff_id = public.current_teacher_staff_id()
        and tsa.effective_to is null
    )
  );
