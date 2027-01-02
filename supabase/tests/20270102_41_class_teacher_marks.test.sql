-- Tests for migration 41. Run inside one transaction that is rolled back:
-- BEGIN; [migration 41, if not yet applied] this file; ROLLBACK;
-- It ends by raising CLASS TEACHER MARKS TESTS PASSED on purpose, so nothing it
-- creates can be committed. Any other error is a failure.

do $$
declare
  v_principal uuid;
  v_year uuid;
  v_class uuid;
  v_mine uuid;
  v_other uuid;
  v_sub1 uuid;
  v_sub2 uuid;
  v_ct uuid := gen_random_uuid();   -- class teacher of v_mine
  v_st uuid := gen_random_uuid();   -- teaches v_sub1 in v_mine
  v_no uuid := gen_random_uuid();   -- teacher with no class
  v_ct_staff uuid;
  v_st_staff uuid;
  v_no_staff uuid;
  v_a uuid;
  v_b uuid;
  v_outsider uuid;
  v_term uuid;
  v_count int;
begin
  select u.user_id into v_principal from public.user_roles u
  join public.profiles p on p.id = u.user_id and p.is_active
  where u.role = 'principal' limit 1;
  select id into v_year from public.academic_years where is_current;
  select id into v_class from public.classes where academic_year_id = v_year limit 1;
  select id into v_sub1 from public.subjects where academic_year_id = v_year order by name limit 1;
  select id into v_sub2 from public.subjects where academic_year_id = v_year and id <> v_sub1 limit 1;
  if v_sub2 is null then raise exception 'FAIL needs two subjects'; end if;

  insert into auth.users (id, email) values
    (v_ct, 't41-class@example.test'), (v_st, 't41-subject@example.test'), (v_no, 't41-none@example.test');
  insert into public.sections (class_id, name) values (v_class, 'T41A') returning id into v_mine;
  insert into public.sections (class_id, name) values (v_class, 'T41B') returning id into v_other;
  insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
  values ('T41-1', 'T41 One', v_year, v_mine) returning id into v_a;
  insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
  values ('T41-2', 'T41 Two', v_year, v_mine) returning id into v_b;
  insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
  values ('T41-3', 'T41 Outsider', v_year, v_other) returning id into v_outsider;
  insert into public.exam_terms (academic_year_id, name) values (v_year, 'T41') returning id into v_term;

  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform public.assign_role(v_ct, 'teacher');
  perform public.assign_role(v_st, 'teacher');
  perform public.assign_role(v_no, 'teacher');
  select id into v_ct_staff from public.staff where profile_id = v_ct;
  select id into v_st_staff from public.staff where profile_id = v_st;
  select id into v_no_staff from public.staff where profile_id = v_no;
  update public.sections set class_teacher_staff_id = v_ct_staff where id = v_mine;
  insert into public.teacher_subject_assignments (academic_year_id, section_id, subject_id, teacher_staff_id)
  values (v_year, v_mine, v_sub1, v_st_staff);

  -- 1. The subject teacher has their own subject only.
  perform set_config('request.jwt.claim.sub', v_st::text, true);
  insert into public.marks (student_id, section_id, subject_id, exam_term_id, raw_score, max_score, entered_by)
  values (v_a, v_mine, v_sub1, v_term, 5, 10, v_st_staff);
  begin insert into public.marks (student_id, section_id, subject_id, exam_term_id, raw_score, max_score, entered_by)
    values (v_a, v_mine, v_sub2, v_term, 5, 10, v_st_staff);
    raise exception 'FAIL subject teacher entered another subject';
  exception when insufficient_privilege then null; end;

  -- 2. The class teacher has every subject of their section.
  perform set_config('request.jwt.claim.sub', v_ct::text, true);
  insert into public.marks (student_id, section_id, subject_id, exam_term_id, raw_score, max_score, entered_by)
  values (v_a, v_mine, v_sub2, v_term, 7, 10, v_ct_staff), (v_b, v_mine, v_sub1, v_term, 8, 10, v_ct_staff);
  select count(*) into v_count from public.marks where exam_term_id = v_term;
  if v_count <> 3 then raise exception 'FAIL class teacher sees % marks', v_count; end if;
  update public.marks set raw_score = 6, updated_by = v_ct_staff where student_id = v_a and subject_id = v_sub1;
  get diagnostics v_count = row_count;
  if v_count <> 1 then raise exception 'FAIL class teacher could not correct a mark'; end if;

  -- 3. Not outside their section, and not in someone else's name.
  begin insert into public.marks (student_id, section_id, subject_id, exam_term_id, raw_score, max_score, entered_by)
    values (v_outsider, v_other, v_sub1, v_term, 5, 10, v_ct_staff);
    raise exception 'FAIL entered marks for another section';
  exception when insufficient_privilege then null; end;
  begin insert into public.marks (student_id, section_id, subject_id, exam_term_id, raw_score, max_score, entered_by)
    values (v_outsider, v_mine, v_sub1, v_term, 5, 10, v_ct_staff);
    raise exception 'FAIL entered marks for an outside student';
  exception when insufficient_privilege then null; end;
  begin insert into public.marks (student_id, section_id, subject_id, exam_term_id, raw_score, max_score, entered_by)
    values (v_b, v_mine, v_sub2, v_term, 5, 10, v_st_staff);
    raise exception 'FAIL entered marks in another name';
  exception when insufficient_privilege then null; end;

  -- 4. A teacher with no class sees and enters nothing.
  perform set_config('request.jwt.claim.sub', v_no::text, true);
  select count(*) into v_count from public.marks where exam_term_id = v_term;
  if v_count <> 0 then raise exception 'FAIL unrelated teacher sees % marks', v_count; end if;
  begin insert into public.marks (student_id, section_id, subject_id, exam_term_id, raw_score, max_score, entered_by)
    values (v_b, v_mine, v_sub2, v_term, 5, 10, v_no_staff);
    raise exception 'FAIL unrelated teacher entered marks';
  exception when insufficient_privilege then null; end;

  -- 5. An approved result is locked to the class teacher too.
  perform set_config('role', 'none', true);
  insert into public.results (student_id, exam_term_id, status) values (v_a, v_term, 'approved');
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_ct::text, true);
  update public.marks set raw_score = 9, updated_by = v_ct_staff where student_id = v_a;
  get diagnostics v_count = row_count;
  if v_count <> 0 then raise exception 'FAIL edited an approved result'; end if;
  delete from public.marks where student_id = v_a;
  get diagnostics v_count = row_count;
  if v_count <> 0 then raise exception 'FAIL deleted an approved result'; end if;
  perform set_config('request.jwt.claim.sub', v_st::text, true);
  update public.marks set raw_score = 9, updated_by = v_st_staff where student_id = v_a and subject_id = v_sub1;
  get diagnostics v_count = row_count;
  if v_count <> 0 then raise exception 'FAIL subject teacher edited an approved result'; end if;
  perform set_config('role', 'none', true);
  insert into public.results (student_id, exam_term_id, status) values (v_b, v_term, 'published');
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_ct::text, true);
  begin insert into public.marks (student_id, section_id, subject_id, exam_term_id, raw_score, max_score, entered_by)
    values (v_b, v_mine, v_sub2, v_term, 5, 10, v_ct_staff);
    raise exception 'FAIL added a mark to a published result';
  exception when insufficient_privilege then null; end;
  perform set_config('role', 'none', true);
  delete from public.results where student_id = v_b and exam_term_id = v_term;
  if has_function_privilege('anon', 'public.result_is_locked(uuid, uuid)', 'execute') then
    raise exception 'FAIL anon can execute';
  end if;
  perform set_config('role', 'authenticated', true);

  -- 6. Revoking the teacher role ends the class teacher's access.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform public.revoke_role(v_ct, 'teacher');
  perform set_config('request.jwt.claim.sub', v_ct::text, true);
  select count(*) into v_count from public.marks where exam_term_id = v_term;
  if v_count <> 0 then raise exception 'FAIL revoked class teacher sees % marks', v_count; end if;
  update public.marks set raw_score = 9, updated_by = v_ct_staff where student_id = v_b;
  get diagnostics v_count = row_count;
  if v_count <> 0 then raise exception 'FAIL revoked class teacher edited marks'; end if;

  raise exception 'CLASS TEACHER MARKS TESTS PASSED';
end $$;
