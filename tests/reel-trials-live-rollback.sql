-- Live dry-run for 20261212975000_reel_trials.sql («تجارب الريلز»). ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept
-- (no trial row, no setting, no function). The migration body is copied verbatim between the markers (tests/reel-trials-sql.cjs checks it).
-- Real accounts (primary or extra role, first active one of each): page_manager, approver, general_manager, super_admin (allowed),
-- designer, customer_service (refused).
-- Expected (one row per check in the final SELECT, all ok = true):
--   reel_trials_overview: ok for page_manager / approver (can_manage false) and general_manager / super_admin (can_manage true);
--                         refused 42501 for designer / customer_service;
--   set_reel_trials_enabled: refused 42501 for page_manager / approver; general_manager turns it on and off (window and days kept);
--   claim_reel_trial: with the window set to today inside this transaction, the newest Instagram reel job of each page is claimed once
--                     and a second reel of the same page that day is not (skipped when a page has no reel job);
--   measure_reel_trials / reel_trials_report run as service_role; nothing outside reel_trials / social_settings is written.
begin;
select set_config('rt_live.in_txn', 'yes', true);
create temp table rt_res(n serial, step text, who text, expected text, actual text, ok boolean);
create temp table rt_people(label text, admin_id uuid, user_id uuid);
create temp table rt_counts as select (select count(*) from public.meta_publish_jobs) j, (select count(*) from public.post_insights) i, (select count(*) from public.content_items) c;
do $p$
declare r text;
begin
  if current_setting('rt_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  foreach r in array array['page_manager', 'approver', 'general_manager', 'super_admin', 'designer', 'customer_service'] loop
    insert into rt_people select r, a.id, a.user_id from public.admins a
     where a.active and a.user_id is not null and (a.role = r or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = r))
       and (r not in ('designer', 'customer_service') or (a.role not in ('page_manager', 'approver', 'general_manager', 'super_admin')
            and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('page_manager', 'approver', 'general_manager', 'super_admin'))))
       and (r <> 'page_manager' or (a.role not in ('general_manager', 'super_admin') and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('general_manager', 'super_admin'))))
       and (r <> 'approver' or (a.role not in ('general_manager', 'super_admin') and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('general_manager', 'super_admin'))))
     order by (a.role = r) desc, a.created_at limit 1;
  end loop;
end
$p$;

