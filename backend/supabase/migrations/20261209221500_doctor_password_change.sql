create or replace function public.guard_user_profile_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() = old.id then
    if new.role is distinct from old.role
      or new.active is distinct from old.active
      or new.email is distinct from old.email then
      raise exception 'Users cannot change their own role, active status, or email.';
    end if;

    if new.must_change_password is distinct from old.must_change_password
      and not (
        old.role = 'doctor'
        and old.active = true
        and old.must_change_password = true
        and new.must_change_password = false
        and current_setting(
          'medibook.allow_doctor_password_change_completion',
          true
        ) = 'true'
      ) then
      raise exception 'Users cannot change their own password-change status.';
    end if;
  end if;
  return new;
end;
$$;

create or replace function public.clear_doctor_password_change_flag()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.encrypted_password is not distinct from old.encrypted_password then
    return new;
  end if;

  perform set_config(
    'medibook.allow_doctor_password_change_completion',
    'true',
    true
  );
  update public.users
  set must_change_password = false
  where id = new.id
    and role = 'doctor'
    and active = true
    and must_change_password = true;
  perform set_config(
    'medibook.allow_doctor_password_change_completion',
    'false',
    true
  );
  return new;
end;
$$;

drop trigger if exists on_doctor_password_changed on auth.users;
create trigger on_doctor_password_changed
  after update of encrypted_password on auth.users
  for each row
  when (old.encrypted_password is distinct from new.encrypted_password)
  execute function public.clear_doctor_password_change_flag();
