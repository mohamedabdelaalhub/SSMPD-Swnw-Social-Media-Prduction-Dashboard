-- Live dry-run (rolled back) of 20261231400000_no_cover_no_publish.sql: the migration body verbatim, then on the live data:
--   1. the Claude Creative account (the 2026-12-30 incident path) cannot move its own video, file uploaded and cover missing,
--      from in_design to final_approval (skipped if that account has no login);
--   2. a PLAIN page_manager cannot schedule his own ready video with no cover: «مفيش غلاف للفيديو — ارفع الغلاف الأول»;
--   3. the same page_manager schedules his ready video that HAS a cover;
--   4. an image_post with a design and no cover is scheduled as before;
--   5. step back stays open: a scheduled video with no cover → «إلغاء الجدولة» works;
--   6. the cover of a scheduled video cannot be removed, and can be replaced;
--   7. can_write_reel_cover: open for a scheduled video with no cover, closed once it has one;
--   8. nothing that is waiting now (final_approval / ready_to_publish / scheduled) would be left behind: the list of such
--      videos with no cover is printed (information, never a failure);
--   9. claude_alerts_data() answers and carries videos_missing_cover; guard_content_transition() is unchanged (rule 11).
-- Fixture rows are inserted at their stage under the service role BEFORE the migration body, the way old rows look.
-- Nothing stays: ROLLBACK at the end. Nothing is published, no meta_publish_jobs or website_publications row is created.
begin;
create temp table ncg_before as select pg_get_functiondef('public.guard_content_transition()'::regprocedure) d;
create temp table ncf (k text primary key, id uuid, by_admin uuid, by_uid uuid);
do $$
declare
  pm_admin uuid; pm_uid uuid; x uuid;
  claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c';
  cov constant jsonb := '{"cover_image_url":"https://example.invalid/c.png","cover_tag":"zz"}';
begin
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'page_manager', signed in, no privileged extra role (not Claude)
  select xr_a.id, xr_a.user_id into pm_admin, pm_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'page_manager' and xr_a.user_id is not null and xr_a.id <> claude
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if pm_admin is null then raise exception 'no plain page_manager account to test with'; end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  perform set_config('request.jwt.claim.role', 'service_role', true);
  insert into public.content_items (title, brand, created_by, stage, content_format, design_file_url)
    values ('zz live test — ready video, no cover', 'sono', pm_admin, 'ready_to_publish', 'video', 'https://example.invalid/v.mp4') returning id into x;
  insert into ncf values ('vid', x, pm_admin, pm_uid);
  insert into public.content_items (title, brand, created_by, stage, content_format, design_file_url, cover_settings)
    values ('zz live test — ready video with cover', 'sono', pm_admin, 'ready_to_publish', 'video', 'https://example.invalid/v.mp4', cov) returning id into x;
  insert into ncf values ('vid2', x, pm_admin, pm_uid);
  insert into public.content_items (title, brand, created_by, stage, content_format, design_file_url)
    values ('zz live test — ready image', 'sono', pm_admin, 'ready_to_publish', 'image_post', 'https://example.invalid/d.png') returning id into x;
  insert into ncf values ('img', x, pm_admin, pm_uid);
  insert into public.content_items (title, brand, created_by, stage, content_format, design_file_url, scheduled_publish_at, scheduled_by)
    values ('zz live test — scheduled video, no cover', 'sono', pm_admin, 'scheduled', 'video', 'https://example.invalid/v.mp4', now() + interval '3 days', pm_admin) returning id into x;
  insert into ncf values ('sch', x, pm_admin, pm_uid);
  insert into public.content_items (title, brand, created_by, stage, content_format, design_file_url, assigned_designer, design_execution)
    values ('zz live test — claude video, no cover', 'dr_dina', claude, 'in_design', 'video', 'https://example.invalid/v.mp4', claude, 'human') returning id into x;
  insert into ncf values ('cl', x, claude, (select xr_a.user_id from public.admins xr_a where xr_a.id = claude and xr_a.active));
end $$;

