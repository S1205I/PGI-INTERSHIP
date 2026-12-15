alter table public.appointments
  alter column patient_id drop not null,
  drop constraint appointments_patient_id_fkey,
  add constraint appointments_patient_id_fkey
    foreign key (patient_id)
    references public.patients (id)
    on delete set null,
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

    raise exception 'Appointment details and patient snapshots are immutable.';
  end if;

  return new;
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
      select 1
      from public.users
      where id = patient_id
        and role = 'patient'
        and active = true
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

  update public.users
  set display_name = cleaned_name
  where id = patient_id;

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

revoke all on function public.patient_update_profile(
  text, integer, text, text, text, text, text, text
) from public, anon;
grant execute on function public.patient_update_profile(
  text, integer, text, text, text, text, text, text
) to authenticated;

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
      select 1
      from public.users
      where id = p_patient_id
        and role = 'patient'
        and active = true
    )
    or not exists (
      select 1
      from public.patients
      where id = p_patient_id
    ) then
    raise exception 'Active patient profile was not found.';
  end if;

  delete from public.prescriptions
  where patient_id = p_patient_id;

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

  delete from public.notifications
  where user_id = p_patient_id;
end;
$$;

revoke all on function public.prepare_patient_account_deletion(uuid)
  from public, anon, authenticated;
grant execute on function public.prepare_patient_account_deletion(uuid)
  to service_role;
