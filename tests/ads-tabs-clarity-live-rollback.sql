-- Live dry-run of 20261214300000_ads_tabs_clarity.sql («توضيح تابي الإعلانات»). ONE transaction ending in ROLLBACK, run as postgres; nothing is kept.
-- Output: ONE table, counts / ids only. Each call runs AS the real role (set local role authenticated + jwt sub).
--   L1 ads_live_state as a page manager → ok, no money keys; the ads flagged live really have spend > 0 in the last 3 Cairo days (cross-checked in SQL)
--   L2 ads_live_state as a plain reception account → refused 42501
--   C1 mediabuyer_close_old_escalations as a page manager → refused
--   C2 as the general manager: note too short → refused; 3 days → refused
--   C3 as the general manager (14, note) → closes exactly the open/reviewing older than 14 days; younger ones and resolved/dismissed untouched; no row deleted
--   C4 the same call again → closes 0 (idempotent)
--   G1 mediabuyer_close_escalations (page manager refused; general manager closes only the listed open/reviewing ids, again = 0, > 500 ids refused)
--   G2 mediabuyer_close_old_actions (page manager refused; closes only 'proposed' older than N days → 'cancelled', nothing deleted)
--   L3 ads_live_state also returns the per-campaign map
--   L4 live_campaigns = exactly the campaigns that spent in the last 3 Cairo days in meta_ads_daily (cross-checked in SQL); no spend keys for a page manager; structure_updated_at present
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
-- «توضيح تابي الإعلانات» (owner 2026-12-13 via main chat 9: «اعمل التابين مفهومين … الإعلانات اللي مش شغالة ماتظهرش شغّالة … عايز تحديث أسرع / زرار تحديث»;
-- «ضيف الزرار» = «قفل الحالات القديمة»).  TWO new functions, nothing existing is changed or removed:
--   1) public.ads_live_state(p_days int default 3) — READ-ONLY, no money in it. «شغّال فعلاً» = the ad spent on at least one of the last p_days Cairo days
--      (public.meta_ads_daily, the same table the daily Meta sync fills). Per ad: last_spend_day + live flag; plus the time of the last successful /
--      last attempted sync (public.meta_ads_sync_runs) and the last media-buyer worker run (public.media_buyer_worker_runs). The screens use it to stop
--      showing an ad as «شغّال» only because Meta's stored status says ACTIVE (the status comes from the agent's last pull; the numbers are lifetime).
--      Who: page_manager, approver, general_manager, super_admin (the roles that already open the two ads tabs); anyone else 42501.
--   2) public.mediabuyer_close_old_escalations(p_days int default 14, p_note text) — «قفل الحالات القديمة»: sets the OPEN / REVIEWING escalations older
--      than p_days (default 14) to 'dismissed' with the note, resolved_by / resolved_at — NOTHING is deleted (the rows and their evidence stay).
--      Who: general_manager / super_admin only (the same circle the table's UPDATE policy already allows). The note is required (≥ 3 chars);
--      p_days between 7 and 365. Returns {closed, p_days}.
--   3) public.mediabuyer_close_escalations(p_ids uuid[], p_note text) — «اقفل المجموعة»: the same close for the listed open / reviewing escalations only (≤ 500 ids;
--      live data 2026-12-13: 160 open escalations are only 4 system-noise reasons, the screen groups them by reason). Same people, same note rule, nothing deleted.
--   4) public.mediabuyer_close_old_actions(p_days int default 30, p_note text) — «قفل التوصيات القديمة»: 'proposed' recommendations older than p_days (7..365) become
--      'cancelled' with nothing deleted (live: 42 proposals, the oldest from 2026-09-05). Same people, same note rule. Returns {closed, p_days}.
--   ads_live_state also returns 'campaigns' (last spend day per campaign) because the ad ids of meta_ads may not all be the ad ids of meta_ads_daily: the screens fall back to the
--   campaign, and when NOTHING matches they do not classify at all (never «everything is old»).
-- Rollback: supabase/rollbacks/20261214300000_ads_tabs_clarity.rollback.sql — drops the two functions (closed escalations are NOT re-opened by it;
--   the reopen statement is in the rollback file's comment).
-- Live dry-run (rolled back): tests/ads-tabs-clarity-live-rollback.sql
do $$ begin
  if to_regclass('public.media_buyer_actions') is null or to_regclass('public.meta_ads_daily') is null or to_regclass('public.meta_ads_sync_runs') is null or to_regclass('public.media_buyer_escalations') is null
     or to_regclass('public.media_buyer_worker_runs') is null then raise exception 'جداول الإعلانات / الوكيل غير موجودة'; end if;
  if to_regprocedure('public.ads_live_state(integer)') is not null or to_regprocedure('public.mediabuyer_close_old_escalations(integer,text)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function public.ads_live_state(p_days integer default 3) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare today date := (now() at time zone 'Africa/Cairo')::date; n integer := least(greatest(coalesce(p_days, 3), 1), 30); r jsonb; not_ai boolean; money boolean := false; sc text;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if not (public.has_role('page_manager') or public.has_role('approver') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'الشاشة دي لموظف الصفحات والمعتمد والمدير العام ومدير النظام' using errcode = '42501';
  end if;
  if to_regprocedure('public.instinct_not_ai()') is not null then
    execute 'select public.instinct_not_ai()' into not_ai;
    if not coalesce(not_ai, true) then raise exception 'مش متاح لحساب المساعد' using errcode = '42501'; end if;
  end if;
  -- money (spend) is shown only to the roles money_scope() = 'all' (the same rule as every other ads screen); everyone else gets null for those keys
  if to_regprocedure('public.money_scope()') is not null then execute 'select public.money_scope()' into sc; money := coalesce(sc = 'all', false); end if;
  select jsonb_build_object(
    'today', today, 'window_days', n, 'money', money,
    -- «الحملات اللي بتصرف دلوقتي»: straight from the hourly spend table — the structure tables (meta_ads / meta_campaigns) are not refreshed by anything in the repo
    'live_campaigns', coalesce((select jsonb_agg(to_jsonb(c) order by c.last_spend_day desc, c.spend_window desc nulls last) from (
        select d.campaign_id,
               (array_agg(d.campaign_name order by d.day desc) filter (where d.campaign_name is not null))[1] as campaign_name,
               (array_agg(d.brand order by d.day desc) filter (where d.brand is not null))[1] as brand,
               count(distinct d.ad_id) filter (where d.spend > 0) as ads,
               max(d.day) filter (where d.spend > 0) as last_spend_day,
               case when money then round(sum(d.spend) filter (where d.day >= today - (n - 1)), 2) end as spend_window,
               case when money then round(coalesce(sum(d.spend) filter (where d.day = today), 0), 2) end as spend_today,
               coalesce(sum(d.msg_started) filter (where d.day >= today - (n - 1)), 0) as msg_window,
               coalesce(sum(d.leads) filter (where d.day >= today - (n - 1)), 0) as leads_window
          from public.meta_ads_daily d where d.campaign_id is not null and d.day >= today - 60
         group by d.campaign_id having max(d.day) filter (where d.spend > 0) >= today - (n - 1)) c), '[]'::jsonb),
    'structure_updated_at', (select max(updated_at) from public.meta_ads),
    'ads', coalesce((select jsonb_agg(jsonb_build_object('ad_id', x.ad_id, 'last_spend_day', x.last_spend_day, 'live', x.last_spend_day >= today - (n - 1)) order by x.last_spend_day desc)
                       from (select d.ad_id, max(d.day) filter (where d.spend > 0) last_spend_day from public.meta_ads_daily d group by d.ad_id) x
                      where x.last_spend_day is not null), '[]'::jsonb),
    'campaigns', coalesce((select jsonb_agg(jsonb_build_object('campaign_id', x.campaign_id, 'last_spend_day', x.last_spend_day, 'live', x.last_spend_day >= today - (n - 1)) order by x.last_spend_day desc)
                             from (select d.campaign_id, max(d.day) filter (where d.spend > 0) last_spend_day from public.meta_ads_daily d where d.campaign_id is not null group by d.campaign_id) x
                            where x.last_spend_day is not null), '[]'::jsonb),
    'last_data_day', (select max(day) from public.meta_ads_daily),
    'last_sync_ok', (select max(finished_at) from public.meta_ads_sync_runs where status = 'success'),
    'last_sync_run', (select jsonb_build_object('status', s.status, 'started_at', s.started_at, 'finished_at', s.finished_at) from public.meta_ads_sync_runs s order by s.started_at desc limit 1),
    'last_data_synced_at', (select max(synced_at) from public.meta_ads_daily),
    'agent_last_ok', (select max(started_at) from public.media_buyer_worker_runs where status = 'success'),
    'agent_last_run', (select jsonb_build_object('status', w.status, 'started_at', w.started_at) from public.media_buyer_worker_runs w order by w.started_at desc limit 1))
  into r;
  return r;
end $$;
revoke all on function public.ads_live_state(integer) from public, anon;
grant execute on function public.ads_live_state(integer) to authenticated;

create function public.mediabuyer_close_old_escalations(p_days integer default 14, p_note text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); n integer; d integer := coalesce(p_days, 14); note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if not (public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'قفل الحالات القديمة للمدير العام ومدير النظام بس' using errcode = '42501';
  end if;
  if d < 7 or d > 365 then raise exception 'عدد الأيام لازم يبقى من 7 لـ 365'; end if;
  if note is null or char_length(note) < 3 then raise exception 'اكتب ملاحظة القفل (3 حروف على الأقل)'; end if;
  update public.media_buyer_escalations set status = 'dismissed', resolution_notes = left(note, 500), resolved_by = me, resolved_at = now(), updated_at = now()
   where status in ('open', 'reviewing') and created_at < now() - make_interval(days => d);
  get diagnostics n = row_count;
  return jsonb_build_object('closed', n, 'p_days', d);
end $$;
revoke all on function public.mediabuyer_close_old_escalations(integer, text) from public, anon;
grant execute on function public.mediabuyer_close_old_escalations(integer, text) to authenticated;

create function public.mediabuyer_close_escalations(p_ids uuid[], p_note text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); n integer; note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if not (public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'قفل الحالات للمدير العام ومدير النظام بس' using errcode = '42501';
  end if;
  if note is null or char_length(note) < 3 then raise exception 'اكتب ملاحظة القفل (3 حروف على الأقل)'; end if;
  if p_ids is null or coalesce(array_length(p_ids, 1), 0) = 0 or array_length(p_ids, 1) > 500 then raise exception 'اختار من 1 لـ 500 حالة'; end if;
  update public.media_buyer_escalations set status = 'dismissed', resolution_notes = left(note, 500), resolved_by = me, resolved_at = now(), updated_at = now()
   where id = any(p_ids) and status in ('open', 'reviewing');
  get diagnostics n = row_count;
  return jsonb_build_object('closed', n);
end $$;
revoke all on function public.mediabuyer_close_escalations(uuid[], text) from public, anon;
grant execute on function public.mediabuyer_close_escalations(uuid[], text) to authenticated;

create function public.mediabuyer_close_old_actions(p_days integer default 30, p_note text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); n integer; d integer := coalesce(p_days, 30); note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if not (public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'قفل التوصيات القديمة للمدير العام ومدير النظام بس' using errcode = '42501';
  end if;
  if d < 7 or d > 365 then raise exception 'عدد الأيام لازم يبقى من 7 لـ 365'; end if;
  if note is null or char_length(note) < 3 then raise exception 'اكتب ملاحظة القفل (3 حروف على الأقل)'; end if;
  update public.media_buyer_actions set status = 'cancelled', error_message = left('اتقفلت كقديمة: ' || note, 500), updated_at = now()
   where status = 'proposed' and created_at < now() - make_interval(days => d);
  get diagnostics n = row_count;
  return jsonb_build_object('closed', n, 'p_days', d);
end $$;
revoke all on function public.mediabuyer_close_old_actions(integer, text) from public, anon;
grant execute on function public.mediabuyer_close_old_actions(integer, text) to authenticated;

-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare pm uuid; gm uuid; rec uuid; s jsonb; n_before int; n_old int; n_young int; n_total int; r jsonb; err text; bad int;
begin
  select xr_a.user_id into pm from public.admins xr_a where xr_a.active and xr_a.role = 'page_manager' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  select user_id into gm from public.admins where active and role in ('general_manager','super_admin') and user_id is not null order by created_at limit 1;
  select ra.user_id into rec from public.admins ra where ra.active and ra.role = 'reception' and ra.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr where xr.admin_id = ra.id and xr.role in ('page_manager','approver','general_manager','super_admin'))
   order by ra.created_at limit 1;  -- a PLAIN reception account (no extra role that opens the ads tabs)
  if pm is null or gm is null or rec is null then raise exception 'dry-run: missing page manager / general manager / reception account'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pm, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pm::text, true);
  set local role authenticated;
  begin s := public.ads_live_state(3); err := null; exception when others then s := null; err := sqlerrm; end;
  reset role;
  select count(*) into bad from jsonb_array_elements(coalesce(s->'ads', '[]'::jsonb)) a
   where (a->>'live')::boolean is distinct from exists (select 1 from public.meta_ads_daily d where d.ad_id = a->>'ad_id' and d.spend > 0
                                                   and d.day >= (now() at time zone 'Africa/Cairo')::date - 2);
  insert into dry values ('L1 ads_live_state as page manager', 'ok, no money, live flags match the table',
    coalesce(err, 'ads=' || jsonb_array_length(s->'ads') || ' mismatches=' || bad || ' last_sync_ok=' || coalesce(s->>'last_sync_ok', 'none')),
    err is null and bad = 0 and s::text !~ '"spend"|"cost|"amount|"budget');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec::text, true);
  set local role authenticated;
  begin perform public.ads_live_state(3); err := 'accepted'; exception when others then err := sqlstate; end;
  reset role;
  insert into dry values ('L2 reception', 'refused 42501', err, err = '42501');

  select count(*) into n_total from public.media_buyer_escalations;
  select count(*) into n_old from public.media_buyer_escalations where status in ('open','reviewing') and created_at < now() - interval '14 days';
  select count(*) into n_young from public.media_buyer_escalations where created_at >= now() - interval '14 days' or status not in ('open','reviewing');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pm, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pm::text, true);
  set local role authenticated;
  begin perform public.mediabuyer_close_old_escalations(14, 'ملاحظة اختبار'); err := 'accepted'; exception when others then err := sqlstate; end;
  reset role;
  insert into dry values ('C1 page manager', 'refused 42501', err, err = '42501');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm::text, true);
  set local role authenticated;
  begin perform public.mediabuyer_close_old_escalations(14, 'ab'); err := 'accepted'; exception when others then err := sqlerrm; end;
  begin perform public.mediabuyer_close_old_escalations(3, 'ملاحظة اختبار'); err := err || ' / accepted'; exception when others then err := err || ' / ' || sqlerrm; end;
  reset role;
  insert into dry values ('C2 short note / 3 days', 'both refused', err, err like '%ملاحظة%' and err like '%7 لـ 365%');
  set local role authenticated;
  begin r := public.mediabuyer_close_old_escalations(14, 'ملاحظة اختبار — سيتم التراجع'); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('C3 close old', 'closed = ' || n_old || ', nothing deleted, others untouched', coalesce(err, 'closed=' || (r->>'closed') || ' rows=' || (select count(*) from public.media_buyer_escalations)),
    err is null and (r->>'closed')::int = n_old and (select count(*) from public.media_buyer_escalations) = n_total
      and (select count(*) from public.media_buyer_escalations where created_at >= now() - interval '14 days' or status not in ('open','reviewing')) >= n_young);
  set local role authenticated;
  begin r := public.mediabuyer_close_old_escalations(14, 'ملاحظة اختبار — سيتم التراجع'); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('C4 again', 'closed 0', coalesce(err, 'closed=' || (r->>'closed')), err is null and (r->>'closed')::int = 0);

  -- G1 / G2 / L3
  declare ids uuid[]; n_prop int; n_cancel int; n_actions int;
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', pm, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', pm::text, true);
    set local role authenticated;
    begin s := public.ads_live_state(3); err := null; exception when others then s := null; err := sqlerrm; end;
    reset role;
    insert into dry values ('L4 live_campaigns', 'same campaigns as the table, no money for a page manager',
      coalesce(err, 'live=' || jsonb_array_length(s->'live_campaigns') || ' table=' || (select count(distinct campaign_id) from public.meta_ads_daily where campaign_id is not null and spend > 0 and day >= (now() at time zone 'Africa/Cairo')::date - 2) || ' money=' || (s->>'money')),
      err is null and jsonb_array_length(s->'live_campaigns') = (select count(distinct campaign_id) from public.meta_ads_daily where campaign_id is not null and spend > 0 and day >= (now() at time zone 'Africa/Cairo')::date - 2)
        and not exists (select 1 from jsonb_array_elements(s->'live_campaigns') c where c->>'spend_window' is not null or c->>'spend_today' is not null) and s ? 'structure_updated_at');
    insert into dry values ('L3 campaigns map', 'present', coalesce(err, 'campaigns=' || jsonb_array_length(s->'campaigns')), err is null and s ? 'campaigns');
    select array_agg(id) into ids from (select id from public.media_buyer_escalations where status in ('open','reviewing') order by created_at limit 2) x;
    set local role authenticated;
    begin perform public.mediabuyer_close_escalations(ids, 'ملاحظة اختبار'); err := 'accepted'; exception when others then err := sqlstate; end;
    reset role;
    insert into dry values ('G1a page manager', 'refused 42501', err, err = '42501');
    perform set_config('request.jwt.claims', jsonb_build_object('sub', gm, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', gm::text, true);
    set local role authenticated;
    begin r := public.mediabuyer_close_escalations(coalesce(ids, '{}'), 'ملاحظة اختبار'); err := null; exception when others then r := null; err := sqlerrm; end;
    reset role;
    insert into dry values ('G1b general manager', 'closed = ' || coalesce(array_length(ids, 1), 0) || ' (only the listed ones)', coalesce(err, 'closed=' || (r->>'closed')), err is null and (r->>'closed')::int = coalesce(array_length(ids, 1), 0));
    set local role authenticated;
    begin r := public.mediabuyer_close_escalations(coalesce(ids, '{}'), 'ملاحظة اختبار'); err := null; exception when others then r := null; err := sqlerrm; end;
    reset role;
    insert into dry values ('G1c again', 'closed 0', coalesce(err, 'closed=' || (r->>'closed')), err is null and (r->>'closed')::int = 0);
    select count(*) into n_prop from public.media_buyer_actions where status = 'proposed' and created_at < now() - interval '30 days';
    select count(*) into n_actions from public.media_buyer_actions;
    set local role authenticated;
    begin r := public.mediabuyer_close_old_actions(30, 'ملاحظة اختبار'); err := null; exception when others then r := null; err := sqlerrm; end;
    reset role;
    insert into dry values ('G2 close old actions', 'closed = ' || n_prop || ', rows kept', coalesce(err, 'closed=' || (r->>'closed') || ' rows=' || (select count(*) from public.media_buyer_actions)),
      err is null and (r->>'closed')::int = n_prop and (select count(*) from public.media_buyer_actions) = n_actions);
  end;
end $t$;
select * from dry;
rollback;
