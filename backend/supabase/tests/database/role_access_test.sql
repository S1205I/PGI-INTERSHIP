begin;

select no_plan();

insert into auth.users (
  id,
  aud,
  role,
  email,
  encrypted_password,
  raw_app_meta_data,
  raw_user_meta_data,
  email_confirmed_at
)
values
  (
    '00000000-0000-0000-0000-000000000001',
    'authenticated',
    'authenticated',
    'patient-a@example.invalid',
    '',
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Patient A","age":"35","gender":"female","blood_group":"O+"}',
    now()
  ),
  (
    '00000000-0000-0000-0000-000000000002',
    'authenticated',
    'authenticated',
    'patient-b@example.invalid',
    '',
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Patient B","age":"40","gender":"male","blood_group":"A+"}',
    now()
  ),
  (
    '00000000-0000-0000-0000-000000000003',
    'authenticated',
    'authenticated',
    'doctor-a@example.invalid',
    '',
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Doctor A","age":"45","gender":"other","blood_group":"B+"}',
    now()
  ),
  (
    '00000000-0000-0000-0000-000000000004',
    'authenticated',
    'authenticated',
    'doctor-b@example.invalid',
    '',
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Doctor B","age":"50","gender":"male","blood_group":"AB+"}',
    now()
  ),
  (
    '00000000-0000-0000-0000-000000000005',
    'authenticated',
    'authenticated',
    'disabled@example.invalid',
    '',
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Disabled User","age":"30","gender":"female","blood_group":"O-"}',
    now()
  ),
  (
    '00000000-0000-0000-0000-000000000006',
    'authenticated',
    'authenticated',
    'admin@example.invalid',
    '',
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Admin","age":"55","gender":"other","blood_group":"B-"}',
    now()
  ),
  (
    '00000000-0000-0000-0000-000000000007',
    'authenticated',
    'authenticated',
    'disabled-admin@example.invalid',
    '',
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Disabled Admin","age":"60","gender":"other","blood_group":"AB-"}',
    now()
  );

update public.users
set role = 'doctor'
where id in (
  '00000000-0000-0000-0000-000000000003',
  '00000000-0000-0000-0000-000000000004'
);
update public.users
set role = 'admin'
where id in (
  '00000000-0000-0000-0000-000000000006',
  '00000000-0000-0000-0000-000000000007'
);
update public.users
set active = false
where id in (
  '00000000-0000-0000-0000-000000000005',
  '00000000-0000-0000-0000-000000000007'
);
delete from public.patients
where id in (
  '00000000-0000-0000-0000-000000000003',
  '00000000-0000-0000-0000-000000000004',
  '00000000-0000-0000-0000-000000000006',
  '00000000-0000-0000-0000-000000000007'
);

insert into public.departments (id, name, active)
values (
  '10000000-0000-0000-0000-000000000001',
  'Security Test Department',
  true
);
insert into public.doctors (
  id,
  department_id,
  specialty,
  consultation_fee,
  active,
  experience_years,
  available_days,
  availability_start_time,
  availability_end_time
)
values
  (
    '00000000-0000-0000-0000-000000000003',
    '10000000-0000-0000-0000-000000000001',
    'Cardiology',
    100,
    true,
    10,
    array['Mon'],
    time '09:00',
    time '17:00'
  ),
  (
    '00000000-0000-0000-0000-000000000004',
    '10000000-0000-0000-0000-000000000001',
    'Neurology',
    150,
    true,
    12,
    array['Tue'],
    time '09:00',
    time '17:00'
  );
insert into public.slots (id, doctor_id, starts_at, ends_at, status)
values
  (
    '20000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000003',
    timestamptz '2035-01-01 09:00:00+05:30',
    timestamptz '2035-01-01 09:30:00+05:30',
    'available'
  ),
  (
    '20000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000004',
    timestamptz '2035-01-02 09:00:00+05:30',
    timestamptz '2035-01-02 09:30:00+05:30',
    'available'
  ),
  (
    '20000000-0000-0000-0000-000000000003',
    '00000000-0000-0000-0000-000000000003',
    timestamptz '2035-01-03 09:00:00+05:30',
    timestamptz '2035-01-03 09:30:00+05:30',
    'available'
  );
