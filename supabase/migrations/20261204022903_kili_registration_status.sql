create table kili_private.login_limits (
    bucket text primary key,
    window_start timestamptz not null,
    attempts integer not null
);
alter table kili_private.login_limits enable row level security;
create index login_limits_window on kili_private.login_limits (window_start);
revoke all on kili_private.login_limits from public, anon, authenticated;

-- Only the sign-in function can resolve an ambiguous password grant.
create function public.kili_registration_status(candidate_email text, client_address text)
returns text language plpgsql security definer set search_path = '' as $$
declare
    current_window timestamptz := date_trunc('hour', now());
    key text;
    hits integer;
begin
    delete from kili_private.login_limits where window_start < current_window - interval '1 hour';
    foreach key in array array['ip:' || coalesce(client_address, 'shared'), 'email:' || lower(candidate_email)]
    loop
        insert into kili_private.login_limits as limits (bucket, window_start, attempts)
        values (encode(sha256(convert_to(key, 'UTF8')), 'hex'), current_window, 1)
        on conflict (bucket) do update set
            attempts = case when limits.window_start = excluded.window_start then least(limits.attempts + 1, 61) else 1 end,
            window_start = excluded.window_start
        returning attempts into hits;
        if hits > (case when left(key, 3) = 'ip:' then 60 else 10 end) then
            return 'limited';
        end if;
    end loop;
    if exists (select 1 from auth.users where lower(email) = lower(candidate_email) and deleted_at is null) then
        return 'invalid_credentials';
    end if;
    return 'registration_available';
end;
$$;
revoke all on function public.kili_registration_status(text, text) from public, anon, authenticated;
grant execute on function public.kili_registration_status(text, text) to service_role;
