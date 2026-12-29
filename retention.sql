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
