create schema if not exists kili_private;
revoke all on schema kili_private from public;
grant usage on schema kili_private to anon, authenticated;

create table public.profiles (
 id uuid primary key, account_id uuid unique references auth.users on delete cascade,
 name text not null check (length(trim(name)) between 1 and 65),
 bio text not null default '' check (length(bio)<=500), avatar text,
 editorial boolean not null default false, created_at timestamptz not null default now(),
 check ((editorial and account_id is null) or (not editorial and account_id = id and account_id is not null)),
 check (avatar is null or split_part(avatar,'/',1)=id::text)
);
create table public.videos (
 id uuid primary key, author uuid not null references public.profiles on delete cascade,
 caption text not null check(length(caption)<=3000), category text not null check(category in ('Lifestyle','Inspiration','Wellness')),
 bundle text, media text, cover text, shareable boolean not null, created_at timestamptz not null default now(),
 check ((bundle is not null and media is null) or (bundle is null and media is not null and split_part(media,'/',1)=author::text)),
 check (cover is null or split_part(cover,'/',1)=author::text)
);
create table public.follows (
 actor uuid references public.profiles on delete cascade, person uuid references public.profiles on delete cascade,
 primary key(actor,person), check(actor<>person)
);
create table public.blocks (like public.follows including all);
alter table public.blocks add foreign key(actor) references public.profiles on delete cascade, add foreign key(person) references public.profiles on delete cascade;
create table public.requests (like public.follows including all);
alter table public.requests add foreign key(actor) references public.profiles on delete cascade, add foreign key(person) references public.profiles on delete cascade;
create table public.likes (actor uuid references public.profiles on delete cascade, video uuid references public.videos on delete cascade, primary key(actor,video));
create table public.bookmarks (like public.likes including all);
alter table public.bookmarks add foreign key(actor) references public.profiles on delete cascade, add foreign key(video) references public.videos on delete cascade;
create table public.comments (
 id uuid primary key, actor uuid not null references public.profiles on delete cascade, video uuid not null references public.videos on delete cascade,
 body text not null check(length(trim(body)) between 1 and 2000), created_at timestamptz not null default now()
);
create table public.messages (
 id uuid primary key, actor uuid not null references public.profiles on delete cascade, person uuid not null references public.profiles on delete cascade,
 body text not null default '' check(length(body)<=4000), video uuid references public.videos on delete set null,
 created_at timestamptz not null default now(), read_at timestamptz, check(actor<>person)
);
create table public.reports (
 id uuid primary key, actor uuid not null references public.profiles on delete cascade, subject uuid not null,
 kind text not null check(kind in ('Video','Profile','Comment','Message')), reason text not null check(length(trim(reason)) between 1 and 1000),
 created_at timestamptz not null default now(), unique(actor,subject,kind)
);
create table public.consents (actor uuid references public.profiles on delete cascade, revision text not null, created_at timestamptz not null default now(), primary key(actor,revision));
create table public.wallets (actor uuid primary key references public.profiles on delete cascade, coins bigint not null default 0 check(coins>=0), seconds integer not null default 0 check(seconds>=0));
create table public.calls (
 id uuid primary key, actor uuid not null references public.profiles on delete cascade, person uuid not null references public.profiles on delete cascade,
 offer text not null check(length(offer) between 1 and 200000), answer text, ended boolean not null default false,
 created_at timestamptz not null default now(), check(actor<>person)
);

create index videos_recent on public.videos(created_at desc);
create index videos_author on public.videos(author);
create index messages_recipient on public.messages(person,created_at desc);
create index messages_sender on public.messages(actor,created_at desc);
create index comments_video on public.comments(video);
create index follows_recipient on public.follows(person);
create index calls_recipient on public.calls(person,created_at desc);

create function kili_private.blocked(a uuid,b uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.blocks where (actor=a and person=b) or (actor=b and person=a))
$$;
create function kili_private.friends(a uuid,b uuid) returns boolean language sql stable security definer set search_path='' as $$
 select not kili_private.blocked(a,b) and exists(select 1 from public.follows where actor=a and person=b)
 and exists(select 1 from public.follows where actor=b and person=a)
