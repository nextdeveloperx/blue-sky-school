-- Tests for migration 36. Run inside one transaction that is rolled back:
-- BEGIN; [migration 36, if not yet applied] this file; ROLLBACK;
-- It ends by raising ACCESS TESTS PASSED on purpose, so nothing it creates can
-- be committed. Any other error is a failure.

do $$
declare
  v_principal uuid;
  v_principal_staff uuid;
  v_year uuid;
  v_section uuid;
  v_class uuid;
  v_parent uuid := gen_random_uuid();
  v_parent2 uuid := gen_random_uuid();
  v_user uuid := gen_random_uuid();
  v_student uuid;
  v_other uuid;
  v_term uuid;
  v_fee uuid;
  v_link uuid;
  v_count int;
  v_table text;
  v_leaks text := '';
  v_child_tables text[] := array['students', 'parent_student_links', 'results', 'fee_schedules', 'payments',
    'payment_allocations', 'refunds', 'refund_allocations', 'marks', 'marks_audit', 'results_audit', 'guardians',
    'student_guardians', 'student_section_history', 'student_accounts', 'teacher_roster'];
begin
  select u.id, s.id into v_principal, v_principal_staff
  from auth.users u join public.staff s on s.profile_id = u.id
  join public.user_roles r on r.user_id = u.id and r.role = 'principal' limit 1;
  select id into v_year from public.academic_years limit 1;
  select id, class_id into v_section, v_class from public.sections limit 1;

  insert into auth.users (id, email, raw_user_meta_data) values
    (v_parent, 't36-parent@example.test', '{"signup_source":"portal"}'),
    (v_parent2, 't36-parent2@example.test', '{"signup_source":"portal"}');
  insert into auth.users (id, email) values (v_user, 't36-user@example.test');

  insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
  values ('T36-1', 'T36 Child', v_year, v_section) returning id into v_student;
  insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
  values ('T36-2', 'T36 Other', v_year, v_section) returning id into v_other;
  insert into public.exam_terms (academic_year_id, name) values (v_year, 'T36') returning id into v_term;
  insert into public.results (student_id, exam_term_id, status) values (v_student, v_term, 'published'), (v_other, v_term, 'published');
  insert into public.fee_structures (academic_year_id, class_id, name, amount_minor)
  values (v_year, v_class, 'T36 fee', 100) returning id into v_fee;
  insert into public.fee_schedules (student_id, fee_structure_id, period_month, amount_due_minor)
  values (v_student, v_fee, '2026-12-01', 100), (v_other, v_fee, '2026-12-01', 100);
  insert into public.payments (student_id, method, amount_minor, received_by, receipt_number, idempotency_key)
  values (v_student, 'cash', 1, v_principal_staff, 'T36-R1', 'T36-K1');

  -- 1. Both parents request the same child; while pending they see nothing.
  perform set_config('role', 'authenticated', true);
  foreach v_link in array array[v_parent2, v_parent] loop
    perform set_config('request.jwt.claim.sub', v_link::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', v_link, 'role', 'authenticated')::text, true);
    perform public.request_student_link('T36-1', 'T36 Child');
    foreach v_table in array v_child_tables loop
      execute format('select count(*) from public.%I', v_table) into v_count;
      if v_count <> 0 then v_leaks := v_leaks || v_table || ':' || v_count || ' '; end if;
    end loop;
  end loop;
  if v_leaks <> '' then raise exception 'FAIL pending parent can see: %', v_leaks; end if;

  -- 2. The principal sees both pending requests and approves one.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_principal, 'role', 'authenticated')::text, true);
  select count(*) into v_count from public.parent_student_links where student_id = v_student and verification_status = 'pending';
  if v_count <> 2 then raise exception 'FAIL principal sees % pending', v_count; end if;
  select l.id into v_link from public.parent_student_links l join public.parents p on p.id = l.parent_id where p.profile_id = v_parent;
  perform public.review_link_request(v_link, 'verified');

  -- 3. The approved parent sees that child only, and only their own link.
  perform set_config('request.jwt.claim.sub', v_parent::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_parent, 'role', 'authenticated')::text, true);
  foreach v_table in array array['students', 'parent_student_links', 'results', 'fee_schedules', 'payments'] loop
    execute format('select count(*) from public.%I', v_table) into v_count;
    if v_count <> 1 then raise exception 'FAIL approved parent sees % rows of %', v_count, v_table; end if;
  end loop;

  -- 4. The other parent, still pending, sees nothing.
  perform set_config('request.jwt.claim.sub', v_parent2::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_parent2, 'role', 'authenticated')::text, true);
  foreach v_table in array v_child_tables loop
    execute format('select count(*) from public.%I', v_table) into v_count;
    if v_count <> 0 then raise exception 'FAIL second parent sees %', v_table; end if;
  end loop;

  -- 5. Revoking the approval removes access.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_principal, 'role', 'authenticated')::text, true);
  perform public.revoke_parent_link(v_link);
  perform set_config('request.jwt.claim.sub', v_parent::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_parent, 'role', 'authenticated')::text, true);
  foreach v_table in array v_child_tables loop
    execute format('select count(*) from public.%I', v_table) into v_count;
    if v_count <> 0 then raise exception 'FAIL revoked parent sees %', v_table; end if;
  end loop;

  -- 6. A user cannot change their own active flag, but can edit their name.
  perform set_config('request.jwt.claim.sub', v_user::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  begin update public.profiles set is_active = false where id = v_user; raise exception 'FAIL own flag changed';
  exception when insufficient_privilege then null; end;
  update public.profiles set full_name = 'Renamed' where id = v_user;
  get diagnostics v_count = row_count;
  if v_count <> 1 then raise exception 'FAIL name edit: %', v_count; end if;

  -- 7. The principal deactivates; the user cannot undo it.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_principal, 'role', 'authenticated')::text, true);
  begin update public.profiles set is_active = false where id = v_user; raise exception 'FAIL direct flag write';
  exception when insufficient_privilege then null; end;
  perform public.deactivate_staff_account(v_user);
  perform set_config('request.jwt.claim.sub', v_user::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  begin update public.profiles set is_active = true where id = v_user; raise exception 'FAIL self reactivate';
  exception when insufficient_privilege then null; end;
  begin perform public.reactivate_staff_account(v_user); raise exception 'FAIL self reactivate rpc';
  exception when others then if sqlerrm like 'FAIL%' then raise; end if; end;
  select count(*) into v_count from public.profiles where id = v_user and not is_active;
  if v_count <> 1 then raise exception 'FAIL not deactivated'; end if;

  -- 8. The principal can still reactivate.
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_principal, 'role', 'authenticated')::text, true);
  perform public.reactivate_staff_account(v_user);
  select count(*) into v_count from public.profiles where id = v_user and is_active;
  if v_count <> 1 then raise exception 'FAIL reactivate'; end if;

  perform set_config('role', 'none', true);
  if has_column_privilege('authenticated', 'public.profiles', 'is_active', 'update')
     or has_column_privilege('anon', 'public.profiles', 'is_active', 'update') then
    raise exception 'FAIL column privilege remains';
  end if;

  raise exception 'ACCESS TESTS PASSED';
end $$;
