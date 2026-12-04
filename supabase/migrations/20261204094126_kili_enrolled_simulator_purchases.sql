create table kili_private.wallet_simulators (
    actor uuid primary key references auth.users(id) on delete cascade,
    public_key text not null check (public_key ~ '^B[A-Za-z0-9+/]{86}=$')
);
alter table kili_private.wallet_simulators enable row level security;
revoke all on kili_private.wallet_simulators from public, anon, authenticated;

create function public.kili_wallet_simulator_enabled(p_actor uuid, p_key text)
returns boolean language sql stable security definer set search_path = '' as $$
    select exists (select 1 from kili_private.wallet_simulators where actor = p_actor and public_key = p_key)
$$;

alter table kili_private.coin_deliveries drop constraint coin_deliveries_environment_check,
    add constraint coin_deliveries_environment_check check (environment in ('Production', 'Sandbox', 'Xcode'));

create function public.kili_credit_simulator_purchase(p_actor uuid, p_key text, p_tx text, p_ms bigint, p_product text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
    if p_tx is null or p_tx !~ '^(0|[1-9][0-9]{0,19})$' or p_ms is null or p_ms <= 0
        or p_ms > extract(epoch from now() + interval '5 minutes') * 1000 then
        raise exception 'Invalid purchase.';
    end if;
    perform 1 from kili_private.wallet_simulators where actor = p_actor and public_key = p_key for share;
    if not found then raise exception 'This account and device are not enrolled.'; end if;
    return public.kili_credit_purchase('Xcode', p_actor::text || '/' || p_tx || '/' || p_ms::text, p_actor, p_product);
end
$$;

revoke all on function public.kili_wallet_simulator_enabled(uuid,text),
    public.kili_credit_simulator_purchase(uuid,text,text,bigint,text) from public, anon, authenticated;
grant execute on function public.kili_wallet_simulator_enabled(uuid,text),
    public.kili_credit_simulator_purchase(uuid,text,text,bigint,text) to service_role;
