-- =============================================================================
-- MediBook Complete Idempotent Database Initialization Script
-- Safe for Supabase SQL Editor (does not drop tables or delete existing data).
-- Combines all migrations: 20261209123000 through 20261211000000.
-- =============================================================================

begin;

-- 1. TABLES & COLUMNS ---------------------------------------------------------

create table if not exists public.departments (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  description text,
  active boolean not null default true,
  consultation_fee numeric(10, 2) not null default 0
    check (consultation_fee >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.departments
  add column if not exists consultation_fee numeric(10, 2) not null default 0;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.departments'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%consultation_fee%'
  ) then
    alter table public.departments
      add constraint departments_consultation_fee_check check (consultation_fee >= 0);
  end if;
end $$;

create unique index if not exists departments_name_normalized_uidx
  on public.departments (lower(btrim(name)));

create table if not exists public.users (
  id uuid primary key references auth.users (id) on delete cascade,
  email text not null unique,
  display_name text not null,
  role text not null default 'patient'
    check (role in ('patient', 'doctor', 'admin')),
  active boolean not null default true,
  must_change_password boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.patients (
  id uuid primary key references public.users (id) on delete cascade,
  phone text,
  age integer constraint patients_age_valid check (age is null or age between 1 and 120),
  date_of_birth date check (date_of_birth is null or date_of_birth <= current_date),
  gender text check (
    gender is null
    or gender in ('male', 'female', 'other', 'prefer_not_to_say')
  ),
  blood_group text check (
    blood_group is null
    or blood_group in ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-')
  ),
  address text,
  emergency_contact_name text,
  emergency_contact_phone text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.patients
  add column if not exists age integer;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.patients'::regclass
      and conname = 'patients_age_valid'
  ) then
    alter table public.patients
      add constraint patients_age_valid check (age is null or age between 1 and 120);
  end if;
end $$;

create table if not exists public.doctors (
  id uuid primary key references public.users (id) on delete cascade,
  department_id uuid not null references public.departments (id),
  specialty text not null,
  bio text,
  consultation_fee numeric(10, 2) not null default 0
    check (consultation_fee >= 0),
  active boolean not null default true,
  phone text,
  experience_years integer not null default 0
    check (experience_years between 0 and 60),
  available_days text[] not null default '{}'
    check (
      available_days <@ array['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']::text[]
    ),
  availability_start_time time,
  availability_end_time time,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.doctors
  add column if not exists phone text,
  add column if not exists experience_years integer not null default 0,
  add column if not exists available_days text[] not null default '{}',
  add column if not exists availability_start_time time,
  add column if not exists availability_end_time time;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.doctors'::regclass
      and conname = 'doctors_phone_valid'
  ) then
    alter table public.doctors
      add constraint doctors_phone_valid check (
        phone is null
        or (
          length(trim(phone)) between 7 and 20
          and length(regexp_replace(phone, '[^0-9]', '', 'g')) between 7 and 15
        )
      );
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.doctors'::regclass
      and conname = 'doctors_availability_time_range_valid'
  ) then
    alter table public.doctors
      add constraint doctors_availability_time_range_valid check (
        (availability_start_time is null) = (availability_end_time is null)
        and (
          availability_start_time is null
          or availability_end_time > availability_start_time
        )
      );
  end if;
end $$;

create table if not exists public.slots (
  id uuid primary key default gen_random_uuid(),
  doctor_id uuid not null references public.doctors (id) on delete cascade,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  status text not null default 'available'
    check (status in ('available', 'unavailable')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_at > starts_at)
);

create unique index if not exists slots_one_per_doctor_start
  on public.slots (doctor_id, starts_at);

create table if not exists public.appointments (
  id uuid primary key default gen_random_uuid(),
  patient_id uuid references public.patients (id) on delete set null,
  doctor_id uuid not null references public.doctors (id),
  department_id uuid not null references public.departments (id),
  slot_id uuid not null references public.slots (id),
  starts_at timestamptz not null,
  status text not null default 'pending'
    check (status in ('pending', 'confirmed', 'completed', 'rejected', 'cancelled', 'rescheduled')),
  patient_name text not null,
  patient_age integer not null check (patient_age >= 0),
  patient_gender text not null,
  patient_blood_group text not null,
  doctor_name text not null,
  consultation_fee numeric(10, 2) not null default 0
    check (consultation_fee >= 0),
  patient_note text,
  rejection_reason text
    check (rejection_reason is null or length(trim(rejection_reason)) between 1 and 500),
  doctor_reschedule_reason text
    check (doctor_reschedule_reason is null or length(trim(doctor_reschedule_reason)) between 1 and 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.appointments
  add column if not exists consultation_fee numeric(10, 2) not null default 0,
  add column if not exists rejection_reason text,
  add column if not exists doctor_reschedule_reason text;

alter table public.appointments
  alter column patient_id drop not null;

alter table public.appointments drop constraint if exists appointments_status_check;
alter table public.appointments
  add constraint appointments_status_check
  check (status in ('pending', 'confirmed', 'completed', 'rejected', 'cancelled', 'rescheduled'));

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.appointments'::regclass
      and conname = 'appointments_rejected_reason_required'
  ) then
    update public.appointments
    set rejection_reason = 'No reason was recorded.'
    where status = 'rejected' and rejection_reason is null;

    alter table public.appointments
      add constraint appointments_rejected_reason_required
      check (status <> 'rejected' or rejection_reason is not null);
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.appointments'::regclass
      and conname = 'appointments_deleted_patient_anonymized'
  ) then
    alter table public.appointments
      add constraint appointments_deleted_patient_anonymized
      check (
        patient_id is not null
        or (
          patient_name = 'Deleted patient'
          and patient_age = 0
          and patient_gender = 'not specified'
          and patient_blood_group = 'not specified'
          and patient_note is null
        )
      );
  end if;
end $$;

create unique index if not exists appointments_one_active_per_slot
  on public.appointments (slot_id)
  where status in ('pending', 'confirmed');

create unique index if not exists appointments_one_active_per_doctor_start
  on public.appointments (doctor_id, starts_at)
  where status in ('pending', 'confirmed', 'rescheduled');

create index if not exists appointments_patient_schedule
  on public.appointments (patient_id, starts_at desc);
create index if not exists appointments_doctor_schedule
  on public.appointments (doctor_id, starts_at desc);
create index if not exists appointments_admin_schedule
  on public.appointments (starts_at desc);
create index if not exists appointments_status_schedule
  on public.appointments (status, starts_at desc);
create index if not exists appointments_doctor_status_schedule
  on public.appointments (doctor_id, status, starts_at desc);

create table if not exists public.prescriptions (
  id uuid primary key default gen_random_uuid(),
  appointment_id uuid not null unique references public.appointments (id),
  patient_id uuid not null references public.patients (id),
  doctor_id uuid not null references public.doctors (id),
  medicines jsonb not null default '[]'::jsonb
    check (jsonb_typeof(medicines) = 'array'),
  instructions text,
  diagnosis_notes text
    check (diagnosis_notes is null or length(trim(diagnosis_notes)) between 1 and 5000),
  created_at timestamptz not null default now()
);

alter table public.prescriptions
  add column if not exists diagnosis_notes text;

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users (id) on delete cascade,
  title text not null,
  body text not null,
  type text not null,
  data jsonb not null default '{}'::jsonb
    check (jsonb_typeof(data) = 'object'),
  read_at timestamptz,
  created_at timestamptz not null default now()
);

-- 2. CORE FUNCTIONS -----------------------------------------------------------

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create or replace function public.current_user_role()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select u.role
  from public.users as u
  where u.id = (select auth.uid())
    and u.active = true
$$;

create or replace function public.current_user_is_active()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select u.active
  from public.users as u
  where u.id = (select auth.uid())
$$;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(public.current_user_role() = 'admin', false)
$$;

create or replace function public.is_active_doctor(p_doctor_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select public.current_user_role()) is not null
    and exists (
      select 1
      from public.doctors as d
      join public.users as u on u.id = d.id
      where d.id = p_doctor_id
        and d.active = true
        and u.active = true
        and u.role = 'doctor'
    )
$$;

create or replace function public.create_patient_profile_for_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  display_name text;
  raw_age text;
  patient_age integer;
  raw_gender text;
  patient_gender text;
  raw_blood_group text;
  patient_blood_group text;
