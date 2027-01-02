-- READ ONLY. Lists to look at BEFORE applying 20270104408000 and 20270104412000. Prints counts and ids, never a name. Nothing is written.
-- «what» = the list, «n» = how many, «ids» = the ids (of the job, the item or the closed file).
begin transaction read only;
set local statement_timeout = '60s';
with tt as (select j.*, 'tiktok' p, j.publish_id is not null as sent from public.tiktok_publish_jobs j where j.mode = 'direct'),
     yt as (select j.*, 'youtube' p, j.upload_url is not null as sent from public.youtube_publish_jobs j),
     jobs as (select p, id, content_id, status, sent, created_at, last_attempt_at from tt union all select p, id, content_id, status, sent, created_at, last_attempt_at from yt),
     leavers as (select o.id, p.status as person_status, a.active, a.role = 'super_admin' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'super_admin') as owner
                   from clinic_people.offboarding_cases o join clinic_people.people p on p.id = o.person_id join public.admins a on a.id = p.admin_id
                  where o.status = 'completed' and o.last_day <= (now() at time zone 'Africa/Cairo')::date),
     waiting as (select j.*, not exists (select 1 from public.content_items c where c.id = j.content_id and c.stage in ('ready_to_publish', 'scheduled', 'published')) as gone,
                        exists (select 1 from jobs n where n.p = j.p and n.content_id = j.content_id and n.id <> j.id and n.status in ('pending', 'processing')
                                 and (n.status = 'processing' or n.sent or (n.created_at, n.id) > (j.created_at, j.id))) as newer
                   from jobs j where j.status = 'pending' and not j.sent)
select * from (
  select 1 as o, 'closed file, work ended, sign-in still on: the super admin''s next visit switches it off' as what, count(*) as n, string_agg(id::text, ' ') as ids from leavers where active and person_status = 'ended' and not owner
  union all select 2, 'closed file of an owner''s account, still on (never switched off by HR)', count(*), string_agg(id::text, ' ') from leavers where active and person_status = 'ended' and owner
  union all select 3, 'old closed file, the person is back at work: stays on from now on (before: switched off at each visit)', count(*), string_agg(id::text, ' ') from leavers where person_status <> 'ended'
  union all select 4, 'of those, the sign-in is off now: switch it on by hand if the person works today', count(*), string_agg(id::text, ' ') from leavers where person_status <> 'ended' and not active
  union all select 5, 'waiting ' || q.p || ' jobs that the file cancels: the item went back to approval', count(w.id), string_agg(w.id::text, ' ') from (values ('tiktok'), ('youtube')) q(p) left join waiting w on w.p = q.p and w.gone group by q.p
  union all select 6, 'waiting ' || q.p || ' jobs that the file cancels: a newer or a started job of the same item', count(w.id), string_agg(w.id::text, ' ') from (values ('tiktok'), ('youtube')) q(p) left join waiting w on w.p = q.p and w.newer and not w.gone group by q.p
  union all select 7, 'items with two started jobs on one platform: the file STOPS until one of them is closed by hand (item ids)', count(*), string_agg(content_id::text, ' ') from
     (select content_id, p from jobs where status = 'processing' or status = 'pending' and sent group by 1, 2 having count(*) > 1) d
  union all select 8, 'jobs left «processing» for more than two hours: failed at the next edit or schedule of their item', count(*), string_agg(id::text, ' ') from jobs where status = 'processing' and last_attempt_at < now() - interval '2 hours'
) l order by o, what;
rollback;
