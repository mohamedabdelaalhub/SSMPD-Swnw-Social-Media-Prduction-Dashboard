-- Live dry-run (rolled back) of 20261207600000_claude_design_upload.sql: the migration body verbatim, then on the live data,
-- each upload is a real INSERT into storage.objects under the caller's own JWT (role authenticated), the same row the storage
-- server writes for the gateway's op=upload_image (bucket content-designs, <item>/<uuid>/output.png, owner_id = the caller):
--   0. BEFORE the migration: Claude Creative uploads output.png for an unassigned image_post in in_design created by a plain
--      page_manager (the 2026-12-06 shape) → shows whether it is refused today (informational), plus a diagnosis of item
--      7f656bce… and of Claude's roles (informational);
--   1. AFTER: the same upload by Claude Creative passes;
--   2. Claude is still refused for a scheduled item, for an item assigned to another person, and for a video item;
--   3. the plain page_manager's own upload (staff path) still passes; nothing else is widened for him (scheduled → refused);
--   4. can_write_private_design() and the «private design upload» policy are unchanged (rule 11); the two save RPCs differ
--      from their live body only by the one permission check;
--   5. Claude calls save_private_design_version (image) and save_private_carousel (2 slides) for unassigned staff items in
--      in_design → both succeed and design_file_url / carousel_slides are set; both refused for a scheduled item.
-- Fixture rows are inserted under the service role BEFORE the migration body and never edited. Nothing is published, no
-- meta_publish_jobs row, no file is written to disk (only rows inside this transaction; the design_versions / activity_log
-- rows the save RPCs write are rolled back too). ROLLBACK at the end.
begin;
create temp table cdu_before as
  select pg_get_functiondef('public.can_write_private_design(uuid)'::regprocedure) d,
         (select with_check from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'private design upload') p,
         pg_get_functiondef('public.save_private_design_version(uuid,text,text,uuid,jsonb,uuid)'::regprocedure) sv,
         pg_get_functiondef('public.save_private_carousel(uuid,text[],jsonb)'::regprocedure) sc;
create temp table cdf (k text primary key, id uuid);
create temp table cdu (step text, ok boolean, detail text);
create temp table cdx (pm_admin uuid, pm_uid uuid, claude_uid uuid);
do $$
declare
  pm_admin uuid; pm_uid uuid; claude_uid uuid;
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
  select xr_a.user_id into claude_uid from public.admins xr_a where xr_a.id = claude and xr_a.active;
  if claude_uid is null then raise exception 'Claude Creative has no active login to test with'; end if;
  insert into cdx values (pm_admin, pm_uid, claude_uid);

  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  perform set_config('request.jwt.claim.role', 'service_role', true);
  insert into public.content_items (title, brand, created_by, stage, content_format, design_execution)
    values ('zz live test — unassigned image in design (staff idea)', 'sono', pm_admin, 'in_design', 'image_post', 'human') returning id into x;
  insert into cdf values ('open', x);
  insert into public.content_items (title, brand, created_by, stage, content_format, design_file_url, scheduled_publish_at, scheduled_by)
    values ('zz live test — scheduled image', 'sono', pm_admin, 'scheduled', 'image_post', 'https://example.invalid/d.png', now() + interval '3 days', pm_admin) returning id into x;
  insert into cdf values ('sched', x);
  insert into public.content_items (title, brand, created_by, stage, content_format, design_execution, assigned_designer)
    values ('zz live test — image assigned to a person', 'sono', pm_admin, 'in_design', 'image_post', 'human', pm_admin) returning id into x;
  insert into cdf values ('taken', x);
  insert into public.content_items (title, brand, created_by, stage, content_format, design_execution)
    values ('zz live test — video in design', 'sono', pm_admin, 'in_design', 'video', 'human') returning id into x;
  insert into cdf values ('video', x);
  insert into public.content_items (title, brand, created_by, stage, content_format, design_execution)
    values ('zz live test — unassigned carousel in design (staff idea)', 'sono', pm_admin, 'in_design', 'carousel', 'human') returning id into x;
  insert into cdf values ('car', x);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.role', '', true);
end $$;

-- upload helpers: one storage.objects row as <uid> (role authenticated); null when it went in, else the error text
create function pg_temp.cdu_put(p_uid uuid, p_name text) returns text language plpgsql as $$
declare msg text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  execute 'set local role authenticated';
  begin
    insert into storage.objects (bucket_id, name, owner_id) values ('content-designs', p_name, p_uid::text);
  exception when others then msg := sqlstate || ' ' || sqlerrm; end;
  execute 'reset role';
  return msg;
