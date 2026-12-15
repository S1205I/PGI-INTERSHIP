update public.users as u
set active = false
from public.doctors as d
where u.id = d.id
  and u.role = 'doctor'
  and d.active = false
  and u.active = true;

update public.doctors as d
set active = false
from public.users as u
where u.id = d.id
  and u.role = 'doctor'
  and u.active = false
  and d.active = true;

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

create trigger sync_doctor_active_to_user
  after update of active on public.doctors
  for each row
  when (old.active is distinct from new.active)
  execute function public.sync_doctor_active_to_user();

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

create trigger sync_user_active_to_doctor
  after update of active on public.users
  for each row
  when (old.active is distinct from new.active)
  execute function public.sync_user_active_to_doctor();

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
  where id = p_doctor_id
    and role = 'doctor';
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

revoke all on function public.sync_doctor_active_to_user() from public, anon;
revoke all on function public.sync_user_active_to_doctor() from public, anon;
revoke all on function public.admin_update_doctor(uuid, text, uuid, text, text, numeric)
  from public, anon;
grant execute on function public.admin_update_doctor(uuid, text, uuid, text, text, numeric)
  to authenticated;
