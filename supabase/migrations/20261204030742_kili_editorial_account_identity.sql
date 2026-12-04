-- Both the original house profile and Auth-backed publisher accounts can be editorial.
-- Only operators can set editorial. Account holders can edit their display fields.
alter table public.profiles drop constraint profiles_check,
    add constraint profiles_account_identity check (
        (account_id is not null and account_id = id) or
        (account_id is null and editorial)
    );
