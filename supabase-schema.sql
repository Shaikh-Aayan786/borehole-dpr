-- Borehole DPR — database setup for Supabase.
-- Run this whole file once in the Supabase dashboard: SQL Editor → New query → paste → Run.
-- Then follow the "First admin" step at the bottom.

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

-- One row per login. Created automatically when a login is created (trigger below).
-- New logins start inactive; only the admin can activate them.
create table public.profiles (
  id        uuid primary key references auth.users (id) on delete cascade,
  login_id  text not null unique,
  name      text not null default '',
  role      text not null default 'supervisor' check (role in ('admin', 'supervisor')),
  active    boolean not null default false
);

create table public.sites (
  id      uuid primary key default gen_random_uuid(),
  name    text not null unique,
  manager text references public.profiles (login_id)
);

create table public.projects (
  id         uuid primary key default gen_random_uuid(),
  site_id    uuid not null references public.sites (id),
  name       text not null,
  vendor     text not null,
  created_at timestamptz not null default now()
);

create table public.boreholes (
  id         uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects (id) on delete cascade,
  position   int  not null default 0,
  name       text not null,
  number     text not null,
  done       boolean not null default false
);

create table public.entries (
  id         uuid primary key default gen_random_uuid(),
  supervisor text not null references public.profiles (login_id),
  entry_date date not null,
  project_id uuid not null references public.projects (id),
  vendor     text not null,
  stage      text not null check (stage in ('Morning', 'Afternoon', 'Final DPR')),
  note       text not null default '',
  media      jsonb not null default '[]',   -- photos and videos: [{id, kind, name, path}]
  pdf_path   text,
  pdf_name   text,
  saved_at   timestamptz not null default now()
);
create index entries_date_idx on public.entries (entry_date);
create index entries_supervisor_idx on public.entries (supervisor);

create table public.entry_rows (
  id          uuid primary key default gen_random_uuid(),
  entry_id    uuid not null references public.entries (id) on delete cascade,
  position    int  not null default 0,
  borehole_id uuid not null references public.boreholes (id),
  from_m      numeric not null check (from_m >= 0),
  to_m        numeric not null,
  check (to_m >= from_m)
);
create index entry_rows_entry_idx on public.entry_rows (entry_id);

-- ---------------------------------------------------------------------------
-- Helper functions used by the access rules
-- ---------------------------------------------------------------------------

-- "Today" for the edit-only-today rule. Change the time zone here if the sites are not in India.
create function public.app_today() returns date
language sql stable as $$
  select (now() at time zone 'Asia/Kolkata')::date
$$;

-- Login id of the signed-in user, or null if they are not an active user.
create function public.my_login() returns text
language sql stable security definer set search_path = public as $$
  select login_id from profiles where id = auth.uid() and active
$$;

create function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and role = 'admin' and active)
$$;

-- Create the profile row whenever a login is created. The login id is the part before the @.
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, login_id, name)
  values (new.id, lower(split_part(new.email, '@', 1)), coalesce(new.raw_user_meta_data ->> 'name', ''));
  return new;
end
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------------
-- Access rules (row level security)
-- ---------------------------------------------------------------------------

alter table public.profiles   enable row level security;
alter table public.sites      enable row level security;
alter table public.projects   enable row level security;
alter table public.boreholes  enable row level security;
alter table public.entries    enable row level security;
alter table public.entry_rows enable row level security;

grant usage on schema public to authenticated;
grant select, update                 on public.profiles   to authenticated;
grant select, insert, update         on public.sites      to authenticated;
grant select, insert                 on public.projects   to authenticated;
grant select, insert, update         on public.boreholes  to authenticated;
grant select, insert, update         on public.entries    to authenticated;
grant select, insert, delete         on public.entry_rows to authenticated;

-- Profiles: everyone sees their own; the admin sees and manages all.
create policy "profiles: read own or admin" on public.profiles for select to authenticated
  using (id = auth.uid() or public.is_admin());
create policy "profiles: admin manages" on public.profiles for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- Sites, projects, boreholes: any active user can read; only the admin can change.
create policy "sites: read" on public.sites for select to authenticated
  using (public.my_login() is not null);
create policy "sites: admin adds" on public.sites for insert to authenticated
  with check (public.is_admin());
create policy "sites: admin edits" on public.sites for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy "projects: read" on public.projects for select to authenticated
  using (public.my_login() is not null);
create policy "projects: admin adds" on public.projects for insert to authenticated
  with check (public.is_admin());

create policy "boreholes: read" on public.boreholes for select to authenticated
  using (public.my_login() is not null);
create policy "boreholes: admin adds" on public.boreholes for insert to authenticated
  with check (public.is_admin());
create policy "boreholes: admin edits" on public.boreholes for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- Entries: the admin reads all; a supervisor reads their own,
-- and can add or edit only their own entry dated today.
create policy "entries: read own or admin" on public.entries for select to authenticated
  using (public.is_admin() or supervisor = public.my_login());