insert into public.appointments (
  id,
  patient_id,
  doctor_id,
  department_id,
  slot_id,
  starts_at,
  status,
  patient_name,
  patient_age,
  patient_gender,
  patient_blood_group,
  doctor_name
)
values
  (
    '30000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000003',
    '10000000-0000-0000-0000-000000000001',
    '20000000-0000-0000-0000-000000000001',
    timestamptz '2035-01-01 09:00:00+05:30',
    'pending',
    'Patient A',
    35,
    'female',
    'O+',
    'Doctor A'
  ),
  (
    '30000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000004',
    '10000000-0000-0000-0000-000000000001',
    '20000000-0000-0000-0000-000000000002',
    timestamptz '2035-01-02 09:00:00+05:30',
    'pending',
    'Patient B',
    40,
    'male',
    'A+',
    'Doctor B'
  );
insert into public.prescriptions (
  id,
  appointment_id,
  patient_id,
  doctor_id,
  medicines,
  diagnosis_notes
)
values
  (
    '40000000-0000-0000-0000-000000000001',
    '30000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000003',
    '[]',
    'Patient A diagnosis'
  ),
  (
    '40000000-0000-0000-0000-000000000002',
    '30000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000004',
    '[]',
    'Patient B diagnosis'
  );
insert into public.notifications (id, user_id, title, body, type)
values
  (
    '50000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000001',
    'Test notification A',
    'Private to patient A',
    'test'
  ),
  (
    '50000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000002',
    'Test notification B',
    'Private to patient B',
    'test'
  ),
  (
    '50000000-0000-0000-0000-000000000003',
    '00000000-0000-0000-0000-000000000005',
    'Disabled notification',
    'Private to disabled user',
    'test'
  );

set local role authenticated;
select set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000000001","role":"authenticated"}',
  true
);
select set_config(
  'request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001',
  true
);

select is(
  (select count(*) from public.users
   where id = '00000000-0000-0000-0000-000000000001'),
  1::bigint,
  'active patients can read their own user row'
);
select is(
  public.current_user_is_active(),
  true,
  'active patients can securely read their account status'
);
select is(
  (select count(*) from public.users
   where id = '00000000-0000-0000-0000-000000000002'),
  0::bigint,
  'patients cannot read another user row'
);
select is(
  (select count(*) from public.patients
   where id = '00000000-0000-0000-0000-000000000001'),
  1::bigint,
  'patients can read their own profile'
);
select is(
  (select count(*) from public.patients
   where id = '00000000-0000-0000-0000-000000000002'),
  0::bigint,
  'patients cannot read another patient profile'
);
select is(
  (select count(*) from public.appointments
   where id = '30000000-0000-0000-0000-000000000001'),
  1::bigint,
  'patients can read their own appointments'
);
select is(
  (select count(*) from public.appointments
   where id = '30000000-0000-0000-0000-000000000002'),
  0::bigint,
  'patients cannot read another patient appointment'
);
select is(
  (select count(*) from public.prescriptions
   where id = '40000000-0000-0000-0000-000000000001'),
  1::bigint,
  'patients can read their own prescriptions'
);
select is(
  (select count(*) from public.prescriptions
   where id = '40000000-0000-0000-0000-000000000002'),
  0::bigint,
  'patients cannot read another patient prescription'
);
select is(
  (select count(*) from public.notifications
   where id = '50000000-0000-0000-0000-000000000001'),
  1::bigint,
  'patients can read their own notifications'
);
select is(
  (select count(*) from public.notifications
   where id = '50000000-0000-0000-0000-000000000002'),
  0::bigint,
  'patients cannot read another patient notifications'
);
select is(
  (select count(*) from public.doctor_directory),
  2::bigint,
  'active patients can browse active doctors'
);
select is(
  (select count(*) from public.departments where active),
  1::bigint,
  'active patients can browse active departments'
);
select is(
  (select count(*) from public.available_slots),
  1::bigint,
  'active patients can browse free appointment slots'
);
select is(
  (
    with changed as (
      update public.patients
      set address = 'unauthorized'
      where id = '00000000-0000-0000-0000-000000000002'
      returning id
    )
    select count(*) from changed
  ),
  0::bigint,
  'patients cannot update another patient profile'
);
select throws_ok(
  $$update public.users set role = 'admin'
    where id = '00000000-0000-0000-0000-000000000001'$$,
  '42501',
  null,
  'patients cannot promote themselves to admin'
);
select throws_ok(
  $$select public.admin_set_patient_active(
      '00000000-0000-0000-0000-000000000002', false
    )$$,
  'P0001',
  null,
  'patients cannot change another patient account status'
);

