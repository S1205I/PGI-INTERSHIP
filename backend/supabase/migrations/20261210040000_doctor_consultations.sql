alter table public.prescriptions
  add column diagnosis_notes text
    check (
      diagnosis_notes is null
      or length(trim(diagnosis_notes)) between 1 and 5000
    );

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
  if actor_id is null
    or public.current_user_role() is distinct from 'doctor' then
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
      raise exception
        'Each medicine needs a name, dosage, frequency, and duration from 1 to 365 days.';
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
      raise exception
        'Each medicine needs a name, dosage, frequency, and duration from 1 to 365 days.';
    end if;
    if coalesce((medicine ->> 'duration') !~ '^[0-9]{1,3}$', true) then
      raise exception
        'Each medicine needs a name, dosage, frequency, and duration from 1 to 365 days.';
    end if;
    duration_days := (medicine ->> 'duration')::integer;
    if duration_days not between 1 and 365 then
      raise exception
        'Each medicine needs a name, dosage, frequency, and duration from 1 to 365 days.';
    end if;
  end loop;

  select *
  into appointment_row
  from public.appointments
  where id = p_appointment_id
    and doctor_id = actor_id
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
    select 1
    from public.prescriptions
    where appointment_id = appointment_row.id
  ) then
    raise exception 'A prescription has already been saved for this visit.';
  end if;

  insert into public.prescriptions (
    appointment_id,
    patient_id,
    doctor_id,
    medicines,
    diagnosis_notes
  )
  values (
    appointment_row.id,
    appointment_row.patient_id,
    actor_id,
    p_medicines,
    cleaned_diagnosis
  );

  update public.appointments
  set status = 'completed'
  where id = appointment_row.id;
end;
$$;

revoke all on function public.doctor_complete_consultation(uuid, text, jsonb)
  from public, anon;
grant execute on function public.doctor_complete_consultation(uuid, text, jsonb)
  to authenticated;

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
    if rejection_reason_value is null
      or length(rejection_reason_value) > 500 then
      raise exception 'A rejection reason of 1 to 500 characters is required.';
    end if;
  end if;

  select *
  into appointment_row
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

revoke all on function public.set_appointment_status(uuid, text, text)
  from public, anon;
grant execute on function public.set_appointment_status(uuid, text, text)
  to authenticated;
