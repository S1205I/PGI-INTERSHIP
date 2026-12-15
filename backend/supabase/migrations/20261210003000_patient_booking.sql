create unique index if not exists slots_one_per_doctor_start
  on public.slots (doctor_id, starts_at);

create unique index if not exists appointments_one_active_per_doctor_start
  on public.appointments (doctor_id, starts_at)
  where status in ('pending', 'confirmed', 'rescheduled');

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
        select 1
        from public.appointments as a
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
    d.available_days,
    d.availability_start_time,
    d.availability_end_time,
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
    or local_start::date >
      (now() at time zone 'Asia/Kolkata')::date + 6 then
    raise exception 'Appointments can only be booked within the next seven days.';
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
      p_doctor_id::text || ':' || extract(epoch from p_starts_at)::text,
      0
    )
  );

  if exists (
    select 1
    from public.appointments as a
    where a.doctor_id = p_doctor_id
      and a.starts_at = p_starts_at
      and a.status in ('pending', 'confirmed', 'rescheduled')
  ) then
    raise exception 'This appointment time has just been booked.';
  end if;

  insert into public.slots (doctor_id, starts_at, ends_at, status)
  values (
    p_doctor_id,
    p_starts_at,
    p_starts_at + interval '30 minutes',
    'available'
  )
  on conflict (doctor_id, starts_at) do nothing;

  select s.id, s.status, s.ends_at
  into slot_id, slot_status, slot_ends_at
  from public.slots as s
  where s.doctor_id = p_doctor_id
    and s.starts_at = p_starts_at
  for update;

  if not found
    or slot_status <> 'available'
    or slot_ends_at <> p_starts_at + interval '30 minutes' then
    raise exception 'This appointment time is no longer available.';
  end if;

  insert into public.appointments (
    patient_id,
    slot_id,
    status,
    patient_note
  )
  values (
    auth.uid(),
    slot_id,
    'pending',
    nullif(trim(p_patient_note), '')
  )
  returning id into appointment_id;

  return appointment_id;
end;
$$;

revoke all on function public.patient_list_booked_slots(uuid, timestamptz, timestamptz)
  from public, anon;
revoke all on function public.patient_book_doctor_appointment(uuid, timestamptz, text)
  from public, anon;
grant execute on function public.patient_list_booked_slots(uuid, timestamptz, timestamptz)
  to authenticated;
grant execute on function public.patient_book_doctor_appointment(uuid, timestamptz, text)
  to authenticated;
