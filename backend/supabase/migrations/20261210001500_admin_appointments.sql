alter table public.appointments
  drop constraint if exists appointments_status_check;

alter table public.appointments
  add constraint appointments_status_check
  check (
    status in (
      'pending',
      'confirmed',
      'completed',
      'rejected',
      'cancelled',
      'rescheduled'
    )
  );

create index if not exists appointments_admin_schedule
  on public.appointments (starts_at desc);

create index if not exists appointments_status_schedule
  on public.appointments (status, starts_at desc);

create index if not exists appointments_doctor_status_schedule
  on public.appointments (doctor_id, status, starts_at desc);
