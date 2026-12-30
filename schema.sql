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

-- 8. Customer translation orders from getezana.com (Ezana Solutions LLC).
-- Public (anon) can ONLY add an order and upload its files. Only the owner can read, change or delete.
-- Customer documents are never used for training and are not copied by studio_sync.py.
create table if not exists public.orders (
  id uuid primary key,
  created_at timestamptz not null default now(),
  name text not null check (char_length(name) between 1 and 120),
  email text not null check (char_length(email) <= 200 and email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  phone text check (char_length(phone) <= 40),
  service text not null check (char_length(service) <= 80),
  direction text check (char_length(direction) <= 40),
  used_for text check (char_length(used_for) <= 60),
  docs text check (char_length(docs) <= 1000),
  qty text check (char_length(qty) <= 60),
  needed_by date,
  rush boolean not null default false,
  note text check (char_length(note) <= 1000),
  files jsonb not null default '[]' check (jsonb_typeof(files) = 'array' and jsonb_array_length(files) <= 10),
  estimate numeric check (estimate >= 0 and estimate < 100000),
  consent boolean not null check (consent),
  status text not null default 'new' check (status in ('new','quoted','paid','in progress','delivered','cancelled')),
  quote numeric,
  owner_note text,
  files_deleted_at timestamptz,
  source text not null default 'getezana.com'
);
alter table public.orders enable row level security;
revoke all on public.orders from anon, authenticated;
grant insert on public.orders to anon;
grant select, update, delete on public.orders to authenticated;
grant select, insert, update, delete on public.orders to service_role;
drop policy if exists o_new on public.orders;
create policy o_new on public.orders for insert to anon
  with check (status = 'new' and quote is null and owner_note is null and files_deleted_at is null and source = 'getezana.com');
drop policy if exists o_owner on public.orders;
create policy o_owner on public.orders for all to authenticated using (is_owner()) with check (is_owner());

-- Simple flood guard: at most 30 new orders a minute overall and 5 an hour per email.
create or replace function public.orders_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from orders where created_at > now() - interval '1 minute') >= 30 then
    raise exception 'Too many orders right now. Please try again in a few minutes.'; end if;
  if (select count(*) from orders where lower(email) = lower(new.email) and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'Too many orders from this email. Please email hello@ezanatech.com.'; end if;
  new.created_at := now();
  return new;
end $$;
drop trigger if exists orders_guard on public.orders;
create trigger orders_guard before insert on public.orders for each row execute function public.orders_guard();

-- Private bucket: 15 MB per file, documents and photos only.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('orders', 'orders', false, 15728640,
  array['application/pdf','image/jpeg','image/png','image/heic','image/heif','image/webp'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;
drop policy if exists orders_upload on storage.objects;
create policy orders_upload on storage.objects for insert to anon
  with check (bucket_id = 'orders'
    and (storage.foldername(name))[1] ~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
    and array_length(storage.foldername(name), 1) = 1);
drop policy if exists orders_owner on storage.objects;
create policy orders_owner on storage.objects for all to authenticated
  using (bucket_id = 'orders' and is_owner()) with check (bucket_id = 'orders' and is_owner());

select 'orders ready' as result, (select count(*) from public.orders) as orders,
  (select public from storage.buckets where id = 'orders') as bucket_public;
-- 9. Order dates for the document-deletion promise (privacy policy: 90 days after delivery; 30 days if the order doesn't go ahead).
alter table public.orders add column if not exists delivered_at timestamptz;
alter table public.orders add column if not exists closed_at timestamptz;
create or replace function public.orders_dates() returns trigger language plpgsql as $$
begin
  if new.status is distinct from old.status then
    if new.status = 'delivered' and new.delivered_at is null then new.delivered_at := now(); end if;
    if new.status in ('delivered','cancelled') then new.closed_at := coalesce(new.closed_at, now());
    else new.closed_at := null; end if;
  end if;
  return new;
end $$;
drop trigger if exists orders_dates on public.orders;
create trigger orders_dates before update on public.orders for each row execute function public.orders_dates();
select 'retention ready' as result, count(*) as orders from public.orders;

-- 10. Pay in birr + review dates (2026-12-29) ---------------------------------------------------
-- Monthly pay on "My work" counts accepted items by the month they were accepted (reviewed_at).
alter table public.takes   add column if not exists reviewed_at timestamptz;
alter table public.answers add column if not exists reviewed_at timestamptz;
update public.takes   set reviewed_at = updated_at where status in ('ok','redo','rejected') and reviewed_at is null;
update public.answers set reviewed_at = updated_at where status in ('ok','redo','rejected') and reviewed_at is null;
-- Ethiopia rates (birr): 12 per accepted translation, 4 per check, 250 per 300 read sentences.
update public.rates set etb = 12            where kind = 'translate';
update public.rates set etb = 4             where kind in ('check','pair');
update public.rates set etb = 250.0 / 300   where kind = 'read';

-- 11. Quality and anti-AI checks (2026-12-30) -------------------------------------------------------
-- answers.flags: set only by the owner or the Mac's nightly checks (service key), e.g.
--   {"mt_sim":0.91,"mt_engine":"google","trap_hit":true,"gold":0.22,"ai_suspect":true,"cleared":true}
alter table public.answers add column if not exists flags jsonb not null default '{}'::jsonb;
-- members.export_ok: the owner clears a contributor's work for datasets once they have passed a few rounds of checks.
alter table public.members add column if not exists export_ok boolean not null default false;

-- Contributors can write their own answers but never their flags or review date.
create or replace function public.guard_review_fields() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if coalesce(auth.role(), '') in ('authenticated', 'anon') and not is_owner() then
    if tg_op = 'INSERT' then
      new.reviewed_at := null;
      if tg_table_name = 'answers' then new.flags := '{}'::jsonb; end if;
    else
      new.reviewed_at := old.reviewed_at;
      if tg_table_name = 'answers' then new.flags := old.flags; end if;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists guard_review_fields on public.answers;
create trigger guard_review_fields before insert or update on public.answers for each row execute function public.guard_review_fields();
drop trigger if exists guard_review_fields on public.takes;
create trigger guard_review_fields before insert or update on public.takes for each row execute function public.guard_review_fields();

-- Known-answer and trap sentences: hidden from contributors (owner and the Mac's service key only).
create table if not exists public.gold (
  item_id     text primary key references public.items(id) on delete cascade,
  kind        text not null check (kind in ('gold', 'trap')),
  reference   text not null default '',      -- a good human translation (gold)
  mt_typical  text not null default '',      -- the wrong, machine-style translation (trap)
  note        text not null default '',
  created_at  timestamptz not null default now()
);
alter table public.gold enable row level security;
drop policy if exists g_own on public.gold; create policy g_own on public.gold for all using (is_owner()) with check (is_owner());
grant select, insert, update, delete on public.gold to authenticated, service_role;
revoke all on public.gold from anon;

-- 12. Pay levels and checker rules (2026-12-30) -------------------------------------------------------
-- Level 1 Starter; Level 2 after 200 accepted translations at 90%+ accepted; Level 3 after 1,000 at 95%+.
-- The owner promotes people on the Team page (members are owner-only, so nobody can raise their own level).
alter table public.members add column if not exists pay_level smallint not null default 1;
do $$ begin
  alter table public.members add constraint members_pay_level check (pay_level between 1 and 3);
exception when duplicate_object then null; end $$;

-- Higher-level rates. Empty means "same as level 1".
alter table public.rates add column if not exists usd_l2 numeric;
alter table public.rates add column if not exists etb_l2 numeric;
alter table public.rates add column if not exists usd_l3 numeric;
alter table public.rates add column if not exists etb_l3 numeric;
update public.rates set etb = 12, etb_l2 = 15, etb_l3 = 18 where kind = 'translate';
update public.rates set etb = 4,  etb_l2 = 5,  etb_l3 = 6  where kind in ('check','pair');
-- Reading: 300 birr per 300-sentence set at every level.
update public.rates set unit = 'accepted sentence (300 = $15 / 300 birr)', etb = 1, etb_l2 = 1, etb_l3 = 1 where kind = 'read';

-- Checkers must be level 2 or higher.
create or replace function public.guard_member_level() returns trigger language plpgsql set search_path = public as $$
begin
  if 'checker' = any(new.roles) and not 'owner' = any(new.roles) and new.pay_level < 2 then
    raise exception 'The checker role needs pay level 2 or higher (Team page: raise the level first).';
  end if;
  return new;
end $$;
drop trigger if exists guard_member_level on public.members;
create trigger guard_member_level before insert or update on public.members for each row execute function public.guard_member_level();

-- Nobody checks their own translation: check/pair items carry the translator's code in payload.by_code.
create or replace function public.guard_own_check() returns trigger language plpgsql security definer set search_path = public as $$
declare k text; bc text; mine text;
begin
  select i.kind, i.payload->>'by_code' into k, bc from items i where i.id = new.item_id;
  if k in ('check','pair') and coalesce(bc, '') <> '' then
    select code into mine from members where email = new.email;
    if mine is not null and lower(mine) = lower(bc) then
      raise exception 'You cannot check your own translation.';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists guard_own_check on public.answers;
create trigger guard_own_check before insert or update on public.answers for each row execute function public.guard_own_check();
