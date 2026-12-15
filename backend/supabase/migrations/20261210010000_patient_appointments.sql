alter table public.appointments
  add column consultation_fee numeric(10, 2) not null default 0
    check (consultation_fee >= 0),
  add column rejection_reason text
    check (
      rejection_reason is null
      or length(trim(rejection_reason)) between 1 and 500
    );

update public.appointments as a
set consultation_fee = d.consultation_fee
from public.doctors as d
where d.id = a.doctor_id;

update public.appointments
set rejection_reason = 'No reason was recorded.'
where status = 'rejected'
  and rejection_reason is null;

alter table public.appointments
  add constraint appointments_rejected_reason_required
  check (status <> 'rejected' or rejection_reason is not null);

create or replace view public.available_slots
with (security_barrier = true)
as
select s.id, s.doctor_id, s.starts_at, s.ends_at, s.status
from public.slots as s
where s.status = 'available'
  and public.is_active_doctor(s.doctor_id)
  and not exists (
    select 1
    from public.appointments as a
    where a.slot_id = s.id
      and a.status in ('pending', 'confirmed', 'rescheduled')
  );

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

revoke all on function public.capture_appointment_consultation_fee()
  from public, anon, authenticated;

create trigger z_appointments_capture_consultation_fee
  before insert on public.appointments
  for each row execute function public.capture_appointment_consultation_fee();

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

  select *
  into current_appointment
  from public.appointments
  where id = p_appointment_id
    and patient_id = auth.uid()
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
    d.available_days,
    d.availability_start_time,
    d.availability_end_time,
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
    or local_start::date >
      (now() at time zone 'Asia/Kolkata')::date + 6 then
    raise exception 'Appointments can only be moved within the next seven days.';
  end if;

  local_weekday := (array['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'])
    [extract(isodow from local_start)::integer];
  if not (local_weekday = any(doctor_schedule.available_days)) then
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
      current_appointment.doctor_id::text || ':' ||
        extract(epoch from p_starts_at)::text,
      0
    )
  );

  if exists (
    select 1
    from public.appointments as a
    where a.id <> current_appointment.id
      and a.doctor_id = current_appointment.doctor_id
      and a.starts_at = p_starts_at
      and a.status in ('pending', 'confirmed', 'rescheduled')
  ) then
    raise exception 'This appointment time has just been booked.';
  end if;

  insert into public.slots (doctor_id, starts_at, ends_at, status)
  values (
    current_appointment.doctor_id,
    p_starts_at,
    p_starts_at + interval '30 minutes',
    'available'
  )
  on conflict (doctor_id, starts_at) do nothing;

  select s.id, s.status, s.ends_at
  into new_slot_id, slot_status, slot_ends_at
  from public.slots as s
  where s.doctor_id = current_appointment.doctor_id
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
      status = 'pending',
      rejection_reason = null
  where id = current_appointment.id;
end;
$$;

drop function if exists public.set_appointment_status(uuid, text);

create function public.set_appointment_status(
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
            and p_status in ('completed', 'cancelled'))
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

revoke all on function public.patient_reschedule_appointment(uuid, timestamptz)
  from public, anon;
grant execute on function public.patient_reschedule_appointment(uuid, timestamptz)
  to authenticated;

revoke all on function public.set_appointment_status(uuid, text, text)
  from public, anon;
grant execute on function public.set_appointment_status(uuid, text, text)
  to authenticated;
