alter table public.videos add column share_count bigint not null default 0;
create function kili_private.count_forward() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.video is not null then update public.videos set share_count=share_count+1 where id=new.video; end if;
 return new;
end $$;
revoke all on function kili_private.count_forward() from public,anon,authenticated;
create trigger count_forward after insert on public.messages for each row execute function kili_private.count_forward();
create table public.support_requests(
 id uuid primary key default gen_random_uuid(), actor uuid not null references public.profiles on delete cascade,
 body text not null check(length(trim(body)) between 1 and 3000), created_at timestamptz not null default now()
);
alter table public.support_requests enable row level security;
revoke all on public.support_requests from public,anon,authenticated;
grant insert(actor,body) on public.support_requests to authenticated;
create policy submit_support on public.support_requests for insert to authenticated with check(actor=(select auth.uid()) and (select kili_private.account_available()));
alter policy kili_media_read on storage.objects using(bucket_id='kili-media' and
 ((storage.foldername(storage.objects.name))[1]=(select auth.uid())::text
 or exists(select 1 from public.videos v where v.media=storage.objects.name or v.cover=storage.objects.name)
 or exists(select 1 from public.profiles p where p.avatar=storage.objects.name and not kili_private.blocked((select auth.uid()),p.id))));
create function kili_private.end_unmatched_calls() returns trigger language plpgsql security definer set search_path='' as $$
begin
 update public.calls set ended=true where not ended and ((actor=old.actor and person=old.person) or (actor=old.person and person=old.actor));
 delete from public.requests where actor=old.actor and person=old.person;
 return old;
end $$;
revoke all on function kili_private.end_unmatched_calls() from public,anon,authenticated;
create trigger end_unmatched_calls after delete on public.follows for each row execute function kili_private.end_unmatched_calls();

