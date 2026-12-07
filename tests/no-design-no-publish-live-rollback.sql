-- Live dry-run (rolled back) of 20261207400000_no_design_no_publish.sql: the migration body verbatim, then on the live data:
--   1. a PLAIN page_manager (own image_post, ready_to_publish, design_file_url NULL) tries «جدولة» → refused with
--      «مفيش تصميم مرفوع — ارفع التصميم الأول», the item stays ready_to_publish;
--   2. the same page_manager schedules his own ready image_post that HAS a design → stage = scheduled;
--   3. a link_post with no design (text post) → the page_manager schedules it as before;
--   4. step back stays open: a scheduled image_post with no design → «إلغاء الجدولة» back to ready_to_publish works;
--   5. the Claude Creative account (the 2026-12-06 incident path) cannot move its own image_post with no design
--      from in_design to final_approval (skipped if that account has no login);
--   6. guard_content_transition() is unchanged (rule 11).
-- Fixture rows are INSERTED directly at their stage under the service role BEFORE the migration body (the way old rows
-- look). No fixture row is edited afterwards, so guard_prepublication_revision (no edits of ready/scheduled items) and the
-- other content_items triggers (design execution, character reel, claude hold, stage history, website_*) are not tripped:
-- only stage / schedule columns change, nothing reaches «published», no website_publications row exists for them.
-- Nothing stays: ROLLBACK at the end. Nothing is published, no meta_publish_jobs row is created.
begin;
create temp table ndg_before as select pg_get_functiondef('public.guard_content_transition()'::regprocedure) d;
create temp table ndf (k text primary key, id uuid, by_admin uuid, by_uid uuid);
do $$
declare
  pm_admin uuid; pm_uid uuid;
  claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c';
  x uuid;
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
  insert into public.content_items (title, brand, created_by, stage, content_format)
    values ('zz live test — ready image, no design', 'sono', pm_admin, 'ready_to_publish', 'image_post') returning id into x;
  insert into ndf values ('img', x, pm_admin, pm_uid);
  insert into public.content_items (title, brand, created_by, stage, content_format, design_file_url)
    values ('zz live test — ready image with design', 'sono', pm_admin, 'ready_to_publish', 'image_post', 'https://example.invalid/d.png') returning id into x;
  insert into ndf values ('img2', x, pm_admin, pm_uid);
  insert into public.content_items (title, brand, created_by, stage, content_format)
    values ('zz live test — ready link post', 'sono', pm_admin, 'ready_to_publish', 'link_post') returning id into x;
  insert into ndf values ('lnk', x, pm_admin, pm_uid);
  insert into public.content_items (title, brand, created_by, stage, content_format, scheduled_publish_at, scheduled_by)
    values ('zz live test — scheduled image, no design', 'sono', pm_admin, 'scheduled', 'image_post', now() + interval '3 days', pm_admin) returning id into x;
  insert into ndf values ('sch', x, pm_admin, pm_uid);
  insert into public.content_items (title, brand, created_by, stage, content_format, assigned_designer, design_execution)
    values ('zz live test — claude in design, no design', 'sono', claude, 'in_design', 'image_post', claude, 'human') returning id into x;
  insert into ndf values ('cl', x, claude, (select xr_a.user_id from public.admins xr_a where xr_a.id = claude and xr_a.active));
end $$;

do $$ begin
  if to_regclass('public.content_items') is null then raise exception 'جدول content_items مش موجود'; end if;
  if exists (select 1 from pg_trigger where tgname = 'content_items_design_before_publish' and tgrelid = 'public.content_items'::regclass) then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create or replace function public.guard_design_before_publish()
 returns trigger
 language plpgsql
 set search_path to 'public'
as $function$
declare
  rank_new int;
  rank_old int := 0;
  slides int := 0;
