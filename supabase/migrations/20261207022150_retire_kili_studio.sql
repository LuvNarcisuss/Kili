-- Retire the original bundled publisher. Its posts and comments cascade with its profile.
delete from public.profiles
where id = '10000000-0000-4000-8000-000000000001'
  and name = 'Kili Studio'
  and editorial
  and account_id is null;
