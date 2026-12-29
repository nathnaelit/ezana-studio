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
