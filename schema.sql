-- Ezana Labs Studio — database, 2026-12-29
-- Invite-only team workspace. Contributors see only their own work; the owner sees everything.
-- No paid work can be saved until the owner marks the person's paperwork (agreement + tax form) as on file.
-- No ID numbers, tax numbers or bank details are ever stored here.

create extension if not exists pgcrypto;

-- 1. Who may sign in ---------------------------------------------------------------------------
create table if not exists public.members (
  email          text primary key check (email = lower(email)),
  full_name      text not null default '',
  code           text unique,                      -- C-001, T-05, O-01 ...
  roles          text[] not null default '{}',     -- owner voice reader translator checker geez listener
  paperwork_ok   boolean not null default false,   -- owner ticks when agreement + tax form are on file
  active         boolean not null default true,
  pay_currency   text not null default 'USD' check (pay_currency in ('USD','ETB')),
  note           text not null default '',
  user_id        uuid unique,
  created_at     timestamptz not null default now()
);

create or replace function public.my_email() returns text language sql stable as
$$ select lower(coalesce(auth.jwt() ->> 'email', '')) $$;

create or replace function public.is_owner() returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from members where email = my_email() and active and 'owner' = any(roles)) $$;

create or replace function public.has_role(r text) returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from members where email = my_email() and active and (r = any(roles) or 'owner' = any(roles))) $$;

create or replace function public.can_work() returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from members where email = my_email() and active and (paperwork_ok or 'owner' = any(roles))) $$;

-- Block anyone who was not invited, and link the account to the invite
create or replace function public.only_invited() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from members where email = lower(new.email) and active) then
    raise exception 'This email is not invited to Ezana Labs Studio.';
  end if;
  return new;
end $$;
drop trigger if exists only_invited on auth.users;
create trigger only_invited before insert on auth.users for each row execute function public.only_invited();

create or replace function public.link_member() returns trigger language plpgsql security definer set search_path = public as $$
begin update members set user_id = new.id where email = lower(new.email); return new; end $$;
drop trigger if exists link_member on auth.users;
create trigger link_member after insert on auth.users for each row execute function public.link_member();

-- 2. Work -------------------------------------------------------------------------------------
-- kind: voice (TTS script) | read (STT sentences) | translate (EN->AM) | pair (check a given pair)
--       check (check a team translation) | geez (check a typed Ge'ez verse) | listen (rate a clip)
create table if not exists public.items (
  id         text primary key,
  kind       text not null check (kind in ('voice','read','translate','pair','check','geez','listen')),
  set_name   text not null,
  sort       int  not null default 0,
  payload    jsonb not null,
  source     text not null default '',               -- licence / origin, shown to the owner only
  created_at timestamptz not null default now()
);
create index if not exists items_set on public.items(set_name, sort);

create table if not exists public.assignments (
  email    text references public.members(email) on delete cascade,
  set_name text not null,
  primary key (email, set_name)
);

create table if not exists public.takes (               -- recordings
  item_id    text references public.items(id) on delete cascade,
  email      text references public.members(email) on delete cascade,
  path       text,                                    -- storage path in bucket "takes"
  seconds    real, peak real, sample_rate int,
  skipped    boolean not null default false,
  status     text not null default 'new' check (status in ('new','ok','redo','rejected')),
  review_note text not null default '',
  updated_at timestamptz not null default now(),
  primary key (item_id, email)
);

create table if not exists public.answers (             -- translations, checks, ratings
  item_id    text references public.items(id) on delete cascade,
  email      text references public.members(email) on delete cascade,
  value      jsonb not null,
  status     text not null default 'new' check (status in ('new','ok','redo','rejected')),
  review_note text not null default '',
  updated_at timestamptz not null default now(),
  primary key (item_id, email)
);

create table if not exists public.consents (
  email text references public.members(email) on delete cascade,
  kind  text not null,
  text  text not null,
  at    timestamptz not null default now(),
  primary key (email, kind)
);

create table if not exists public.rates (                -- pay per accepted unit (owner edits)
  kind text primary key, unit text not null, usd numeric, etb numeric
);
insert into public.rates(kind, unit, usd) values
  ('read','accepted sentence (300 = $15)', 0.05), ('translate','accepted sentence', 0.40),
  ('check','row checked', 0.10), ('pair','row checked', 0.10)
on conflict do nothing;

-- 3. Row-level security -------------------------------------------------------------------------
alter table public.members     enable row level security;
alter table public.items       enable row level security;
alter table public.assignments enable row level security;
alter table public.takes       enable row level security;
alter table public.answers     enable row level security;
alter table public.consents    enable row level security;
alter table public.rates       enable row level security;

drop policy if exists m_read on public.members;   create policy m_read on public.members for select using (email = my_email() or is_owner());
drop policy if exists m_own  on public.members;   create policy m_own  on public.members for all using (is_owner()) with check (is_owner());

drop policy if exists a_read on public.assignments; create policy a_read on public.assignments for select using (email = my_email() or is_owner());
drop policy if exists a_own  on public.assignments; create policy a_own  on public.assignments for all using (is_owner()) with check (is_owner());

drop policy if exists i_read on public.items; create policy i_read on public.items for select using (
  is_owner() or exists (select 1 from assignments a where a.email = my_email() and a.set_name = items.set_name));
drop policy if exists i_own on public.items; create policy i_own on public.items for all using (is_owner()) with check (is_owner());

drop policy if exists t_read on public.takes; create policy t_read on public.takes for select using (email = my_email() or is_owner());
drop policy if exists t_ins  on public.takes; create policy t_ins  on public.takes for insert with check (
  email = my_email() and can_work() and status = 'new' and exists (select 1 from items i join assignments a on a.set_name = i.set_name
    where i.id = item_id and a.email = my_email()));
drop policy if exists t_upd  on public.takes; create policy t_upd  on public.takes for update using (
  (email = my_email() and can_work() and status <> 'ok') or is_owner()) with check ((email = my_email() and status in ('new')) or is_owner());
drop policy if exists t_del  on public.takes; create policy t_del  on public.takes for delete using (is_owner());

drop policy if exists n_read on public.answers; create policy n_read on public.answers for select using (email = my_email() or is_owner());
drop policy if exists n_ins  on public.answers; create policy n_ins  on public.answers for insert with check (
  email = my_email() and can_work() and status = 'new' and exists (select 1 from items i join assignments a on a.set_name = i.set_name
    where i.id = item_id and a.email = my_email()));
drop policy if exists n_upd  on public.answers; create policy n_upd  on public.answers for update using (
  (email = my_email() and can_work() and status <> 'ok') or is_owner()) with check ((email = my_email() and status in ('new')) or is_owner());
drop policy if exists n_del  on public.answers; create policy n_del  on public.answers for delete using (is_owner());

drop policy if exists c_read on public.consents; create policy c_read on public.consents for select using (email = my_email() or is_owner());
drop policy if exists c_ins  on public.consents; create policy c_ins  on public.consents for insert with check (email = my_email());

drop policy if exists r_read on public.rates; create policy r_read on public.rates for select using (auth.role() = 'authenticated');
drop policy if exists r_own  on public.rates; create policy r_own  on public.rates for all using (is_owner()) with check (is_owner());

grant usage on schema public to authenticated;
grant select, insert, update, delete on public.members, public.items, public.assignments, public.takes, public.answers,
  public.consents, public.rates to authenticated;
revoke all on public.members, public.items, public.assignments, public.takes, public.answers, public.consents, public.rates from anon;

-- 4. Private file storage ------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit)
  values ('takes', 'takes', false, 20971520) on conflict (id) do nothing;   -- recordings, 20 MB max each