select set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000000003","role":"authenticated"}',
  true
);
select set_config(
  'request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003',
  true
);
select is(
  (select count(*) from public.appointments
   where id = '30000000-0000-0000-0000-000000000001'),
  1::bigint,
  'doctors can read their assigned appointments'
);
select is(
  (select count(*) from public.appointments
   where id = '30000000-0000-0000-0000-000000000002'),
  0::bigint,
  'doctors cannot read appointments assigned to another doctor'
);
select is(
  (select count(*) from public.prescriptions
   where id = '40000000-0000-0000-0000-000000000001'),
  1::bigint,
  'doctors can read prescriptions for their appointments'
);
select is(
  (select count(*) from public.prescriptions
   where id = '40000000-0000-0000-0000-000000000002'),
  0::bigint,
  'doctors cannot read prescriptions for another doctor'
);
select is(
  (select count(*) from public.doctors
   where id = '00000000-0000-0000-0000-000000000003'),
  1::bigint,
  'doctors can read their own doctor profile'
);
select is(
  (select count(*) from public.doctors
   where id = '00000000-0000-0000-0000-000000000004'),
  0::bigint,
  'doctors cannot read another doctor profile'
);
select is(
  (select count(*) from public.slots
   where doctor_id = '00000000-0000-0000-0000-000000000003'),
  2::bigint,
  'doctors can read their own slots'
);
select is(
  (select count(*) from public.slots
   where doctor_id = '00000000-0000-0000-0000-000000000004'),
  0::bigint,
  'doctors cannot read another doctor slots'
);
select is(
  (select count(*) from public.notifications
   where user_id = '00000000-0000-0000-0000-000000000003'),
  1::bigint,
  'doctors can read their own notifications'
);
select is(
  (select count(*) from public.notifications
   where user_id = '00000000-0000-0000-0000-000000000004'),
  0::bigint,
  'doctors cannot read another doctor notifications'
);
select is((select count(*) from public.patients), 0::bigint,
  'doctors cannot read patient profile tables');
select is(
  (
    with changed as (
      update public.appointments
      set status = 'completed'
      where id = '30000000-0000-0000-0000-000000000002'
      returning id
    )
    select count(*) from changed
  ),
  0::bigint,
  'doctors cannot update another doctor appointment directly'
);
select throws_ok(
  $$insert into public.prescriptions (
      appointment_id, patient_id, doctor_id, medicines
    ) values (
      '30000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000004',
      '[]'
    )$$,
  '42501',
  null,
  'doctors cannot write prescriptions for another doctor appointment'
);

select set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000000006","role":"authenticated"}',
  true
);
select set_config(
  'request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006',
  true
);
select is(
  (select count(*) from public.patients),
  2::bigint,
  'active admins can read patient profiles for management'
);
select is(
  (select count(*) from public.appointments),
  2::bigint,
  'active admins can read all appointments'
);
select lives_ok(
  $$select public.admin_set_patient_active(
      '00000000-0000-0000-0000-000000000002', false
    )$$,
  'active admins can deactivate a patient through the server-side function'
);
select is(
  (select active from public.users
   where id = '00000000-0000-0000-0000-000000000002'),
  false,
  'admin patient deactivation is persisted'
);
select lives_ok(
  $$select public.admin_set_patient_active(
      '00000000-0000-0000-0000-000000000002', true
    )$$,
  'active admins can reactivate a patient through the server-side function'
);
select throws_ok(
  $$update public.users set role = 'admin'
    where id = '00000000-0000-0000-0000-000000000002'$$,
  '42501',
  null,
  'admins cannot assign roles through the client database API'
);