end $$;
create function pg_temp.cdu_upload(p_uid uuid, p_item uuid, p_file text) returns text language plpgsql as $$
begin
  return pg_temp.cdu_put(p_uid, p_item::text || '/' || gen_random_uuid()::text || '/' || p_file);
end $$;
-- RPC helper: runs one statement as <uid> (role authenticated); null when it worked, else the error text
create function pg_temp.cdu_call(p_uid uuid, p_sql text) returns text language plpgsql as $$
declare msg text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  execute 'set local role authenticated';
  begin
    execute p_sql;
  exception when others then msg := sqlstate || ' ' || sqlerrm; end;
  execute 'reset role';
  return msg;
end $$;

-- 0. before the migration (informational) + diagnosis
do $$
declare v cdx%rowtype; msg text; d text;
begin
  select * into v from cdx;
  msg := pg_temp.cdu_upload(v.claude_uid, (select id from cdf where k = 'open'), 'output.png');
  insert into cdu values ('0a BEFORE: Claude uploads for an unassigned staff image in design (info)', true, coalesce(msg, 'went in (not refused today)'));
  select string_agg(xr_r, ',' order by xr_r) into d from (
    select xr_a.role xr_r from public.admins xr_a where xr_a.id = 'a0fbdfee-d147-4282-b988-186a9ae3e88c'
    union select xr_e.role from public.admin_extra_roles xr_e where xr_e.admin_id = 'a0fbdfee-d147-4282-b988-186a9ae3e88c') q;
  insert into cdu values ('0b Claude roles (info)', true, coalesce(d, 'none'));
  select 'stage ' || c.stage || ' · format ' || coalesce(c.content_format, 'null') || ' · brand ' || coalesce(c.brand, 'null')
         || ' · created_by_claude ' || (c.created_by = 'a0fbdfee-d147-4282-b988-186a9ae3e88c')::text
         || ' · assigned_designer ' || coalesce(case when c.assigned_designer = 'a0fbdfee-d147-4282-b988-186a9ae3e88c' then 'claude' else c.assigned_designer::text end, 'null')
         || ' · design_execution ' || coalesce(c.design_execution, 'null') || ' · claude_hold ' || coalesce(c.claude_hold::text, 'null')
    into d from public.content_items c where c.id::text like '7f656bce%' limit 1;
  insert into cdu values ('0c item 7f656bce (info)', true, coalesce(d, 'not found'));
end $$;

-- ===== migration body (verbatim) =====
do $$ begin
  if to_regclass('storage.objects') is null or to_regclass('public.content_items') is null
     or to_regprocedure('public.can_write_private_design(uuid)') is null
     or to_regprocedure('public.save_private_design_version(uuid,text,text,uuid,jsonb,uuid)') is null
     or to_regprocedure('public.save_private_carousel(uuid,text[],jsonb)') is null then
    raise exception 'شغّل الملف ده على قاعدة الداشبورد (storage.objects و content_items ودوال حفظ التصميم)'; end if;
  if exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'claude design upload')
     or to_regprocedure('public.claude_can_upload_design(uuid)') is not null
     or to_regclass('public.claude_design_upload_saved_defs') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function public.claude_can_upload_design(p_content_id uuid)
 returns boolean
 language sql
 stable security definer
 set search_path to 'public'
as $function$
  select public.my_admin_id() = 'a0fbdfee-d147-4282-b988-186a9ae3e88c'::uuid and exists (
    select 1 from public.content_items c
     where c.id = p_content_id
       and c.brand in ('sono', 'dr_dina')
       and c.content_format is distinct from 'video'
       and c.stage in ('in_design', 'needs_revision', 'final_approval')
       and (c.assigned_designer is null
            or c.assigned_designer = 'a0fbdfee-d147-4282-b988-186a9ae3e88c'::uuid
            or c.created_by = 'a0fbdfee-d147-4282-b988-186a9ae3e88c'::uuid));
$function$;
revoke all on function public.claude_can_upload_design(uuid) from public, anon;
grant execute on function public.claude_can_upload_design(uuid) to authenticated;
comment on function public.claude_can_upload_design(uuid) is
  'Claude Creative only: may upload/save <item>/<uuid>/(output|source).png in content-designs for a non-video sono/dr_dina item in in_design/needs_revision/final_approval that is unassigned, assigned to Claude, or created by Claude (2026-12-07).';

