begin;

insert into public.departments (id, name, description, active)
values (
  'd1000000-0000-4000-8000-000000000001',
  'Demo Cardiology',
  'Synthetic local-only demo department.',
  true
)
on conflict (id) do update
set name = excluded.name,
    description = excluded.description,
    active = excluded.active;

insert into auth.users (
  id,
  aud,
  role,
  email,
  encrypted_password,
  email_confirmed_at,
  raw_app_meta_data,
  raw_user_meta_data
)
values
  (
    'd0000000-0000-4000-8000-000000000001',
    'authenticated',
    'authenticated',
    'demo.doctor@medibook.test',
    extensions.crypt('DemoDoctor!2026', extensions.gen_salt('bf')),
    now(),
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Dr. Demo"}'
  ),
  (
    'd2000000-0000-4000-8000-000000000001',
    'authenticated',
    'authenticated',
    'demo.patient.alpha@medibook.test',
    '',
    now(),
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Demo Patient Alpha","age":"34","gender":"female","blood_group":"O+"}'
  ),
  (
    'd2000000-0000-4000-8000-000000000002',
    'authenticated',
    'authenticated',
    'demo.patient.beta@medibook.test',
    '',
    now(),
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Demo Patient Beta","age":"42","gender":"male","blood_group":"A+"}'
  ),
  (
    'd2000000-0000-4000-8000-000000000003',
    'authenticated',
    'authenticated',
    'demo.patient.gamma@medibook.test',
    '',
    now(),
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Demo Patient Gamma","age":"29","gender":"female","blood_group":"B+"}'
  ),
  (
    'd2000000-0000-4000-8000-000000000004',
    'authenticated',
    'authenticated',
    'demo.patient.delta@medibook.test',
    '',
    now(),
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Demo Patient Delta","age":"51","gender":"male","blood_group":"AB+"}'
  ),
  (
    'd2000000-0000-4000-8000-000000000005',
    'authenticated',
    'authenticated',
    'demo.patient.epsilon@medibook.test',
    '',
    now(),
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Demo Patient Epsilon","age":"38","gender":"female","blood_group":"A-"}'
  )
on conflict (id) do nothing;

update public.users
set display_name = 'Dr. Demo',
    role = 'doctor',
    active = true,
    must_change_password = false
where id = 'd0000000-0000-4000-8000-000000000001';

delete from public.patients
where id = 'd0000000-0000-4000-8000-000000000001';

