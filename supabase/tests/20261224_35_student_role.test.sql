-- Tests for migration 35 (student role). Run the whole file, inside one
-- transaction that is rolled back: BEGIN; [migration 35, if not yet applied]
-- this file; ROLLBACK;
-- It ends by raising STUDENT TESTS PASSED on purpose, so nothing it creates
-- can ever be committed. Any other error is a failure.

do $$
declare
  v_principal uuid;
  v_principal_staff uuid;
  v_year uuid;
  v_section uuid;
  v_class uuid;
  v_new uuid := gen_random_uuid();
  v_parent uuid := gen_random_uuid();
  v_invited uuid := gen_random_uuid();
  v_student uuid;
  v_other_student uuid;
  v_term uuid;
  v_term2 uuid;
  v_fee uuid;
  v_roles text;
  v_before text;
  v_count int;
  v_table text;
  v_leaks text := '';
  v_record jsonb;

begin
  select string_agg(user_id::text || role, ',' order by user_id::text || role) into v_before from public.user_roles;

  select u.id, s.id into v_principal, v_principal_staff
  from auth.users u join public.staff s on s.profile_id = u.id
  join public.user_roles r on r.user_id = u.id and r.role = 'principal' limit 1;
  select id into v_year from public.academic_years limit 1;
  select id, class_id into v_section, v_class from public.sections limit 1;

  -- 1. New account with no invitation and no parent signup -> student.
  insert into auth.users (id, email, raw_user_meta_data) values (v_new, 't35-new@example.test', '{"full_name":"T New"}');
  select string_agg(role, ',') into v_roles from public.user_roles where user_id = v_new;
  if v_roles is distinct from 'student' then raise exception 'FAIL default role: %', v_roles; end if;

  -- 2. "Create an account" parent keeps parent only.
  insert into auth.users (id, email, raw_user_meta_data) values (v_parent, 't35-parent@example.test', '{"signup_source":"portal"}');
  select string_agg(role, ',') into v_roles from public.user_roles where user_id = v_parent;
  if v_roles is distinct from 'parent' then raise exception 'FAIL parent role: %', v_roles; end if;

  -- 3. Invited staff keeps the invited role only.
  insert into public.staff_invitations (email, role, invited_by) values ('t35-teacher@example.test', 'teacher', v_principal_staff);
  insert into auth.users (id, email) values (v_invited, 't35-teacher@example.test');
  select string_agg(role, ',') into v_roles from public.user_roles where user_id = v_invited;
  if v_roles is distinct from 'teacher' then raise exception 'FAIL invited role: %', v_roles; end if;

  -- 4. Existing accounts are unchanged.
  select string_agg(user_id::text || role, ',' order by user_id::text || role) into v_roles
  from public.user_roles where user_id not in (v_new, v_parent, v_invited);
  if v_roles is distinct from v_before then raise exception 'FAIL existing roles changed'; end if;

  -- Data for the visibility checks, so a zero count means "hidden".
  insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
  values ('T35-1', 'T35 Own', v_year, v_section) returning id into v_student;
  insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
  values ('T35-2', 'T35 Other', v_year, v_section) returning id into v_other_student;
  insert into public.guardians (full_name) values ('T35 Guardian');
  insert into public.exam_terms (academic_year_id, name) values (v_year, 'T35 A') returning id into v_term;
  insert into public.exam_terms (academic_year_id, name) values (v_year, 'T35 B') returning id into v_term2;
  insert into public.results (student_id, exam_term_id, status, overall_grade) values
    (v_student, v_term, 'published', 'A'), (v_student, v_term2, 'draft', 'B'), (v_other_student, v_term, 'published', 'C');
  insert into public.fee_structures (academic_year_id, class_id, name, amount_minor)
  values (v_year, v_class, 'T35 fee', 100) returning id into v_fee;
  insert into public.fee_schedules (student_id, fee_structure_id, period_month, amount_due_minor)
  values (v_student, v_fee, '2026-12-01', 100), (v_other_student, v_fee, '2026-12-01', 100);

  -- 5. Unlinked student: sees only its own profile and role row, anywhere.
  perform set_config('request.jwt.claim.sub', v_new::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_new, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  for v_table in select c.relname from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'v', 'm') loop
    begin
      execute format('select count(*) from public.%I', v_table) into v_count;
    exception when insufficient_privilege then
      v_count := 0;
    end;
    if v_count <> (case when v_table in ('profiles', 'user_roles') then 1 else 0 end) then
      v_leaks := v_leaks || v_table || ':' || v_count || ' ';
    end if;
  end loop;
  if v_leaks <> '' then raise exception 'FAIL unlinked student can see: %', v_leaks; end if;
  if public.get_my_student_record() is not null then raise exception 'FAIL unlinked record not null'; end if;

  -- 6. A student cannot promote or link itself, or write data.
  begin perform public.assign_role(v_new, 'principal'); raise exception 'FAIL self assign';
  exception when others then if sqlerrm like 'FAIL%' then raise; end if; end;
  begin perform public.link_student_account(v_new, v_student); raise exception 'FAIL self link';
  exception when others then if sqlerrm like 'FAIL%' then raise; end if; end;
  begin insert into public.user_roles (user_id, role) values (v_new, 'principal'); raise exception 'FAIL raw role insert';
  exception when others then if sqlerrm like 'FAIL%' then raise; end if; end;
  begin insert into public.student_accounts (profile_id, student_id) values (v_new, v_student); raise exception 'FAIL raw link insert';
  exception when others then if sqlerrm like 'FAIL%' then raise; end if; end;

  -- 7. Principal links; the student sees its own record and only published results.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_principal, 'role', 'authenticated')::text, true);
  perform public.link_student_account(v_new, v_student);

  perform set_config('request.jwt.claim.sub', v_new::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_new, 'role', 'authenticated')::text, true);
  v_record := public.get_my_student_record();
  if v_record ->> 'admission_no' is distinct from 'T35-1' then raise exception 'FAIL linked record: %', v_record; end if;
  if jsonb_array_length(v_record -> 'results') <> 1 or jsonb_array_length(v_record -> 'dues') <> 1 then
    raise exception 'FAIL linked record contents: %', v_record;
  end if;
  select count(*) into v_count from public.students;
  if v_count <> 0 then raise exception 'FAIL linked student reads students table: %', v_count; end if;

  -- 8. Principal changes the role; the default is replaced and access ends.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_principal, 'role', 'authenticated')::text, true);
  perform public.assign_role(v_new, 'teacher');
  select string_agg(role, ',') into v_roles from public.user_roles where user_id = v_new;
  if v_roles is distinct from 'teacher' then raise exception 'FAIL role change: %', v_roles; end if;
  perform set_config('request.jwt.claim.sub', v_new::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_new, 'role', 'authenticated')::text, true);
  if public.get_my_student_record() is not null then raise exception 'FAIL former student still reads record'; end if;

  -- 9. Back to student, then unlinked: nothing again.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_principal, 'role', 'authenticated')::text, true);
  perform public.revoke_role(v_new, 'teacher');
  perform public.assign_role(v_new, 'student');
  perform public.unlink_student_account(v_new);
  perform set_config('request.jwt.claim.sub', v_new::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_new, 'role', 'authenticated')::text, true);
  if public.get_my_student_record() is not null then raise exception 'FAIL unlinked again'; end if;

  -- 10. A student changed to parent can request a child link.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_principal, 'role', 'authenticated')::text, true);
  perform public.assign_role(v_new, 'parent');
  select string_agg(role, ',') into v_roles from public.user_roles where user_id = v_new;
  if v_roles is distinct from 'parent' then raise exception 'FAIL student to parent: %', v_roles; end if;
  perform set_config('request.jwt.claim.sub', v_new::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_new, 'role', 'authenticated')::text, true);
  perform public.request_student_link('T35-1', 'T35 Own');
  -- Read as the principal: since migration 36 a pending link is hidden from the parent.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_principal, 'role', 'authenticated')::text, true);
  select count(*) into v_count from public.parent_student_links where student_id = v_student;
  if v_count <> 1 then raise exception 'FAIL link request after role change: %', v_count; end if;

  -- 11. Anonymous callers cannot run the new functions.
  perform set_config('role', 'none', true);
  if has_function_privilege('anon', 'public.get_my_student_record()', 'execute')
     or has_function_privilege('anon', 'public.link_student_account(uuid,uuid)', 'execute')
     or has_function_privilege('anon', 'public.unlink_student_account(uuid)', 'execute')
     or has_function_privilege('anon', 'public.assign_role(uuid,text)', 'execute') then
    raise exception 'FAIL anon can execute';
  end if;

  raise exception 'STUDENT TESTS PASSED';
end $$;
