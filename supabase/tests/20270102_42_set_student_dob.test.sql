-- Tests for migration 42. Run inside one transaction that is rolled back:
-- BEGIN; [migration 42, if not yet applied] this file; ROLLBACK;
-- It ends by raising STUDENT DOB TESTS PASSED on purpose, so nothing it creates
-- can be committed. Any other error is a failure.

do $$
declare
  v_principal uuid;
  v_year uuid;
  v_class uuid;
  v_mine uuid;
  v_other uuid;
  v_ct uuid := gen_random_uuid();   -- class teacher of v_mine
  v_nobody uuid := gen_random_uuid(); -- signed-in account with no role
  v_ct_staff uuid;
  v_a uuid;
  v_outsider uuid;
  v_dob date;
begin
  select u.user_id into v_principal from public.user_roles u
  join public.profiles p on p.id = u.user_id and p.is_active
  where u.role = 'principal' limit 1;
  select id into v_year from public.academic_years where is_current;
  select id into v_class from public.classes where academic_year_id = v_year limit 1;

  insert into auth.users (id, email) values
    (v_ct, 't42-class@example.test'), (v_nobody, 't42-none@example.test');
  insert into public.sections (class_id, name) values (v_class, 'T42A') returning id into v_mine;
  insert into public.sections (class_id, name) values (v_class, 'T42B') returning id into v_other;
  insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
  values ('T42-1', 'T42 One', v_year, v_mine) returning id into v_a;
  insert into public.students (admission_no, full_name, academic_year_id, current_section_id)
  values ('T42-2', 'T42 Outsider', v_year, v_other) returning id into v_outsider;

  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform public.assign_role(v_ct, 'teacher');
  select id into v_ct_staff from public.staff where profile_id = v_ct;
  update public.sections set class_teacher_staff_id = v_ct_staff where id = v_mine;

  -- 1. The principal can edit any student; a teacher their own class.
  perform public.set_student_dob(v_outsider, date '2015-01-02');
  perform set_config('request.jwt.claim.sub', v_ct::text, true);
  perform public.set_student_dob(v_a, date '2016-03-04');
  select dob into v_dob from public.students where id = v_a;
  if v_dob is distinct from date '2016-03-04' then raise exception 'FAIL dob not saved: %', v_dob; end if;

  -- 2. Not another class, not a bad date, not the table itself.
  begin perform public.set_student_dob(v_outsider, date '2016-01-01');
    raise exception 'FAIL edited another class';
  exception when raise_exception then
    if sqlerrm like 'FAIL%' then raise; end if;
  end;
  begin perform public.set_student_dob(v_a, current_date + 30);
    raise exception 'FAIL accepted a future date';
  exception when raise_exception then
    if sqlerrm like 'FAIL%' then raise; end if;
  end;
  begin perform public.set_student_dob(v_a, null);
    raise exception 'FAIL accepted an empty date';
  exception when raise_exception then
    if sqlerrm like 'FAIL%' then raise; end if;
  end;
  update public.students set full_name = 'changed' where id = v_a;
  if found then raise exception 'FAIL teacher updated the table directly'; end if;

  -- 3. An account with no role, and a revoked teacher, cannot.
  perform set_config('request.jwt.claim.sub', v_nobody::text, true);
  begin perform public.set_student_dob(v_a, date '2016-01-01');
    raise exception 'FAIL no-role account edited';
  exception when raise_exception then
    if sqlerrm like 'FAIL%' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_principal::text, true);
  perform public.revoke_role(v_ct, 'teacher');
  perform set_config('request.jwt.claim.sub', v_ct::text, true);
  begin perform public.set_student_dob(v_a, date '2016-01-01');
    raise exception 'FAIL revoked teacher edited';
  exception when raise_exception then
    if sqlerrm like 'FAIL%' then raise; end if;
  end;

  perform set_config('role', 'none', true);
  if has_function_privilege('anon', 'public.set_student_dob(uuid, date)', 'execute') then
    raise exception 'FAIL anon can execute';
  end if;

  raise exception 'STUDENT DOB TESTS PASSED';
end $$;