insert into public.doctors (
  id,
  department_id,
  specialty,
  bio,
  consultation_fee,
  active,
  phone,
  experience_years,
  available_days,
  availability_start_time,
  availability_end_time
)
values (
  'd0000000-0000-4000-8000-000000000001',
  'd1000000-0000-4000-8000-000000000001',
  'Cardiology',
  'Synthetic profile for the local MediBook UI demo.',
  500,
  true,
  '+10000000000',
  8,
  array['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
  time '08:00',
  time '23:30'
)
on conflict (id) do update
set department_id = excluded.department_id,
    specialty = excluded.specialty,
    bio = excluded.bio,
    consultation_fee = excluded.consultation_fee,
    active = excluded.active,
    phone = excluded.phone,
    experience_years = excluded.experience_years,
    available_days = excluded.available_days,
    availability_start_time = excluded.availability_start_time,
    availability_end_time = excluded.availability_end_time;

update public.patients
set age = details.age,
    phone = details.phone,
    gender = details.gender,
    blood_group = details.blood_group
from (
  values
    ('d2000000-0000-4000-8000-000000000001'::uuid, 34, '+10000000001', 'female', 'O+'),
    ('d2000000-0000-4000-8000-000000000002'::uuid, 42, '+10000000002', 'male', 'A+'),
    ('d2000000-0000-4000-8000-000000000003'::uuid, 29, '+10000000003', 'female', 'B+'),
    ('d2000000-0000-4000-8000-000000000004'::uuid, 51, '+10000000004', 'male', 'AB+'),
    ('d2000000-0000-4000-8000-000000000005'::uuid, 38, '+10000000005', 'female', 'A-')
) as details(id, age, phone, gender, blood_group)
where public.patients.id = details.id;

delete from public.prescriptions
where appointment_id in (
  'd4000000-0000-4000-8000-000000000001',
  'd4000000-0000-4000-8000-000000000002',
  'd4000000-0000-4000-8000-000000000003',
  'd4000000-0000-4000-8000-000000000004',
  'd4000000-0000-4000-8000-000000000005',
  'd4000000-0000-4000-8000-000000000006',
  'd4000000-0000-4000-8000-000000000007'
);

delete from public.appointments
where id in (
  'd4000000-0000-4000-8000-000000000001',
  'd4000000-0000-4000-8000-000000000002',
  'd4000000-0000-4000-8000-000000000003',
  'd4000000-0000-4000-8000-000000000004',
  'd4000000-0000-4000-8000-000000000005',
  'd4000000-0000-4000-8000-000000000006',
  'd4000000-0000-4000-8000-000000000007'
);

delete from public.slots
where id in (
  'd3000000-0000-4000-8000-000000000001',
  'd3000000-0000-4000-8000-000000000002',
  'd3000000-0000-4000-8000-000000000003',
  'd3000000-0000-4000-8000-000000000004',
  'd3000000-0000-4000-8000-000000000005',
  'd3000000-0000-4000-8000-000000000006',
  'd3000000-0000-4000-8000-000000000007'
);

do $$
declare
  hospital_now timestamp without time zone :=
    now() at time zone 'Asia/Kolkata';
  first_start timestamp without time zone;
begin
  first_start := date_trunc('hour', hospital_now)
    + case
        when extract(minute from hospital_now) < 30
          then interval '30 minutes'
        else interval '1 hour'
      end;

  if first_start::date > hospital_now::date then
    first_start := date_trunc('day', hospital_now) + interval '22 hours';
  end if;

  insert into public.slots (id, doctor_id, starts_at, ends_at, status)
  values
    (
      'd3000000-0000-4000-8000-000000000001',
      'd0000000-0000-4000-8000-000000000001',
      first_start at time zone 'Asia/Kolkata',
      (first_start + interval '30 minutes') at time zone 'Asia/Kolkata',
      'available'
    ),
    (
      'd3000000-0000-4000-8000-000000000002',
      'd0000000-0000-4000-8000-000000000001',
      (first_start + interval '30 minutes') at time zone 'Asia/Kolkata',
      (first_start + interval '1 hour') at time zone 'Asia/Kolkata',
      'available'
    ),
    (
      'd3000000-0000-4000-8000-000000000003',
      'd0000000-0000-4000-8000-000000000001',
      (first_start + interval '1 hour') at time zone 'Asia/Kolkata',
      (first_start + interval '90 minutes') at time zone 'Asia/Kolkata',
      'available'
    ),
    (
      'd3000000-0000-4000-8000-000000000004',
      'd0000000-0000-4000-8000-000000000001',
      now() - interval '21 days',
      now() - interval '21 days' + interval '30 minutes',
      'available'
    ),
    (
      'd3000000-0000-4000-8000-000000000005',
      'd0000000-0000-4000-8000-000000000001',
      now() - interval '14 days',
      now() - interval '14 days' + interval '30 minutes',
      'available'
    ),
    (
      'd3000000-0000-4000-8000-000000000006',
      'd0000000-0000-4000-8000-000000000001',
      now() - interval '10 days',
      now() - interval '10 days' + interval '30 minutes',
      'available'
    ),
    (
      'd3000000-0000-4000-8000-000000000007',
      'd0000000-0000-4000-8000-000000000001',
      now() - interval '7 days',
      now() - interval '7 days' + interval '30 minutes',
      'available'
    );
end;
$$;

alter table public.appointments disable trigger prepare_appointment;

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
  doctor_name,
  patient_note
)
select
  demo.id,
  demo.patient_id,
  'd0000000-0000-4000-8000-000000000001',
  'd1000000-0000-4000-8000-000000000001',
  demo.slot_id,
  slot.starts_at,
  demo.status,
  app_user.display_name,
  patient.age,
  patient.gender,
  patient.blood_group,
  'Dr. Demo',
  'DEMO ONLY - synthetic record for local UI preview; not for clinical use.'
