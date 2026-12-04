create table kili_private.coin_packs (
 slot smallint primary key check (slot between 1 and 7),
 price numeric check(price>0),
 coins integer check(coins>0),
 product_id text unique check(length(trim(product_id))>0)
);
insert into kili_private.coin_packs(slot) select generate_series(1,7);
create table kili_private.coin_deliveries (
 environment text check(environment in ('Production','Sandbox')),
 transaction_id text not null,
 actor uuid not null, product_id text not null, coins integer not null,
 created_at timestamptz not null default now(), primary key(environment,transaction_id)
);
alter table kili_private.coin_packs enable row level security;
alter table kili_private.coin_deliveries enable row level security;
revoke all on kili_private.coin_packs,kili_private.coin_deliveries from public,anon,authenticated;
create function public.kili_coin_offers() returns table("productID" text,coins integer)
language sql stable security definer set search_path='' as $$
 select p.product_id,p.coins from kili_private.coin_packs p
 where p.price is not null and p.product_id is not null and p.coins is not null order by p.slot
$$;
create function public.kili_credit_purchase(p_env text,p_tx text,p_actor uuid,p_product text)
returns void language plpgsql security definer set search_path='' as $$
declare
 quantity integer;
 previous kili_private.coin_deliveries%rowtype;
begin
 if exists(select 1 from kili_private.account_deletions where actor=p_actor) then raise exception 'Account deletion is in progress.'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_env || '/' || p_tx, 0));
 select * into previous from kili_private.coin_deliveries where environment=p_env and transaction_id=p_tx;
 if found then
  if previous.actor<>p_actor or previous.product_id<>p_product then raise exception 'Purchase does not match this account.'; end if;
  return;
 end if;
 select coins into strict quantity from kili_private.coin_packs where product_id=p_product and coins is not null and price is not null;
 update public.wallets set coins=coins+quantity where actor=p_actor;
 if not found then raise exception 'Wallet unavailable.'; end if;
 insert into kili_private.coin_deliveries(environment,transaction_id,actor,product_id,coins)
 values(p_env,p_tx,p_actor,p_product,quantity);
end $$;
revoke all on function public.kili_coin_offers(),public.kili_credit_purchase(text,text,uuid,text) from public,anon,authenticated;
grant execute on function public.kili_coin_offers(),public.kili_credit_purchase(text,text,uuid,text) to service_role;
