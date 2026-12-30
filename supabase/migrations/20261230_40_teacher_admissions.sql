-- APPLIED TO PRODUCTION on 2026-12-30.
--
-- Teachers can admit students to their own classes.
--
-- 1. admissible_section_ids(): the sections the caller may admit into. All of
--    them for principal/accountant. For a teacher, sections of the current
--    year where they are class teacher or hold a current subject assignment.
-- 2. admit_student(): the one admission path for the website. It checks the
--    section, numbers the student on the server (a teacher cannot see every
--    admission number) and saves the guardian in the same transaction.
--
-- No table policy changes: teachers still cannot insert, edit or delete
-- students or read guardians directly.
--
-- Rollback (after reverting the website change):
--   drop function public.admit_student(uuid, text, text, date, text, text, text);
--   drop function public.admissible_section_ids();

create function public.admissible_section_ids()
returns setof uuid
language sql
security definer
stable
set search_path = public
as $$
  select s.id
  from public.sections s
  where public.auth_has_role('principal') or public.auth_has_role('accountant')
  union
  select s.id
  from public.sections s
  join public.classes c on c.id = s.class_id
  join public.academic_years y on y.id = c.academic_year_id and y.is_current
  where s.class_teacher_staff_id = public.current_teacher_staff_id()
     or exists (
       select 1 from public.teacher_subject_assignments a
       where a.section_id = s.id
         and a.effective_to is null
         and a.teacher_staff_id = public.current_teacher_staff_id()
     );
$$;
revoke execute on function public.admissible_section_ids() from public, anon;
grant execute on function public.admissible_section_ids() to authenticated;

create function public.admit_student(
  p_section_id uuid,
  p_full_name text,
  p_admission_no text default null,
  p_dob date default null,
  p_gender text default null,
  p_guardian_name text default null,
  p_guardian_phone text default null
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := nullif(trim(p_full_name), '');
  v_no text := nullif(trim(p_admission_no), '');
  v_guardian text := nullif(trim(p_guardian_name), '');
  v_phone text := nullif(trim(p_guardian_phone), '');
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_prefix text;
  v_next bigint;
  v_year uuid;
  v_student uuid;
  v_guardian_id uuid;
begin
  if p_section_id is null or p_section_id not in (select public.admissible_section_ids()) then
    raise exception 'you can only admit students to your own classes';
  end if;
  if v_name is null then
    raise exception 'student name is required';
  end if;
  if v_phone is not null and v_guardian is null then
    raise exception 'enter a guardian name to save the guardian phone';
  end if;

  select c.academic_year_id into v_year
  from public.sections s join public.classes c on c.id = s.class_id
  where s.id = p_section_id;

  if v_no is null then
    -- One admission at a time, so two cannot be given the same number.
    perform pg_advisory_xact_lock(hashtext('admit_student'));
    v_prefix := 'ADM' || to_char(v_today, 'YYYY') || '-';
    select coalesce(max(substring(admission_no from '^[A-Za-z]{3}[0-9]{4}-([0-9]{1,15})')::bigint), 0) + 1
    into v_next
    from public.students
    where admission_no ilike v_prefix || '%';
    v_no := v_prefix || lpad(v_next::text, greatest(4, length(v_next::text)), '0');
  end if;

  insert into public.students
    (admission_no, full_name, dob, gender, academic_year_id, current_section_id, admission_date)
  values
    (v_no, v_name, p_dob, nullif(trim(p_gender), ''), v_year, p_section_id, v_today)
  returning id into v_student;

  if v_guardian is not null then
    insert into public.guardians (full_name, phone)
    values (v_guardian, v_phone)
    returning id into v_guardian_id;
    insert into public.student_guardians (student_id, guardian_id, is_primary)
    values (v_student, v_guardian_id, true);
  end if;

  return v_no;
end;
$$;
revoke execute on function public.admit_student(uuid, text, text, date, text, text, text) from public, anon;
grant execute on function public.admit_student(uuid, text, text, date, text, text, text) to authenticated;