begin
  display_name := coalesce(
    nullif(trim(new.raw_user_meta_data ->> 'display_name'), ''),
    split_part(coalesce(new.email, ''), '@', 1),
    'Patient'
  );

  raw_age := nullif(trim(new.raw_user_meta_data ->> 'age'), '');
  if raw_age ~ '^[0-9]{1,3}$' and raw_age::integer between 1 and 120 then
    patient_age := raw_age::integer;
  end if;

  raw_gender := nullif(trim(new.raw_user_meta_data ->> 'gender'), '');
  if raw_gender in ('male', 'female', 'other', 'prefer_not_to_say') then
    patient_gender := raw_gender;
  end if;

  raw_blood_group := nullif(trim(new.raw_user_meta_data ->> 'blood_group'), '');
  if raw_blood_group in ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-') then
    patient_blood_group := raw_blood_group;
  end if;

  insert into public.users (id, email, display_name, role, active)
  values (new.id, lower(trim(new.email)), display_name, 'patient', true)
  on conflict (id) do nothing;

  insert into public.patients (id, age, phone, gender, blood_group)
  values (
    new.id,
    patient_age,
    nullif(trim(new.raw_user_meta_data ->> 'phone'), ''),
    patient_gender,
    patient_blood_group
  )
  on conflict (id) do nothing;

  return new;
end;
$$;

create or replace function public.guard_user_profile_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.role is distinct from old.role
    and auth.role() is distinct from 'service_role'
    and not (
      auth.role() is null
      and auth.uid() is null
      and session_user in ('postgres', 'supabase_admin')
    ) then
    raise exception 'Application roles can only be changed by trusted server-side provisioning.';
  end if;

  if auth.uid() = old.id then
    if new.role is distinct from old.role
      or new.active is distinct from old.active
      or new.email is distinct from old.email then
      raise exception 'Users cannot change their own role, active status, or email.';
    end if;

    if new.must_change_password is distinct from old.must_change_password
      and not (
        old.role = 'doctor'
        and old.active = true
        and old.must_change_password = true
        and new.must_change_password = false
        and current_setting(
          'medibook.allow_doctor_password_change_completion',
          true
        ) = 'true'
      ) then
      raise exception 'Users cannot change their own password-change status.';
    end if;
  end if;
  return new;
end;
$$;

create or replace function public.clear_doctor_password_change_flag()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.encrypted_password is not distinct from old.encrypted_password then
    return new;
  end if;

  perform set_config(
    'medibook.allow_doctor_password_change_completion',
    'true',
    true
  );
  update public.users
  set must_change_password = false
  where id = new.id
    and role = 'doctor'
    and active = true
    and must_change_password = true;
  perform set_config(
    'medibook.allow_doctor_password_change_completion',
    'false',
    true
  );
  return new;
end;
$$;

create or replace function public.guard_doctor_profile_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if auth.uid() = old.id and not public.is_admin() and (
    new.id is distinct from old.id
    or new.department_id is distinct from old.department_id
    or new.bio is distinct from old.bio
    or new.consultation_fee is distinct from old.consultation_fee
    or new.active is distinct from old.active
    or new.created_at is distinct from old.created_at
    or new.phone is distinct from old.phone
    or new.availability_start_time is distinct from old.availability_start_time
    or new.availability_end_time is distinct from old.availability_end_time
  ) then
    raise exception
      'Doctors can only edit their specialty, experience, and available days.';
  end if;
  return new;
end;
$$;

create or replace function public.sync_doctor_active_to_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.users
  set active = new.active
  where id = new.id
    and active is distinct from new.active;
  return new;
end;
$$;

create or replace function public.sync_user_active_to_doctor()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.role = 'doctor' then
    update public.doctors
    set active = new.active
    where id = new.id
      and active is distinct from new.active;
  end if;
  return new;
end;
$$;

-- 3. ADMIN / DOCTOR / PATIENT RPC FUNCTIONS -----------------------------------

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
    id, department_id, specialty, phone, experience_years, consultation_fee,
    available_days, availability_start_time, availability_end_time, active
  )
  values (
    p_doctor_id, p_department_id, trim(p_specialty), trim(p_phone),
    p_experience_years, p_consultation_fee, p_available_days,
    p_availability_start_time, p_availability_end_time, true
  );
end;
$$;