create policy "claude design upload" on storage.objects for insert to authenticated with check (
  bucket_id = 'content-designs' and owner_id = (auth.uid())::text
  and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/(output|source)[.]png$'
  and public.claude_can_upload_design(case when split_part(name, '/', 1) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                                           then split_part(name, '/', 1)::uuid end));

-- the exact live bodies of the two save RPCs, for the rollback (no client access)
create table public.claude_design_upload_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table public.claude_design_upload_saved_defs enable row level security;
revoke all on public.claude_design_upload_saved_defs from public, anon, authenticated;

do $$
declare
  f text; d text; n int;
  old_check constant text := 'public.can_write_private_design(p_content_id)';
  new_check constant text := '(public.can_write_private_design(p_content_id) or public.claude_can_upload_design(p_content_id))';
begin
  foreach f in array array['public.save_private_design_version(uuid,text,text,uuid,jsonb,uuid)', 'public.save_private_carousel(uuid,text[],jsonb)'] loop
    d := pg_get_functiondef(f::regprocedure);
    n := (length(d) - length(replace(d, old_check, ''))) / length(old_check);
    if n <> 1 then
      raise exception '% : expected the check % exactly once in the live body, found % — review before applying', f, old_check, n;
    end if;
    insert into public.claude_design_upload_saved_defs (name, def) values (f, d);
    execute replace(d, old_check, new_check);
  end loop;
end $$;
-- ===== end of migration body =====

do $$
declare v cdx%rowtype; msg text;
begin
  select * into v from cdx;
  -- 1. the fix
  msg := pg_temp.cdu_upload(v.claude_uid, (select id from cdf where k = 'open'), 'output.png');
  insert into cdu values ('1 AFTER: Claude uploads output.png for the unassigned staff image in design', msg is null, coalesce(msg, 'ok'));
  msg := pg_temp.cdu_upload(v.claude_uid, (select id from cdf where k = 'open'), 'source.png');
  insert into cdu values ('1b AFTER: Claude uploads source.png too', msg is null, coalesce(msg, 'ok'));
  -- 2. still refused for Claude
  msg := pg_temp.cdu_upload(v.claude_uid, (select id from cdf where k = 'sched'), 'output.png');
  insert into cdu values ('2a Claude refused: scheduled item', coalesce(msg, '') like '42501%', coalesce(msg, 'went in'));
  msg := pg_temp.cdu_upload(v.claude_uid, (select id from cdf where k = 'taken'), 'output.png');
  insert into cdu values ('2b Claude refused: item assigned to another person', coalesce(msg, '') like '42501%', coalesce(msg, 'went in'));
  msg := pg_temp.cdu_upload(v.claude_uid, (select id from cdf where k = 'video'), 'output.png');
  insert into cdu values ('2c Claude refused: output.png on a video item', coalesce(msg, '') like '42501%', coalesce(msg, 'went in'));
  msg := pg_temp.cdu_upload(v.claude_uid, (select id from cdf where k = 'open'), 'other.png');
  insert into cdu values ('2d Claude refused: any other file name', coalesce(msg, '') like '42501%', coalesce(msg, 'went in'));
  -- 3. staff path unchanged, not widened
  msg := pg_temp.cdu_upload(v.pm_uid, (select id from cdf where k = 'open'), 'output.png');
  insert into cdu values ('3a page_manager still uploads for his own item in design', msg is null, coalesce(msg, 'ok'));
  msg := pg_temp.cdu_upload(v.pm_uid, (select id from cdf where k = 'sched'), 'output.png');
  insert into cdu values ('3b page_manager still refused for his scheduled item', coalesce(msg, '') like '42501%', coalesce(msg, 'went in'));
  -- 4. rule 11
  insert into cdu values ('4a can_write_private_design + «private design upload» unchanged',
    (select d from cdu_before) = pg_get_functiondef('public.can_write_private_design(uuid)'::regprocedure)
    and (select p from cdu_before) is not distinct from
        (select with_check from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'private design upload'), '');
  insert into cdu values ('4b the save RPCs changed only in their one permission check',
    replace((select sv from cdu_before), 'public.can_write_private_design(p_content_id)', '(public.can_write_private_design(p_content_id) or public.claude_can_upload_design(p_content_id))')
      = pg_get_functiondef('public.save_private_design_version(uuid,text,text,uuid,jsonb,uuid)'::regprocedure)
    and replace((select sc from cdu_before), 'public.can_write_private_design(p_content_id)', '(public.can_write_private_design(p_content_id) or public.claude_can_upload_design(p_content_id))')
      = pg_get_functiondef('public.save_private_carousel(uuid,text[],jsonb)'::regprocedure), '');
