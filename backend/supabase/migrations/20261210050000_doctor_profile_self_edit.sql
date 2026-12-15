create or replace function public.guard_doctor_profile_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if auth.uid() = old.id and not public.is_admin() and (
    new.id is distinct from old.id
    or new.department_id is distinct from old.department_id
    or new.bio is distinct from old.bio
    or new.consultation_fee is distinct from old.consultation_fee
    or new.active is distinct from old.active
    or new.created_at is distinct from old.created_at
    or new.phone is distinct from old.phone
    or new.availability_start_time is distinct from old.availability_start_time
    or new.availability_end_time is distinct from old.availability_end_time
  ) then
    raise exception
      'Doctors can only edit their specialty, experience, and available days.';
  end if;
  return new;
end;
$$;
