alter table public.wallets add column ai_pass_until timestamptz;

create function public.kili_time_plans()
returns table (coins integer, seconds integer, kind text)
language sql immutable set search_path = '' as $$
  values (50,1800,'metered'), (80,3600,'metered'), (100,5400,'metered'), (200,86400,'dayPass');
$$;
revoke all on function public.kili_time_plans() from public, anon, authenticated;
grant execute on function public.kili_time_plans() to service_role;

create or replace function public.kili_time_offer() returns jsonb
language sql stable security definer set search_path = '' as $$
  select to_jsonb(p) from public.kili_time_plans() p order by coins limit 1;
$$;

create or replace function public.kili_assistant_clock(p_actor uuid, p_session uuid, p_action text)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  w public.wallets%rowtype;
  lease kili_private.assistant_sessions%rowtype;
  stamp timestamptz;
  settled timestamptz;
  elapsed integer;
  debit integer;
  remaining integer;
begin
  if exists(select 1 from kili_private.account_deletions where actor=p_actor) then
    raise exception 'Account deletion is in progress.';
  end if;
  select * into strict w from public.wallets where actor=p_actor for update;
  select * into lease from kili_private.assistant_sessions where actor=p_actor for update;
  stamp := clock_timestamp();
  remaining := w.seconds + greatest(0,ceil(extract(epoch from w.ai_pass_until-stamp))::integer);
  if p_action='start' then
    if remaining<=0 then raise exception 'There is no assistant time left.'; end if;
    if lease.last_active >= stamp-interval '30 seconds' then
      if lease.session_id<>p_session then raise exception 'Another assistant conversation is active.'; end if;
      return remaining;
    end if;
    insert into public.consents(actor,revision) values(p_actor,'assistant-openai-1') on conflict do nothing;
    insert into kili_private.assistant_sessions(actor,session_id,last_active) values(p_actor,p_session,stamp)
      on conflict(actor) do update set session_id=excluded.session_id,last_active=excluded.last_active;
    return remaining;
  end if;
  if p_action not in ('tick','check','stop') then raise exception 'Unknown assistant action.'; end if;
  if lease.session_id is distinct from p_session then
    if p_action='stop' then return remaining; end if;
    raise exception 'Reopen the assistant to start a conversation.';
  end if;
  elapsed := greatest(0,floor(extract(epoch from stamp-lease.last_active))::integer);
  settled := lease.last_active + make_interval(secs=>elapsed);
  if elapsed>30 then
    if p_action='check' then raise exception 'Resume the assistant to send a message.'; end if;
    settled := stamp;
  else
    debit := greatest(0, floor(extract(epoch from settled-greatest(lease.last_active,w.ai_pass_until)))::integer);
    if debit>0 then
      update public.wallets set seconds=greatest(0,seconds-debit) where actor=p_actor returning seconds into w.seconds;
      remaining := w.seconds + greatest(0,ceil(extract(epoch from w.ai_pass_until-stamp))::integer);
    end if;
  end if;
  if p_action='stop' or remaining=0 then
    delete from kili_private.assistant_sessions where actor=p_actor;
  else
    update kili_private.assistant_sessions set last_active=settled where actor=p_actor;
  end if;
  return remaining;
end $$;

create or replace function public.kili_exchange_time(p_actor uuid,p_request uuid,p_coins integer,p_seconds integer)
returns boolean language plpgsql security definer set search_path='' as $$
declare
  w public.wallets%rowtype;
  previous kili_private.assistant_exchanges%rowtype;
  plan_kind text;
  lease_id uuid;
begin
  if exists(select 1 from kili_private.account_deletions where actor=p_actor) then
    raise exception 'Account deletion is in progress.';
  end if;
  select * into strict w from public.wallets where actor=p_actor for update;
  select * into previous from kili_private.assistant_exchanges where actor=p_actor and request_id=p_request;
  if found then
    if previous.coins is distinct from p_coins or previous.seconds is distinct from p_seconds then
      raise exception 'The selected offer has changed.';
    end if;
    return true;
  end if;
  select kind into plan_kind from public.kili_time_plans() where coins=p_coins and seconds=p_seconds;
  if not found then raise exception 'This time offer is no longer available.'; end if;
  if w.coins<p_coins then raise exception 'You need more coins for this time offer.'; end if;
  if plan_kind='dayPass' then
    select session_id into lease_id from kili_private.assistant_sessions where actor=p_actor;
    if found then perform public.kili_assistant_clock(p_actor,lease_id,'tick'); end if;
    update public.wallets set coins=coins-p_coins,
      ai_pass_until=greatest(clock_timestamp(),ai_pass_until)+interval '24 hours' where actor=p_actor;
  else
    update public.wallets set coins=coins-p_coins,seconds=seconds+p_seconds where actor=p_actor;
  end if;
  insert into kili_private.assistant_exchanges(actor,request_id,coins,seconds) values(p_actor,p_request,p_coins,p_seconds);
  return true;
end $$;
