# Borehole DPR

A web app for daily progress reports (DPR) on borehole drilling work.

## Features

- Supervisor login by user ID
- Daily entries per borehole: stage, notes, photos, videos and borehole PDF
- Admin area: projects, sites, boreholes, supervisors, activity and reports with CSV export
- Access rules in the database: supervisors see their own entries and can edit only today's

## Files

| File | Purpose |
|---|---|
| `index.html` | The whole app |
| `config.js` | Database connection settings (empty by default) |
| `supabase-schema.sql` | Tables, functions and row level security for Supabase |

## Run

Open `index.html` in a browser. With `config.js` left empty it runs in demo mode, and data stays in that browser only.

## Connect to Supabase

1. Create a Supabase project.
2. In SQL Editor, run all of `supabase-schema.sql`, then follow the "First admin" step at the end of that file.
3. Paste the project URL and the **anon / publishable** key into `config.js`. Never use the service role or secret key.
4. Host the files on any static web host.
