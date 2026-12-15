alter table public.doctors
  add column phone text,
  add column experience_years integer not null default 0
    check (experience_years between 0 and 60),
  add column available_days text[] not null default '{}'
    check (
      available_days <@ array['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']::text[]
    ),
  add column availability_start_time time,
  add column availability_end_time time,
  add constraint doctors_phone_valid check (
    phone is null
    or (
      length(trim(phone)) between 7 and 20
      and length(regexp_replace(phone, '[^0-9]', '', 'g')) between 7 and 15
    )
  ),
  add constraint doctors_availability_time_range_valid check (
    (availability_start_time is null) = (availability_end_time is null)
    and (
      availability_start_time is null
      or availability_end_time > availability_start_time
    )
  );

create or replace view public.doctor_directory
with (security_barrier = true)
as
select
  d.id,
  u.display_name,
  d.department_id,
  d.specialty,
  d.bio,
  d.consultation_fee,
  d.active,
  d.experience_years,
  d.available_days,
  d.availability_start_time,
  d.availability_end_time
from public.doctors as d
join public.users as u on u.id = d.id
where d.active = true
  and u.active = true
  and u.role = 'doctor';

create or replace function public.admin_create_doctor_profile(
  p_doctor_id uuid,
  p_email text,
  p_display_name text,
  p_department_id uuid,
  p_specialty text,
  p_phone text,
  p_experience_years integer,
  p_consultation_fee numeric,
  p_available_days text[],
  p_availability_start_time time,
  p_availability_end_time time
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if nullif(trim(p_display_name), '') is null
    or length(trim(p_display_name)) > 80 then
    raise exception 'Doctor name must be between 1 and 80 characters.';
  end if;
  if p_email is null or length(trim(p_email)) > 254 then
    raise exception 'A valid doctor email is required.';
  end if;
  if p_department_id is null or not exists (
    select 1 from public.departments
    where id = p_department_id and active = true
  ) then
    raise exception 'Select an active department.';
  end if;
  if nullif(trim(p_specialty), '') is null
    or length(trim(p_specialty)) > 120 then
    raise exception 'Doctor specialty must be between 1 and 120 characters.';
  end if;
  if p_phone is null
    or length(trim(p_phone)) > 20
    or length(regexp_replace(p_phone, '[^0-9]', '', 'g')) not between 7 and 15 then
    raise exception 'Enter a valid phone number.';
  end if;
  if p_experience_years is null or p_experience_years not between 0 and 60 then
    raise exception 'Experience must be between 0 and 60 years.';
  end if;
  if p_consultation_fee is null
    or p_consultation_fee < 0
    or p_consultation_fee > 99999999.99 then
    raise exception 'Consultation fee is outside the allowed range.';
  end if;
  if p_available_days is null
    or cardinality(p_available_days) = 0
    or not (
      p_available_days <@ array['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']::text[]
    )
    or cardinality(p_available_days) <> (
      select count(distinct day_name)
      from unnest(p_available_days) as available_day(day_name)
    ) then
    raise exception 'Select one or more valid availability days.';
  end if;
  if p_availability_start_time is null
    or p_availability_end_time is null
    or p_availability_end_time <= p_availability_start_time then
    raise exception 'The end time must be after the start time.';
  end if;

  update public.users
  set email = lower(trim(p_email)),
      display_name = trim(p_display_name),
      role = 'doctor',
      active = true,
      must_change_password = true
  where id = p_doctor_id
    and role = 'patient';
  if not found then
    raise exception 'The newly created authentication account was not found.';
  end if;

  delete from public.patients where id = p_doctor_id;
  if not found then
    raise exception 'The temporary patient profile was not found.';
  end if;

  insert into public.doctors (
    id,
    department_id,
    specialty,
    phone,
    experience_years,
    consultation_fee,
    available_days,
    availability_start_time,
    availability_end_time,
    active
  )
  values (
    p_doctor_id,
    p_department_id,
    trim(p_specialty),
    trim(p_phone),
    p_experience_years,
    p_consultation_fee,
    p_available_days,
    p_availability_start_time,
    p_availability_end_time,
    true
  );
end;
$$;

revoke all on function public.admin_create_doctor_profile(
  uuid, text, text, uuid, text, text, integer, numeric, text[], time, time
) from public, anon, authenticated;
grant execute on function public.admin_create_doctor_profile(
  uuid, text, text, uuid, text, text, integer, numeric, text[], time, time
) to service_role;

create or replace function public.admin_update_doctor_profile(
  p_doctor_id uuid,
  p_display_name text,
  p_department_id uuid,
  p_specialty text,
  p_bio text,
  p_consultation_fee numeric,
  p_phone text,
  p_experience_years integer,
  p_available_days text[],
  p_availability_start_time time,
  p_availability_end_time time
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'Only administrators can update doctor profiles.';
  end if;
  if nullif(trim(p_display_name), '') is null
    or length(trim(p_display_name)) > 80 then
    raise exception 'Doctor name must be between 1 and 80 characters.';
  end if;
  if p_department_id is null or not exists (
    select 1 from public.departments where id = p_department_id
  ) then
    raise exception 'Select a department.';
  end if;
  if nullif(trim(p_specialty), '') is null
    or length(trim(p_specialty)) > 120 then
    raise exception 'Doctor specialty must be between 1 and 120 characters.';
  end if;
  if p_bio is not null and length(trim(p_bio)) > 500 then
    raise exception 'Doctor bio must be 500 characters or fewer.';
  end if;
  if p_phone is null
    or length(trim(p_phone)) > 20
    or length(regexp_replace(p_phone, '[^0-9]', '', 'g')) not between 7 and 15 then
    raise exception 'Enter a valid phone number.';
  end if;
  if p_experience_years is null or p_experience_years not between 0 and 60 then
    raise exception 'Experience must be between 0 and 60 years.';
  end if;
  if p_consultation_fee is null
    or p_consultation_fee < 0
    or p_consultation_fee > 99999999.99 then
    raise exception 'Consultation fee is outside the allowed range.';
  end if;
  if p_available_days is null
    or cardinality(p_available_days) = 0
    or not (
      p_available_days <@ array['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']::text[]
    )
    or cardinality(p_available_days) <> (
      select count(distinct day_name)
      from unnest(p_available_days) as available_day(day_name)
    ) then
    raise exception 'Select one or more valid availability days.';
  end if;
  if p_availability_start_time is null
    or p_availability_end_time is null
    or p_availability_end_time <= p_availability_start_time then
    raise exception 'The end time must be after the start time.';
  end if;

  update public.users
  set display_name = trim(p_display_name)
  where id = p_doctor_id
    and role = 'doctor';
  if not found then
    raise exception 'Doctor account was not found.';
  end if;

  update public.doctors
  set department_id = p_department_id,
      specialty = trim(p_specialty),
      bio = nullif(trim(p_bio), ''),
      consultation_fee = p_consultation_fee,
      phone = trim(p_phone),
      experience_years = p_experience_years,
      available_days = p_available_days,
      availability_start_time = p_availability_start_time,
      availability_end_time = p_availability_end_time
  where id = p_doctor_id;
  if not found then
    raise exception 'Doctor profile was not found.';
  end if;
end;
$$;

revoke all on function public.admin_update_doctor_profile(
  uuid, text, uuid, text, text, numeric, text, integer, text[], time, time
) from public, anon;
grant execute on function public.admin_update_doctor_profile(
  uuid, text, uuid, text, text, numeric, text, integer, text[], time, time
) to authenticated;