set local lock_timeout = '5s';
do $$ begin
  if to_regclass('public.content_items') is null then raise exception 'جدول content_items مش موجود'; end if;
  if exists (select 1 from pg_trigger where tgname = 'content_items_design_cover_before_publish' and tgrelid = 'public.content_items'::regclass) then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (select left(md5(p.prosrc), 10) from pg_proc p where p.oid = to_regprocedure('public.claude_alerts_data(integer)')) is distinct from '345ff74686' then
    raise exception 'the live definition of claude_alerts_data is not the one this migration was written from'; end if;
end $$;

create or replace function public.guard_cover_before_publish()
 returns trigger
 language plpgsql
 set search_path to 'public'
as $function$
declare
  rank_new int;
  rank_old int := 0;
begin
  if new.content_format is distinct from 'video' then return new; end if;
  if nullif(btrim(coalesce(new.cover_settings ->> 'cover_image_url', '')), '') is not null then return new; end if;
  rank_new := case new.stage when 'final_approval' then 1 when 'ready_to_publish' then 2 when 'scheduled' then 3 when 'published' then 4 else 0 end;
  if rank_new = 0 then return new; end if;
  if tg_op = 'UPDATE' then
    if nullif(btrim(coalesce(old.cover_settings ->> 'cover_image_url', '')), '') is not null then
      raise exception 'غلاف الفيديو ماينفعش يتشال بعد الاعتماد — ارفع غلاف بداله'
        using errcode = 'P0001', detail = 'no_cover_no_publish: cover removed at ' || new.stage;
    end if;
    rank_old := case old.stage when 'final_approval' then 1 when 'ready_to_publish' then 2 when 'scheduled' then 3 when 'published' then 4 else 0 end;
    -- same stage or a step back: allowed, unless the format itself just changed to video
    if rank_new <= rank_old and new.content_format is not distinct from old.content_format then return new; end if;
  end if;
  raise exception 'مفيش غلاف للفيديو — ارفع الغلاف الأول'
    using errcode = 'P0001', detail = 'no_cover_no_publish: video → ' || new.stage;
end $function$;
revoke all on function public.guard_cover_before_publish() from public, anon, authenticated;

create trigger content_items_design_cover_before_publish
  before insert or update of stage, content_format, cover_settings on public.content_items
  for each row execute function public.guard_cover_before_publish();

comment on function public.guard_cover_before_publish() is
  'No cover, no publish (owner 2026-12-31): a video needs cover_settings.cover_image_url before moving forward into final_approval/ready_to_publish/scheduled/published, and keeps it there.';

create or replace function public.can_write_reel_cover(p_content_id uuid) returns boolean
language sql stable security definer set search_path to 'public' as $$
 select public.my_admin_id() is not null and exists(
  select 1 from public.content_items c where c.id=p_content_id and c.content_format='video'
  and c.brand in ('sono','dr_dina')
  and (c.stage not in ('published','scheduled') or nullif(btrim(coalesce(c.cover_settings->>'cover_image_url','')),'') is null)
  and (public.can_manage_all_content() or
   (public.has_role('page_manager') and c.created_by=public.my_admin_id()) or
   (public.has_role('designer') and (c.assigned_designer=public.my_admin_id() or c.created_by=public.my_admin_id())) or
   public.has_role('approver')));
$$;

create or replace function public.website_cover_changed()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  if new.content_format = 'video' and new.stage in ('ready_to_publish', 'scheduled', 'published')
     and nullif(btrim(coalesce(new.cover_settings ->> 'cover_image_url', '')), '') is not null
     and (new.cover_settings ->> 'cover_image_url') is distinct from (old.cover_settings ->> 'cover_image_url')
     and coalesce(current_setting('ssmpd.media_archive', true), '') <> '1' then
    -- same payload, new poster: the worker reads the cover from the item when it sends it
    update public.website_publications w
       set revision = w.revision + 1, attempts = 0, next_attempt_at = now(), last_error = null, updated_at = now(),
           website_publish_status = case when w.website_publish_status = 'processing' then 'processing' else 'queued' end
     where w.content_id = new.id and w.action = 'upsert';
  end if;
  return new;
end $function$;
revoke all on function public.website_cover_changed() from public, anon, authenticated;