create or replace function public.admin_update_doctor(
  p_doctor_id uuid,
  p_display_name text,
  p_department_id uuid,
  p_specialty text,
  p_bio text,
  p_consultation_fee numeric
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
  if nullif(trim(p_specialty), '') is null
    or length(trim(p_specialty)) > 120 then
    raise exception 'Doctor specialty must be between 1 and 120 characters.';
  end if;
  if p_bio is not null and length(trim(p_bio)) > 500 then
    raise exception 'Doctor bio must be 500 characters or fewer.';
  end if;
  if p_consultation_fee < 0 or p_consultation_fee > 99999999.99 then
    raise exception 'Consultation fee is outside the allowed range.';
  end if;

  update public.users
  set display_name = trim(p_display_name)
  where id = p_doctor_id and role = 'doctor';
  if not found then
    raise exception 'Doctor account was not found.';
  end if;

  update public.doctors
  set department_id = p_department_id,
      specialty = trim(p_specialty),
      bio = nullif(trim(p_bio), ''),
      consultation_fee = p_consultation_fee
  where id = p_doctor_id;
  if not found then
    raise exception 'Doctor profile was not found.';
  end if;
end;
$$;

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
  where id = p_doctor_id and role = 'doctor';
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

create or replace function public.admin_set_patient_active(
  p_patient_id uuid,
  p_active boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'Only administrators can change patient account status.';
  end if;
  if p_patient_id is null or p_active is null then
    raise exception 'A patient and account status are required.';
  end if;

  update public.users
  set active = p_active
  where id = p_patient_id and role = 'patient';
  if not found then
    raise exception 'Patient was not found or is no longer a patient.';
  end if;
end;
$$;

create or replace function public.patient_update_profile(
  p_display_name text,
  p_age integer,
  p_phone text,
  p_gender text,
  p_blood_group text,
  p_address text,
  p_emergency_contact_name text,
  p_emergency_contact_phone text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  patient_id uuid := auth.uid();
  cleaned_name text := nullif(trim(p_display_name), '');
  cleaned_phone text := nullif(trim(p_phone), '');
  cleaned_address text := nullif(trim(p_address), '');
  cleaned_contact_name text := nullif(trim(p_emergency_contact_name), '');
  cleaned_contact_phone text := nullif(trim(p_emergency_contact_phone), '');
  affected_rows integer;
begin
  if patient_id is null
    or not exists (
      select 1 from public.users
      where id = patient_id and role = 'patient' and active = true
    ) then
    raise exception 'Only active patients can update their profile.';
  end if;

  if cleaned_name is null or length(cleaned_name) > 80 then
    raise exception 'Name must be between 1 and 80 characters.';
  end if;
  if p_age is null or p_age < 1 or p_age > 120 then
    raise exception 'Age must be between 1 and 120.';
  end if;
  if cleaned_phone is null
    or cleaned_phone !~ '^\+?[0-9() .-]+$'
    or length(regexp_replace(cleaned_phone, '[^0-9]', '', 'g')) not between 7 and 15 then
    raise exception 'Enter a valid phone number.';
  end if;
  if p_gender is null
    or p_gender not in ('male', 'female', 'other', 'prefer_not_to_say') then
    raise exception 'Select a valid gender.';
  end if;
  if p_blood_group is null
    or p_blood_group not in ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-') then
    raise exception 'Select a valid blood group.';
  end if;
  if cleaned_address is not null and length(cleaned_address) > 300 then
    raise exception 'Address cannot exceed 300 characters.';
  end if;
  if (cleaned_contact_name is null) <> (cleaned_contact_phone is null) then
    raise exception 'Enter both emergency contact fields or leave both blank.';
  end if;
  if cleaned_contact_name is not null and length(cleaned_contact_name) > 80 then
    raise exception 'Emergency contact name cannot exceed 80 characters.';
  end if;
  if cleaned_contact_phone is not null
    and (
      cleaned_contact_phone !~ '^\+?[0-9() .-]+$'
      or length(regexp_replace(cleaned_contact_phone, '[^0-9]', '', 'g')) not between 7 and 15
    ) then
    raise exception 'Enter a valid emergency contact phone number.';
  end if;

  update public.users set display_name = cleaned_name where id = patient_id;

  update public.patients
  set age = p_age,
      phone = cleaned_phone,
      gender = p_gender,
      blood_group = p_blood_group,
      address = cleaned_address,
      emergency_contact_name = cleaned_contact_name,
      emergency_contact_phone = cleaned_contact_phone
  where id = patient_id;
  get diagnostics affected_rows = row_count;
  if affected_rows = 0 then
    raise exception 'Patient profile was not found.';
  end if;
end;
$$;

create or replace function public.prepare_patient_account_deletion(
  p_patient_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_patient_id is null
    or not exists (
      select 1 from public.users
      where id = p_patient_id and role = 'patient' and active = true
    )
    or not exists (
      select 1 from public.patients where id = p_patient_id
    ) then
    raise exception 'Active patient profile was not found.';
  end if;

  delete from public.prescriptions where patient_id = p_patient_id;

  update public.appointments
  set patient_id = null,
      status = case
        when starts_at > now()
          and status in ('pending', 'confirmed', 'rescheduled')
          then 'cancelled'
        else status
      end,
      patient_name = 'Deleted patient',
      patient_age = 0,
      patient_gender = 'not specified',
      patient_blood_group = 'not specified',
      patient_note = null
  where patient_id = p_patient_id;

  delete from public.notifications where user_id = p_patient_id;
end;
$$;

-- 4. APPOINTMENTS / SLOTS / CONSULTATIONS / NOTIFICATIONS ---------------------

create or replace function public.prepare_appointment()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  patient_display_name text;
  patient_active boolean;
  patient_birth_date date;
  patient_profile_age integer;
  patient_gender text;
  patient_blood_group text;
  slot_doctor_id uuid;
  slot_department_id uuid;
  slot_starts_at timestamptz;
  slot_status text;
  doctor_display_name text;
  doctor_active boolean;
begin
  if auth.uid() is not null then
    new.patient_id := auth.uid();
    if public.current_user_role() <> 'patient' then
      raise exception 'Only patients can self-book appointments.';
    end if;
  end if;

  select u.display_name, u.active, p.date_of_birth, p.age, p.gender,
         p.blood_group
  into patient_display_name, patient_active, patient_birth_date,
       patient_profile_age, patient_gender, patient_blood_group
  from public.users as u
  join public.patients as p on p.id = u.id
  where u.id = new.patient_id and u.role = 'patient';

  if not found or not patient_active then
    raise exception 'An active patient profile is required.';
  end if;
  if (patient_birth_date is null and patient_profile_age is null)
     or patient_gender is null or patient_blood_group is null then
    raise exception 'Complete age, gender, and blood group before booking.';
  end if;

  select s.doctor_id, d.department_id, s.starts_at, s.status,
         u.display_name, d.active and u.active and u.role = 'doctor'
  into slot_doctor_id, slot_department_id, slot_starts_at, slot_status,
       doctor_display_name, doctor_active
  from public.slots as s
  join public.doctors as d on d.id = s.doctor_id
  join public.users as u on u.id = d.id
  where s.id = new.slot_id
  for update of s;

  if not found or slot_status <> 'available' or not doctor_active then
    raise exception 'This appointment slot is no longer available.';
  end if;
  if slot_starts_at <= now() then
    raise exception 'Appointments must use a future slot.';
  end if;
  if exists (
    select 1 from public.appointments as a
    where a.slot_id = new.slot_id
      and a.status in ('pending', 'confirmed', 'rescheduled')
  ) then
    raise exception 'This appointment slot has already been booked.';
  end if;

  new.doctor_id := slot_doctor_id;
  new.department_id := slot_department_id;
  new.starts_at := slot_starts_at;
  new.status := 'pending';
  new.patient_name := patient_display_name;
  new.patient_age := coalesce(
    extract(year from age(current_date, patient_birth_date))::integer,
    patient_profile_age
  );
  new.patient_gender := patient_gender;
  new.patient_blood_group := patient_blood_group;
  new.doctor_name := doctor_display_name;
  return new;
end;
$$;

create or replace function public.capture_appointment_consultation_fee()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  select d.consultation_fee
  into new.consultation_fee
  from public.doctors as d
  where d.id = new.doctor_id;

  if not found then
    raise exception 'The appointment doctor no longer exists.';
  end if;
  return new;
end;
$$;

create or replace function public.guard_appointment_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if row(
    new.id, new.patient_id, new.doctor_id, new.department_id, new.slot_id,
    new.starts_at, new.patient_name, new.patient_age, new.patient_gender,
    new.patient_blood_group, new.doctor_name, new.consultation_fee,
    new.patient_note, new.created_at
  ) is distinct from row(
    old.id, old.patient_id, old.doctor_id, old.department_id, old.slot_id,
    old.starts_at, old.patient_name, old.patient_age, old.patient_gender,
    old.patient_blood_group, old.doctor_name, old.consultation_fee,
    old.patient_note, old.created_at
  ) then
    if auth.role() = 'service_role'
      and old.patient_id is not null
      and new.patient_id is null
      and new.patient_name = 'Deleted patient'
      and new.patient_age = 0
      and new.patient_gender = 'not specified'
      and new.patient_blood_group = 'not specified'
      and new.patient_note is null
      and new.status = (
        case
          when old.starts_at > now()
            and old.status in ('pending', 'confirmed', 'rescheduled')
            then 'cancelled'
          else old.status
        end
      )
      and row(
        new.id, new.doctor_id, new.department_id, new.slot_id, new.starts_at,
        new.doctor_name, new.consultation_fee, new.created_at
      ) is not distinct from row(
        old.id, old.doctor_id, old.department_id, old.slot_id, old.starts_at,
        old.doctor_name, old.consultation_fee, old.created_at
      ) then
      return new;
    end if;

    if auth.uid() = old.patient_id
      and public.current_user_role() = 'patient'
      and old.status in ('pending', 'confirmed', 'rescheduled')
      and new.status = 'pending'
      and new.slot_id is distinct from old.slot_id
      and new.starts_at is distinct from old.starts_at
      and row(
        new.id, new.patient_id, new.doctor_id, new.department_id,
        new.patient_name, new.patient_age, new.patient_gender,
        new.patient_blood_group, new.doctor_name, new.consultation_fee,
        new.patient_note, new.created_at
      ) is not distinct from row(
        old.id, old.patient_id, old.doctor_id, old.department_id,
        old.patient_name, old.patient_age, old.patient_gender,
        old.patient_blood_group, old.doctor_name, old.consultation_fee,
        old.patient_note, old.created_at
      ) then
      return new;
    end if;

    if auth.uid() = old.doctor_id
      and public.current_user_role() = 'doctor'
      and old.status = 'pending'
      and new.status = 'rescheduled'
      and new.slot_id is distinct from old.slot_id
      and new.starts_at is distinct from old.starts_at
      and new.rejection_reason is null
      and new.doctor_reschedule_reason is not null
      and row(
        new.id, new.patient_id, new.doctor_id, new.department_id,
        new.patient_name, new.patient_age, new.patient_gender,
        new.patient_blood_group, new.doctor_name, new.consultation_fee,
        new.patient_note, new.created_at
      ) is not distinct from row(
        old.id, old.patient_id, old.doctor_id, old.department_id,
        old.patient_name, old.patient_age, old.patient_gender,
        old.patient_blood_group, old.doctor_name, old.consultation_fee,
        old.patient_note, old.created_at
      ) then
      return new;
    end if;

    raise exception 'Appointment details and patient snapshots are immutable.';
  end if;

  return new;
end;
$$;

create or replace function public.patient_list_booked_slots(
  p_doctor_id uuid,
  p_from timestamptz,
  p_until timestamptz
)
returns table (starts_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_user_role() <> 'patient' then
    raise exception 'Only active patients can view appointment availability.';
  end if;
  if p_doctor_id is null
    or p_from is null
    or p_until is null
    or p_until <= p_from
    or p_until > p_from + interval '8 days' then
    raise exception 'The appointment availability window is invalid.';
  end if;
  if not public.is_active_doctor(p_doctor_id) then
    return;
  end if;

  return query
  select distinct s.starts_at
  from public.slots as s
  where s.doctor_id = p_doctor_id
    and s.starts_at >= p_from
    and s.starts_at < p_until
    and (
      s.status <> 'available'
      or exists (
        select 1 from public.appointments as a
        where a.doctor_id = s.doctor_id
          and a.starts_at = s.starts_at
          and a.status in ('pending', 'confirmed', 'rescheduled')
      )
    );
end;
$$;

create or replace function public.patient_book_doctor_appointment(
  p_doctor_id uuid,
  p_starts_at timestamptz,
  p_patient_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  doctor_schedule record;
  local_start timestamp without time zone;
  local_weekday text;
  start_seconds integer;
  schedule_start_seconds integer;
  schedule_end_seconds integer;
  slot_id uuid;
  slot_status text;
  slot_ends_at timestamptz;
  appointment_id uuid;
begin
  if auth.uid() is null or public.current_user_role() <> 'patient' then
    raise exception 'Only active patients can book appointments.';
  end if;
  if p_doctor_id is null or p_starts_at is null then
    raise exception 'Select an appointment time.';
  end if;
  if p_patient_note is not null and length(trim(p_patient_note)) > 500 then
    raise exception 'The reason for visit must be 500 characters or fewer.';
  end if;
  if p_starts_at <= now() then
    raise exception 'Past appointment times cannot be booked.';
  end if;

  select
    d.available_days, d.availability_start_time, d.availability_end_time,
    d.active and u.active and u.role = 'doctor' as is_active
  into doctor_schedule
  from public.doctors as d
  join public.users as u on u.id = d.id
  where d.id = p_doctor_id
  for share of d, u;

  if not found or not doctor_schedule.is_active then
    raise exception 'This doctor is not currently available for booking.';
  end if;
  if doctor_schedule.availability_start_time is null
    or doctor_schedule.availability_end_time is null then
    raise exception 'This doctor has not configured appointment hours.';
  end if;

  local_start := p_starts_at at time zone 'Asia/Kolkata';
  if local_start::date < (now() at time zone 'Asia/Kolkata')::date
    or local_start::date > (now() at time zone 'Asia/Kolkata')::date + 6 then
    raise exception 'Appointments can only be booked within the next seven days.';
  end if;

  local_weekday := (array['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'])
    [extract(isodow from local_start)::integer];
  if not (local_weekday = any(doctor_schedule.available_days)) then
    raise exception 'This doctor is not available on the selected day.';
  end if;

  start_seconds := extract(epoch from local_start::time)::integer;
  schedule_start_seconds := extract(epoch from doctor_schedule.availability_start_time)::integer;
  schedule_end_seconds := extract(epoch from doctor_schedule.availability_end_time)::integer;
  if local_start <> date_trunc('minute', local_start)
    or start_seconds < schedule_start_seconds
    or start_seconds + 1800 > schedule_end_seconds
    or mod(start_seconds - schedule_start_seconds, 1800) <> 0 then
    raise exception 'Select a valid 30-minute appointment time.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(p_doctor_id::text || ':' || extract(epoch from p_starts_at)::text, 0)
  );

  if exists (
    select 1 from public.appointments as a
    where a.doctor_id = p_doctor_id
      and a.starts_at = p_starts_at
      and a.status in ('pending', 'confirmed', 'rescheduled')
  ) then
    raise exception 'This appointment time has just been booked.';
  end if;

  insert into public.slots (doctor_id, starts_at, ends_at, status)
  values (p_doctor_id, p_starts_at, p_starts_at + interval '30 minutes', 'available')
  on conflict (doctor_id, starts_at) do nothing;

  select s.id, s.status, s.ends_at
  into slot_id, slot_status, slot_ends_at
  from public.slots as s
  where s.doctor_id = p_doctor_id and s.starts_at = p_starts_at
  for update;

  if not found or slot_status <> 'available'
    or slot_ends_at <> p_starts_at + interval '30 minutes' then
    raise exception 'This appointment time is no longer available.';
  end if;

  insert into public.appointments (patient_id, slot_id, status, patient_note)
  values (auth.uid(), slot_id, 'pending', nullif(trim(p_patient_note), ''))
  returning id into appointment_id;

  return appointment_id;
end;
$$;

create or replace function public.patient_reschedule_appointment(
  p_appointment_id uuid,
  p_starts_at timestamptz
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_appointment public.appointments%rowtype;
  doctor_schedule record;
  local_start timestamp without time zone;
  local_weekday text;
  start_seconds integer;
  schedule_start_seconds integer;
  schedule_end_seconds integer;
  new_slot_id uuid;
  slot_status text;
  slot_ends_at timestamptz;
begin
  if auth.uid() is null or public.current_user_role() <> 'patient' then
    raise exception 'Only active patients can reschedule appointments.';
  end if;
  if p_appointment_id is null or p_starts_at is null then
    raise exception 'Select an appointment and a new time.';
  end if;

  select * into current_appointment
  from public.appointments
  where id = p_appointment_id and patient_id = auth.uid()
  for update;

  if not found then
    raise exception 'Appointment not found.';
  end if;
  if current_appointment.status not in ('pending', 'confirmed', 'rescheduled')
    or current_appointment.starts_at <= now() then
    raise exception 'This appointment can no longer be rescheduled.';
  end if;
  if p_starts_at <= now() or p_starts_at = current_appointment.starts_at then
    raise exception 'Select a different future appointment time.';
  end if;

  select
    d.available_days, d.availability_start_time, d.availability_end_time,
    d.active and u.active and u.role = 'doctor' as is_active
  into doctor_schedule
  from public.doctors as d
  join public.users as u on u.id = d.id
  where d.id = current_appointment.doctor_id
  for share of d, u;

  if not found or not doctor_schedule.is_active then
    raise exception 'This doctor is not currently available for booking.';
  end if;
  if doctor_schedule.availability_start_time is null
    or doctor_schedule.availability_end_time is null then
    raise exception 'This doctor has not configured appointment hours.';
  end if;

  local_start := p_starts_at at time zone 'Asia/Kolkata';
  if local_start::date < (now() at time zone 'Asia/Kolkata')::date
    or local_start::date > (now() at time zone 'Asia/Kolkata')::date + 6 then
    raise exception 'Appointments can only be moved within the next seven days.';
  end if;

  local_weekday := (array['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'])
    [extract(isodow from local_start)::integer];
  if not (local_weekday = any(doctor_schedule.available_days)) then
    raise exception 'This doctor is not available on the selected day.';
  end if;

  start_seconds := extract(epoch from local_start::time)::integer;
  schedule_start_seconds := extract(epoch from doctor_schedule.availability_start_time)::integer;
  schedule_end_seconds := extract(epoch from doctor_schedule.availability_end_time)::integer;
  if local_start <> date_trunc('minute', local_start)
    or start_seconds < schedule_start_seconds
    or start_seconds + 1800 > schedule_end_seconds
    or mod(start_seconds - schedule_start_seconds, 1800) <> 0 then
    raise exception 'Select a valid 30-minute appointment time.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(
      current_appointment.doctor_id::text || ':' || extract(epoch from p_starts_at)::text, 0
    )
  );

  if exists (
    select 1 from public.appointments as a
    where a.id <> current_appointment.id
      and a.doctor_id = current_appointment.doctor_id
      and a.starts_at = p_starts_at
      and a.status in ('pending', 'confirmed', 'rescheduled')
  ) then
    raise exception 'This appointment time has just been booked.';
  end if;

  insert into public.slots (doctor_id, starts_at, ends_at, status)
  values (current_appointment.doctor_id, p_starts_at, p_starts_at + interval '30 minutes', 'available')
  on conflict (doctor_id, starts_at) do nothing;

  select s.id, s.status, s.ends_at
  into new_slot_id, slot_status, slot_ends_at
  from public.slots as s
  where s.doctor_id = current_appointment.doctor_id and s.starts_at = p_starts_at
  for update;

  if not found or slot_status <> 'available'
    or slot_ends_at <> p_starts_at + interval '30 minutes' then
    raise exception 'This appointment time is no longer available.';
  end if;

  update public.appointments
  set slot_id = new_slot_id,
      starts_at = p_starts_at,
      status = 'pending',
      rejection_reason = null
  where id = current_appointment.id;
end;
$$;

create or replace function public.doctor_reschedule_appointment(
  p_appointment_id uuid,
  p_starts_at timestamptz,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := auth.uid();
  cleaned_reason text := nullif(trim(p_reason), '');
  appointment_row public.appointments%rowtype;
  doctor_schedule record;
  local_start timestamp without time zone;
  local_weekday text;
  start_seconds integer;
  schedule_start_seconds integer;
  schedule_end_seconds integer;
  new_slot_id uuid;
  slot_status text;
  slot_ends_at timestamptz;
begin
  if actor_id is null or public.current_user_role() is distinct from 'doctor' then
    raise exception 'Only active doctors can reschedule appointment requests.';
  end if;
  if p_appointment_id is null or p_starts_at is null then
    raise exception 'Select an appointment and a new time.';
  end if;
  if cleaned_reason is null or length(cleaned_reason) > 500 then
    raise exception 'A rescheduling reason of 1 to 500 characters is required.';
  end if;

  select * into appointment_row
  from public.appointments
  where id = p_appointment_id and doctor_id = actor_id
  for update;

  if not found then
    raise exception 'Appointment request not found.';
  end if;
  if appointment_row.status <> 'pending' or appointment_row.starts_at <= now() then
    raise exception 'Only future pending requests can be rescheduled.';
  end if;
  if p_starts_at <= now() or p_starts_at = appointment_row.starts_at then
    raise exception 'Select a different future appointment time.';
  end if;

  select
    d.available_days, d.availability_start_time, d.availability_end_time,
    d.active and u.active and u.role = 'doctor' as is_active
  into doctor_schedule
  from public.doctors as d
  join public.users as u on u.id = d.id
  where d.id = actor_id
  for share of d, u;

  if not found or not doctor_schedule.is_active then
    raise exception 'This doctor is not currently available for booking.';
  end if;
  if doctor_schedule.availability_start_time is null
    or doctor_schedule.availability_end_time is null then
    raise exception 'This doctor has not configured appointment hours.';
  end if;

  local_start := p_starts_at at time zone 'Asia/Kolkata';
  if local_start::date < (now() at time zone 'Asia/Kolkata')::date
    or local_start::date > (now() at time zone 'Asia/Kolkata')::date + 6 then
    raise exception 'Appointments can only be moved within the next seven days.';
  end if;

  local_weekday := (array['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'])
    [extract(isodow from local_start)::integer];
  if not coalesce(local_weekday = any(doctor_schedule.available_days), false) then
    raise exception 'This doctor is not available on the selected day.';
  end if;

  start_seconds := extract(epoch from local_start::time)::integer;
  schedule_start_seconds := extract(epoch from doctor_schedule.availability_start_time)::integer;
  schedule_end_seconds := extract(epoch from doctor_schedule.availability_end_time)::integer;
  if local_start <> date_trunc('minute', local_start)
    or start_seconds < schedule_start_seconds
    or start_seconds + 1800 > schedule_end_seconds
    or mod(start_seconds - schedule_start_seconds, 1800) <> 0 then
    raise exception 'Select a valid 30-minute appointment time.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(actor_id::text || ':' || extract(epoch from p_starts_at)::text, 0)
  );

  if exists (
    select 1 from public.appointments as a
    where a.id <> appointment_row.id
      and a.doctor_id = actor_id
      and a.starts_at = p_starts_at
      and a.status in ('pending', 'confirmed', 'rescheduled')
  ) then
    raise exception 'This appointment time has just been booked.';
  end if;

  insert into public.slots (doctor_id, starts_at, ends_at, status)
  values (actor_id, p_starts_at, p_starts_at + interval '30 minutes', 'available')
  on conflict (doctor_id, starts_at) do nothing;

  select s.id, s.status, s.ends_at
  into new_slot_id, slot_status, slot_ends_at
  from public.slots as s
  where s.doctor_id = actor_id and s.starts_at = p_starts_at
  for update;

  if not found or slot_status <> 'available'
    or slot_ends_at <> p_starts_at + interval '30 minutes' then
    raise exception 'This appointment time is no longer available.';
  end if;

  update public.appointments
  set slot_id = new_slot_id,
      starts_at = p_starts_at,
      status = 'rescheduled',
      rejection_reason = null,
      doctor_reschedule_reason = cleaned_reason
  where id = appointment_row.id;
end;
$$;

create or replace function public.doctor_complete_consultation(
  p_appointment_id uuid,
  p_diagnosis_notes text,
  p_medicines jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := auth.uid();
  cleaned_diagnosis text := nullif(trim(p_diagnosis_notes), '');
  appointment_row public.appointments%rowtype;
  medicine jsonb;
  medicine_count integer;
  duration_days integer;
begin
  if actor_id is null or public.current_user_role() is distinct from 'doctor' then
    raise exception 'Only active doctors can complete consultations.';
  end if;
  if p_appointment_id is null then
    raise exception 'Select an appointment to complete.';
  end if;
  if cleaned_diagnosis is null or length(cleaned_diagnosis) > 5000 then
    raise exception 'Diagnosis notes of 1 to 5000 characters are required.';
  end if;
  if p_medicines is null or jsonb_typeof(p_medicines) <> 'array' then
    raise exception 'Add at least one valid medicine.';
  end if;

  medicine_count := jsonb_array_length(p_medicines);
  if medicine_count < 1 or medicine_count > 20 then
    raise exception 'A prescription must contain 1 to 20 medicines.';
  end if;

  for medicine in select value from jsonb_array_elements(p_medicines)
  loop
    if jsonb_typeof(medicine) <> 'object' then
      raise exception 'Each medicine needs a name, dosage, frequency, and duration from 1 to 365 days.';
    end if;
    if jsonb_typeof(medicine -> 'name') is distinct from 'string'
      or jsonb_typeof(medicine -> 'dosage') is distinct from 'string'
      or jsonb_typeof(medicine -> 'frequency') is distinct from 'string'
      or jsonb_typeof(medicine -> 'duration') is distinct from 'string'
      or nullif(trim(medicine ->> 'name'), '') is null
      or length(trim(medicine ->> 'name')) > 120
      or nullif(trim(medicine ->> 'dosage'), '') is null
      or length(trim(medicine ->> 'dosage')) > 60
      or nullif(trim(medicine ->> 'frequency'), '') is null
      or length(trim(medicine ->> 'frequency')) > 60 then
      raise exception 'Each medicine needs a name, dosage, frequency, and duration from 1 to 365 days.';
    end if;
    if coalesce((medicine ->> 'duration') !~ '^[0-9]{1,3}$', true) then
      raise exception 'Each medicine needs a name, dosage, frequency, and duration from 1 to 365 days.';
    end if;
    duration_days := (medicine ->> 'duration')::integer;
    if duration_days not between 1 and 365 then
      raise exception 'Each medicine needs a name, dosage, frequency, and duration from 1 to 365 days.';
    end if;
  end loop;

  select * into appointment_row
  from public.appointments
  where id = p_appointment_id and doctor_id = actor_id
  for update;

  if not found then
    raise exception 'Appointment not found.';
  end if;
  if appointment_row.patient_id is null then
    raise exception 'A consultation cannot be saved for a deleted patient.';
  end if;
  if appointment_row.status not in ('confirmed', 'rescheduled') then
    raise exception 'Only confirmed appointments can be completed.';
  end if;
  if exists (
    select 1 from public.prescriptions where appointment_id = appointment_row.id
  ) then
    raise exception 'A prescription has already been saved for this visit.';
  end if;

  insert into public.prescriptions (
    appointment_id, patient_id, doctor_id, medicines, diagnosis_notes
  )
  values (
    appointment_row.id, appointment_row.patient_id, actor_id, p_medicines, cleaned_diagnosis
  );

  update public.appointments set status = 'completed' where id = appointment_row.id;
end;
$$;

drop function if exists public.set_appointment_status(uuid, text);

create or replace function public.set_appointment_status(
  p_appointment_id uuid,
  p_status text,
  p_rejection_reason text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  appointment_row public.appointments%rowtype;
  actor_id uuid := auth.uid();
  actor_role text := public.current_user_role();
  rejection_reason_value text;
  allowed boolean := false;
begin
  if p_status not in ('confirmed', 'rejected', 'cancelled', 'completed') then
    raise exception 'Invalid appointment status.';
  end if;
  if p_status = 'rejected' then
    rejection_reason_value := nullif(trim(p_rejection_reason), '');
    if rejection_reason_value is null or length(rejection_reason_value) > 500 then
      raise exception 'A rejection reason of 1 to 500 characters is required.';
    end if;
  end if;

  select * into appointment_row
  from public.appointments
  where id = p_appointment_id
  for update;

  if not found then
    raise exception 'Appointment not found.';
  end if;

  if actor_role = 'admin' then
    allowed := true;
  elsif actor_role = 'patient'
        and appointment_row.patient_id = actor_id
        and p_status = 'cancelled'
        and appointment_row.status in ('pending', 'confirmed', 'rescheduled')
        and appointment_row.starts_at > now() then
    allowed := true;
  elsif actor_role = 'doctor'
        and appointment_row.doctor_id = actor_id
        and (
          (appointment_row.status = 'pending'
            and p_status in ('confirmed', 'rejected'))
          or (appointment_row.status = 'confirmed'
            and p_status = 'cancelled')
        ) then
    allowed := true;
  end if;

  if not allowed then
    raise exception 'You are not allowed to change this appointment status.';
  end if;

  update public.appointments
  set status = p_status,
      rejection_reason = rejection_reason_value
  where id = p_appointment_id;
end;
$$;

create or replace function public.guard_notification_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if auth.uid() = old.user_id and not public.is_admin() and row(
    new.id, new.user_id, new.title, new.body, new.type, new.data, new.created_at
  ) is distinct from row(
    old.id, old.user_id, old.title, old.body, old.type, old.data, old.created_at
  ) then
    raise exception 'Users may only mark their own notifications as read.';
  end if;
  return new;
end;
$$;

create or replace function public.notify_appointment_status_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := auth.uid();
  recipient_ids uuid[];
  recipient_id uuid;
  notification_title text;
  notification_body text;
  was_rescheduled boolean := false;
begin
  if tg_op = 'UPDATE' then
    was_rescheduled := new.starts_at is distinct from old.starts_at;
    if new.status is not distinct from old.status and not was_rescheduled then
      return new;
    end if;
  end if;

  if tg_op = 'INSERT' then
    recipient_ids := array[new.doctor_id];
  elsif actor_id = new.patient_id then
    recipient_ids := array[new.doctor_id];
  elsif actor_id = new.doctor_id then
    recipient_ids := array[new.patient_id];
  else
    recipient_ids := array[new.patient_id, new.doctor_id];
  end if;

  foreach recipient_id in array recipient_ids
  loop
    if recipient_id is null then
      continue;
    end if;

    if recipient_id = new.doctor_id then
      notification_title := case new.status
        when 'pending' then case
          when was_rescheduled then 'Appointment rescheduled'
          else 'New appointment request'
        end
        when 'confirmed' then 'Appointment confirmed'
        when 'rejected' then 'Appointment rejected'
        when 'cancelled' then 'Appointment cancelled'
        when 'completed' then 'Appointment completed'
        when 'rescheduled' then 'Appointment rescheduled'
        else 'Appointment updated'
      end;
      notification_body := case new.status
        when 'pending' then case
          when was_rescheduled and actor_id = new.patient_id
            then new.patient_name || ' rescheduled an appointment.'
          when was_rescheduled and actor_id is null
            then 'An appointment time was changed.'
          when was_rescheduled
            then 'An administrator changed an appointment time.'
          else new.patient_name || ' requested an appointment.'
        end
        when 'confirmed' then new.patient_name || ' has a confirmed appointment.'
        when 'rejected' then new.patient_name || ' had a request rejected.'
        when 'cancelled' then case
          when actor_id = new.patient_id
            then new.patient_name || ' cancelled an appointment.'
          when actor_id is null then 'An appointment was cancelled.'
          else 'An administrator cancelled an appointment.'
        end
        when 'completed' then new.patient_name || ' has a completed appointment.'
        when 'rescheduled' then case
          when actor_id = new.patient_id
            then new.patient_name || ' rescheduled an appointment.'
          else 'An administrator changed an appointment time.'
        end
        else 'The appointment status changed.'
      end;
    else
      notification_title := case new.status
        when 'pending' then case
          when was_rescheduled then 'Appointment rescheduled'
          else 'Appointment update'
        end
        when 'confirmed' then 'Appointment confirmed'
        when 'rejected' then 'Appointment rejected'
        when 'cancelled' then 'Appointment cancelled'
        when 'completed' then 'Appointment completed'
        when 'rescheduled' then 'Appointment rescheduled'
        else 'Appointment updated'
      end;
      notification_body := case new.status
        when 'pending' then case
          when was_rescheduled
            then 'Your appointment time was changed by an administrator.'
          else 'Your appointment with ' || new.doctor_name || ' is awaiting confirmation.'
        end
        when 'confirmed' then 'Your appointment with ' || new.doctor_name || ' was confirmed.'
        when 'rejected' then
          'Your appointment with ' || new.doctor_name || ' was rejected.'
          || case
            when nullif(trim(new.rejection_reason), '') is null then ''
            else ' Reason: ' || trim(new.rejection_reason)
          end
        when 'cancelled' then case
          when actor_id = new.doctor_id then 'Your appointment was cancelled by the doctor.'
          when actor_id is null then 'Your appointment was cancelled.'
          else 'Your appointment was cancelled by an administrator.'
        end
        when 'completed' then 'Your appointment with ' || new.doctor_name || ' was completed.'
        when 'rescheduled' then
          'Your appointment with ' || new.doctor_name || ' was rescheduled.'
          || case
            when nullif(trim(new.doctor_reschedule_reason), '') is null then ''
            else ' Reason: ' || trim(new.doctor_reschedule_reason)
          end
        else 'The appointment status changed.'
      end;
    end if;

    insert into public.notifications (user_id, title, body, type, data)
    values (
      recipient_id,
      notification_title,
      notification_body,
      'appointment_status_changed',
      pg_catalog.jsonb_build_object(
        'appointment_id', new.id,
        'status', new.status,
        'starts_at', new.starts_at,
        'patient_id', new.patient_id,
        'doctor_id', new.doctor_id
      )
    );
  end loop;

  return new;
end;
$$;

-- 5. TRIGGERS -----------------------------------------------------------------

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.create_patient_profile_for_auth_user();

drop trigger if exists on_doctor_password_changed on auth.users;
create trigger on_doctor_password_changed
  after update of encrypted_password on auth.users
  for each row
  when (old.encrypted_password is distinct from new.encrypted_password)
  execute function public.clear_doctor_password_change_flag();

drop trigger if exists guard_user_profile_update on public.users;
create trigger guard_user_profile_update
  before update on public.users
  for each row execute function public.guard_user_profile_update();

drop trigger if exists sync_user_active_to_doctor on public.users;
create trigger sync_user_active_to_doctor
  after update of active on public.users
  for each row
  when (old.active is distinct from new.active)
  execute function public.sync_user_active_to_doctor();

drop trigger if exists guard_doctor_profile_update on public.doctors;
create trigger guard_doctor_profile_update
  before update on public.doctors
  for each row execute function public.guard_doctor_profile_update();

drop trigger if exists sync_doctor_active_to_user on public.doctors;
create trigger sync_doctor_active_to_user
  after update of active on public.doctors
  for each row
  when (old.active is distinct from new.active)
  execute function public.sync_doctor_active_to_user();

drop trigger if exists prepare_appointment on public.appointments;
create trigger prepare_appointment
  before insert on public.appointments
  for each row execute function public.prepare_appointment();

drop trigger if exists z_appointments_capture_consultation_fee on public.appointments;
create trigger z_appointments_capture_consultation_fee
  before insert on public.appointments
  for each row execute function public.capture_appointment_consultation_fee();

drop trigger if exists guard_appointment_update on public.appointments;
create trigger guard_appointment_update
  before update on public.appointments
  for each row execute function public.guard_appointment_update();

drop trigger if exists appointments_notify_on_insert on public.appointments;
create trigger appointments_notify_on_insert
  after insert on public.appointments
  for each row execute function public.notify_appointment_status_change();

drop trigger if exists appointments_notify_on_status_update on public.appointments;
create trigger appointments_notify_on_status_update
  after update of status, starts_at on public.appointments
  for each row
  when (
    old.status is distinct from new.status
    or old.starts_at is distinct from new.starts_at
  )
  execute function public.notify_appointment_status_change();

drop trigger if exists guard_notification_update on public.notifications;
create trigger guard_notification_update
  before update on public.notifications
  for each row execute function public.guard_notification_update();

drop trigger if exists users_set_updated_at on public.users;
create trigger users_set_updated_at
  before update on public.users
  for each row execute function public.set_updated_at();

drop trigger if exists patients_set_updated_at on public.patients;
create trigger patients_set_updated_at
  before update on public.patients
  for each row execute function public.set_updated_at();

drop trigger if exists doctors_set_updated_at on public.doctors;
create trigger doctors_set_updated_at
  before update on public.doctors
  for each row execute function public.set_updated_at();

drop trigger if exists departments_set_updated_at on public.departments;
create trigger departments_set_updated_at
  before update on public.departments
  for each row execute function public.set_updated_at();

drop trigger if exists slots_set_updated_at on public.slots;
create trigger slots_set_updated_at
  before update on public.slots
  for each row execute function public.set_updated_at();

drop trigger if exists appointments_set_updated_at on public.appointments;
create trigger appointments_set_updated_at
  before update on public.appointments
  for each row execute function public.set_updated_at();

-- 6. ROW LEVEL SECURITY & POLICIES --------------------------------------------

alter table public.users enable row level security;
alter table public.patients enable row level security;
alter table public.doctors enable row level security;
alter table public.departments enable row level security;
alter table public.slots enable row level security;
alter table public.appointments enable row level security;
alter table public.prescriptions enable row level security;
alter table public.notifications enable row level security;

grant usage on schema public to authenticated;
revoke all on public.users, public.patients, public.doctors, public.departments,
  public.slots, public.appointments, public.prescriptions, public.notifications
  from anon, public;
grant select on public.users to authenticated;
grant select on public.users to service_role;
grant update (display_name) on public.users to authenticated;
grant select, update on public.patients to authenticated;
grant select, insert, update, delete on public.doctors to authenticated;
grant select, insert, update, delete on public.departments to authenticated;
grant select, insert, update, delete on public.slots to authenticated;
grant select, insert, update on public.appointments to authenticated;
grant select, insert on public.prescriptions to authenticated;
grant select, insert, update, delete on public.notifications to authenticated;

drop policy if exists "users_select_self_or_admin" on public.users;
create policy "users_select_self_or_admin"
  on public.users for select to authenticated
  using (
    (id = (select auth.uid()) and active = true)
    or (select public.is_admin())
  );

drop policy if exists "users_update_self_or_admin_other_users" on public.users;
drop policy if exists "users_update_self_display_name" on public.users;
create policy "users_update_self_display_name"
  on public.users for update to authenticated
  using (id = (select auth.uid()) and active = true)
  with check (
    id = (select auth.uid())
    and active = true
    and role = (select public.current_user_role())
  );

drop policy if exists "patients_select_self_or_admin" on public.patients;
create policy "patients_select_self_or_admin"
  on public.patients for select to authenticated
  using (
    (id = (select auth.uid()) and (select public.current_user_role()) = 'patient')
    or (select public.is_admin())
  );

drop policy if exists "patients_update_self_or_admin" on public.patients;
create policy "patients_update_self_or_admin"
  on public.patients for update to authenticated
  using (
    (id = (select auth.uid()) and (select public.current_user_role()) = 'patient')
    or (select public.is_admin())
  )
  with check (
    (id = (select auth.uid()) and (select public.current_user_role()) = 'patient')
    or (select public.is_admin())
  );

drop policy if exists "doctors_select_self_or_admin" on public.doctors;
create policy "doctors_select_self_or_admin"
  on public.doctors for select to authenticated
  using (
    (id = (select auth.uid()) and (select public.current_user_role()) = 'doctor')
    or (select public.is_admin())
  );

drop policy if exists "doctors_insert_admin_only" on public.doctors;
create policy "doctors_insert_admin_only"
  on public.doctors for insert to authenticated
  with check ((select public.is_admin()));

drop policy if exists "doctors_update_self_or_admin" on public.doctors;
create policy "doctors_update_self_or_admin"
  on public.doctors for update to authenticated
  using (
    (id = (select auth.uid()) and (select public.current_user_role()) = 'doctor')
    or (select public.is_admin())
  )
  with check (
    (id = (select auth.uid()) and (select public.current_user_role()) = 'doctor')
    or (select public.is_admin())
  );

drop policy if exists "doctors_delete_admin_only" on public.doctors;
create policy "doctors_delete_admin_only"
  on public.doctors for delete to authenticated
  using ((select public.is_admin()));

drop policy if exists "departments_read_active_or_admin" on public.departments;
create policy "departments_read_active_or_admin"
  on public.departments for select to authenticated
  using (
    (active and (select public.current_user_role()) is not null)
    or (select public.is_admin())
  );

drop policy if exists "departments_admin_insert" on public.departments;
create policy "departments_admin_insert"
  on public.departments for insert to authenticated
  with check ((select public.is_admin()));

drop policy if exists "departments_admin_update" on public.departments;
create policy "departments_admin_update"
  on public.departments for update to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));

drop policy if exists "departments_admin_delete" on public.departments;
create policy "departments_admin_delete"
  on public.departments for delete to authenticated
  using ((select public.is_admin()));

drop policy if exists "slots_read_by_owner_patient_or_admin" on public.slots;
create policy "slots_read_by_owner_patient_or_admin"
  on public.slots for select to authenticated
  using (
    (doctor_id = (select auth.uid()) and (select public.current_user_role()) = 'doctor')
    or (
      status = 'available'
      and (select public.is_active_doctor(doctor_id))
      and (select public.current_user_role()) = 'patient'
    )
    or (select public.is_admin())
  );

drop policy if exists "slots_insert_owner_or_admin" on public.slots;
create policy "slots_insert_owner_or_admin"
  on public.slots for insert to authenticated
  with check (
    (
      doctor_id = (select auth.uid())
      and (select public.current_user_role()) = 'doctor'
      and status in ('available', 'unavailable')
      and starts_at > now()
    )
    or (select public.is_admin())
  );

drop policy if exists "slots_update_owner_or_admin" on public.slots;
create policy "slots_update_owner_or_admin"
  on public.slots for update to authenticated
  using (
    (doctor_id = (select auth.uid()) and (select public.current_user_role()) = 'doctor')
    or (select public.is_admin())
  )
  with check (
    (
      doctor_id = (select auth.uid())
      and (select public.current_user_role()) = 'doctor'
      and status in ('available', 'unavailable')
      and starts_at > now()
    )
    or (select public.is_admin())
  );

drop policy if exists "slots_delete_owner_or_admin" on public.slots;
create policy "slots_delete_owner_or_admin"
  on public.slots for delete to authenticated
  using (
    (doctor_id = (select auth.uid()) and (select public.current_user_role()) = 'doctor')
    or (select public.is_admin())
  );

drop policy if exists "appointments_read_own_or_assigned_or_admin" on public.appointments;
create policy "appointments_read_own_or_assigned_or_admin"
  on public.appointments for select to authenticated
  using (
    (patient_id = (select auth.uid()) and (select public.current_user_role()) = 'patient')
    or (doctor_id = (select auth.uid()) and (select public.current_user_role()) = 'doctor')
    or (select public.is_admin())
  );

drop policy if exists "appointments_patient_create_pending" on public.appointments;
create policy "appointments_patient_create_pending"
  on public.appointments for insert to authenticated
  with check (
    patient_id = (select auth.uid())
    and (select public.current_user_role()) = 'patient'
    and status = 'pending'
  );

drop policy if exists "appointments_admin_update" on public.appointments;
create policy "appointments_admin_update"
  on public.appointments for update to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));

drop policy if exists "appointments_admin_delete" on public.appointments;
create policy "appointments_admin_delete"
  on public.appointments for delete to authenticated
  using ((select public.is_admin()));

drop policy if exists "prescriptions_read_patient_doctor_admin" on public.prescriptions;
create policy "prescriptions_read_patient_doctor_admin"
  on public.prescriptions for select to authenticated
  using (
    (patient_id = (select auth.uid()) and (select public.current_user_role()) = 'patient')
    or (doctor_id = (select auth.uid()) and (select public.current_user_role()) = 'doctor')
    or (select public.is_admin())
  );

drop policy if exists "prescriptions_doctor_create_for_completed_appointment" on public.prescriptions;
create policy "prescriptions_doctor_create_for_completed_appointment"
  on public.prescriptions for insert to authenticated
  with check (
    doctor_id = (select auth.uid())
    and (select public.current_user_role()) = 'doctor'
    and exists (
      select 1 from public.appointments as a
      where a.id = prescriptions.appointment_id
        and a.doctor_id = (select auth.uid())
        and a.patient_id = prescriptions.patient_id
        and a.status = 'completed'
    )
  );

drop policy if exists "prescriptions_admin_insert" on public.prescriptions;
create policy "prescriptions_admin_insert"
  on public.prescriptions for insert to authenticated
  with check ((select public.is_admin()));

drop policy if exists "notifications_read_self_or_admin" on public.notifications;
create policy "notifications_read_self_or_admin"
  on public.notifications for select to authenticated
  using (
    (user_id = (select auth.uid()) and (select public.current_user_role()) is not null)
    or (select public.is_admin())
  );

drop policy if exists "notifications_update_self_or_admin" on public.notifications;
create policy "notifications_update_self_or_admin"
  on public.notifications for update to authenticated
  using (
    (user_id = (select auth.uid()) and (select public.current_user_role()) is not null)
    or (select public.is_admin())
  )
  with check (
    (user_id = (select auth.uid()) and (select public.current_user_role()) is not null)
    or (select public.is_admin())
  );

drop policy if exists "notifications_insert_admin" on public.notifications;
create policy "notifications_insert_admin"
  on public.notifications for insert to authenticated
  with check ((select public.is_admin()));

drop policy if exists "notifications_delete_admin" on public.notifications;
create policy "notifications_delete_admin"
  on public.notifications for delete to authenticated
  using ((select public.is_admin()));

-- 7. SECURE VIEWS & FUNCTION PERMISSIONS --------------------------------------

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
where (select public.current_user_role()) is not null
  and d.active = true
  and u.active = true
  and u.role = 'doctor';

create or replace view public.available_slots
with (security_barrier = true)
as
select s.id, s.doctor_id, s.starts_at, s.ends_at, s.status
from public.slots as s
where (select public.current_user_role()) is not null
  and s.status = 'available'
  and public.is_active_doctor(s.doctor_id)
  and not exists (
    select 1 from public.appointments as a
    where a.slot_id = s.id
      and a.status in ('pending', 'confirmed', 'rescheduled')
  );

revoke all on public.doctor_directory, public.available_slots from anon, public;
grant select on public.doctor_directory to authenticated;
grant select on public.available_slots to authenticated;

revoke all on function public.current_user_role() from public, anon;
grant execute on function public.current_user_role() to authenticated;

revoke all on function public.current_user_is_active() from public, anon;
grant execute on function public.current_user_is_active() to authenticated;

revoke all on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;

revoke all on function public.is_active_doctor(uuid) from public, anon;
grant execute on function public.is_active_doctor(uuid) to authenticated;

revoke all on function public.admin_create_doctor_profile(
  uuid, text, text, uuid, text, text, integer, numeric, text[], time, time
) from public, anon, authenticated;
grant execute on function public.admin_create_doctor_profile(
  uuid, text, text, uuid, text, text, integer, numeric, text[], time, time
) to service_role;

revoke all on function public.admin_update_doctor(uuid, text, uuid, text, text, numeric) from public, anon;
grant execute on function public.admin_update_doctor(uuid, text, uuid, text, text, numeric) to authenticated;

revoke all on function public.admin_update_doctor_profile(
  uuid, text, uuid, text, text, numeric, text, integer, text[], time, time
) from public, anon;
grant execute on function public.admin_update_doctor_profile(
  uuid, text, uuid, text, text, numeric, text, integer, text[], time, time
) to authenticated;

revoke all on function public.admin_set_patient_active(uuid, boolean) from public, anon;
grant execute on function public.admin_set_patient_active(uuid, boolean) to authenticated;

revoke all on function public.patient_update_profile(
  text, integer, text, text, text, text, text, text
) from public, anon;
grant execute on function public.patient_update_profile(
  text, integer, text, text, text, text, text, text
) to authenticated;

revoke all on function public.prepare_patient_account_deletion(uuid) from public, anon, authenticated;
grant execute on function public.prepare_patient_account_deletion(uuid) to service_role;

revoke all on function public.patient_list_booked_slots(uuid, timestamptz, timestamptz) from public, anon;
grant execute on function public.patient_list_booked_slots(uuid, timestamptz, timestamptz) to authenticated;

revoke all on function public.patient_book_doctor_appointment(uuid, timestamptz, text) from public, anon;
grant execute on function public.patient_book_doctor_appointment(uuid, timestamptz, text) to authenticated;

revoke all on function public.patient_reschedule_appointment(uuid, timestamptz) from public, anon;
grant execute on function public.patient_reschedule_appointment(uuid, timestamptz) to authenticated;

revoke all on function public.doctor_reschedule_appointment(uuid, timestamptz, text) from public, anon;
grant execute on function public.doctor_reschedule_appointment(uuid, timestamptz, text) to authenticated;

revoke all on function public.doctor_complete_consultation(uuid, text, jsonb) from public, anon;
grant execute on function public.doctor_complete_consultation(uuid, text, jsonb) to authenticated;

revoke all on function public.set_appointment_status(uuid, text, text) from public, anon;
grant execute on function public.set_appointment_status(uuid, text, text) to authenticated;

revoke all on function public.sync_doctor_active_to_user() from public, anon;
revoke all on function public.sync_user_active_to_doctor() from public, anon;
revoke all on function public.capture_appointment_consultation_fee() from public, anon, authenticated;
revoke all on function public.notify_appointment_status_change() from public, anon;
grant execute on function public.notify_appointment_status_change() to authenticated, service_role;

-- 8. REALTIME PUBLICATION -----------------------------------------------------

do $$
begin
  if exists (
    select 1 from pg_catalog.pg_publication where pubname = 'supabase_realtime'
  ) and not exists (
    select 1 from pg_catalog.pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'notifications'
  ) then
    execute 'alter publication supabase_realtime add table public.notifications';
  end if;
end $$;

-- 9. BACKFILL EXISTING AUTH ACCOUNTS (REGISTERED BEFORE TABLES EXISTED) -------

insert into public.users (id, email, display_name, role, active)
select
  au.id,
  lower(trim(au.email)),
  coalesce(
    nullif(trim(au.raw_user_meta_data ->> 'display_name'), ''),
    split_part(au.email, '@', 1),
    'Patient'
  ),
  'patient',
  true
from auth.users as au
where au.email is not null
  and au.deleted_at is null
  and not exists (
    select 1 from public.users as u where u.id = au.id
  )
on conflict (id) do nothing;

insert into public.patients (id, age, phone, gender, blood_group)
select
  u.id,
  case
    when nullif(trim(au.raw_user_meta_data ->> 'age'), '') ~ '^[0-9]{1,3}$'
      and (trim(au.raw_user_meta_data ->> 'age'))::integer between 1 and 120
      then (trim(au.raw_user_meta_data ->> 'age'))::integer
    else null
  end,
  nullif(trim(au.raw_user_meta_data ->> 'phone'), ''),
  case
    when nullif(trim(au.raw_user_meta_data ->> 'gender'), '')
      in ('male', 'female', 'other', 'prefer_not_to_say')
      then trim(au.raw_user_meta_data ->> 'gender')
    else null
  end,
  case
    when nullif(trim(au.raw_user_meta_data ->> 'blood_group'), '')
      in ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-')
      then trim(au.raw_user_meta_data ->> 'blood_group')
    else null
  end
from public.users as u
join auth.users as au on au.id = u.id
where u.role = 'patient'
  and not exists (
    select 1 from public.patients as p where p.id = u.id
  )
on conflict (id) do nothing;

commit;
