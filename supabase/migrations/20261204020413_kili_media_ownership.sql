create function kili_private.profile_visible(target uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select not exists(select 1 from public.blocks where actor=target and person=auth.uid())
 or exists(select 1 from public.blocks where actor=auth.uid() and person=target)
$$;
revoke all on function kili_private.profile_visible(uuid) from public;
grant execute on function kili_private.profile_visible(uuid) to anon,authenticated;
alter policy profile_read on public.profiles using(kili_private.profile_visible(id));

create function kili_private.upload_complete(owner_id uuid, clip_id uuid, movie text, poster text)
returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid()=owner_id
 and movie in (owner_id::text || '/' || clip_id::text || '.mp4',owner_id::text || '/' || clip_id::text || '.mov')
 and poster=owner_id::text || '/' || clip_id::text || '.jpg'
 and exists(select 1 from storage.objects where bucket_id='kili-media' and name=movie
    and metadata->>'mimetype' in ('video/mp4','video/quicktime') and (metadata->>'size')::bigint>0)
 and exists(select 1 from storage.objects where bucket_id='kili-media' and name=poster
    and metadata->>'mimetype'='image/jpeg' and (metadata->>'size')::bigint>0)
$$;
revoke all on function kili_private.upload_complete(uuid,uuid,text,text) from public;
grant execute on function kili_private.upload_complete(uuid,uuid,text,text) to authenticated;
alter policy video_post on public.videos with check(author=(select auth.uid()) and bundle is null
 and kili_private.upload_complete(author,id,media,cover));

create or replace function kili_private.on_signup() returns trigger language plpgsql security definer set search_path='' as $$
begin
 insert into public.profiles(id,account_id,name) values(new.id,new.id,'Member ' || upper(left(new.id::text,6)));
 insert into public.wallets(actor) values(new.id);
 if new.raw_user_meta_data->>'kili_terms'='kili-2f8eb7c243ff15e3' then
   insert into public.consents(actor,revision) values(new.id,'kili-2f8eb7c243ff15e3');
 end if;
 return new;
end $$;

