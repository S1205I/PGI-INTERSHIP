create table public.departments (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  description text,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.users (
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

create table public.patients (
  id uuid primary key references public.users (id) on delete cascade,
  phone text,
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

create table public.doctors (
  id uuid primary key references public.users (id) on delete cascade,
  department_id uuid not null references public.departments (id),
  specialty text not null,
  bio text,
  consultation_fee numeric(10, 2) not null default 0
    check (consultation_fee >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.slots (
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

create table public.appointments (
  id uuid primary key default gen_random_uuid(),
  patient_id uuid not null default auth.uid()
    references public.patients (id),
  doctor_id uuid not null references public.doctors (id),
  department_id uuid not null references public.departments (id),
  slot_id uuid not null references public.slots (id),
  starts_at timestamptz not null,
  status text not null default 'pending'
    check (status in ('pending', 'confirmed', 'rejected', 'cancelled', 'completed')),
  patient_name text not null,
  patient_age integer not null check (patient_age >= 0),
  patient_gender text not null,
  patient_blood_group text not null,
  doctor_name text not null,
  patient_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index appointments_one_active_per_slot
  on public.appointments (slot_id)
  where status in ('pending', 'confirmed');

create index appointments_patient_schedule
  on public.appointments (patient_id, starts_at desc);
create index appointments_doctor_schedule
  on public.appointments (doctor_id, starts_at desc);

create table public.prescriptions (
  id uuid primary key default gen_random_uuid(),
  appointment_id uuid not null unique references public.appointments (id),
  patient_id uuid not null references public.patients (id),
  doctor_id uuid not null references public.doctors (id),
  medicines jsonb not null default '[]'::jsonb
    check (jsonb_typeof(medicines) = 'array'),
  instructions text,
  created_at timestamptz not null default now()
);

create table public.notifications (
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
  select exists (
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
begin
  display_name := coalesce(
    nullif(trim(new.raw_user_meta_data ->> 'display_name'), ''),
    split_part(new.email, '@', 1)
  );

  insert into public.users (id, email, display_name, role, active)
  values (new.id, new.email, display_name, 'patient', true);

  insert into public.patients (id) values (new.id);
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.create_patient_profile_for_auth_user();

create or replace function public.guard_user_profile_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() = old.id and (
    new.role is distinct from old.role
    or new.active is distinct from old.active
    or new.email is distinct from old.email
    or new.must_change_password is distinct from old.must_change_password
  ) then
    raise exception 'Users cannot change their own role, active, email, or password-change status.';
  end if;
  return new;
end;
$$;

create trigger guard_user_profile_update
  before update on public.users
  for each row execute function public.guard_user_profile_update();

create or replace function public.guard_doctor_profile_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if auth.uid() = old.id and not public.is_admin() and (
    new.department_id is distinct from old.department_id
    or new.active is distinct from old.active
  ) then
    raise exception 'Doctors cannot change their own department or active status.';
  end if;
  return new;
end;
$$;

create trigger guard_doctor_profile_update
  before update on public.doctors
  for each row execute function public.guard_doctor_profile_update();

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

  select u.display_name, u.active, p.date_of_birth, p.gender, p.blood_group
  into patient_display_name, patient_active, patient_birth_date,
       patient_gender, patient_blood_group
  from public.users as u
  join public.patients as p on p.id = u.id
  where u.id = new.patient_id and u.role = 'patient';

  if not found or not patient_active then
    raise exception 'An active patient profile is required.';
  end if;
  if patient_birth_date is null or patient_gender is null
     or patient_blood_group is null then
    raise exception 'Complete date of birth, gender, and blood group before booking.';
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
  new.patient_age := extract(year from age(current_date, patient_birth_date))::integer;
  new.patient_gender := patient_gender;
  new.patient_blood_group := patient_blood_group;
  new.doctor_name := doctor_display_name;
  return new;
end;
$$;

create trigger prepare_appointment
  before insert on public.appointments
  for each row execute function public.prepare_appointment();

create or replace function public.guard_appointment_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if row(
    new.id, new.patient_id, new.doctor_id, new.department_id, new.slot_id,
    new.starts_at, new.patient_name, new.patient_age, new.patient_gender,
    new.patient_blood_group, new.doctor_name, new.patient_note, new.created_at
  ) is distinct from row(
    old.id, old.patient_id, old.doctor_id, old.department_id, old.slot_id,
    old.starts_at, old.patient_name, old.patient_age, old.patient_gender,
    old.patient_blood_group, old.doctor_name, old.patient_note, old.created_at
  ) then
    raise exception 'Appointment details and patient snapshots are immutable.';
  end if;
  return new;
end;
$$;

create trigger guard_appointment_update
  before update on public.appointments
  for each row execute function public.guard_appointment_update();

create or replace function public.set_appointment_status(
  p_appointment_id uuid,
  p_status text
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
  allowed boolean := false;
begin
  if p_status not in ('confirmed', 'rejected', 'cancelled', 'completed') then
    raise exception 'Invalid appointment status.';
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
        and appointment_row.status in ('pending', 'confirmed') then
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
  set status = p_status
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

create trigger guard_notification_update
  before update on public.notifications
  for each row execute function public.guard_notification_update();

create trigger users_set_updated_at
  before update on public.users
  for each row execute function public.set_updated_at();
create trigger patients_set_updated_at
  before update on public.patients
  for each row execute function public.set_updated_at();
create trigger doctors_set_updated_at
  before update on public.doctors
  for each row execute function public.set_updated_at();
create trigger departments_set_updated_at
  before update on public.departments
  for each row execute function public.set_updated_at();
create trigger slots_set_updated_at
  before update on public.slots
  for each row execute function public.set_updated_at();
create trigger appointments_set_updated_at
  before update on public.appointments
  for each row execute function public.set_updated_at();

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
grant select, update on public.users to authenticated;
grant select, update on public.patients to authenticated;
grant select, insert, update, delete on public.doctors to authenticated;
grant select, insert, update, delete on public.departments to authenticated;
grant select, insert, update, delete on public.slots to authenticated;
grant select, insert, update on public.appointments to authenticated;
grant select, insert on public.prescriptions to authenticated;
grant select, insert, update, delete on public.notifications to authenticated;

create policy "users_select_self_or_admin"
  on public.users for select to authenticated
  using (id = (select auth.uid()) or (select public.is_admin()));

create policy "users_update_self_or_admin_other_users"
  on public.users for update to authenticated
  using (
    (id = (select auth.uid()) and active)
    or ((select public.is_admin()) and id <> (select auth.uid()))
  )
  with check (
    (
      id = (select auth.uid())
      and active = true
      and role = (select public.current_user_role())
    )
    or ((select public.is_admin()) and id <> (select auth.uid()))
  );

create policy "patients_select_self_or_admin"
  on public.patients for select to authenticated
  using (
    (
      id = (select auth.uid())
      and (select public.current_user_role()) = 'patient'
    )
    or (select public.is_admin())
  );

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

create policy "doctors_select_self_or_admin"
  on public.doctors for select to authenticated
  using (
    (
      id = (select auth.uid())
      and (select public.current_user_role()) = 'doctor'
    )
    or (select public.is_admin())
  );

create policy "doctors_insert_admin_only"
  on public.doctors for insert to authenticated
  with check ((select public.is_admin()));

create policy "doctors_update_self_or_admin"
  on public.doctors for update to authenticated
  using (
    (id = (select auth.uid()) and (select public.current_user_role()) = 'doctor')
    or (select public.is_admin())
  )
  with check (
    (
      id = (select auth.uid())
      and (select public.current_user_role()) = 'doctor'
    )
    or (select public.is_admin())
  );

create policy "doctors_delete_admin_only"
  on public.doctors for delete to authenticated
  using ((select public.is_admin()));

create policy "departments_read_active_or_admin"
  on public.departments for select to authenticated
  using (active or (select public.is_admin()));

create policy "departments_admin_insert"
  on public.departments for insert to authenticated
  with check ((select public.is_admin()));

create policy "departments_admin_update"
  on public.departments for update to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));

create policy "departments_admin_delete"
  on public.departments for delete to authenticated
  using ((select public.is_admin()));

create policy "slots_read_by_owner_patient_or_admin"
  on public.slots for select to authenticated
  using (
    (
      doctor_id = (select auth.uid())
      and (select public.current_user_role()) = 'doctor'
    )
    or (
      status = 'available'
      and (select public.is_active_doctor(doctor_id))
      and (select public.current_user_role()) = 'patient'
    )
    or (select public.is_admin())
  );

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

create policy "slots_update_owner_or_admin"
  on public.slots for update to authenticated
  using (
    (
      doctor_id = (select auth.uid())
      and (select public.current_user_role()) = 'doctor'
    )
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

create policy "slots_delete_owner_or_admin"
  on public.slots for delete to authenticated
  using (
    (
      doctor_id = (select auth.uid())
      and (select public.current_user_role()) = 'doctor'
    )
    or (select public.is_admin())
  );

create policy "appointments_read_own_or_assigned_or_admin"
  on public.appointments for select to authenticated
  using (
    (
      patient_id = (select auth.uid())
      and (select public.current_user_role()) = 'patient'
    )
    or (
      doctor_id = (select auth.uid())
      and (select public.current_user_role()) = 'doctor'
    )
    or (select public.is_admin())
  );

create policy "appointments_patient_create_pending"
  on public.appointments for insert to authenticated
  with check (
    patient_id = (select auth.uid())
    and (select public.current_user_role()) = 'patient'
    and status = 'pending'
  );

create policy "appointments_admin_update"
  on public.appointments for update to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));

create policy "appointments_admin_delete"
  on public.appointments for delete to authenticated
  using ((select public.is_admin()));

create policy "prescriptions_read_patient_doctor_admin"
  on public.prescriptions for select to authenticated
  using (
    (
      patient_id = (select auth.uid())
      and (select public.current_user_role()) = 'patient'
    )
    or (
      doctor_id = (select auth.uid())
      and (select public.current_user_role()) = 'doctor'
    )
    or (select public.is_admin())
  );

create policy "prescriptions_doctor_create_for_completed_appointment"
  on public.prescriptions for insert to authenticated
  with check (
    doctor_id = (select auth.uid())
    and (select public.current_user_role()) = 'doctor'
    and exists (
      select 1
      from public.appointments as a
      where a.id = prescriptions.appointment_id
        and a.doctor_id = (select auth.uid())
        and a.patient_id = prescriptions.patient_id
        and a.status = 'completed'
    )
  );

create policy "prescriptions_admin_insert"
  on public.prescriptions for insert to authenticated
  with check ((select public.is_admin()));

create policy "notifications_read_self_or_admin"
  on public.notifications for select to authenticated
  using (
    (
      user_id = (select auth.uid())
      and (select public.current_user_role()) is not null
    )
    or (select public.is_admin())
  );

create policy "notifications_update_self_or_admin"
  on public.notifications for update to authenticated
  using (
    (
      user_id = (select auth.uid())
      and (select public.current_user_role()) is not null
    )
    or (select public.is_admin())
  )
  with check (
    (
      user_id = (select auth.uid())
      and (select public.current_user_role()) is not null
    )
    or (select public.is_admin())
  );

create policy "notifications_insert_admin"
  on public.notifications for insert to authenticated
  with check ((select public.is_admin()));

create policy "notifications_delete_admin"
  on public.notifications for delete to authenticated
  using ((select public.is_admin()));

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
  d.active
from public.doctors as d
join public.users as u on u.id = d.id
where d.active = true
  and u.active = true
  and u.role = 'doctor';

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
      and a.status in ('pending', 'confirmed')
  );

revoke all on public.doctor_directory, public.available_slots from anon, public;
grant select on public.doctor_directory to authenticated;
grant select on public.available_slots to authenticated;
revoke all on function public.current_user_role() from public;
revoke all on function public.is_admin() from public;
revoke all on function public.is_active_doctor(uuid) from public;
revoke all on function public.set_appointment_status(uuid, text) from public;
grant execute on function public.current_user_role() to authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.is_active_doctor(uuid) to authenticated;
grant execute on function public.set_appointment_status(uuid, text)
  to authenticated;
