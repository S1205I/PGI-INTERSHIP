create or replace function public.notify_appointment_status_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := auth.uid();
  recipient_ids uuid[];
  recipient_id uuid;
  notification_title text;
  notification_body text;
  was_rescheduled boolean := false;
begin
  if tg_op = 'UPDATE' then
    was_rescheduled := new.starts_at is distinct from old.starts_at;
    if new.status is not distinct from old.status and not was_rescheduled then
      return new;
    end if;
  end if;

  if tg_op = 'INSERT' then
    recipient_ids := array[new.doctor_id];
  elsif actor_id = new.patient_id then
    recipient_ids := array[new.doctor_id];
  elsif actor_id = new.doctor_id then
    recipient_ids := array[new.patient_id];
  else
    recipient_ids := array[new.patient_id, new.doctor_id];
  end if;

  foreach recipient_id in array recipient_ids
  loop
    if recipient_id is null then
      continue;
    end if;

    if recipient_id = new.doctor_id then
      notification_title := case new.status
        when 'pending' then case
          when was_rescheduled then 'Appointment rescheduled'
          else 'New appointment request'
        end
        when 'confirmed' then 'Appointment confirmed'
        when 'rejected' then 'Appointment rejected'
        when 'cancelled' then 'Appointment cancelled'
        when 'completed' then 'Appointment completed'
        when 'rescheduled' then 'Appointment rescheduled'
        else 'Appointment updated'
      end;
      notification_body := case new.status
        when 'pending' then case
          when was_rescheduled and actor_id = new.patient_id
            then new.patient_name || ' rescheduled an appointment.'
          when was_rescheduled and actor_id is null
            then 'An appointment time was changed.'
          when was_rescheduled
            then 'An administrator changed an appointment time.'
          else new.patient_name || ' requested an appointment.'
        end
        when 'confirmed' then new.patient_name || ' has a confirmed appointment.'
        when 'rejected' then new.patient_name || ' had a request rejected.'
        when 'cancelled' then case
          when actor_id = new.patient_id
            then new.patient_name || ' cancelled an appointment.'
          when actor_id is null then 'An appointment was cancelled.'
          else 'An administrator cancelled an appointment.'
        end
        when 'completed' then new.patient_name || ' has a completed appointment.'
        when 'rescheduled' then case
          when actor_id = new.patient_id
            then new.patient_name || ' rescheduled an appointment.'
          else 'An administrator changed an appointment time.'
        end
        else 'The appointment status changed.'
      end;
    else
      notification_title := case new.status
        when 'pending' then case
          when was_rescheduled then 'Appointment rescheduled'
          else 'Appointment update'
        end
        when 'confirmed' then 'Appointment confirmed'
        when 'rejected' then 'Appointment rejected'
        when 'cancelled' then 'Appointment cancelled'
        when 'completed' then 'Appointment completed'
        when 'rescheduled' then 'Appointment rescheduled'
        else 'Appointment updated'
      end;
      notification_body := case new.status
        when 'pending' then case
          when was_rescheduled
            then 'Your appointment time was changed by an administrator.'
          else
            'Your appointment with ' || new.doctor_name ||
              ' is awaiting confirmation.'
        end
        when 'confirmed' then
          'Your appointment with ' || new.doctor_name || ' was confirmed.'
        when 'rejected' then
          'Your appointment with ' || new.doctor_name || ' was rejected.'
          || case
            when nullif(trim(new.rejection_reason), '') is null then ''
            else ' Reason: ' || trim(new.rejection_reason)
          end
        when 'cancelled' then case
          when actor_id = new.doctor_id
            then 'Your appointment was cancelled by the doctor.'
          when actor_id is null then 'Your appointment was cancelled.'
          else 'Your appointment was cancelled by an administrator.'
        end
        when 'completed' then
          'Your appointment with ' || new.doctor_name || ' was completed.'
        when 'rescheduled' then
          'Your appointment with ' || new.doctor_name || ' was rescheduled.'
          || case
            when nullif(trim(new.doctor_reschedule_reason), '') is null then ''
            else ' Reason: ' || trim(new.doctor_reschedule_reason)
          end
        else 'The appointment status changed.'
      end;
    end if;

    insert into public.notifications (
      user_id,
      title,
      body,
      type,
      data
    )
    values (
      recipient_id,
      notification_title,
      notification_body,
      'appointment_status_changed',
      pg_catalog.jsonb_build_object(
        'appointment_id', new.id,
        'status', new.status,
        'starts_at', new.starts_at,
        'patient_id', new.patient_id,
        'doctor_id', new.doctor_id
      )
    );
  end loop;

  return new;
end;
$$;

revoke all on function public.notify_appointment_status_change()
  from public, anon;
grant execute on function public.notify_appointment_status_change()
  to authenticated, service_role;

drop trigger if exists appointments_notify_on_insert
  on public.appointments;
create trigger appointments_notify_on_insert
  after insert on public.appointments
  for each row execute function public.notify_appointment_status_change();

drop trigger if exists appointments_notify_on_status_update
  on public.appointments;
create trigger appointments_notify_on_status_update
  after update of status, starts_at on public.appointments
  for each row
  when (
    old.status is distinct from new.status
    or old.starts_at is distinct from new.starts_at
  )
  execute function public.notify_appointment_status_change();

do $$
begin
  if not exists (
    select 1
    from pg_catalog.pg_publication
    where pubname = 'supabase_realtime'
  ) then
    raise exception 'Supabase Realtime publication is missing.';
  end if;

  if not exists (
    select 1
    from pg_catalog.pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'notifications'
  ) then
    execute
      'alter publication supabase_realtime add table public.notifications';
  end if;
end;
$$;
