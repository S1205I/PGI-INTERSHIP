# MediBook backend

The backend is powered by Supabase. Its configuration, database schema,
migrations, seed data, database tests, and Edge Functions live in `supabase/`.

## Layout

- `supabase/config.toml` — local Supabase services and seed configuration
- `supabase/migrations/` — ordered database schema and policy changes
- `supabase/seed.sql` — synthetic local demo data; never use on production
- `supabase/functions/` — server-side account provisioning and deletion
- `supabase/tests/database/` — database authorization tests
- `supabase/sql_editor_complete_init.sql` — one-shot hosted SQL bootstrap

## Local development

Run Supabase CLI commands from this directory:

```powershell
supabase start
supabase db reset
supabase test db
```

`supabase db reset` recreates the local database from migrations and seed data.
Use it only with the local Supabase stack, never with a linked hosted project.

To deploy Edge Functions to a hosted project, link the project from this
directory and deploy the functions individually:

```powershell
supabase login
supabase link --project-ref YOUR_PROJECT_REF
supabase functions deploy create-doctor
supabase functions deploy delete-patient-account
supabase functions deploy provision-admin
```

Configure required function secrets in the Supabase project. Never expose a
service-role key to the Flutter app or commit it to source control. See
[`../frontend/README.md`](../frontend/README.md) for app setup and security
details.
