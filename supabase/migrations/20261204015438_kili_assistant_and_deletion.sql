create table kili_private.assistant_sessions (
  actor uuid primary key references public.profiles(id) on delete cascade,
  session_id uuid not null,
  last_active timestamptz not null default clock_timestamp()
);
create table kili_private.assistant_turns (
  actor uuid references public.profiles(id) on delete cascade,
  request_id uuid not null,
  fingerprint text not null,
  reply text,
  created_at timestamptz not null default now(),
  primary key (actor, request_id)
);
alter table kili_private.assistant_sessions enable row level security;
alter table kili_private.assistant_turns enable row level security;
revoke all on kili_private.assistant_sessions, kili_private.assistant_turns from anon, authenticated, public;

create table kili_private.account_deletions (
  actor uuid primary key,
  requested_at timestamptz not null default now()
);
alter table kili_private.account_deletions enable row level security;
revoke all on kili_private.account_deletions from anon, authenticated, public;

create function kili_private.account_available() returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is null or (
    exists(select 1 from auth.users u where u.id=auth.uid())
    and not exists(select 1 from kili_private.account_deletions d where d.actor=auth.uid())
  )
$$;
revoke all on function kili_private.account_available() from public;
grant execute on function kili_private.account_available() to anon,authenticated;

do $$ declare tab text; begin
  foreach tab in array array['profiles','videos','follows','blocks','requests','likes','bookmarks','comments','messages','reports','consents','wallets','calls'] loop
    execute format('create policy active_account on public.%I as restrictive for all to authenticated using ((select kili_private.account_available())) with check ((select kili_private.account_available()))', tab);
  end loop;
end $$;
create policy active_kili_media on storage.objects as restrictive to authenticated
using (bucket_id <> 'kili-media' or (select kili_private.account_available()))
with check (bucket_id <> 'kili-media' or (select kili_private.account_available()));

create function public.kili_assistant_clock(p_actor uuid, p_session uuid, p_action text)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  current_session kili_private.assistant_sessions%rowtype;
  remaining integer;
  stamp timestamptz := clock_timestamp();
  elapsed integer;
begin
  if exists(select 1 from kili_private.account_deletions where actor=p_actor) then
    raise exception 'Account deletion is in progress.';
  end if;
  select seconds into strict remaining from public.wallets where actor=p_actor for update;
  select * into current_session from kili_private.assistant_sessions where actor=p_actor for update;
  if p_action='start' then
    if remaining<=0 then raise exception 'There is no assistant time left.'; end if;
    if current_session.actor is not null and current_session.session_id<>p_session
       and stamp-current_session.last_active <= interval '30 seconds' then
      raise exception 'Another assistant conversation is active.';
    end if;
    insert into public.consents(actor,revision) values(p_actor,'assistant-openai-1') on conflict do nothing;
    if current_session.session_id=p_session and stamp-current_session.last_active <= interval '30 seconds' then return remaining; end if;
    insert into kili_private.assistant_sessions(actor,session_id,last_active) values(p_actor,p_session,stamp)
      on conflict(actor) do update set session_id=excluded.session_id,last_active=excluded.last_active;
    return remaining;
  end if;
  if p_action not in ('tick','stop','check') then raise exception 'Unknown assistant action.'; end if;
  if current_session.session_id is distinct from p_session then
    if p_action='stop' then return remaining; end if;
    raise exception 'Reopen the assistant to start a conversation.';
  end if;
  elapsed := floor(extract(epoch from stamp-current_session.last_active))::integer;
  if elapsed > 30 then
    if p_action='check' then raise exception 'Resume the assistant to send a message.'; end if;
    elapsed:=0;
  end if;
  if p_action<>'check' then
    remaining := greatest(0,remaining-greatest(0,elapsed));
    update public.wallets set seconds=remaining where actor=p_actor;
    if p_action='stop' or remaining=0 then
      delete from kili_private.assistant_sessions where actor=p_actor;
    else
      update kili_private.assistant_sessions set last_active=case when elapsed=0 and stamp-current_session.last_active>interval '30 seconds' then stamp else last_active+make_interval(secs=>elapsed) end where actor=p_actor;
    end if;
  end if;
  return remaining;
end $$;

create function public.kili_assistant_turn(p_actor uuid,p_request uuid,p_fingerprint text,p_reply text default null,p_release boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  existing kili_private.assistant_turns%rowtype;
  created boolean;
begin
  if exists(select 1 from kili_private.account_deletions where actor=p_actor) then raise exception 'Account deletion is in progress.'; end if;
  perform 1 from public.wallets where actor=p_actor for update;
  if p_reply is null and not p_release then
    delete from kili_private.assistant_turns where actor=p_actor and reply is null and created_at<clock_timestamp()-interval '2 minutes';
    if exists(select 1 from kili_private.assistant_turns where actor=p_actor and request_id<>p_request and reply is null) then
      raise exception 'Wait for your previous message to finish.';
    end if;
    insert into kili_private.assistant_turns(actor,request_id,fingerprint) values(p_actor,p_request,p_fingerprint)
      on conflict do nothing;
    created := found;
  end if;
  select * into strict existing from kili_private.assistant_turns where actor=p_actor and request_id=p_request for update;
  if existing.fingerprint<>p_fingerprint then raise exception 'Send this message again as a new message.'; end if;
  if p_release and existing.reply is null then
    delete from kili_private.assistant_turns where actor=p_actor and request_id=p_request;
  elsif p_reply is not null and existing.reply is null then
    update kili_private.assistant_turns set reply=p_reply where actor=p_actor and request_id=p_request;
  end if;
  return jsonb_build_object('created',coalesce(created,false),'reply',coalesce(existing.reply,p_reply));
end $$;

create function public.kili_begin_deletion(p_actor uuid) returns void
language sql security definer set search_path='' as $$
  insert into kili_private.account_deletions(actor) select p_actor
  where exists(select 1 from auth.users where id=p_actor) on conflict do nothing
$$;
create function public.kili_deletion_files(p_actor uuid) returns table(path text)
language sql stable security definer set search_path='' as $$
  select o.name from storage.objects o
  where o.bucket_id='kili-media' and (storage.foldername(o.name))[1]=p_actor::text
  and exists(select 1 from kili_private.account_deletions where actor=p_actor)
  order by o.name limit 100
$$;
create function public.kili_finish_deletion(p_actor uuid) returns void
language sql security definer set search_path='' as $$
  delete from kili_private.account_deletions where actor=p_actor and not exists(select 1 from auth.users where id=p_actor)
$$;
revoke all on function public.kili_assistant_clock(uuid,uuid,text), public.kili_assistant_turn(uuid,uuid,text,text,boolean),
  public.kili_begin_deletion(uuid), public.kili_deletion_files(uuid), public.kili_finish_deletion(uuid) from public,anon,authenticated;
grant execute on function public.kili_assistant_clock(uuid,uuid,text), public.kili_assistant_turn(uuid,uuid,text,text,boolean),
  public.kili_begin_deletion(uuid), public.kili_deletion_files(uuid), public.kili_finish_deletion(uuid) to service_role;