from (
  values
    ('d4000000-0000-4000-8000-000000000001'::uuid, 'd2000000-0000-4000-8000-000000000002'::uuid, 'd3000000-0000-4000-8000-000000000001'::uuid, 'confirmed'::text),
    ('d4000000-0000-4000-8000-000000000002'::uuid, 'd2000000-0000-4000-8000-000000000001'::uuid, 'd3000000-0000-4000-8000-000000000002'::uuid, 'pending'::text),
    ('d4000000-0000-4000-8000-000000000003'::uuid, 'd2000000-0000-4000-8000-000000000003'::uuid, 'd3000000-0000-4000-8000-000000000003'::uuid, 'pending'::text),
    ('d4000000-0000-4000-8000-000000000004'::uuid, 'd2000000-0000-4000-8000-000000000001'::uuid, 'd3000000-0000-4000-8000-000000000004'::uuid, 'completed'::text),
    ('d4000000-0000-4000-8000-000000000005'::uuid, 'd2000000-0000-4000-8000-000000000002'::uuid, 'd3000000-0000-4000-8000-000000000005'::uuid, 'completed'::text),
    ('d4000000-0000-4000-8000-000000000006'::uuid, 'd2000000-0000-4000-8000-000000000004'::uuid, 'd3000000-0000-4000-8000-000000000006'::uuid, 'completed'::text),
    ('d4000000-0000-4000-8000-000000000007'::uuid, 'd2000000-0000-4000-8000-000000000005'::uuid, 'd3000000-0000-4000-8000-000000000007'::uuid, 'completed'::text)
) as demo(id, patient_id, slot_id, status)
join public.slots as slot on slot.id = demo.slot_id
join public.users as app_user on app_user.id = demo.patient_id
join public.patients as patient on patient.id = demo.patient_id;

alter table public.appointments enable trigger prepare_appointment;

insert into public.prescriptions (
  id,
  appointment_id,
  patient_id,
  doctor_id,
  medicines,
  instructions,
  diagnosis_notes
)
values
  (
    'd5000000-0000-4000-8000-000000000001',
    'd4000000-0000-4000-8000-000000000004',
    'd2000000-0000-4000-8000-000000000001',
    'd0000000-0000-4000-8000-000000000001',
    '[{"name":"Demo medicine A","dosage":"Example only","frequency":"Demo only","duration":"1"}]'::jsonb,
    'DEMO ONLY - do not use as medical guidance.',
    'DEMO ONLY - synthetic notes for local UI preview; not a diagnosis.'
  ),
  (
    'd5000000-0000-4000-8000-000000000002',
    'd4000000-0000-4000-8000-000000000005',
    'd2000000-0000-4000-8000-000000000002',
    'd0000000-0000-4000-8000-000000000001',
    '[{"name":"Demo medicine B","dosage":"Example only","frequency":"Demo only","duration":"1"}]'::jsonb,
    'DEMO ONLY - do not use as medical guidance.',
    'DEMO ONLY - synthetic notes for local UI preview; not a diagnosis.'
  ),
  (
    'd5000000-0000-4000-8000-000000000003',
    'd4000000-0000-4000-8000-000000000006',
    'd2000000-0000-4000-8000-000000000004',
    'd0000000-0000-4000-8000-000000000001',
    '[{"name":"Demo medicine C","dosage":"Example only","frequency":"Demo only","duration":"1"}]'::jsonb,
    'DEMO ONLY - do not use as medical guidance.',
    'DEMO ONLY - synthetic notes for local UI preview; not a diagnosis.'
  ),
  (
    'd5000000-0000-4000-8000-000000000004',
    'd4000000-0000-4000-8000-000000000007',
    'd2000000-0000-4000-8000-000000000005',
    'd0000000-0000-4000-8000-000000000001',
    '[{"name":"Demo medicine D","dosage":"Example only","frequency":"Demo only","duration":"1"}]'::jsonb,
    'DEMO ONLY - do not use as medical guidance.',
    'DEMO ONLY - synthetic notes for local UI preview; not a diagnosis.'
  );

commit;
