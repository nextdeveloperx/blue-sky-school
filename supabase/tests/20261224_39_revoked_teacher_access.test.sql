-- Tests for migration 39. Run inside one transaction that is rolled back:
-- BEGIN; [migration 39, if not yet applied] this file; ROLLBACK;
-- It ends by raising REVOKED TEACHER TESTS PASSED on purpose, so nothing it
-- creates can be committed. Any other error is a failure.

do $$
declare
  v_principal uuid;
  v_principal_staff uuid;
  v_year uuid;
  v_class uuid;
  v_section uuid;
  v_subject uuid;
  v_subject_teacher uuid := gen_random_uuid();
  v_class_teacher uuid := gen_random_uuid();
  v_subject_staff uuid;
  v_class_staff uuid;
  v_student uuid;
  v_student2 uuid;
  v_term uuid;
  v_fee uuid;
  v_run uuid;
  v_count int;
  v_seen text;
  -- One digit per thing the caller can read about the test student: student,
  -- mark, result, fee schedule, fee structure, roster row, section history.
  v_probe text;
begin
  select u.id, s.id into v_principal, v_principal_staff
  from auth.users u join public.staff s on s.profile_id = u.id
  join public.user_roles r on r.user_id = u.id and r.role = 'principal'
  join public.profiles p on p.id = u.id and p.is_active limit 1;
  select c.academic_year_id, c.id, sec.id, sub.id into v_year, v_class, v_section, v_subject
  from public.classes c
  join public.sections sec on sec.class_id = c.id
  join public.subjects sub on sub.academic_year_id = c.academic_year_id limit 1;

  insert into auth.users (id, email) values
    (v_subject_teacher, 't39-subject@example.test'), (v_class_teacher, 't39-class@example.test');
  insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
  values ('T39-1', 'T39 Child', v_year, v_section) returning id into v_student;
  insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
  values ('T39-2', 'T39 Other', v_year, v_section) returning id into v_student2;
  insert into public.exam_terms (academic_year_id, name) values (v_year, 'T39') returning id into v_term;
  insert into public.results (student_id, exam_term_id, status) values (v_student, v_term, 'draft');
  insert into public.fee_structures (academic_year_id, class_id, name, amount_minor)
  values (v_year, v_class, 'T39 fee', 100) returning id into v_fee;
  insert into public.fee_schedules (student_id, fee_structure_id, period_month, amount_due_minor)
  values (v_student, v_fee, '2026-12-01', 100);

  v_probe := format(
    'select concat((select count(*) from public.students where id = %1$L),'
    ' (select count(*) from public.marks where student_id = %1$L),'
    ' (select count(*) from public.results where student_id = %1$L),'
    ' (select count(*) from public.fee_schedules where student_id = %1$L),'
    ' (select count(*) from public.fee_structures where id = %2$L),'
    ' (select count(*) from public.teacher_roster where student_id = %1$L),'
    ' (select count(*) from public.student_section_history where student_id = %1$L))',
    v_student, v_fee);

  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform public.assign_role(v_subject_teacher, 'teacher');
  perform public.assign_role(v_class_teacher, 'teacher');
  select id into v_subject_staff from public.staff where profile_id = v_subject_teacher;
  select id into v_class_staff from public.staff where profile_id = v_class_teacher;
  insert into public.teacher_subject_assignments (academic_year_id, section_id, subject_id, teacher_staff_id)
  values (v_year, v_section, v_subject, v_subject_staff);

  perform set_config('role', 'none', true);
  update public.sections set class_teacher_staff_id = v_class_staff where id = v_section;
  insert into public.payroll_runs (period_month, generated_by) values ('2099-01-01', v_principal_staff)
  returning id into v_run;
  insert into public.payslips (payroll_run_id, staff_id, base_amount_minor, net_amount_minor)
  values (v_run, v_subject_staff, 100, 100);
  perform set_config('role', 'authenticated', true);

  -- 1. With the role, each teacher can do their job (so zeros later mean something).
  perform set_config('request.jwt.claim.sub', v_subject_teacher::text, true);
  insert into public.marks (student_id, section_id, subject_id, exam_term_id, raw_score, max_score, entered_by)
  values (v_student, v_section, v_subject, v_term, 5, 10, v_subject_staff);
  execute v_probe into v_seen;
  if v_seen <> '1111110' then raise exception 'FAIL subject teacher before: %', v_seen; end if;
  perform set_config('request.jwt.claim.sub', v_class_teacher::text, true);
  execute v_probe into v_seen;
  -- The mark is visible to the class teacher since migration 41.
  if v_seen <> '1100001' then raise exception 'FAIL class teacher before: %', v_seen; end if;

  -- 2. Revoked: nothing about the student, and no marks can be written.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform public.revoke_role(v_subject_teacher, 'teacher');
  perform public.revoke_role(v_class_teacher, 'teacher');
  foreach v_seen in array array[v_subject_teacher::text, v_class_teacher::text] loop
    perform set_config('request.jwt.claim.sub', v_seen, true);
    declare v_after text;
    begin
      execute v_probe into v_after;
      if v_after <> '0000000' then raise exception 'FAIL revoked teacher sees %', v_after; end if;
    end;
    select count(*) into v_count from public.students;
    if v_count <> 0 then raise exception 'FAIL revoked teacher sees % students', v_count; end if;
  end loop;
  perform set_config('request.jwt.claim.sub', v_subject_teacher::text, true);
  update public.marks set raw_score = 9 where student_id = v_student;
  get diagnostics v_count = row_count;
  if v_count <> 0 then raise exception 'FAIL revoked teacher edited marks'; end if;
  begin insert into public.marks (student_id, section_id, subject_id, exam_term_id, raw_score, max_score, entered_by)
    values (v_student2, v_section, v_subject, v_term, 5, 10, v_subject_staff);
    raise exception 'FAIL revoked teacher entered marks';
  exception when insufficient_privilege then null; end;
  select count(*) into v_count from public.payslips;
  if v_count <> 1 then raise exception 'FAIL own payslip hidden'; end if;

  -- 3. History is untouched.
  perform set_config('role', 'none', true);
  select count(*) into v_count from public.teacher_subject_assignments
  where teacher_staff_id = v_subject_staff and effective_to is null;
  if v_count <> 1 then raise exception 'FAIL assignment changed'; end if;
  select count(*) into v_count from public.sections
  where id = v_section and class_teacher_staff_id = v_class_staff;
  if v_count <> 1 then raise exception 'FAIL class teacher changed'; end if;
  select count(*) into v_count from public.marks where student_id = v_student and raw_score = 5;
  if v_count <> 1 then raise exception 'FAIL mark changed'; end if;

  -- 4. The principal is unaffected, and granting the role again restores access.
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  execute v_probe into v_seen;
  if v_seen <> '1111111' then raise exception 'FAIL principal: %', v_seen; end if;
  perform public.assign_role(v_subject_teacher, 'teacher');
  perform set_config('request.jwt.claim.sub', v_subject_teacher::text, true);
  execute v_probe into v_seen;
  if v_seen <> '1111110' then raise exception 'FAIL regrant: %', v_seen; end if;
  update public.marks set raw_score = 6 where student_id = v_student;
  get diagnostics v_count = row_count;
  if v_count <> 1 then raise exception 'FAIL regrant marks edit'; end if;

  -- 5. A deactivated teacher still gets nothing.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform public.deactivate_staff_account(v_subject_teacher);
  perform set_config('request.jwt.claim.sub', v_subject_teacher::text, true);
  execute v_probe into v_seen;
  if v_seen <> '0000000' then raise exception 'FAIL deactivated: %', v_seen; end if;

  perform set_config('role', 'none', true);
  if has_function_privilege('anon', 'public.current_teacher_staff_id()', 'execute') then
    raise exception 'FAIL anon can execute';
  end if;

  raise exception 'REVOKED TEACHER TESTS PASSED';
end $$;
