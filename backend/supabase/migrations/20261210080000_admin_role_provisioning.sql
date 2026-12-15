revoke update on public.users from authenticated;
grant update (display_name) on public.users to authenticated;

drop policy if exists "users_update_self_or_admin_other_users"
  on public.users;
drop policy if exists "users_update_self_display_name"
  on public.users;
create policy "users_update_self_display_name"
  on public.users for update to authenticated
  using (id = (select auth.uid()) and active = true)
  with check (
    id = (select auth.uid())
    and active = true
    and role = (select public.current_user_role())
  );

create or replace function public.guard_user_profile_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.role is distinct from old.role
    and auth.role() is distinct from 'service_role'
    and not (
      auth.role() is null
      and auth.uid() is null
      and session_user in ('postgres', 'supabase_admin')
    ) then
    raise exception 'Application roles can only be changed by trusted server-side provisioning.';
  end if;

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