create trigger content_items_website_cover_changed
  after update of cover_settings on public.content_items
  for each row execute function public.website_cover_changed();

-- same definition as 20261224000000 (create or replace keeps its grants) + 'videos_missing_cover'
-- grant-decision: public.claude_alerts_data
-- grant-decision: public.can_write_reel_cover
create or replace function public.claude_alerts_data(p_minutes integer default 65)
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare m interval := make_interval(mins => greatest(5, least(coalesce(p_minutes, 65), 1440)));
begin
  perform public.require_staff_caller();
  return jsonb_build_object(
    'since_minutes', extract(epoch from m) / 60,
    'meta_failed', (select coalesce(jsonb_agg(x), '[]') from (
        select j.id, j.brand, j.status, left(coalesce(j.error_message, ''), 140) as error, left(coalesce(c.title, ''), 70) as title
          from public.meta_publish_jobs j left join public.content_items c on c.id = j.content_id
         where j.status not in ('pending', 'processing', 'published', 'cancelled') and j.updated_at > now() - m limit 10) x),
    'tiktok_failed', (select coalesce(jsonb_agg(x), '[]') from (
        select j.id, j.brand, left(coalesce(j.error_message, ''), 140) as error from public.tiktok_publish_jobs j
         where j.status in ('failed', 'partial') and j.updated_at > now() - m limit 10) x),
    'new_comment_alerts', (select coalesce(jsonb_agg(x), '[]') from (
        select sc.id, sc.brand, sc.category, left(sc.message, 160) as message from public.social_comments sc
         where sc.alert and sc.alert_resolved_at is null and sc.updated_at > now() - m limit 5) x),
    'new_message_alerts', (select count(*) from public.social_messages sm where sm.alert and sm.alert_resolved_at is null and sm.updated_at > now() - m),
    'newly_stuck_publishing', (select count(*) from public.meta_publish_jobs j where j.status = 'processing'
        and coalesce(j.last_attempt_at, j.updated_at) < now() - interval '2 hours'
        and coalesce(j.last_attempt_at, j.updated_at) >= now() - interval '2 hours' - m),
    -- «مفيش غلاف — ماتنشرش» (2026-12-31): a video made by Claude that has its file but no cover, untouched for 30 minutes.
    'videos_missing_cover', (select coalesce(jsonb_agg(x), '[]') from (
        select c.id, c.brand, c.stage, left(coalesce(c.title, ''), 70) as title from public.content_items c
         where c.content_format = 'video' and c.created_by = 'a0fbdfee-d147-4282-b988-186a9ae3e88c'
           and c.stage in ('in_design', 'final_approval', 'ready_to_publish', 'scheduled')
           and nullif(btrim(coalesce(c.design_file_url, '')), '') is not null
           and nullif(btrim(coalesce(c.cover_settings ->> 'cover_image_url', '')), '') is null
           and c.updated_at < now() - interval '30 minutes' and c.updated_at >= now() - interval '30 minutes' - m
         order by c.updated_at limit 10) x)
  );
end $$;

create temp table ncv (step text, ok boolean, detail text);
grant select on ncf to authenticated;
create function pg_temp.ncv_try(p_uid uuid, p_sql text) returns text language plpgsql as $$
declare msg text; n int;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  execute 'set local role authenticated';
  begin execute p_sql; get diagnostics n = row_count; msg := 'ok ' || n;
  exception when others then msg := sqlerrm; end;
  execute 'reset role';
  return msg;
end $$;
do $$
declare
  pm uuid; pm_uid uuid; claude_uid uuid; vid uuid; vid2 uuid; img uuid; sch uuid; cl uuid; m text; st text; a boolean; b boolean;
