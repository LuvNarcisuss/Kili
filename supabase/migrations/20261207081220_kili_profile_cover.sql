alter table public.profiles
  add column cover text,
  add constraint profile_cover_owned check (
    cover is null or (
      split_part(cover, '/', 1) = id::text
      and cover ~ '^[^/]+/profile-cover-[0-9a-f]+\.jpg$'
    )
  );

create policy kili_profile_cover_read on storage.objects
  for select to authenticated using (
    bucket_id = 'kili-media'
    and exists (
      select 1 from public.profiles p
      where p.cover = storage.objects.name
        and not kili_private.blocked((select auth.uid()), p.id)
    )
  );
