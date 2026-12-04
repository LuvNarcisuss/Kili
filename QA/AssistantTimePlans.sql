-- Run as one transaction. All test identities and balances are rolled back.
begin;
do $check$
declare
  actor_id uuid := gen_random_uuid();
  request_id uuid := gen_random_uuid();
  lease uuid := gen_random_uuid();
  w public.wallets%rowtype;
  initial_expiry timestamptz;
  plan record;
  count_plans integer;
begin
  insert into auth.users(id) values(actor_id);
  update public.wallets set coins=1000 where actor=actor_id;
  select count(*) into count_plans from public.kili_time_plans();
  if count_plans<>4 then raise exception 'Missing plans'; end if;
  for plan in select * from public.kili_time_plans() where kind='metered' loop
    request_id := gen_random_uuid();
    perform public.kili_exchange_time(actor_id, request_id, plan.coins, plan.seconds);
    perform public.kili_exchange_time(actor_id, request_id, plan.coins, plan.seconds);
  end loop;
  select * into strict w from public.wallets where actor=actor_id;
  if (w.coins,w.seconds)<>(770,10800) then raise exception 'Incorrect metered balance'; end if;
  begin
    perform public.kili_exchange_time(actor_id, gen_random_uuid(), 1, 86400);
    raise exception 'Unexpected grant';
  exception when others then
    if sqlerrm <> 'This time offer is no longer available.' then raise; end if;
  end;
  perform public.kili_exchange_time(actor_id,gen_random_uuid(),200,86400);
  select ai_pass_until into initial_expiry from public.wallets where actor=actor_id;
  if abs(extract(epoch from initial_expiry-clock_timestamp())-86400)>2 then raise exception 'Invalid pass'; end if;
  request_id := gen_random_uuid();
  perform public.kili_exchange_time(actor_id,request_id,200,86400);
  perform public.kili_exchange_time(actor_id,request_id,200,86400);
  select * into strict w from public.wallets where actor=actor_id;
  if w.ai_pass_until<>initial_expiry+interval '24 hours' or w.coins<>370 then raise exception 'Invalid extension'; end if;
  perform public.kili_assistant_clock(actor_id,lease,'start');
  update kili_private.assistant_sessions set last_active=clock_timestamp()-interval '8 seconds' where actor=actor_id;
  perform public.kili_assistant_clock(actor_id,lease,'tick');
  select * into strict w from public.wallets where actor=actor_id;
  if w.seconds<>10800 then raise exception 'Pass consumed metered balance'; end if;
  update public.wallets set coins=0, ai_pass_until=clock_timestamp()-interval '3 seconds' where actor=actor_id;
  update kili_private.assistant_sessions set last_active=clock_timestamp()-interval '8 seconds' where actor=actor_id;
  perform public.kili_assistant_clock(actor_id,lease,'stop');
  select * into strict w from public.wallets where actor=actor_id;
  if w.seconds not between 10797 and 10798 then raise exception 'Expiry boundary incorrect'; end if;
  begin
    perform public.kili_exchange_time(actor_id,gen_random_uuid(),50,1800);
    raise exception 'Unexpected overdraft';
  exception when others then
    if sqlerrm <> 'You need more coins for this time offer.' then raise; end if;
  end;
end $check$;

rollback;
