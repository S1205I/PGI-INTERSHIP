alter table public.departments
  add column consultation_fee numeric(10, 2) not null default 0
    check (consultation_fee >= 0);

create unique index departments_name_normalized_uidx
  on public.departments (lower(btrim(name)));
