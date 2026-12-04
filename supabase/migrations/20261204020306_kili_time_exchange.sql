create table kili_private.assistant_rate (
 only_row boolean primary key default true check(only_row),
 coins integer check(coins>0),
 seconds integer check(seconds>0),
 check((coins is null) = (seconds is null))
);
insert into kili_private.assistant_rate(only_row) values(true);
create table kili_private.assistant_exchanges (
 actor uuid references public.profiles(id) on delete cascade, request_id uuid,
 coins integer not null, seconds integer not null, created_at timestamptz not null default now(),
 primary key(actor,request_id)
);
alter table kili_private.assistant_rate enable row level security;
alter table kili_private.assistant_exchanges enable row level security;
revoke all on kili_private.assistant_rate,kili_private.assistant_exchanges from public,anon,authenticated;

create function public.kili_time_offer() returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('coins',coins,'seconds',seconds) from kili_private.assistant_rate where coins is not null and seconds is not null
$$;
create function public.kili_exchange_time(p_actor uuid,p_request uuid,p_coins integer,p_seconds integer)
returns boolean language plpgsql security definer set search_path='' as $$
declare
 existing kili_private.assistant_exchanges%rowtype;
 offer kili_private.assistant_rate%rowtype;
 wallet public.wallets%rowtype;
begin
 if exists(select 1 from kili_private.account_deletions where actor=p_actor) then raise exception 'Account deletion is in progress.'; end if;
 select * into strict wallet from public.wallets where actor=p_actor for update;
 select * into existing from kili_private.assistant_exchanges where actor=p_actor and request_id=p_request;
 if found then
  if existing.coins is distinct from p_coins or existing.seconds is distinct from p_seconds then raise exception 'The selected offer has changed.'; end if;
  return true;
 end if;
 select * into strict offer from kili_private.assistant_rate where only_row for share;
 if p_coins is null or p_seconds is null or offer.coins is distinct from p_coins or offer.seconds is distinct from p_seconds then
  raise exception 'This time offer is no longer available.';
 end if;
 if wallet.coins<offer.coins then raise exception 'You need more coins for this time offer.'; end if;
 update public.wallets set coins=coins-offer.coins,seconds=seconds+offer.seconds where actor=p_actor;
 insert into kili_private.assistant_exchanges(actor,request_id,coins,seconds) values(p_actor,p_request,offer.coins,offer.seconds);
 return true;
end $$;
revoke all on function public.kili_time_offer(), public.kili_exchange_time(uuid,uuid,integer,integer) from public,anon,authenticated;
grant execute on function public.kili_time_offer(), public.kili_exchange_time(uuid,uuid,integer,integer) to service_role;
