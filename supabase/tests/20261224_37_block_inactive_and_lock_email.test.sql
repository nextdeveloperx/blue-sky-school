-- Tests for migration 37. Run inside one transaction that is rolled back:
-- BEGIN; [migration 37, if not yet applied] this file; ROLLBACK;
-- It ends by raising DEACTIVATION TESTS PASSED on purpose, so nothing it
-- creates can be committed. Any other error is a failure.

do $$
declare
  v_principal uuid;
  v_principal_staff uuid;
  v_year uuid;
  v_section uuid;
  v_class uuid;
  v_subject uuid;
  v_teacher uuid := gen_random_uuid();
  v_accountant uuid := gen_random_uuid();
  v_parent uuid := gen_random_uuid();
  v_student_user uuid := gen_random_uuid();
  v_principal2 uuid := gen_random_uuid();
  v_teacher_staff uuid;
  v_parent_row uuid;
  v_student uuid;
  v_student2 uuid;
  v_term uuid;
  v_fee uuid;
  v_run uuid;
  v_link uuid;
  v_uid uuid;
  v_count int;
  v_roles int;
  v_seen int;
  v_table text;
  v_tables text[];
  v_leaks text := '';
begin
  select u.id, s.id into v_principal, v_principal_staff
  from auth.users u join public.staff s on s.profile_id = u.id
  join public.user_roles r on r.user_id = u.id and r.role = 'principal'
  join public.profiles p on p.id = u.id and p.is_active limit 1;
  select c.academic_year_id, c.id, sec.id, sub.id into v_year, v_class, v_section, v_subject
  from public.classes c
  join public.sections sec on sec.class_id = c.id
  join public.subjects sub on sub.academic_year_id = c.academic_year_id limit 1;
  select array_agg(table_name::text) into v_tables from information_schema.tables where table_schema = 'public';

  insert into public.staff_invitations (email, role, invited_by) values
    ('t37-teacher@example.test', 'teacher', v_principal_staff),
    ('t37-accountant@example.test', 'accountant', v_principal_staff);
  insert into auth.users (id, email) values
    (v_teacher, 't37-teacher@example.test'), (v_accountant, 't37-accountant@example.test'),
    (v_student_user, 't37-student@example.test'), (v_principal2, 't37-principal@example.test');
  insert into auth.users (id, email, raw_user_meta_data) values
    (v_parent, 't37-parent@example.test', '{"signup_source":"portal"}');
  select id into v_teacher_staff from public.staff where profile_id = v_teacher;
  select id into v_parent_row from public.parents where profile_id = v_parent;

  insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
  values ('T37-1', 'T37 Child', v_year, v_section) returning id into v_student;
  insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
  values ('T37-2', 'T37 Other', v_year, v_section) returning id into v_student2;
  insert into public.teacher_subject_assignments (academic_year_id, section_id, subject_id, teacher_staff_id)
  values (v_year, v_section, v_subject, v_teacher_staff);
  insert into public.exam_terms (academic_year_id, name) values (v_year, 'T37') returning id into v_term;
  insert into public.results (student_id, exam_term_id, status) values (v_student, v_term, 'draft');
  insert into public.fee_structures (academic_year_id, class_id, name, amount_minor)
  values (v_year, v_class, 'T37 fee', 100) returning id into v_fee;
  insert into public.fee_schedules (student_id, fee_structure_id, period_month, amount_due_minor)
  values (v_student, v_fee, '2026-12-01', 100);
  insert into public.payroll_runs (period_month, generated_by) values ('2099-01-01', v_principal_staff) returning id into v_run;
  insert into public.payslips (payroll_run_id, staff_id, base_amount_minor, net_amount_minor)
  values (v_run, v_teacher_staff, 100, 100);

  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform public.assign_role(v_principal2, 'principal');
  perform public.link_student_account(v_student_user, v_student);
  perform set_config('request.jwt.claim.sub', v_parent::text, true);
  perform public.request_student_link('T37-1', 'T37 Child');
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  select id into v_link from public.parent_student_links where parent_id = v_parent_row;
  perform public.review_link_request(v_link, 'verified');

  -- 1. While active, each account can do its job (so zeros later mean something).
  perform set_config('request.jwt.claim.sub', v_teacher::text, true);
  insert into public.marks (student_id, section_id, subject_id, exam_term_id, raw_score, max_score, entered_by)
  values (v_student, v_section, v_subject, v_term, 5, 10, v_teacher_staff);
  select count(*) into v_count from public.students;
  if v_count < 2 then raise exception 'FAIL active teacher sees % students', v_count; end if;
  select count(*) into v_count from public.payslips;
  if v_count <> 1 then raise exception 'FAIL active teacher payslip'; end if;
  perform set_config('request.jwt.claim.sub', v_parent::text, true);
  select count(*) into v_count from public.students;
  if v_count <> 1 then raise exception 'FAIL active parent sees %', v_count; end if;
  update public.parents set phone = '9000000001' where profile_id = v_parent;
  get diagnostics v_count = row_count;
  if v_count <> 1 then raise exception 'FAIL active parent phone edit'; end if;
  perform set_config('request.jwt.claim.sub', v_student_user::text, true);
  if public.get_my_student_record() is null then raise exception 'FAIL active student record'; end if;

  -- 2. Nobody can change an email; name and phone still work.
  foreach v_uid in array array[v_teacher, v_accountant, v_parent, v_student_user, v_principal] loop
    perform set_config('request.jwt.claim.sub', v_uid::text, true);
    begin update public.profiles set email = 'other@example.test' where id = v_uid;
      raise exception 'FAIL profile email changed';
    exception when insufficient_privilege then null; end;
    begin update public.parents set email = 'other@example.test' where profile_id = v_uid;
      raise exception 'FAIL parent email changed';
    exception when insufficient_privilege then null; end;
  end loop;
  begin update public.profiles set email = 'other@example.test' where id = v_teacher;
    raise exception 'FAIL principal rewrote an email';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub', v_teacher::text, true);
  update public.profiles set full_name = 'T37 Renamed', phone = '9000000002' where id = v_teacher;
  get diagnostics v_count = row_count;
  if v_count <> 1 then raise exception 'FAIL name edit'; end if;

  -- 3. Deactivated: every role sees only its own profile and role rows.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  foreach v_uid in array array[v_teacher, v_accountant, v_parent, v_student_user, v_principal2] loop
    perform public.deactivate_staff_account(v_uid);
  end loop;
  foreach v_uid in array array[v_teacher, v_accountant, v_parent, v_student_user, v_principal2] loop
    perform set_config('request.jwt.claim.sub', v_uid::text, true);
    select count(*) into v_roles from public.user_roles where user_id = v_uid;
    foreach v_table in array v_tables loop
      begin
        execute format('select count(*) from public.%I', v_table) into v_seen;
      exception when insufficient_privilege then v_seen := 0;
      end;
      if v_seen <> (case v_table when 'profiles' then 1 when 'user_roles' then v_roles else 0 end) then
        v_leaks := v_leaks || v_table || ':' || v_seen || ' ';
      end if;
    end loop;
    if v_leaks <> '' then raise exception 'FAIL deactivated account % sees: %', v_uid, v_leaks; end if;
    update public.profiles set full_name = 'x' where id = v_uid;
    get diagnostics v_count = row_count;
    if v_count <> 0 then raise exception 'FAIL deactivated profile edit'; end if;
    if public.get_my_student_record() is not null then raise exception 'FAIL deactivated student record'; end if;
  end loop;

  -- 4. Deactivated: actions are refused.
  perform set_config('request.jwt.claim.sub', v_teacher::text, true);
  update public.marks set raw_score = 9 where student_id = v_student;
  get diagnostics v_count = row_count;
  if v_count <> 0 then raise exception 'FAIL deactivated teacher edited marks'; end if;
  begin insert into public.marks (student_id, section_id, subject_id, exam_term_id, raw_score, max_score, entered_by)
    values (v_student2, v_section, v_subject, v_term, 5, 10, v_teacher_staff);
    raise exception 'FAIL deactivated teacher entered marks';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub', v_parent::text, true);
  update public.parents set phone = '9000000003' where profile_id = v_parent;
  get diagnostics v_count = row_count;
  if v_count <> 0 then raise exception 'FAIL deactivated parent edit'; end if;
  begin insert into public.parent_student_links (parent_id, student_id, verification_method)
    values (v_parent_row, v_student2, 'admin_manual');
    raise exception 'FAIL deactivated parent link insert';
  exception when insufficient_privilege then null; end;
  begin perform public.request_student_link('T37-2', 'T37 Other'); raise exception 'FAIL deactivated link request';
  exception when others then if sqlerrm like 'FAIL%' then raise; end if; end;
  perform set_config('request.jwt.claim.sub', v_accountant::text, true);
  begin perform public.review_link_request(v_link, 'rejected'); raise exception 'FAIL deactivated accountant review';
  exception when others then if sqlerrm like 'FAIL%' then raise; end if; end;
  perform set_config('request.jwt.claim.sub', v_principal2::text, true);
  begin perform public.assign_role(v_principal2, 'teacher'); raise exception 'FAIL deactivated principal assign';
  exception when others then if sqlerrm like 'FAIL%' then raise; end if; end;
  begin perform public.reactivate_staff_account(v_principal2); raise exception 'FAIL self reactivate';
  exception when others then if sqlerrm like 'FAIL%' then raise; end if; end;

  -- 5. Reactivation restores access.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform public.reactivate_staff_account(v_teacher);
  perform set_config('request.jwt.claim.sub', v_teacher::text, true);
  select count(*) into v_count from public.students;
  if v_count < 2 then raise exception 'FAIL reactivated teacher'; end if;

  perform set_config('role', 'none', true);
  if has_column_privilege('authenticated', 'public.profiles', 'email', 'update')
     or has_column_privilege('authenticated', 'public.parents', 'email', 'update')
     or has_column_privilege('authenticated', 'public.profiles', 'is_active', 'update')
     or has_function_privilege('anon', 'public.is_account_active()', 'execute') then
    raise exception 'FAIL privilege remains';
  end if;

  raise exception 'DEACTIVATION TESTS PASSED';
end $$;