begin
  if new.content_format is null or new.content_format not in ('image_post', 'carousel', 'video') then return new; end if;
  rank_new := case new.stage when 'final_approval' then 1 when 'ready_to_publish' then 2 when 'scheduled' then 3 when 'published' then 4 else 0 end;
  if rank_new = 0 then return new; end if;
  if tg_op = 'UPDATE' then
    rank_old := case old.stage when 'final_approval' then 1 when 'ready_to_publish' then 2 when 'scheduled' then 3 when 'published' then 4 else 0 end;
    -- same stage or a step back: allowed, unless the format itself just changed to one that needs a design
    if rank_new <= rank_old and new.content_format is not distinct from old.content_format then return new; end if;
  end if;
  if new.content_format = 'carousel' then
    if jsonb_typeof(new.carousel_slides) = 'array' then
      select count(*) into slides from jsonb_array_elements(new.carousel_slides) e
       where jsonb_typeof(e) = 'string' and nullif(btrim(e #>> '{}'), '') is not null;
    end if;
    if slides >= 2 then return new; end if;
  elsif nullif(btrim(coalesce(new.design_file_url, '')), '') is not null then
    return new;
  end if;
  raise exception 'مفيش تصميم مرفوع — ارفع التصميم الأول'
    using errcode = 'P0001',
          detail = 'no_design_no_publish: ' || new.content_format || ' → ' || new.stage;
end $function$;
revoke all on function public.guard_design_before_publish() from public, anon, authenticated;

create trigger content_items_design_before_publish
  before insert or update of stage, content_format on public.content_items
  for each row execute function public.guard_design_before_publish();

comment on function public.guard_design_before_publish() is
  'No design, no publish (owner 2026-12-07): image_post/video need design_file_url, carousel needs 2+ carousel_slides before moving forward into final_approval/ready_to_publish/scheduled/published.';

create temp table ndv (step text, ok boolean, detail text);
do $$
declare
  pm_admin uuid; pm_uid uuid; claude_uid uuid;
  img uuid; img2 uuid; lnk uuid; sch uuid; cl uuid;
  msg text; n int; st text;
begin
  select f.id, f.by_admin, f.by_uid into img, pm_admin, pm_uid from ndf f where f.k = 'img';
  select f.id into img2 from ndf f where f.k = 'img2';
  select f.id into lnk from ndf f where f.k = 'lnk';
  select f.id into sch from ndf f where f.k = 'sch';
  select f.id, f.by_uid into cl, claude_uid from ndf f where f.k = 'cl';

  perform set_config('request.jwt.claims', jsonb_build_object('sub', pm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pm_uid::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);

  -- 1. page_manager schedules an image_post with no design → refused
  execute 'set local role authenticated';
  msg := null;
  begin
    update public.content_items set stage = 'scheduled', scheduled_publish_at = now() + interval '2 days', scheduled_by = pm_admin where id = img;
  exception when others then msg := sqlerrm; end;
  execute 'reset role';
  select stage into st from public.content_items where id = img;
  insert into ndv values ('1 page_manager cannot schedule an image_post with no design',
    coalesce(msg, '') like '%مفيش تصميم مرفوع — ارفع التصميم الأول%' and st = 'ready_to_publish', coalesce(msg, 'no error') || ' · stage ' || st);

  -- 2. an image_post WITH a design → scheduled as before
  execute 'set local role authenticated';
  msg := null;
  begin
    update public.content_items set stage = 'scheduled', scheduled_publish_at = now() + interval '2 days', scheduled_by = pm_admin where id = img2;
    get diagnostics n = row_count;
  exception when others then msg := sqlerrm; n := 0; end;
  execute 'reset role';
  select stage into st from public.content_items where id = img2;
  insert into ndv values ('2 with a design the page_manager schedules it', msg is null and n = 1 and st = 'scheduled', coalesce(msg, 'ok') || ' · rows ' || n || ' · stage ' || st);

  -- 3. link_post (text) unaffected
  execute 'set local role authenticated';
  msg := null;
  begin
    update public.content_items set stage = 'scheduled', scheduled_publish_at = now() + interval '2 days', scheduled_by = pm_admin where id = lnk;
    get diagnostics n = row_count;
  exception when others then msg := sqlerrm; n := 0; end;
  execute 'reset role';
  select stage into st from public.content_items where id = lnk;
  insert into ndv values ('3 link_post without design is scheduled as before', msg is null and n = 1 and st = 'scheduled', coalesce(msg, 'ok') || ' · stage ' || st);

  -- 4. step back: cancel scheduling of an image_post with no design
  execute 'set local role authenticated';
  msg := null;
  begin
    update public.content_items set stage = 'ready_to_publish', scheduled_publish_at = null, scheduled_by = null where id = sch;
    get diagnostics n = row_count;
  exception when others then msg := sqlerrm; n := 0; end;
  execute 'reset role';
  select stage into st from public.content_items where id = sch;
  insert into ndv values ('4 cancel scheduling still works without a design', msg is null and n = 1 and st = 'ready_to_publish', coalesce(msg, 'ok') || ' · stage ' || st);

  -- 5. the Claude Creative path of 2026-12-06: in_design → final_approval with no design
  if claude_uid is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', claude_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', claude_uid::text, true);
    execute 'set local role authenticated';
    msg := null;
    begin
      update public.content_items set stage = 'final_approval' where id = cl;
    exception when others then msg := sqlerrm; end;
    execute 'reset role';
    select stage into st from public.content_items where id = cl;
    insert into ndv values ('5 Claude Creative cannot send a design-less post to final approval',
      coalesce(msg, '') like '%مفيش تصميم مرفوع%' and st = 'in_design', coalesce(msg, 'no error') || ' · stage ' || st);
  else insert into ndv values ('5 Claude Creative cannot send a design-less post to final approval', true, 'no Claude login — skipped'); end if;

  -- 6. rule 11
  insert into ndv values ('6 guard_content_transition unchanged',
    (select d from ndg_before) = pg_get_functiondef('public.guard_content_transition()'::regprocedure), '');
end $$;
select step, ok, detail from ndv order by step;
do $$ begin if exists (select 1 from ndv where not ok) then raise exception 'no-design-no-publish live check failed'; end if; end $$;
rollback;