-- >>> body >>>
do $$ begin
  if to_regclass('public.meta_publish_jobs') is null or to_regclass('public.post_insights') is null or to_regclass('public.social_settings') is null then
    raise exception 'meta_publish_jobs / post_insights / social_settings ناقصين';
  end if;
  if to_regprocedure('public.has_role(text)') is null or to_regprocedure('public.can_manage_all_content()') is null then
    raise exception 'has_role / can_manage_all_content ناقصين';
  end if;
  if to_regclass('public.reel_trials') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table public.reel_trials (
  job_id          uuid primary key references public.meta_publish_jobs(id) on delete cascade,
  brand           text not null check (brand in ('sono','dr_dina')),
  content_id      uuid references public.content_items(id) on delete set null,
  trial_day       date not null,
  -- claimed: the publisher picked it and is sending it as a trial · live: Instagram accepted it as a trial
  -- unsupported: Instagram refused the trial, the reel went out normally (the day stays used: the next reel would be refused too)
  -- failed: the publish itself failed (the day is free again) · measured: 72 h numbers frozen
  status          text not null default 'claimed' check (status in ('claimed','live','unsupported','failed','measured')),
  trial_error     text,
  published_at    timestamptz,
  views_72h       integer,
  reach_72h       integer,
  shares_72h      integer,
  saves_72h       integer,
  follows_72h     integer,
  baseline_views  numeric,
  baseline_posts  integer,
  measured_at     timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
-- one trial per page per day (a failed publish frees the day)
create unique index reel_trials_one_per_page_day on public.reel_trials (brand, trial_day) where status <> 'failed';
create index reel_trials_status_idx on public.reel_trials (status, published_at);
alter table public.reel_trials enable row level security;
revoke all on public.reel_trials from public, anon, authenticated;
grant select, insert, update on public.reel_trials to service_role;

create trigger trg_reel_trials_updated before update on public.reel_trials
  for each row execute function public.touch_updated_at();

insert into public.social_settings (key, value)
values ('reel_trials', '{"enabled": false, "start": "2026-12-19", "end": "2026-12-31", "days": [6, 1, 3]}'::jsonb)
on conflict (key) do nothing;

-- ---------- the publisher's question: is this job today's trial for its page? ----------
create function public.claim_reel_trial(p_job uuid) returns boolean
language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  j record; cfg jsonb; d date := (now() at time zone 'Africa/Cairo')::date; fmt text; n int; prior text;
begin
  select id, brand, content_id, publish_instagram into j from public.meta_publish_jobs where id = p_job;
  if not found or not j.publish_instagram or j.brand not in ('sono','dr_dina') then return false; end if;
  select status into prior from public.reel_trials where job_id = p_job;
  if found then return prior in ('claimed','live'); end if;   -- a retry of the same job keeps its first answer
  select value into cfg from public.social_settings where key = 'reel_trials';
  if cfg is null or not coalesce((cfg->>'enabled')::boolean, false) then return false; end if;
  if d < (cfg->>'start')::date or d > (cfg->>'end')::date then return false; end if;
  if not (cfg->'days') @> to_jsonb(extract(dow from d)::int) then return false; end if;
  select content_format into fmt from public.content_items where id = j.content_id;
  if fmt is distinct from 'video' then return false; end if;
  insert into public.reel_trials (job_id, brand, content_id, trial_day) values (p_job, j.brand, j.content_id, d)
  on conflict do nothing;
  get diagnostics n = row_count;
  return n > 0;
end $$;

-- ---------- 72 hours after: freeze the numbers and the page's normal median ----------
create function public.reel_trial_baseline(p_brand text, p_before timestamptz) returns table (median numeric, posts integer)
language sql stable security definer set search_path = pg_catalog, public as $$
  select percentile_cont(0.5) within group (order by p.ig_views)::numeric, count(*)::int
    from public.post_insights p
    join public.meta_publish_jobs j on j.id = p.job_id
    join public.content_items c on c.id = j.content_id
   where j.brand = p_brand and c.content_format = 'video' and j.instagram_media_id is not null and p.ig_views is not null
     and j.published_at >= p_before - interval '14 days' and j.published_at < p_before
     and not exists (select 1 from public.reel_trials t where t.job_id = j.id and t.status in ('claimed','live','measured'))
$$;

create function public.measure_reel_trials() returns integer
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r record; b record; n int := 0;
begin
  for r in
    select t.job_id, t.brand, t.published_at, i.ig_views, i.ig_reach, i.ig_shares, i.ig_saves,
           nullif(i.raw #>> '{instagram_trial,follows}', '')::numeric::int as follows
      from public.reel_trials t join public.post_insights i on i.job_id = t.job_id
     where t.status = 'live' and t.published_at <= now() - interval '72 hours'
       and i.synced_at >= t.published_at + interval '72 hours'
     for update of t skip locked
  loop
    select * into b from public.reel_trial_baseline(r.brand, r.published_at);
    update public.reel_trials set status = 'measured', measured_at = now(),
           views_72h = r.ig_views, reach_72h = r.ig_reach, shares_72h = r.ig_shares, saves_72h = r.ig_saves, follows_72h = r.follows,
           baseline_views = b.median, baseline_posts = b.posts
     where job_id = r.job_id;
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------- the document the screen and the weekly report read ----------
create function public.reel_trials_report() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare
  cfg jsonb; today date := (now() at time zone 'Africa/Cairo')::date; s date; e date; days jsonb;
  upcoming jsonb := '[]'::jsonb; results jsonb; tiles jsonb; lesson text; dd date; k int := 0;
  m_n int; m_up int; m_views numeric; m_base numeric; m_follows bigint; best record;
begin
  select value into cfg from public.social_settings where key = 'reel_trials';
  cfg := coalesce(cfg, '{"enabled": false}'::jsonb);
  s := coalesce((cfg->>'start')::date, today); e := coalesce((cfg->>'end')::date, today);
  days := coalesce(cfg->'days', '[]'::jsonb);

  -- the next 3 trial days and, per page, the reel the rule will pick (the first Instagram reel scheduled that day)
  dd := greatest(today, s);
  while dd <= e and k < 3 loop
    if days @> to_jsonb(extract(dow from dd)::int) then
      upcoming := upcoming || jsonb_build_object('day', dd, 'pages', (
        select coalesce(jsonb_agg(x order by x->>'brand' desc), '[]'::jsonb) from (
          select coalesce(
            (select jsonb_build_object('brand', t.brand, 'state', t.status, 'title', c.title, 'scheduled_at', j.scheduled_at)
               from public.reel_trials t join public.meta_publish_jobs j on j.id = t.job_id left join public.content_items c on c.id = t.content_id
              where t.brand = b.brand and t.trial_day = dd and t.status <> 'failed' limit 1),
            (select jsonb_build_object('brand', b.brand, 'state', 'planned', 'title', c.title, 'scheduled_at', j.scheduled_at)
               from public.meta_publish_jobs j join public.content_items c on c.id = j.content_id
              where j.brand = b.brand and j.publish_instagram and c.content_format = 'video'
                and j.status in ('pending','processing') and (j.scheduled_at at time zone 'Africa/Cairo')::date = dd
              order by j.scheduled_at limit 1),
            jsonb_build_object('brand', b.brand, 'state', 'none')) as x
          from (values ('sono'), ('dr_dina')) b(brand)) q));
      k := k + 1;
    end if;
    dd := dd + 1;
  end loop;

  -- every trial, newest first, with today's numbers while it is still being measured
  select coalesce(jsonb_agg(tr order by (tr->>'trial_day') desc, tr->>'brand' desc), '[]'::jsonb) into results from (
    select jsonb_build_object(
      'job_id', t.job_id, 'brand', t.brand, 'title', c.title, 'trial_day', t.trial_day, 'status', t.status,
      'trial_error', t.trial_error, 'published_at', t.published_at, 'permalink', j.instagram_permalink,
      'views', coalesce(t.views_72h, i.ig_views), 'reach', coalesce(t.reach_72h, i.ig_reach),
      'shares', coalesce(t.shares_72h, i.ig_shares), 'saves', coalesce(t.saves_72h, i.ig_saves),
      'follows', coalesce(t.follows_72h, nullif(i.raw #>> '{instagram_trial,follows}', '')::numeric::int),
      'baseline_views', coalesce(t.baseline_views, (select median from public.reel_trial_baseline(t.brand, coalesce(t.published_at, now())))),
      'hours_left', case when t.status = 'live' and t.published_at is not null
                         then greatest(0, ceil(extract(epoch from (t.published_at + interval '72 hours' - now())) / 3600))::int end,
      'measured_at', t.measured_at) as tr
    from public.reel_trials t
    join public.meta_publish_jobs j on j.id = t.job_id
    left join public.content_items c on c.id = t.content_id
    left join public.post_insights i on i.job_id = t.job_id
   where t.status <> 'failed'
  ) z;

  select count(*), count(*) filter (where views_72h > baseline_views), avg(views_72h), avg(baseline_views), sum(follows_72h)
    into m_n, m_up, m_views, m_base, m_follows
    from public.reel_trials where status = 'measured';

  tiles := jsonb_build_object(
    'this_week', (select count(*) from public.reel_trials where status in ('live','measured','unsupported') and trial_day > today - 7),
    'measured', m_n, 'beat_normal', m_up,
    'avg_trial_views', round(m_views), 'avg_normal_views', round(m_base), 'follows', m_follows);

  if m_n > 0 then
    select c.title, t.brand, t.views_72h, t.baseline_views into best
      from public.reel_trials t left join public.content_items c on c.id = t.content_id
     where t.status = 'measured' and t.baseline_views > 0 order by t.views_72h::numeric / t.baseline_views desc nulls last limit 1;
    lesson := 'من ' || m_n || ' تجربة اتقاست، ' || m_up || ' جت أعلى من الريل العادي'
      || case when m_base > 0 then '، ومتوسط مشاهدات التجربة ' || round(100 * m_views / m_base) || '٪ من العادي' else '' end
      || case when best.title is not null and best.baseline_views > 0
              then '. أحسنهم «' || best.title || '» (' || round(100 * best.views_72h / best.baseline_views) || '٪ من العادي)' else '' end
      || '.';
  end if;

  return jsonb_build_object('enabled', coalesce((cfg->>'enabled')::boolean, false), 'start', s, 'end', e, 'days', days,
    'today', today, 'upcoming', upcoming, 'results', results, 'tiles', tiles, 'lesson', lesson);
end $$;

create function public.reel_trials_overview() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare not_ai boolean;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if not (public.has_role('page_manager') or public.has_role('approver') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'تجارب الريلز لموظف الصفحات والمعتمد والمدير العام ومدير النظام' using errcode = '42501';
  end if;
  if to_regprocedure('public.instinct_not_ai()') is not null then
    execute 'select public.instinct_not_ai()' into not_ai;
    if not coalesce(not_ai, true) then raise exception 'مش متاح لحساب المساعد' using errcode = '42501'; end if;
  end if;
  return public.reel_trials_report() || jsonb_build_object('can_manage', public.can_manage_all_content());
end $$;

create function public.set_reel_trials_enabled(p_enabled boolean) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare not_ai boolean;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if not public.can_manage_all_content() then
    raise exception 'تشغيل وإيقاف تجارب الريلز للمدير العام ومدير النظام بس' using errcode = '42501';
  end if;
  if to_regprocedure('public.instinct_not_ai()') is not null then
    execute 'select public.instinct_not_ai()' into not_ai;
    if not coalesce(not_ai, true) then raise exception 'مش متاح لحساب المساعد' using errcode = '42501'; end if;
  end if;
  if p_enabled is null then raise exception 'اختار تشغيل أو إيقاف' using errcode = '22023'; end if;
  insert into public.social_settings (key, value) values ('reel_trials', jsonb_build_object('enabled', p_enabled))
  on conflict (key) do update set value = public.social_settings.value || jsonb_build_object('enabled', p_enabled), updated_at = now();
  return public.reel_trials_overview();
end $$;

revoke all on function public.claim_reel_trial(uuid) from public, anon, authenticated;
revoke all on function public.reel_trial_baseline(text, timestamptz) from public, anon, authenticated;
revoke all on function public.measure_reel_trials() from public, anon, authenticated;
revoke all on function public.reel_trials_report() from public, anon, authenticated;
grant execute on function public.claim_reel_trial(uuid) to service_role;
grant execute on function public.reel_trial_baseline(text, timestamptz) to service_role;
grant execute on function public.measure_reel_trials() to service_role;
grant execute on function public.reel_trials_report() to service_role;
revoke all on function public.reel_trials_overview() from public, anon;
revoke all on function public.set_reel_trials_enabled(boolean) from public, anon;
grant execute on function public.reel_trials_overview() to authenticated;
grant execute on function public.set_reel_trials_enabled(boolean) to authenticated;

comment on table public.reel_trials is 'تجارب الريلز على إنستجرام (المالك 2026-12-12) — تجربة واحدة لكل صفحة في يوم التجربة، والقياس بعد 72 ساعة';

notify pgrst, 'reload schema';
-- <<< body <<<

create temp table rt_calls(who text, fn text, status text, val jsonb);
do $c$
declare p record; v jsonb; st text; f text;
begin
  for p in select * from rt_people loop
    foreach f in array array['overview', 'set_true', 'set_false'] loop
      if f <> 'overview' and p.label not in ('page_manager', 'approver', 'general_manager') then continue; end if;
      st := 'ok'; v := null;
      begin
        perform set_config('request.jwt.claim.sub', p.user_id::text, true);
        perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        v := case f when 'overview' then public.reel_trials_overview() when 'set_true' then public.set_reel_trials_enabled(true) else public.set_reel_trials_enabled(false) end;
        execute 'reset role';
      exception when others then st := 'error ' || sqlstate; v := to_jsonb(left(sqlerrm, 120));
      end;
      execute 'reset role';
      insert into rt_calls values (p.label, f, st, v);
    end loop;
  end loop;
end
$c$;

insert into rt_res(step, who, expected, actual, ok)
select c.fn, c.who,
  case when c.fn = 'overview' and c.who in ('designer', 'customer_service') then 'refused 42501'
       when c.fn = 'overview' then 'ok, can_manage ' || (c.who in ('general_manager', 'super_admin'))::text
       when c.who = 'general_manager' then 'ok, enabled ' || (c.fn = 'set_true')::text
       else 'refused 42501' end,
  c.status || ' ' || left(coalesce(c.val::text, ''), 120),
  case when c.fn = 'overview' and c.who in ('designer', 'customer_service') then c.status = 'error 42501'
       when c.fn = 'overview' then c.status = 'ok' and (c.val ->> 'can_manage')::boolean = (c.who in ('general_manager', 'super_admin')) and jsonb_typeof(c.val -> 'results') = 'array'
       when c.who = 'general_manager' then c.status = 'ok' and (c.val ->> 'enabled')::boolean = (c.fn = 'set_true')
       else c.status = 'error 42501' end
from rt_calls c;
insert into rt_res(step, who, expected, actual, ok)
select 'setting kept', 'postgres', 'enabled false, 2026-12-19 … 2026-12-31, days [6,1,3]', value::text,
       value = '{"enabled": false, "start": "2026-12-19", "end": "2026-12-31", "days": [6, 1, 3]}'::jsonb
  from public.social_settings where key = 'reel_trials';

-- the publisher's rule, with the window moved to today inside this transaction
update public.social_settings set value = jsonb_build_object('enabled', true, 'start', (now() at time zone 'Africa/Cairo')::date,
  'end', (now() at time zone 'Africa/Cairo')::date, 'days', jsonb_build_array(extract(dow from (now() at time zone 'Africa/Cairo')::date)::int))
 where key = 'reel_trials';
create temp table rt_claims(brand text, job uuid, first boolean, again boolean, second_job uuid, second boolean);
grant all on rt_claims to service_role;
do $q$
declare b text; j1 uuid; j2 uuid; c1 boolean; c1b boolean; c2 boolean;
begin
  execute 'set local role service_role';
  foreach b in array array['sono', 'dr_dina'] loop
    select j.id into j1 from public.meta_publish_jobs j join public.content_items c on c.id = j.content_id
     where j.brand = b and j.publish_instagram and c.content_format = 'video' order by j.created_at desc limit 1;
    select j.id into j2 from public.meta_publish_jobs j join public.content_items c on c.id = j.content_id
     where j.brand = b and j.publish_instagram and c.content_format = 'video' and j.id <> j1 order by j.created_at desc limit 1;
    if j1 is null then continue; end if;
    c1 := public.claim_reel_trial(j1); c1b := public.claim_reel_trial(j1);
    c2 := case when j2 is null then null else public.claim_reel_trial(j2) end;
    insert into rt_claims values (b, j1, c1, c1b, j2, c2);
  end loop;
  perform public.measure_reel_trials();
  perform public.reel_trials_report();
  execute 'reset role';
end
$q$;
insert into rt_res(step, who, expected, actual, ok)
select 'claim', 'publisher ' || brand, 'first true, retry true, second reel false', first || '/' || again || '/' || coalesce(second::text, 'no second reel'),
       first and again and coalesce(not second, true) from rt_claims;
insert into rt_res(step, who, expected, actual, ok)
select 'nothing else written', 'postgres', 'same jobs / insights / items', (select j || '/' || i || '/' || c from rt_counts),
       (select j = (select count(*) from public.meta_publish_jobs) and i = (select count(*) from public.post_insights) and c = (select count(*) from public.content_items) from rt_counts);
insert into rt_res(step, who, expected, actual, ok)
select 'accounts', string_agg(label, ', '), 'page manager + approver + GM at least', count(*)::text,
       bool_or(label = 'page_manager') and bool_or(label = 'approver') and bool_or(label = 'general_manager') from rt_people;

select n, step, who, expected, actual, ok from rt_res order by n;
rollback;