insert into storage.buckets (id, name, public, file_size_limit)
  values ('clips', 'clips', false, 20971520) on conflict (id) do nothing;   -- listening-test clips, page images

drop policy if exists s_takes_rw on storage.objects;
create policy s_takes_rw on storage.objects for all to authenticated using (
  bucket_id = 'takes' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_owner()))
  with check (bucket_id = 'takes' and (((storage.foldername(name))[1] = auth.uid()::text and public.can_work()) or public.is_owner()));
drop policy if exists s_clips_r on storage.objects;
create policy s_clips_r on storage.objects for select to authenticated using (bucket_id = 'clips');
drop policy if exists s_clips_w on storage.objects;
create policy s_clips_w on storage.objects for all to authenticated using (bucket_id = 'clips' and public.is_owner())
  with check (bucket_id = 'clips' and public.is_owner());

-- 5. The owner ------------------------------------------------------------------------------------
insert into public.members(email, full_name, code, roles, paperwork_ok)
  values ('nathnaelit@gmail.com', 'Nathnael Haile', 'O-01',
          '{owner,voice,reader,translator,checker,geez,listener}', true)
  on conflict (email) do update set roles = excluded.roles, paperwork_ok = true, active = true;

insert into public.assignments(email, set_name) values ('nathnaelit@gmail.com', 'voice-owner-v1') on conflict do nothing;

-- 6. Quality checks on recordings (added 2026-12-29) -----------------------------------------------
alter table public.takes add column if not exists snr_db real;            -- voice level vs background, dB (device check)
alter table public.takes add column if not exists clip_pct real;          -- % of samples at full scale (device check)
alter table public.takes add column if not exists sec_per_char real;      -- seconds per Ge'ez letter (device check)
alter table public.takes add column if not exists qc_flags text[] not null default '{}';
alter table public.takes add column if not exists asr_cer real;           -- speech-recognition word check (Mac sync script)
alter table public.takes add column if not exists asr_text text;
alter table public.takes add column if not exists client_id text;         -- device id of the take, so retried uploads never duplicate

-- 7. Server-side key (Mac backup/sync, engine/studio/studio_sync.py). Never used in browsers.
grant usage on schema public to service_role;
grant select, insert, update, delete on public.members, public.items, public.assignments, public.takes,
  public.answers, public.consents, public.rates to service_role;
grant usage, select on all sequences in schema public to service_role;
grant execute on all functions in schema public to service_role;
