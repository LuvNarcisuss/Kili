-- Every profile belongs to the authenticated account with the same ID.
alter table public.profiles
    alter column account_id set not null,
    drop constraint profiles_account_identity,
    add constraint profiles_account_identity check (account_id = id);

-- Remove the old stock prefix only from the original, unedited biographies.
update public.profiles as p
set bio = catalog.bio
from (values
    ('e0b3cf75-e92d-4dc0-a1f3-fc248c9dcbfe'::uuid, 'Coffee, notebooks and corners worth lingering in.'),
    ('c11c78c3-ac85-4a32-835f-da5a34d2fc99'::uuid, 'Paint, palettes and small details from the studio.'),
    ('27595f1d-ec69-44d1-9f8e-9cb6c1dde3af'::uuid, 'Fresh air and simple movement breaks.'),
    ('f91229a4-0b7a-4460-9cd2-1ad8bc91397e'::uuid, 'Quiet reads and everyday rituals at home.'),
    ('f461dbab-e80f-4117-bbeb-fcaa3ead465c'::uuid, 'Flowers, loose arrangements and color pairings.')
) as catalog(id, bio)
where p.id = catalog.id and p.bio = 'Kili editorial. ' || catalog.bio;

-- Older app versions decode this field from every profile. It has one possible value.
update public.profiles set editorial = false where editorial;
alter table public.profiles
    add constraint profiles_legacy_editorial_false check (editorial = false);
