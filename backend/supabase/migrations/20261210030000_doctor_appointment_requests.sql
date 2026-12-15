alter table public.appointments
  add column doctor_reschedule_reason text
    check (
      doctor_reschedule_reason is null
      or length(trim(doctor_reschedule_reason)) between 1 and 500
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
  if actor_id is null
    or public.current_user_role() is distinct from 'doctor' then
    raise exception 'Only active doctors can reschedule appointment requests.';
  end if;
  if p_appointment_id is null or p_starts_at is null then
    raise exception 'Select an appointment and a new time.';
  end if;
  if cleaned_reason is null or length(cleaned_reason) > 500 then
    raise exception 'A rescheduling reason of 1 to 500 characters is required.';
  end if;

  select *
  into appointment_row
  from public.appointments
  where id = p_appointment_id
    and doctor_id = actor_id
  for update;

  if not found then
    raise exception 'Appointment request not found.';
  end if;
  if appointment_row.status <> 'pending'
    or appointment_row.starts_at <= now() then
    raise exception 'Only future pending requests can be rescheduled.';
  end if;
  if p_starts_at <= now()
    or p_starts_at = appointment_row.starts_at then
    raise exception 'Select a different future appointment time.';
  end if;

  select
    d.available_days,
    d.availability_start_time,
    d.availability_end_time,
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
    or local_start::date >
      (now() at time zone 'Asia/Kolkata')::date + 6 then
    raise exception 'Appointments can only be moved within the next seven days.';
  end if;

  local_weekday := (array['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'])
    [extract(isodow from local_start)::integer];
  if not coalesce(
    local_weekday = any(doctor_schedule.available_days),
    false
  ) then
    raise exception 'This doctor is not available on the selected day.';
  end if;

  start_seconds := extract(epoch from local_start::time)::integer;
  schedule_start_seconds :=
    extract(epoch from doctor_schedule.availability_start_time)::integer;
  schedule_end_seconds :=
    extract(epoch from doctor_schedule.availability_end_time)::integer;
  if local_start <> date_trunc('minute', local_start)
    or start_seconds < schedule_start_seconds
    or start_seconds + 1800 > schedule_end_seconds
    or mod(start_seconds - schedule_start_seconds, 1800) <> 0 then
    raise exception 'Select a valid 30-minute appointment time.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(
      actor_id::text || ':' || extract(epoch from p_starts_at)::text,
      0
    )
  );

  if exists (
    select 1
    from public.appointments as a
    where a.id <> appointment_row.id
      and a.doctor_id = actor_id
      and a.starts_at = p_starts_at
      and a.status in ('pending', 'confirmed', 'rescheduled')
  ) then
    raise exception 'This appointment time has just been booked.';
  end if;

  insert into public.slots (doctor_id, starts_at, ends_at, status)
  values (
    actor_id,
    p_starts_at,
    p_starts_at + interval '30 minutes',
    'available'
  )
  on conflict (doctor_id, starts_at) do nothing;

  select s.id, s.status, s.ends_at
  into new_slot_id, slot_status, slot_ends_at
  from public.slots as s
  where s.doctor_id = actor_id
    and s.starts_at = p_starts_at
  for update;

  if not found
    or slot_status <> 'available'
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

revoke all on function public.doctor_reschedule_appointment(uuid, timestamptz, text)
  from public, anon;
grant execute on function public.doctor_reschedule_appointment(uuid, timestamptz, text)
  to authenticated;
