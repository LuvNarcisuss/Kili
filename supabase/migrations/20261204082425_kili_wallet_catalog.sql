insert into kili_private.coin_packs (slot, price, coins, product_id)
values
  (1,  0.99,   400, 'twxyjaczqclwasgw'),
  (2,  1.99,   800, 'gcoqeqnjzmaokmac'),
  (3,  4.99,  2450, 'nujrbxuccuscwpzb'),
  (4,  9.99,  5150, 'bjfriximrjnhojqw'),
  (5, 19.99, 10800, 'zutlayygaaaaifqw'),
  (6, 49.99, 29400, 'goeybpuxznlpucfm'),
  (7, 99.99, 63700, 'umhmrsmoicjdsypq')
on conflict (slot) do update
set price = excluded.price, coins = excluded.coins, product_id = excluded.product_id;

-- Return whether this transaction added coins. Older handlers ignore the result.
drop function public.kili_credit_purchase(text, text, uuid, text);
create function public.kili_credit_purchase(p_env text, p_tx text, p_actor uuid, p_product text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  previous kili_private.coin_deliveries%rowtype;
  quantity integer;
begin
  if exists (select 1 from kili_private.account_deletions where actor = p_actor) then
    raise exception 'Account deletion is in progress.';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_env || '/' || p_tx, 0));
  select * into previous from kili_private.coin_deliveries
    where environment = p_env and transaction_id = p_tx;
  if found then
    if previous.actor is distinct from p_actor or previous.product_id is distinct from p_product then
      raise exception 'Purchase does not match this account.';
    end if;
    return false;
  end if;

  select coins into strict quantity from kili_private.coin_packs
    where product_id = p_product and coins is not null and price is not null;
  update public.wallets set coins = coins + quantity where actor = p_actor;
  if not found then raise exception 'Wallet unavailable.'; end if;
  insert into kili_private.coin_deliveries (environment, transaction_id, actor, product_id, coins)
    values (p_env, p_tx, p_actor, p_product, quantity);
  return true;
end;
$$;

create index coin_deliveries_actor_created_at on kili_private.coin_deliveries (actor, created_at desc);
create index assistant_exchanges_actor_created_at on kili_private.assistant_exchanges (actor, created_at desc);

create function public.kili_wallet_history(p_actor uuid)
returns table (id text, coins integer, "createdAt" text)
language sql stable security definer set search_path = '' as $$
  select entry.id, entry.coins,
    to_char(entry.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
  from (
    select 'purchase:' || d.environment || ':' || d.transaction_id as id, d.coins, d.created_at
    from kili_private.coin_deliveries d where d.actor = p_actor
    union all
    select 'exchange:' || e.request_id::text, -e.coins, e.created_at
    from kili_private.assistant_exchanges e where e.actor = p_actor
  ) as entry
  where not exists (select 1 from kili_private.account_deletions where actor = p_actor)
  order by entry.created_at desc, entry.id desc
  limit 50;
$$;

revoke all on function public.kili_credit_purchase(text, text, uuid, text), public.kili_wallet_history(uuid)
  from public, anon, authenticated;
grant execute on function public.kili_credit_purchase(text, text, uuid, text), public.kili_wallet_history(uuid)
  to service_role;
