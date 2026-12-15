drop policy if exists "users_select_self_or_admin" on public.users;
create policy "users_select_self_or_admin"
  on public.users for select to authenticated
  using (
    (id = (select auth.uid()) and active = true)
    or (select public.is_admin())
  );

drop policy if exists "departments_read_active_or_admin" on public.departments;
create policy "departments_read_active_or_admin"
  on public.departments for select to authenticated
  using (
    (active and (select public.current_user_role()) is not null)
    or (select public.is_admin())
  );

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
    select 1
    from public.appointments as a
    where a.slot_id = s.id
      and a.status in ('pending', 'confirmed', 'rescheduled')
  );