reset role;
select throws_ok(
  $$update public.users set role = 'admin'
    where id = '00000000-0000-0000-0000-000000000002'$$,
  'P0001',
  null,
  'authenticated JWTs cannot assign roles even when table privileges are bypassed'
);
set local role authenticated;

select set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000000005","role":"authenticated"}',
  true
);
select set_config(
  'request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005',
  true
);
select is(public.current_user_role(), null::text,
  'disabled accounts have no active application role');
select is(
  public.current_user_is_active(),
  false,
  'disabled accounts can securely confirm their inactive status'
);
select is(
  (select count(*) from public.users
   where id = '00000000-0000-0000-0000-000000000005'),
  0::bigint,
  'disabled users cannot read their own user row'
);
select is((select count(*) from public.patients), 0::bigint,
  'disabled users cannot read patient profiles');
select is((select count(*) from public.doctors), 0::bigint,
  'disabled users cannot read doctor profiles');
select is((select count(*) from public.departments), 0::bigint,
  'disabled users cannot read departments');
select is((select count(*) from public.slots), 0::bigint,
  'disabled users cannot read slots');
select is((select count(*) from public.appointments), 0::bigint,
  'disabled users cannot read appointments');
select is((select count(*) from public.prescriptions), 0::bigint,
  'disabled users cannot read prescriptions');
select is((select count(*) from public.notifications), 0::bigint,
  'disabled users cannot read notifications');
select is((select count(*) from public.doctor_directory), 0::bigint,
  'disabled users cannot read the doctor directory');
select is((select count(*) from public.available_slots), 0::bigint,
  'disabled users cannot read appointment availability');
select is(public.is_active_doctor(
  '00000000-0000-0000-0000-000000000003'
), false, 'disabled users cannot query doctor active status');
select is(
  (
    with changed as (
      update public.users
      set display_name = 'unauthorized'
      where id = '00000000-0000-0000-0000-000000000005'
      returning id
    )
    select count(*) from changed
  ),
  0::bigint,
  'disabled users cannot update their own user row'
);
select is(
  (
    select count(*) from public.patient_list_booked_slots(
      '00000000-0000-0000-0000-000000000003',
      timestamptz '2035-01-01 00:00:00+05:30',
      timestamptz '2035-01-08 00:00:00+05:30'
    )
  ),
  0::bigint,
  'disabled users cannot read appointment availability through RPCs'
);
select throws_ok(
  $$insert into public.appointments (
      patient_id, doctor_id, department_id, slot_id, starts_at, status,
      patient_name, patient_age, patient_gender, patient_blood_group,
      doctor_name
    ) values (
      '00000000-0000-0000-0000-000000000005',
      '00000000-0000-0000-0000-000000000003',
      '10000000-0000-0000-0000-000000000001',
      '20000000-0000-0000-0000-000000000003',
      timestamptz '2035-01-03 09:00:00+05:30',
      'pending',
      'Disabled User',
      30,
      'female',
      'O-',
      'Doctor A'
    )$$,
  'P0001',
  null,
  'disabled users cannot insert appointments'
);

select set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000000007","role":"authenticated"}',
  true
);
select set_config(
  'request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000007',
  true
);
select is(public.is_admin(), false,
  'disabled admin accounts lose administrative access');
select is(
  (select count(*) from public.users),
  0::bigint,
  'disabled admins cannot read any user rows'
);
select is(
  (select count(*) from public.departments),
  0::bigint,
  'disabled admins cannot read departments'
);
select is(
  (select count(*) from public.appointments),
  0::bigint,
  'disabled admins cannot read appointments'
);
select is(
  (select count(*) from public.doctor_directory),
  0::bigint,
  'disabled admins cannot read the doctor directory'
);

reset role;
select * from finish();
rollback;