end $$;

-- 5. the save RPCs the runs call right after upload_image
do $$
declare
  v cdx%rowtype; msg text; pre_v text; pre_c text; nm text; nm1 text; nm2 text; got text; slides jsonb;
  img uuid; car uuid; sch uuid;
begin
  select * into v from cdx;
  select id into img from cdf where k = 'open';
  select id into car from cdf where k = 'car';
  select id into sch from cdf where k = 'sched';
  pre_v := substring((select sv from cdu_before) from $re$prefix constant text\s*:=\s*'([^']*)'$re$);
  pre_c := substring((select sc from cdu_before) from $re$prefix constant text\s*:=\s*'([^']*)'$re$);
  if pre_v is null or pre_c is null then raise exception 'could not read the URL prefix of the live save RPCs'; end if;

  -- 5a image: upload (as Claude) then save_private_design_version
  nm := img::text || '/' || gen_random_uuid()::text || '/output.png';
  msg := pg_temp.cdu_put(v.claude_uid, nm);
  if msg is null then
    msg := pg_temp.cdu_call(v.claude_uid, format('select public.save_private_design_version(%L::uuid, %L, null, null, %L::jsonb, %L::uuid)',
      img, pre_v || nm, '{"source":"live-test"}',
      (select xr_v.id from public.design_versions xr_v where xr_v.content_id = img order by xr_v.created_at desc, xr_v.id desc limit 1)));
  end if;
  select design_file_url into got from public.content_items where id = img;
  insert into cdu values ('5a Claude saves the image design (save_private_design_version)', msg is null and got = pre_v || nm,
    coalesce(msg, 'ok') || ' · design_file_url set ' || (got is not distinct from pre_v || nm)::text);

  -- 5b carousel: two slides uploaded by Claude then save_private_carousel
  nm1 := car::text || '/' || gen_random_uuid()::text || '/output.png';
  nm2 := car::text || '/' || gen_random_uuid()::text || '/output.png';
  msg := coalesce(pg_temp.cdu_put(v.claude_uid, nm1), pg_temp.cdu_put(v.claude_uid, nm2));
  if msg is null then
    msg := pg_temp.cdu_call(v.claude_uid, format('select public.save_private_carousel(%L::uuid, %L::text[], %L::jsonb)',
      car, array[pre_c || nm1, pre_c || nm2], '{"source":"live-test"}'));
  end if;
  select carousel_slides into slides from public.content_items where id = car;
  insert into cdu values ('5b Claude saves the carousel (save_private_carousel)', msg is null and slides = to_jsonb(array[pre_c || nm1, pre_c || nm2]),
    coalesce(msg, 'ok') || ' · carousel_slides set ' || (slides is not distinct from to_jsonb(array[pre_c || nm1, pre_c || nm2]))::text);

  -- 5c/5d still refused for a scheduled item (the permission check comes first in both RPCs)
  msg := pg_temp.cdu_call(v.claude_uid, format('select public.save_private_design_version(%L::uuid, %L, null, null, %L::jsonb, null)',
    sch, pre_v || sch::text || '/' || gen_random_uuid()::text || '/output.png', '{}'));
  insert into cdu values ('5c Claude refused: save_private_design_version on a scheduled item', coalesce(msg, '') like '%غير مسموح بتعديل التصميم%', coalesce(msg, 'went through'));
  msg := pg_temp.cdu_call(v.claude_uid, format('select public.save_private_carousel(%L::uuid, %L::text[], %L::jsonb)',
    sch, array[pre_c || sch::text || '/a/output.png', pre_c || sch::text || '/b/output.png'], '{}'));
  insert into cdu values ('5d Claude refused: save_private_carousel on a scheduled item', coalesce(msg, '') like '%غير مسموح بتعديل التصميم%', coalesce(msg, 'went through'));
end $$;
select step, ok, detail from cdu order by step;
do $$ begin if exists (select 1 from cdu where not ok) then raise exception 'claude-design-upload live check failed'; end if; end $$;
rollback;