create policy "entries: add own today" on public.entries for insert to authenticated
  with check (supervisor = public.my_login() and entry_date = public.app_today());
create policy "entries: edit own today" on public.entries for update to authenticated
  using (supervisor = public.my_login() and entry_date = public.app_today())
  with check (supervisor = public.my_login() and entry_date = public.app_today());

-- Entry rows follow their entry.
create policy "entry rows: read with entry" on public.entry_rows for select to authenticated
  using (exists (select 1 from public.entries e where e.id = entry_id));
create policy "entry rows: add to own today" on public.entry_rows for insert to authenticated
  with check (exists (select 1 from public.entries e
                      where e.id = entry_id and e.supervisor = public.my_login() and e.entry_date = public.app_today()));
create policy "entry rows: remove from own today" on public.entry_rows for delete to authenticated
  using (exists (select 1 from public.entries e
                 where e.id = entry_id and e.supervisor = public.my_login() and e.entry_date = public.app_today()));

-- ---------------------------------------------------------------------------
-- Saving in one step (so a half-saved entry or project can never happen)
-- ---------------------------------------------------------------------------

-- Add or update the signed-in supervisor's entry together with its borehole rows.
create function public.save_entry(p jsonb) returns uuid
language plpgsql security invoker set search_path = public as $$
declare
  eid uuid := coalesce((p ->> 'id')::uuid, gen_random_uuid());
begin
  insert into entries (id, supervisor, entry_date, project_id, vendor, stage, note, media, pdf_path, pdf_name)
  values (eid, my_login(), app_today(), (p ->> 'project_id')::uuid, p ->> 'vendor', p ->> 'stage',
          coalesce(p ->> 'note', ''), coalesce(p -> 'media', '[]'::jsonb), p ->> 'pdf_path', p ->> 'pdf_name')
  on conflict (id) do update set
    project_id = excluded.project_id, vendor = excluded.vendor, stage = excluded.stage, note = excluded.note,
    media = excluded.media, pdf_path = excluded.pdf_path, pdf_name = excluded.pdf_name, saved_at = now();

  delete from entry_rows where entry_id = eid;

  insert into entry_rows (entry_id, position, borehole_id, from_m, to_m)
  select eid, r.ord, (r.val ->> 'bh')::uuid, (r.val ->> 'from')::numeric, (r.val ->> 'to')::numeric
  from jsonb_array_elements(p -> 'rows') with ordinality as r (val, ord);

  return eid;
end
$$;

-- Add a project together with its boreholes (admin only, enforced by the rules above).
create function public.add_project(p jsonb) returns uuid
language plpgsql security invoker set search_path = public as $$
declare
  pid uuid;
begin
  insert into projects (site_id, name, vendor)
  values ((p ->> 'site')::uuid, p ->> 'name', p ->> 'vendor')
  returning id into pid;

  insert into boreholes (project_id, position, name, number)
  select pid, b.ord, b.val ->> 'name', b.val ->> 'number'
  from jsonb_array_elements(p -> 'boreholes') with ordinality as b (val, ord);

  return pid;
end
$$;

grant execute on function public.app_today(), public.my_login(), public.is_admin(),
                          public.save_entry(jsonb), public.add_project(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- File storage for site photos, videos and borehole PDFs (private bucket, 50 MB per file)
-- Photos are kept at their original resolution.
-- Files are stored as  <login id>/<entry id>/m-<id>  (photos, videos)  and  .../borehole.pdf
-- ---------------------------------------------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('entry-files', 'entry-files', false, 52428800, array['image/*', 'video/*', 'application/pdf'])
on conflict (id) do update set file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

create policy "entry files: read own or admin" on storage.objects for select to authenticated
  using (bucket_id = 'entry-files'
         and (public.is_admin() or (storage.foldername(name))[1] = public.my_login()));
create policy "entry files: add own" on storage.objects for insert to authenticated
  with check (bucket_id = 'entry-files' and (storage.foldername(name))[1] = public.my_login());
create policy "entry files: replace own" on storage.objects for update to authenticated
  using (bucket_id = 'entry-files' and (storage.foldername(name))[1] = public.my_login())
  with check (bucket_id = 'entry-files' and (storage.foldername(name))[1] = public.my_login());

-- ---------------------------------------------------------------------------
-- First admin  (do this once, after running everything above)
-- ---------------------------------------------------------------------------
-- 1. Dashboard → Authentication → Users → Add user → Create new user.
--    Email:    admin@<the loginDomain from config.js>      e.g. admin@borehole-dpr.app
--    Password: choose one. Tick "Auto Confirm User".
-- 2. Then run this one line in the SQL Editor:
--
--    update public.profiles set role = 'admin', active = true, name = 'Admin' where login_id = 'admin';
