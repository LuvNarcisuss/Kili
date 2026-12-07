-- Keep the existing active-report key for clients that retry an insert.
alter table public.reports add column subject_label text not null default '';

-- Only preserve context a reporter had access to. Legacy records with no
-- reliable snapshot keep their original subject ID for identification.
update public.reports r set subject_label = left(v.caption, 180)
from public.videos v where r.kind = 'Video' and r.subject = v.id
and not kili_private.blocked(r.actor, v.author);
update public.reports r set subject_label = left(c.body, 180)
from public.comments c join public.videos v on v.id = c.video
where r.kind = 'Comment' and r.subject = c.id
and not kili_private.blocked(r.actor, c.actor) and not kili_private.blocked(r.actor, v.author);
update public.reports r set subject_label = p.name from public.profiles p
where r.kind = 'Profile' and r.subject = p.id and not kili_private.blocked(r.actor, p.id);
update public.reports r set subject_label = left(coalesce(nullif(m.body, ''), 'Shared post'), 180)
from public.messages m where r.kind = 'Message' and r.subject = m.id and r.actor = m.person;

create table public.withdrawn_reports (
  id uuid primary key, actor uuid not null references public.profiles on delete cascade,
  kind text not null, subject uuid not null, subject_label text not null, reason text not null,
  created_at timestamptz not null, withdrawn_at timestamptz not null default clock_timestamp()
);
create index withdrawn_reports_actor_history on public.withdrawn_reports(actor, created_at desc);
alter table public.withdrawn_reports enable row level security;
revoke all on public.withdrawn_reports from public, anon, authenticated;
grant select on public.withdrawn_reports to authenticated;
create policy own_withdrawals on public.withdrawn_reports for select to authenticated
using (actor = (select auth.uid()) and (select kili_private.account_available()));

create function kili_private.capture_report_subject() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare
  label text;
begin
  if new.actor is distinct from auth.uid() then
    raise exception 'Sign in to submit a report.' using errcode = '42501';
  end if;
  if exists(select 1 from public.withdrawn_reports r where r.id = new.id) then
    raise exception 'This report has been withdrawn.' using errcode = '22023';
  end if;
  -- A duplicate active submit may refer to a video already hidden by RLS.
  select r.subject_label into label from public.reports r
  where r.actor = new.actor and r.subject = new.subject and r.kind = new.kind;
  if not found then
    case new.kind
      when 'Video' then
        select coalesce(nullif(trim(v.caption), ''), 'Untitled video') into label
        from public.videos v where v.id = new.subject and v.author <> new.actor;
      when 'Comment' then
        select c.body into label from public.comments c where c.id = new.subject and c.actor <> new.actor;
      when 'Profile' then
        select p.name into label from public.profiles p where p.id = new.subject and p.id <> new.actor
        and not kili_private.blocked(new.actor, p.id);
      when 'Message' then
        select coalesce(nullif(trim(m.body), ''), 'Shared post') into label
        from public.messages m where m.id = new.subject and m.person = new.actor;
      else
        raise exception 'Unknown report type.' using errcode = '22023';
    end case;
    if label is null then
      raise exception 'This item cannot be reported.' using errcode = '42501';
    end if;
  end if;
  new.subject_label := left(label, 180);
  return new;
end
$$;
revoke all on function kili_private.capture_report_subject() from public, anon, authenticated;
create trigger capture_report_subject before insert on public.reports
for each row execute function kili_private.capture_report_subject();

-- Only this owner-scoped operation may move a report to immutable history.
create function kili_private.withdraw_report(p_report uuid) returns timestamptz
language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  stamp timestamptz;
begin
  if caller is null or not kili_private.account_available() then
    raise exception 'An active account is required.' using errcode = '42501';
  end if;
  with removed as (
    delete from public.reports where id = p_report and actor = caller
    returning id, actor, kind, subject, subject_label, reason, created_at
  )
  insert into public.withdrawn_reports(id, actor, kind, subject, subject_label, reason, created_at)
  select id, actor, kind, subject, subject_label, reason, created_at from removed
  returning withdrawn_at into stamp;
  if stamp is null then
    select withdrawn_at into stamp from public.withdrawn_reports where id = p_report and actor = caller;
    if stamp is null then
      raise exception 'This report is unavailable.' using errcode = '42501';
    end if;
  end if;
  return stamp;
end
$$;
revoke all on function kili_private.withdraw_report(uuid) from public, anon, authenticated;
grant execute on function kili_private.withdraw_report(uuid) to authenticated;

create function public.withdraw_report(p_report uuid) returns timestamptz
language sql security invoker set search_path = '' as $$
  select kili_private.withdraw_report(p_report)
$$;
revoke all on function public.withdraw_report(uuid) from public, anon, authenticated;
grant execute on function public.withdraw_report(uuid) to authenticated;

create view public.report_history with (security_invoker = true) as
select id, actor, kind, subject, subject_label, reason, created_at, null::timestamptz as withdrawn_at from public.reports
union all
select id, actor, kind, subject, subject_label, reason, created_at, withdrawn_at from public.withdrawn_reports;
revoke all on public.report_history from public, anon, authenticated;
grant select on public.report_history to authenticated;

create policy hide_reported_videos on public.videos as restrictive for select to authenticated
using (not exists(select 1 from public.reports r
  where r.actor = (select auth.uid()) and r.kind = 'Video' and r.subject = videos.id));
create policy hide_reported_comments on public.comments as restrictive for select to authenticated
using (not exists(select 1 from public.reports r
  where r.actor = (select auth.uid()) and r.kind = 'Comment' and r.subject = comments.id));
