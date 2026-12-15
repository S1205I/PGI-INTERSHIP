-- Harden patient auth trigger against malformed metadata / duplicate IDs
-- and backfill any auth.users accounts created before migrations were applied.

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

-- Backfill any existing auth.users rows that do not yet have public.users / public.patients rows.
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
