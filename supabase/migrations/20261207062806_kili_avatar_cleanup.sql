-- Queue immutable image paths in the same transaction that retires their profile reference.
create table kili_private.avatar_cleanup (
  path text primary key,
  actor uuid not null references auth.users(id) on delete cascade,
  eligible_at timestamptz not null
);
create index avatar_cleanup_by_actor on kili_private.avatar_cleanup(actor, eligible_at);
alter table kili_private.avatar_cleanup enable row level security;

create function public.kili_reserve_avatar() returns text
language plpgsql security definer set search_path='' as $$
declare
  owner_id uuid := auth.uid();
  new_path text := owner_id::text || '/avatars/' || gen_random_uuid()::text || '.jpg';
begin
  insert into kili_private.avatar_cleanup values (new_path, owner_id, now() + interval '1 day');
  return new_path;
end $$;

create function kili_private.track_avatar_change() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.avatar is not distinct from old.avatar then return new; end if;
  if new.avatar like new.id::text || '/avatars/%' then
    delete from kili_private.avatar_cleanup
      where path=new.avatar and actor=new.id and eligible_at > now();
    if not found then raise exception 'This profile picture upload has expired.'; end if;
  elsif exists(select 1 from kili_private.avatar_cleanup where path=new.avatar) then
    raise exception 'This profile picture was removed.';
  end if;
  if old.avatar is not null and split_part(old.avatar,'/',1)=old.id::text
     and not exists(select 1 from public.videos where cover=old.avatar or media=old.avatar) then
    insert into kili_private.avatar_cleanup values(old.avatar,old.id,now()) on conflict(path) do nothing;
  end if;
  return new;
end $$;
create trigger kili_track_avatar before update of avatar on public.profiles
for each row execute function kili_private.track_avatar_change();

create function public.kili_retired_avatars() returns table(path text)
language sql stable security definer set search_path='' as $$
  select q.path from kili_private.avatar_cleanup q
  where q.actor=auth.uid() and q.eligible_at<=now()
    and not exists(select 1 from public.profiles p where p.avatar=q.path)
    and not exists(select 1 from public.videos v where v.cover=q.path or v.media=q.path)
  order by q.eligible_at limit 100
$$;

create function public.kili_finish_avatar_cleanup(paths text[]) returns void
language sql security definer set search_path='' as $$
  delete from kili_private.avatar_cleanup q
  where q.actor=auth.uid() and q.eligible_at<=now() and q.path=any(paths)
    and not exists(select 1 from storage.objects o where o.bucket_id='kili-media' and o.name=q.path)
$$;

revoke all on function kili_private.track_avatar_change() from public, anon, authenticated;
revoke all on function public.kili_reserve_avatar(), public.kili_retired_avatars(),
  public.kili_finish_avatar_cleanup(text[]) from public, anon;
grant execute on function public.kili_reserve_avatar(), public.kili_retired_avatars(),
  public.kili_finish_avatar_cleanup(text[]) to authenticated;
