-- Tests for migration 40. Run inside one transaction that is rolled back:
-- BEGIN; [migration 40, if not yet applied] this file; ROLLBACK;
-- It ends by raising TEACHER ADMISSION TESTS PASSED on purpose, so nothing it
-- creates can be committed. Any other error is a failure.

do $$
declare
  v_principal uuid;
  v_class uuid;
  v_year uuid;
  v_subject uuid;
  v_own uuid;
  v_homeroom uuid;
  v_other uuid;
  v_old_year uuid;
  v_old_class uuid;
  v_old_section uuid;
  v_teacher uuid := gen_random_uuid();
  v_idle uuid := gen_random_uuid();
  v_accountant uuid := gen_random_uuid();
  v_parent uuid := gen_random_uuid();
  v_student_user uuid := gen_random_uuid();
  v_teacher_staff uuid;
  v_uid uuid;
  v_no1 text;
  v_no2 text;
  v_count int;
begin
  select u.id into v_principal
  from auth.users u
  join public.user_roles r on r.user_id = u.id and r.role = 'principal'
  join public.profiles p on p.id = u.id and p.is_active limit 1;
  select c.id, c.academic_year_id, sub.id into v_class, v_year, v_subject
  from public.classes c
  join public.academic_years y on y.id = c.academic_year_id and y.is_current
  join public.subjects sub on sub.academic_year_id = y.id limit 1;

  insert into public.sections (class_id, name) values (v_class, 'T40-own') returning id into v_own;
  insert into public.sections (class_id, name) values (v_class, 'T40-home') returning id into v_homeroom;
  insert into public.sections (class_id, name) values (v_class, 'T40-other') returning id into v_other;
  insert into public.academic_years (label, start_date, end_date, is_current)
  values ('T40 old year', '2000-04-01', '2001-03-31', false) returning id into v_old_year;
  insert into public.classes (academic_year_id, name) values (v_old_year, 'T40 old') returning id into v_old_class;
  insert into public.sections (class_id, name) values (v_old_class, 'A') returning id into v_old_section;

  insert into auth.users (id, email) values
    (v_teacher, 't40-teacher@example.test'), (v_idle, 't40-idle@example.test'),
    (v_accountant, 't40-accountant@example.test'), (v_student_user, 't40-student@example.test');
  insert into auth.users (id, email, raw_user_meta_data) values
    (v_parent, 't40-parent@example.test', '{"signup_source":"portal"}');

  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform public.assign_role(v_teacher, 'teacher');
  perform public.assign_role(v_idle, 'teacher');
  perform public.assign_role(v_accountant, 'accountant');
  select id into v_teacher_staff from public.staff where profile_id = v_teacher;
  insert into public.teacher_subject_assignments (academic_year_id, section_id, subject_id, teacher_staff_id)
  values (v_year, v_own, v_subject, v_teacher_staff);
  perform set_config('role', 'none', true);
  update public.sections set class_teacher_staff_id = v_teacher_staff where id in (v_homeroom, v_old_section);
  perform set_config('role', 'authenticated', true);

  -- 1. A teacher's classes: the assigned and homeroom sections of this year.
  perform set_config('request.jwt.claim.sub', v_teacher::text, true);
  select count(*) into v_count from public.admissible_section_ids() as x(id)
  where x.id in (v_own, v_homeroom);
  if v_count <> 2 or (select count(*) from public.admissible_section_ids()) <> 2 then
    raise exception 'FAIL teacher sections';
  end if;

  -- 2. The teacher admits, with numbers in sequence, and sees the students.
  v_no1 := public.admit_student(v_own, '  T40 One  ', null, '2015-01-02', 'Female', 'T40 Guardian', '9000000000');
  v_no2 := public.admit_student(v_homeroom, 'T40 Two');
  if split_part(v_no2, '-', 2)::int <> split_part(v_no1, '-', 2)::int + 1 or v_no1 not like 'ADM____-%' then
    raise exception 'FAIL numbering % %', v_no1, v_no2;
  end if;
  select count(*) into v_count from public.students
  where admission_no in (v_no1, v_no2) and full_name in ('T40 One', 'T40 Two');
  if v_count <> 2 then raise exception 'FAIL teacher sees % of own admissions', v_count; end if;
  select count(*) into v_count from public.guardians;
  if v_count <> 0 then raise exception 'FAIL teacher reads guardians'; end if;

  -- 3. Not another class, not an old year, not without a name for the phone.
  foreach v_uid in array array[v_other, v_old_section] loop
    begin perform public.admit_student(v_uid, 'T40 No'); raise exception 'FAIL admitted outside own classes';
    exception when others then if sqlerrm not like '%your own classes%' then raise; end if; end;
  end loop;
  begin perform public.admit_student(v_own, 'T40 No', null, null, null, null, '9000000000');
    raise exception 'FAIL phone without name';
  exception when others then if sqlerrm not like '%guardian name%' then raise; end if; end;
  begin perform public.admit_student(v_own, '   '); raise exception 'FAIL blank name';
  exception when others then if sqlerrm not like '%name is required%' then raise; end if; end;
  begin perform public.admit_student(v_own, 'T40 No', v_no1); raise exception 'FAIL duplicate number';
  exception when unique_violation then null; end;

  -- 4. Direct table writes are still refused to a teacher.
  begin insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
    values ('T40-X', 'T40 Direct', v_year, v_own);
    raise exception 'FAIL teacher inserted directly';
  exception when insufficient_privilege then null; end;
  update public.students set full_name = 'x' where admission_no = v_no1;
  get diagnostics v_count = row_count;
  if v_count <> 0 then raise exception 'FAIL teacher edited a student'; end if;
  delete from public.students where admission_no = v_no1;
  get diagnostics v_count = row_count;
  if v_count <> 0 then raise exception 'FAIL teacher deleted a student'; end if;

  -- 5. No class, no role: nothing to admit into.
  foreach v_uid in array array[v_idle, v_parent, v_student_user] loop
    perform set_config('request.jwt.claim.sub', v_uid::text, true);
    if exists (select 1 from public.admissible_section_ids()) then raise exception 'FAIL % has sections', v_uid; end if;
    begin perform public.admit_student(v_own, 'T40 No'); raise exception 'FAIL % admitted', v_uid;
    exception when others then if sqlerrm not like '%your own classes%' then raise; end if; end;
  end loop;

  -- 6. Office staff can admit anywhere, and the guardian is saved.
  foreach v_uid in array array[v_principal, v_accountant] loop
    perform set_config('request.jwt.claim.sub', v_uid::text, true);
    perform public.admit_student(v_other, 'T40 Office');
  end loop;
  select count(*) into v_count
  from public.students s
  join public.student_guardians sg on sg.student_id = s.id and sg.is_primary
  join public.guardians g on g.id = sg.guardian_id
  where s.admission_no = v_no1 and g.full_name = 'T40 Guardian' and g.phone = '9000000000'
    and s.gender = 'Female' and s.dob = '2015-01-02';
  if v_count <> 1 then raise exception 'FAIL guardian or details not saved'; end if;

  -- 7. Revoked or deactivated teachers cannot admit.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform public.revoke_role(v_teacher, 'teacher');
  perform set_config('request.jwt.claim.sub', v_teacher::text, true);
  begin perform public.admit_student(v_own, 'T40 No'); raise exception 'FAIL revoked teacher admitted';
  exception when others then if sqlerrm not like '%your own classes%' then raise; end if; end;
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform public.assign_role(v_teacher, 'teacher');
  perform public.deactivate_staff_account(v_teacher);
  perform set_config('request.jwt.claim.sub', v_teacher::text, true);
  begin perform public.admit_student(v_own, 'T40 No'); raise exception 'FAIL deactivated teacher admitted';
  exception when others then if sqlerrm not like '%your own classes%' then raise; end if; end;

  perform set_config('role', 'none', true);
  if has_function_privilege('anon', 'public.admissible_section_ids()', 'execute')
     or has_function_privilege('anon', 'public.admit_student(uuid,text,text,date,text,text,text)', 'execute') then
    raise exception 'FAIL anon can execute';
  end if;

  raise exception 'TEACHER ADMISSION TESTS PASSED';
end $$;