begin
  select f.id, f.by_admin, f.by_uid into vid, pm, pm_uid from ncf f where f.k = 'vid';
  select f.id into vid2 from ncf f where f.k = 'vid2';
  select f.id into img from ncf f where f.k = 'img';
  select f.id into sch from ncf f where f.k = 'sch';
  select f.id, f.by_uid into cl, claude_uid from ncf f where f.k = 'cl';

  if claude_uid is not null then
    m := pg_temp.ncv_try(claude_uid, format('update public.content_items set stage = %L where id = %L', 'final_approval', cl));
    select c.stage into st from public.content_items c where c.id = cl;
    insert into ncv values ('1 Claude Creative cannot send a video with no cover to final approval', m like '%مفيش غلاف للفيديو — ارفع الغلاف الأول%' and st = 'in_design', m || ' · stage ' || st);
  else insert into ncv values ('1 Claude Creative cannot send a video with no cover to final approval', true, 'no Claude login — skipped'); end if;

  m := pg_temp.ncv_try(pm_uid, format('update public.content_items set stage = %L, scheduled_publish_at = now() + interval ''2 days'', scheduled_by = %L where id = %L', 'scheduled', pm, vid));
  select c.stage into st from public.content_items c where c.id = vid;
  insert into ncv values ('2 page_manager cannot schedule a video with no cover', m like '%مفيش غلاف للفيديو%' and st = 'ready_to_publish', m || ' · stage ' || st);

  m := pg_temp.ncv_try(pm_uid, format('update public.content_items set stage = %L, scheduled_publish_at = now() + interval ''2 days'', scheduled_by = %L where id = %L', 'scheduled', pm, vid2));
  select c.stage into st from public.content_items c where c.id = vid2;
  insert into ncv values ('3 with a cover the page_manager schedules it', m = 'ok 1' and st = 'scheduled', m || ' · stage ' || st);

  m := pg_temp.ncv_try(pm_uid, format('update public.content_items set stage = %L, scheduled_publish_at = now() + interval ''2 days'', scheduled_by = %L where id = %L', 'scheduled', pm, img));
  select c.stage into st from public.content_items c where c.id = img;
  insert into ncv values ('4 an image post needs no cover', m = 'ok 1' and st = 'scheduled', m || ' · stage ' || st);

  -- 7a before it steps back: the scheduled video with no cover can receive one
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pm_uid::text, true);
  a := public.can_write_reel_cover(sch); b := public.can_write_reel_cover(vid2);
  insert into ncv values ('7 a scheduled video with no cover can receive one, with one it is closed', a and not b, 'no cover ' || a || ' · has cover ' || b);

  m := pg_temp.ncv_try(pm_uid, format('update public.content_items set stage = %L, scheduled_publish_at = null, scheduled_by = null where id = %L', 'ready_to_publish', sch));
  select c.stage into st from public.content_items c where c.id = sch;
  insert into ncv values ('5 cancel scheduling still works without a cover', m = 'ok 1' and st = 'ready_to_publish', m || ' · stage ' || st);

  m := pg_temp.ncv_try(pm_uid, format('update public.content_items set cover_settings = %L where id = %L', '{}', vid2));
  st := pg_temp.ncv_try(pm_uid, format('update public.content_items set cover_settings = %L where id = %L', '{"cover_image_url":"https://example.invalid/c2.png"}', vid2));
  insert into ncv values ('6 the cover of a scheduled video is replaced, never removed', m like '%ماينفعش يتشال%' and st = 'ok 1', m || ' · replace ' || st);

  select string_agg(c.stage || ' · ' || left(c.title, 60), ' | ') into m from public.content_items c
   where c.content_format = 'video' and c.stage in ('final_approval', 'ready_to_publish', 'scheduled')
     and nullif(btrim(coalesce(c.cover_settings ->> 'cover_image_url', '')), '') is null and c.id not in (select f.id from ncf f);
  insert into ncv values ('8 videos waiting now with no cover (information)', true, coalesce(m, 'none'));

  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  perform set_config('request.jwt.claim.role', 'service_role', true);
  insert into ncv values ('9 claude_alerts_data carries videos_missing_cover, guard_content_transition unchanged',
    jsonb_typeof(public.claude_alerts_data(65) -> 'videos_missing_cover') = 'array'
    and (select d from ncg_before) = pg_get_functiondef('public.guard_content_transition()'::regprocedure), '');
end $$;
select step, ok, detail from ncv order by step;
do $$ begin if exists (select 1 from ncv where not ok) then raise exception 'no-cover-no-publish live check failed'; end if; end $$;
rollback;
