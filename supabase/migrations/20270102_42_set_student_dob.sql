-- APPLIED TO PRODUCTION on 2027-01-02.
--
-- Principal, accountant and teachers can correct a student's date of birth.
-- A teacher only for students of the sections in admissible_section_ids()
-- (class teacher or current subject assignment), the same rule as admitting.
--
-- The function changes dob and nothing else. No table policy changes: teachers
-- still cannot update students directly.
--
-- Rollback (after reverting the website change):
--   drop function public.set_student_dob(uuid, date);

create function public.set_student_dob(p_student_id uuid, p_dob date)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
begin
  if p_dob is null or p_dob > v_today or p_dob < date '1950-01-01' then
    raise exception 'enter a valid date of birth';
  end if;
  update public.students
  set dob = p_dob
  where id = p_student_id
    and current_section_id in (select public.admissible_section_ids());
  if not found then
    raise exception 'you can only edit students of your own classes';
  end if;
end;
$$;
revoke execute on function public.set_student_dob(uuid, date) from public, anon;
grant execute on function public.set_student_dob(uuid, date) to authenticated;
