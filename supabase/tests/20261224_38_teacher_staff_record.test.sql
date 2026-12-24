-- Tests for migration 38. Run inside one transaction that is rolled back:
-- BEGIN; [migration 38, if not yet applied] this file; ROLLBACK;
-- It ends by raising TEACHER STAFF RECORD TESTS PASSED on purpose, so nothing it
-- creates can be committed. Any other error is a failure.

do $$
declare
  v_principal uuid;
  v_principal_staff uuid;
  v_year uuid;
  v_section uuid;
  v_subject uuid;
  v_new uuid := gen_random_uuid();
  v_invited uuid := gen_random_uuid();
  v_accountant uuid := gen_random_uuid();
  v_has_record uuid := gen_random_uuid();
  v_staff uuid;
  v_count int;
  v_text text;
begin
  select u.id, s.id into v_principal, v_principal_staff
  from auth.users u join public.staff s on s.profile_id = u.id
  join public.user_roles r on r.user_id = u.id and r.role = 'principal'
  join public.profiles p on p.id = u.id and p.is_active limit 1;
  select c.academic_year_id, sec.id, sub.id into v_year, v_section, v_subject
  from public.classes c
  join public.sections sec on sec.class_id = c.id
  join public.subjects sub on sub.academic_year_id = c.academic_year_id limit 1;

  insert into public.staff_invitations (email, role, designation, invited_by)
  values ('t38-invited@example.test', 'teacher', 'T38 Maths', v_principal_staff);
  insert into auth.users (id, email) values
    (v_new, 't38-new@example.test'), (v_invited, 't38-invited@example.test'),
    (v_accountant, 't38-accountant@example.test'), (v_has_record, 't38-head@example.test');
  insert into public.staff (profile_id, designation) values (v_has_record, 'T38 Head');

  -- An invited teacher keeps the invitation's designation, on one record.
  select count(*), min(designation) into v_count, v_text from public.staff where profile_id = v_invited;
  if v_count <> 1 or v_text <> 'T38 Maths' then raise exception 'FAIL invited: % %', v_count, v_text; end if;
  select count(*) into v_count from public.staff where profile_id = v_new;
  if v_count <> 0 then raise exception 'FAIL record before any role'; end if;

  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_principal::text, true);

  perform public.assign_role(v_new, 'teacher');
  select id, designation into v_staff, v_text from public.staff where profile_id = v_new;
  if v_staff is null or v_text <> 'Teacher' then raise exception 'FAIL grant made no record'; end if;

  perform public.assign_role(v_new, 'teacher');
  perform public.revoke_role(v_new, 'teacher');
  select count(*) into v_count from public.staff where id = v_staff;
  if v_count <> 1 then raise exception 'FAIL revoke removed the record'; end if;
  perform public.assign_role(v_new, 'teacher');
  select count(*) into v_count from public.staff where profile_id = v_new and id = v_staff;
  if v_count <> 1 then raise exception 'FAIL regrant changed the record'; end if;

  perform public.assign_role(v_accountant, 'accountant');
  select count(*) into v_count from public.staff where profile_id = v_accountant;
  if v_count <> 0 then raise exception 'FAIL accountant got a record'; end if;

  perform public.assign_role(v_has_record, 'teacher');
  select count(*), min(designation) into v_count, v_text from public.staff where profile_id = v_has_record;
  if v_count <> 1 or v_text <> 'T38 Head' then raise exception 'FAIL existing record changed'; end if;

  insert into public.teacher_subject_assignments (academic_year_id, section_id, subject_id, teacher_staff_id)
  values (v_year, v_section, v_subject, v_staff);

  perform set_config('request.jwt.claim.sub', v_new::text, true);
  if public.current_staff_id() is distinct from v_staff then raise exception 'FAIL teacher staff id'; end if;
  select count(*) into v_count from public.staff;
  if v_count <> 1 then raise exception 'FAIL teacher sees % staff rows', v_count; end if;
  select count(*) into v_count from public.teacher_subject_assignments;
  if v_count <> 1 then raise exception 'FAIL teacher sees % assignments', v_count; end if;

  perform set_config('role', 'none', true);
  if has_function_privilege('authenticated', 'public.ensure_teacher_staff_record()', 'execute')
     or has_function_privilege('anon', 'public.ensure_teacher_staff_record()', 'execute') then
    raise exception 'FAIL trigger function is callable';
  end if;
  select count(*) into v_count
  from public.user_roles r join public.profiles p on p.id = r.user_id and p.is_active
  where r.role = 'teacher' and not exists (select 1 from public.staff s where s.profile_id = r.user_id);
  if v_count <> 0 then raise exception 'FAIL % active teachers without a record', v_count; end if;

  raise exception 'TEACHER STAFF RECORD TESTS PASSED';
end $$;
