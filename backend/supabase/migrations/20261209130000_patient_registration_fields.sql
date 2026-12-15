alter table public.patients
  add column age integer
  constraint patients_age_valid check (age is null or age between 1 and 120);

create or replace function public.create_patient_profile_for_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  display_name text;
  patient_age integer;
begin
  display_name := coalesce(
    nullif(trim(new.raw_user_meta_data ->> 'display_name'), ''),
    split_part(new.email, '@', 1)
  );
  patient_age := nullif(
    trim(new.raw_user_meta_data ->> 'age'),
    ''
  )::integer;

  insert into public.users (id, email, display_name, role, active)
  values (new.id, new.email, display_name, 'patient', true);

  insert into public.patients (id, age, phone, gender, blood_group)
  values (
    new.id,
    patient_age,
    nullif(trim(new.raw_user_meta_data ->> 'phone'), ''),
    nullif(trim(new.raw_user_meta_data ->> 'gender'), ''),
    nullif(trim(new.raw_user_meta_data ->> 'blood_group'), '')
  );
  return new;
end;
$$;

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
    select 1
    from public.appointments as a
    where a.slot_id = new.slot_id
      and a.status in ('pending', 'confirmed')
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
