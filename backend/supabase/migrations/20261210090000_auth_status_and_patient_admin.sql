create or replace function public.current_user_is_active()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select u.active
  from public.users as u
  where u.id = (select auth.uid())
$$;

revoke all on function public.current_user_is_active() from public, anon;
grant execute on function public.current_user_is_active() to authenticated;

create or replace function public.admin_set_patient_active(
  p_patient_id uuid,
  p_active boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'Only administrators can change patient account status.';
  end if;
  if p_patient_id is null or p_active is null then
    raise exception 'A patient and account status are required.';
  end if;

  update public.users
  set active = p_active
  where id = p_patient_id
    and role = 'patient';
  if not found then
    raise exception 'Patient was not found or is no longer a patient.';
  end if;
end;
$$;

revoke all on function public.admin_set_patient_active(uuid, boolean)
  from public, anon;
grant execute on function public.admin_set_patient_active(uuid, boolean)
  to authenticated;