$$;
create function kili_private.on_signup() returns trigger language plpgsql security definer set search_path='' as $$
begin
 insert into public.profiles(id,account_id,name) values(new.id,new.id,'Member ' || upper(left(new.id::text,6)));
 insert into public.wallets(actor) values(new.id);
 return new;
end $$;
create trigger create_kili_account after insert on auth.users for each row execute function kili_private.on_signup();
create function kili_private.on_block() returns trigger language plpgsql security definer set search_path='' as $$
begin
 delete from public.follows where (actor=new.actor and person=new.person) or (actor=new.person and person=new.actor);
 delete from public.requests where (actor=new.actor and person=new.person) or (actor=new.person and person=new.actor);
 update public.calls set ended=true where not ended and ((actor=new.actor and person=new.person) or (actor=new.person and person=new.actor));
 return new;
end $$;
create trigger separate_accounts after insert on public.blocks for each row execute function kili_private.on_block();
create function kili_private.on_follow() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if kili_private.friends(new.actor,new.person) then
 delete from public.requests where (actor=new.actor and person=new.person) or (actor=new.person and person=new.actor);
 end if;
 return new;
end $$;
create trigger resolve_requests after insert on public.follows for each row execute function kili_private.on_follow();

do $$ declare t text; begin
 foreach t in array array['profiles','videos','follows','blocks','requests','likes','bookmarks','comments','messages','reports','consents','wallets','calls'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on table public.%I from public, anon, authenticated',t);
 end loop;
end $$;
grant select on public.profiles,public.videos,public.comments,public.likes,public.follows to anon,authenticated;
grant select on public.blocks,public.requests,public.bookmarks,public.messages,public.reports,public.consents,public.wallets,public.calls to authenticated;
grant update(name,bio,avatar) on public.profiles to authenticated;
grant insert(id,author,caption,category,media,cover,shareable),delete on public.videos to authenticated;
grant insert,delete on public.follows,public.blocks,public.requests,public.likes,public.bookmarks to authenticated;
grant insert(id,actor,video,body), delete on public.comments to authenticated;
grant insert(id,actor,person,body,video),update(read_at) on public.messages to authenticated;
grant insert(id,actor,kind,subject,reason) on public.reports to authenticated;
grant insert(actor,revision) on public.consents to authenticated;
grant insert(id,actor,person,offer),update(answer,ended) on public.calls to authenticated;

-- Keep blocked names available to their owner in the unblock list. Content and contact use independent policies.
create policy profile_read on public.profiles for select using(true);
create policy profile_write on public.profiles for update to authenticated using(id=(select auth.uid())) with check(id=(select auth.uid()));
create policy video_read on public.videos for select using(not kili_private.blocked((select auth.uid()),author));
create policy video_post on public.videos for insert to authenticated with check(author=(select auth.uid()) and media like author::text || '/%' and bundle is null);
create policy video_remove on public.videos for delete to authenticated using(author=(select auth.uid()));
create policy following_read on public.follows for select using(not kili_private.blocked((select auth.uid()),actor) and not kili_private.blocked((select auth.uid()),person));
create policy following_add on public.follows for insert to authenticated with check(actor=(select auth.uid()) and not kili_private.blocked(actor,person));
create policy following_remove on public.follows for delete to authenticated using(actor=(select auth.uid()));
create policy blocks_owner on public.blocks to authenticated using(actor=(select auth.uid())) with check(actor=(select auth.uid()));
create policy requests_read on public.requests for select to authenticated using((select auth.uid()) in (actor,person));
create policy requests_add on public.requests for insert to authenticated with check(actor=(select auth.uid()) and not kili_private.blocked(actor,person) and exists(select 1 from public.follows f where f.actor=requests.actor and f.person=requests.person) and not kili_private.friends(actor,person));
create policy requests_remove on public.requests for delete to authenticated using((select auth.uid()) in (actor,person));
create policy likes_read on public.likes for select using(exists(select 1 from public.videos v where v.id=video) and not kili_private.blocked((select auth.uid()),actor));
create policy likes_add on public.likes for insert to authenticated with check(actor=(select auth.uid()) and exists(select 1 from public.videos v where v.id=video));
create policy likes_remove on public.likes for delete to authenticated using(actor=(select auth.uid()));
create policy saves_owner on public.bookmarks to authenticated using(actor=(select auth.uid())) with check(actor=(select auth.uid()) and exists(select 1 from public.videos v where v.id=video));
create policy comments_read on public.comments for select using(exists(select 1 from public.videos v where v.id=video) and not kili_private.blocked((select auth.uid()),actor));
create policy comments_add on public.comments for insert to authenticated with check(actor=(select auth.uid()) and exists(select 1 from public.videos v where v.id=video));
create policy comments_remove on public.comments for delete to authenticated using(actor=(select auth.uid()));
create policy message_read on public.messages for select to authenticated using((select auth.uid()) in (actor,person) and not kili_private.blocked(actor,person));
create policy message_send on public.messages for insert to authenticated with check(actor=(select auth.uid()) and kili_private.friends(actor,person) and
 ((video is null and length(trim(body))>0) or exists(select 1 from public.videos v where v.id=video and v.shareable and not kili_private.blocked(v.author,person))));
create policy message_seen on public.messages for update to authenticated using(person=(select auth.uid())) with check(person=(select auth.uid()));
create policy report_owner on public.reports to authenticated using(actor=(select auth.uid())) with check(actor=(select auth.uid()));
create policy consent_owner on public.consents to authenticated using(actor=(select auth.uid())) with check(actor=(select auth.uid()));
create policy wallet_owner on public.wallets for select to authenticated using(actor=(select auth.uid()));
create policy call_read on public.calls for select to authenticated using((select auth.uid()) in (actor,person) and not kili_private.blocked(actor,person));
create policy call_start on public.calls for insert to authenticated with check(actor=(select auth.uid()) and kili_private.friends(actor,person));
create policy call_change on public.calls for update to authenticated using((select auth.uid()) in (actor,person)) with check((select auth.uid()) in (actor,person));
create function kili_private.protect_call() returns trigger language plpgsql set search_path='' as $$
begin
 if old.ended or (new.answer is distinct from old.answer and (auth.uid()<>old.person or old.answer is not null or not kili_private.friends(old.actor,old.person))) then
 raise exception 'This call is no longer available.';
 end if;
 return new;
end $$;
create trigger check_call before update on public.calls for each row execute function kili_private.protect_call();
revoke all on all functions in schema kili_private from public,anon,authenticated;
grant execute on function kili_private.blocked(uuid,uuid),kili_private.friends(uuid,uuid) to anon,authenticated;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('kili-media','kili-media',false,104857600,array['video/mp4','video/quicktime','image/jpeg']);
create policy kili_upload on storage.objects for insert to authenticated with check(bucket_id='kili-media' and (storage.foldername(name))[1]=(select auth.uid())::text);
create policy kili_media_read on storage.objects for select to anon,authenticated using(bucket_id='kili-media' and
 ((storage.foldername(name))[1]=(select auth.uid())::text or exists(select 1 from public.videos v where v.media=name or v.cover=name)
 or exists(select 1 from public.profiles p where p.avatar=name and not kili_private.blocked((select auth.uid()),p.id))));
create policy kili_cleanup on storage.objects for delete to authenticated using(bucket_id='kili-media' and (storage.foldername(name))[1]=(select auth.uid())::text);

insert into public.profiles(id,name,bio,editorial) values('10000000-0000-4000-8000-000000000001','Kili Studio','Small ideas for everyday living.',true);
insert into public.videos(id,author,caption,category,bundle,shareable) values
('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','Arrange three stems at different heights. Leave room for the leaves.','Wellness','Stems',true),
('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','A folded linen napkin and a single spoon for a softer table.','Lifestyle','Table',true),
('20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000001','Pair muted rose with ochre and cool green.','Inspiration','Palette',true);

