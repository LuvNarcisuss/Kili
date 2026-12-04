-- Apply publisher status only to the five verified owner identities.
do $$
declare
    affected integer;
begin
    update public.profiles p set editorial = true
    from auth.users u, (values
            ('e0b3cf75-e92d-4dc0-a1f3-fc248c9dcbfe'::uuid, 'cafe-pages@community.kili.invalid'),
            ('c11c78c3-ac85-4a32-835f-da5a34d2fc99'::uuid, 'color-study@community.kili.invalid'),
            ('27595f1d-ec69-44d1-9f8e-9cb6c1dde3af'::uuid, 'park-breaks@community.kili.invalid'),
            ('f91229a4-0b7a-4460-9cd2-1ad8bc91397e'::uuid, 'slow-mornings@community.kili.invalid'),
            ('f461dbab-e80f-4117-bbeb-fcaa3ead465c'::uuid, 'floral-notes@community.kili.invalid')
    ) as expected(id, email)
    where p.id = expected.id and p.account_id = expected.id
      and u.id = expected.id and u.email = expected.email;
    get diagnostics affected = row_count;
    if affected <> 5 then
        raise exception 'Publisher identities do not match the community catalog.';
    end if;
end;
$$;
