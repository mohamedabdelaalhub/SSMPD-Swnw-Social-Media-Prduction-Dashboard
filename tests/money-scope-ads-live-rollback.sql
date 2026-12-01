-- Live dry-run for 20261201170000_money_scope_ads.sql («فصل الأرقام المالية» PR3 — ads). ONE transaction ending in ROLLBACK, run as
-- postgres AFTER PR1 (20261201140000) is applied. Nothing is kept (including the approver's test import below).
-- The migration body is copied verbatim between the markers (tests/money-scope-ads-sql.cjs checks it).
-- Real accounts (primary or extra role): page_manager, designer, approver (none of them with a finance role), general_manager,
-- accountant, financial_manager, + up to 2 accounts with an EXTRA finance role.
-- Expected:
--   non-money roles — no direct row of ad_campaigns / meta_ad_performance_lifetime / media_buyer_plans / media_buyer_actions; every
--     vw_meta_* / vw_content_* view refused (42501) for everyone; ads_safe_rows: money_hidden, the same number of rows the money roles
--     get, no money key (ads_money_key) anywhere; spend limits: no row; ai_clip_overview: no *_egp / usd key (percent instead);
--   money roles — direct rows identical to before; ads_safe_rows rows identical to the direct read; limits + clips identical;
--   approver — can still insert into ad_campaigns and clear it through ad_campaigns_clear (inside this transaction);
--   report_access — only the page manager's ad_funnel / patient_sources rows are gone;
--   «invoker reading money» rows list SECURITY INVOKER functions / security_invoker views that read the closed tables — review.
begin;
savepoint ad_guard;
select set_config('ad_live.in_txn', 'yes', true);
create temp table ad_res(n serial, step text, who text, expected text, actual text, ok boolean);
create temp table ad_calls(phase text, who text, kind text, call text, status text, val jsonb);
create temp table ad_people(label text, admin_id uuid, user_id uuid, kind text);
create temp table ad_reports_before as select report_code, role from public.report_access;
do $p$
declare fin text[] := array['super_admin', 'general_manager', 'financial_manager', 'accountant']; r record;
begin
  if current_setting('ad_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق PR1 (20261201140000) الأول'; end if;
  for r in select * from (values ('page_manager', 'none'), ('designer', 'none'), ('approver', 'none'), ('general_manager', 'all'), ('accountant', 'all'), ('financial_manager', 'all')) v(role, kind) loop
    insert into ad_people select r.role, a.id, a.user_id, r.kind from public.admins a
     where a.active and a.user_id is not null and (a.role = r.role or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = r.role))
       and (r.kind = 'all' and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin) and x.role <> r.role)
            or r.kind = 'none' and a.role <> all(fin) and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin)))
     order by (a.role = r.role) desc, a.created_at limit 1;
  end loop;
  insert into ad_people select 'extra finance role (' || a.role || ' + ' || x.role || ')', a.id, a.user_id, 'all' from public.admin_extra_roles x join public.admins a on a.id = x.admin_id
   where a.active and a.user_id is not null and x.role = any(fin) and a.role <> all(fin) limit 2;
  insert into ad_res(step, who, expected, actual, ok) values ('accounts', (select string_agg(label, ', ') from ad_people), 'page manager + approver + a money role at least',
    (select count(*)::text from ad_people), exists (select 1 from ad_people where label = 'page_manager') and exists (select 1 from ad_people where label = 'approver') and exists (select 1 from ad_people where kind = 'all'));
end
$p$;
create or replace function pg_temp.ad_probe(p_phase text) returns void language plpgsql as $probe$
declare p record; c text; v jsonb; st text; n bigint; s numeric;
  calls text[] := array['direct ad_campaigns', 'direct meta_ad_performance_lifetime', 'direct media_buyer_plans', 'direct media_buyer_actions',
                        'view vw_meta_ad_performance', 'view vw_content_intelligence_patterns',
                        'safe ad_campaigns', 'safe vw_meta_ad_performance', 'safe vw_meta_specialty_performance', 'safe vw_meta_creative_performance',
                        'safe vw_content_meta_performance', 'safe vw_content_intelligence_patterns', 'safe media_buyer_plans', 'safe media_buyer_actions',
                        'limits actual', 'limits committed', 'ai_clip_overview'];
begin
  for p in select * from ad_people loop
    foreach c in array calls loop
      if c like 'safe %' and p_phase = 'before' then continue; end if;
      st := 'ok'; v := null;
      begin
        perform set_config('request.jwt.claim.sub', p.user_id::text, true);
        perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        if c = 'direct ad_campaigns' then select count(*), coalesce(sum(amount_spent), 0) into n, s from public.ad_campaigns; v := jsonb_build_object('rows', n, 'sum', s);
        elsif c like 'direct %' then execute format('select to_jsonb(count(*)) from public.%I', substr(c, 8)) into v;
        elsif c like 'view %' then execute format('select to_jsonb(count(*)) from public.%I', substr(c, 6)) into v;
        elsif c like 'safe %' then execute 'select public.ads_safe_rows($1)' into v using substr(c, 6);
        elsif c = 'limits actual' then select coalesce(jsonb_agg(to_jsonb(x)), '[]') into v from public.ads_actual_limits_status() x;
        elsif c = 'limits committed' then select coalesce(jsonb_agg(to_jsonb(x)), '[]') into v from public.ads_limits_status() x;
        else v := public.ai_clip_overview(null); end if;
        execute 'reset role';
      exception when others then st := 'error ' || sqlstate; v := to_jsonb(left(sqlerrm, 100));
      end;
      execute 'reset role';
      insert into ad_calls values (p_phase, p.label, p.kind, c, st, v);
    end loop;
  end loop;
end
$probe$;
select pg_temp.ad_probe('before');
-- >>> body >>>
do $$ begin
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق فصل الأرقام PR1 (20261201140000) أولًا'; end if;
  if to_regprocedure('public.ads_safe_rows(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- ---------- helpers ----------
create function public.ads_money_key(k text) returns boolean language sql immutable parallel safe set search_path = pg_catalog as $$
  -- rel_* (ratio-preserving cost indices, see ads_safe_rows) are not money
  select k !~ '^rel_' and (k ~ '^(amount_spent|spend|spent|cpc|cpm|cpl|cost|budget|daily_budget|total_budget|lifetime_budget|bid|bid_amount|revenue|roas|amount|value|committed|remaining|new_budget|old_budget|current_budget|proposed_budget)$'
      or k ~ '(^|_)cost_per_' or k ~ '(^|_)(cpc|cpm|cpl)$' or k ~ '(_spend|_spent|_budget|_cost|_revenue|_amount|_value|_price|_roas)$')
$$;
create function public.ads_money_strip(j jsonb, p_depth int default 3) returns jsonb
language sql immutable parallel safe set search_path = pg_catalog, public as $$
  select case jsonb_typeof(j)
    when 'object' then coalesce((select jsonb_object_agg(e.key,
        case when p_depth > 0 and jsonb_typeof(e.value) in ('object', 'array') then public.ads_money_strip(e.value, p_depth - 1) else e.value end)
      from jsonb_each(j) e where not (public.ads_money_key(e.key) and jsonb_typeof(e.value) <> 'boolean')), '{}'::jsonb)
    when 'array' then coalesce((select jsonb_agg(case when jsonb_typeof(x) in ('object', 'array') then public.ads_money_strip(x, p_depth) else x end order by n)
      from jsonb_array_elements(j) with ordinality t(x, n)), '[]'::jsonb)
    else j end
$$;
create function public.ads_num(j jsonb) returns numeric language sql immutable parallel safe set search_path = pg_catalog as $$
  select case when jsonb_typeof(j) = 'number' then (j #>> '{}')::numeric when jsonb_typeof(j) = 'string' and (j #>> '{}') ~ '^-?[0-9]+(\.[0-9]+)?$' then (j #>> '{}')::numeric end
$$;
revoke all on function public.ads_num(jsonb) from public, anon, authenticated;
revoke all on function public.ads_money_key(text) from public, anon, authenticated;
revoke all on function public.ads_money_strip(jsonb, int) from public, anon, authenticated;

-- ---------- 3) the read path ----------
create function public.ads_safe_rows(p_source text, p_filter jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare q text; r jsonb; cid uuid; not_ai boolean; k_msg numeric; k_lead numeric; k_cpm numeric;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if to_regprocedure('public.instinct_not_ai()') is not null then
    execute 'select public.instinct_not_ai()' into not_ai;
    if not coalesce(not_ai, true) then raise exception 'مش متاح لحساب المساعد' using errcode = '42501'; end if;
  end if;
  q := case p_source
    when 'ad_campaigns' then 'select coalesce(jsonb_agg(to_jsonb(t) order by t.amount_spent desc nulls last), ''[]'') from public.ad_campaigns t'
    when 'vw_meta_ad_performance' then 'select coalesce(jsonb_agg(to_jsonb(t) order by t.spend desc nulls last), ''[]'') from public.vw_meta_ad_performance t'
    when 'vw_meta_specialty_performance' then 'select coalesce(jsonb_agg(to_jsonb(t) order by t.spend desc nulls last), ''[]'') from public.vw_meta_specialty_performance t'
    when 'vw_meta_creative_performance' then 'select coalesce(jsonb_agg(to_jsonb(t) order by t.spend desc nulls last), ''[]'') from public.vw_meta_creative_performance t'
    when 'vw_content_meta_performance' then 'select coalesce(jsonb_agg(to_jsonb(t) order by t.linked_at desc nulls last), ''[]'') from public.vw_content_meta_performance t where ($1 is null or t.content_id = $1)'
    when 'vw_content_intelligence_patterns' then 'select coalesce(jsonb_agg(to_jsonb(t)), ''[]'') from public.vw_content_intelligence_patterns t'
    when 'media_buyer_plans' then 'select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc), ''[]'') from public.media_buyer_plans t'
    when 'media_buyer_actions' then 'select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc), ''[]'') from public.media_buyer_actions t'
    when 'meta_ad_performance_lifetime' then 'select coalesce(jsonb_agg(to_jsonb(t)), ''[]'') from public.meta_ad_performance_lifetime t'
    else null end;
  if q is null then raise exception 'مصدر غير معروف' using errcode = '22023'; end if;
  cid := nullif(p_filter ->> 'content_id', '')::uuid;
  execute q into r using cid;
  if public.money_scope() = 'all' then return jsonb_build_object('money_hidden', false, 'rows', r); end if;
  -- Content Intelligence ranks ads / patterns by cost (owner answer 3 (أ), 2026-12-01): a money-free role gets the same ranking
  -- from ratio-preserving indices instead of the costs — every cost divided by ONE fixed number per kind (the lowest positive cost
  -- of that kind in meta_ad_performance_lifetime), the same for ads and patterns, so «x× the best» stays right — and a spend LEVEL
  -- (0: under 300, 1: 300+, 2: 2000+, the screen's own evidence thresholds) instead of the spend. No amount leaves the server.
  if p_source in ('vw_meta_ad_performance', 'vw_content_intelligence_patterns') and jsonb_typeof(r) = 'array' then
    select min(cost_per_msg_conv) filter (where cost_per_msg_conv > 0), min(cost_per_lead) filter (where cost_per_lead > 0), min(cpm) filter (where cpm > 0)
      into k_msg, k_lead, k_cpm from public.meta_ad_performance_lifetime;
    r := coalesce((select jsonb_agg(x || jsonb_strip_nulls(jsonb_build_object(
           'rel_cost_per_msg_conv', round(public.ads_num(x -> 'cost_per_msg_conv') / nullif(k_msg, 0), 4),
           'rel_cost_per_lead', round(public.ads_num(x -> 'cost_per_lead') / nullif(k_lead, 0), 4),
           'rel_cpm', round(public.ads_num(x -> 'cpm') / nullif(k_cpm, 0), 4),
           'rel_weighted_cost_per_message', round(public.ads_num(x -> 'weighted_cost_per_message') / nullif(k_msg, 0), 4),
           'rel_weighted_cost_per_lead', round(public.ads_num(x -> 'weighted_cost_per_lead') / nullif(k_lead, 0), 4),
           'rel_weighted_cpm', round(public.ads_num(x -> 'weighted_cpm') / nullif(k_cpm, 0), 4),
           'spend_level', case when x ? 'spend' then case when coalesce(public.ads_num(x -> 'spend'), 0) >= 2000 then 2 when coalesce(public.ads_num(x -> 'spend'), 0) >= 300 then 1 else 0 end end,
           'total_spend_level', case when x ? 'total_spend' then case when coalesce(public.ads_num(x -> 'total_spend'), 0) >= 2000 then 2 when coalesce(public.ads_num(x -> 'total_spend'), 0) >= 300 then 1 else 0 end end))
         order by n) from jsonb_array_elements(r) with ordinality t(x, n)), '[]'::jsonb);
  end if;
  return jsonb_build_object('money_hidden', true, 'rows', public.ads_money_strip(r, 4));
end $$;
revoke all on function public.ads_safe_rows(text, jsonb) from public, anon;
grant execute on function public.ads_safe_rows(text, jsonb) to authenticated;

-- ---------- 1) direct SELECT only for money roles; the FOR ALL write policies split (same roles) ----------
-- the policies and view grants as they were, for an exact rollback
create table public.money_scope_ads_saved(kind text, tbl text, name text, cmd "char", roles text, qual text, chk text);
alter table public.money_scope_ads_saved enable row level security;
revoke all on public.money_scope_ads_saved from public, anon, authenticated;
do $pol$
declare t text; p record; roles text;
begin
  foreach t in array array['ad_campaigns', 'meta_ad_performance_lifetime', 'media_buyer_plans', 'media_buyer_actions'] loop
    if to_regclass('public.' || t) is null then continue; end if;
    -- every permissive SELECT / ALL policy of the table: SELECT moves to money roles, ALL keeps its writes
    for p in select pol.polname, pol.polcmd, pg_get_expr(pol.polqual, pol.polrelid) qual, pg_get_expr(pol.polwithcheck, pol.polrelid) chk,
                    array(select quote_ident(rolname) from pg_roles where oid = any(pol.polroles)) rls
               from pg_policy pol where pol.polrelid = ('public.' || t)::regclass and pol.polpermissive and pol.polcmd in ('r', '*') loop
      roles := case when cardinality(p.rls) = 0 then 'public' else array_to_string(p.rls, ', ') end;
      insert into public.money_scope_ads_saved values ('policy', t, p.polname, p.polcmd, roles, p.qual, p.chk);
      execute format('drop policy %I on public.%I', p.polname, t);
      if p.polcmd = '*' then
        execute format('create policy %I on public.%I for insert to %s with check (%s)', left(p.polname || ' insert', 63), t, roles, coalesce(p.chk, p.qual));
        execute format('create policy %I on public.%I for update to %s using (%s) with check (%s)', left(p.polname || ' update', 63), t, roles, p.qual, coalesce(p.chk, p.qual));
        execute format('create policy %I on public.%I for delete to %s using (%s)', left(p.polname || ' delete', 63), t, roles, p.qual);
      end if;
    end loop;
    execute format('create policy %I on public.%I for select to authenticated using (public.money_scope() = ''all'')', 'money roles read ' || t, t);
  end loop;
end
$pol$;

-- the CSV import clears the previous report first (DELETE … WHERE id <> …): a DELETE with a WHERE needs the rows to be visible
-- through SELECT, which the approver no longer has — the clear goes through this function, for exactly the roles of the old
-- write policy (approver / GM / super), so the import keeps working for the approver
create function public.ad_campaigns_clear() returns integer
language plpgsql security definer set search_path = pg_catalog, public as $$
declare n integer;
begin
  if public.my_admin_id() is null or not (public.has_role('approver') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'استيراد تقرير الإعلانات للمعتمد والمدير العام ومدير النظام' using errcode = '42501';
  end if;
  delete from public.ad_campaigns where true;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.ad_campaigns_clear() from public, anon;
grant execute on function public.ad_campaigns_clear() to authenticated;

-- ---------- 2) the owner-rights / derived ad views: no direct read ----------
do $v$
declare v text;
begin
  foreach v in array array['vw_meta_ad_performance', 'vw_meta_specialty_performance', 'vw_meta_creative_performance', 'vw_content_meta_performance', 'vw_content_intelligence_patterns'] loop
    if to_regclass('public.' || v) is null then continue; end if;
    insert into public.money_scope_ads_saved(kind, tbl, roles)
      select 'view_select', v, string_agg(x, ',') from unnest(array['authenticated', 'anon']) x where has_table_privilege(x, ('public.' || v)::regclass, 'SELECT');
    execute format('revoke select on public.%I from authenticated, anon', v);
  end loop;
end
$v$;

-- ---------- 4) spend limits ----------
alter function public.ads_actual_limits_status() rename to ads_actual_limits_status_before_money_scope;
alter function public.ads_limits_status() rename to ads_limits_status_before_money_scope;
revoke all on function public.ads_actual_limits_status_before_money_scope() from public, anon, authenticated;
revoke all on function public.ads_limits_status_before_money_scope() from public, anon, authenticated;
create function public.ads_actual_limits_status()
 returns table(id uuid, label text, brand text, period text, amount numeric, window_start date, window_end date, spent numeric, pct integer)
 language sql stable security definer set search_path = pg_catalog, public as $$
  -- a logged-in employee outside the money roles gets nothing; server jobs (no employee) and money roles as before
  select * from public.ads_actual_limits_status_before_money_scope() where public.my_admin_id() is null or public.money_scope() = 'all'
$$;
create function public.ads_limits_status()
 returns table(id uuid, label text, brand text, period text, amount numeric, window_start date, window_end date, committed numeric, remaining numeric, pct integer)
 language sql stable security definer set search_path = pg_catalog, public as $$
  select * from public.ads_limits_status_before_money_scope() where public.my_admin_id() is null or public.money_scope() = 'all'
$$;
revoke all on function public.ads_actual_limits_status() from public, anon;
revoke all on function public.ads_limits_status() from public, anon;
grant execute on function public.ads_actual_limits_status() to authenticated, service_role;
grant execute on function public.ads_limits_status() to authenticated, service_role;
grant execute on function public.ads_actual_limits_status_before_money_scope() to service_role;
grant execute on function public.ads_limits_status_before_money_scope() to service_role;

-- ---------- 6) AI clip budget (owner answer 3 → «ميزانية الـAI تبقى نسبة "استخدمت X%"، من غير المبلغ») ----------
-- designer / page manager: the same overview with the month's use and one clip as a PERCENT of the monthly limit, can_afford instead
-- of the remaining amount, and no EGP / USD figure (settings budget / dollar rate, per-job cost); money roles unchanged.
do $clip$ begin
  if to_regprocedure('public.ai_clip_overview(uuid)') is not null then
    execute 'alter function public.ai_clip_overview(uuid) rename to ai_clip_overview_before_money_scope';
    execute 'revoke all on function public.ai_clip_overview_before_money_scope(uuid) from public, anon, authenticated';
    execute $f$
create function public.ai_clip_overview(p_content_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $b$
declare r jsonb; b numeric; spent numeric; est numeric; remaining numeric;
begin
  r := public.ai_clip_overview_before_money_scope(p_content_id);
  if public.money_scope() = 'all' then return r || jsonb_build_object('money_hidden', false); end if;
  b := public.ads_num(r -> 'settings' -> 'monthly_budget_egp'); spent := coalesce(public.ads_num(r -> 'spent_egp'), 0);
  est := coalesce(public.ads_num(r -> 'est_clip_egp'), 0); remaining := coalesce(public.ads_num(r -> 'remaining_egp'), 0);
  return (r - 'spent_egp' - 'remaining_egp' - 'est_clip_egp') || jsonb_build_object(
    'settings', coalesce(r -> 'settings', '{}'::jsonb) - 'monthly_budget_egp' - 'usd_to_egp',
    'spent_pct', case when b > 0 then least(100, round(100 * spent / b)) end,
    'clip_pct', case when b > 0 then round(100 * est / b, 1) end,
    'can_afford', remaining >= est and coalesce(b, 0) > 0,
    'jobs', coalesce((select jsonb_agg(j - 'est_cost_usd' - 'usd_to_egp_at_submit' order by n) from jsonb_array_elements(coalesce(r -> 'jobs', '[]'::jsonb)) with ordinality t(j, n)), '[]'::jsonb),
    'money_hidden', true);
end $b$$f$;
    execute 'revoke all on function public.ai_clip_overview(uuid) from public, anon';
    execute 'grant execute on function public.ai_clip_overview(uuid) to authenticated';
  end if;
end $clip$;

-- ---------- 5) reports ----------
create table public.money_scope_ads_removed_report_access as
  select * from public.report_access where role = 'page_manager' and report_code in ('ad_funnel', 'patient_sources');
alter table public.money_scope_ads_removed_report_access enable row level security;
revoke all on public.money_scope_ads_removed_report_access from public, anon, authenticated;
delete from public.report_access where role = 'page_manager' and report_code in ('ad_funnel', 'patient_sources');

notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.ad_probe('after');

-- what the money roles read directly before = what everyone gets through ads_safe_rows now (row count)
create temp table ad_rowcount as
select substr(call, 8) src, max(case when jsonb_typeof(val) = 'number' then (val #>> '{}')::bigint else (val ->> 'rows')::bigint end) n
  from ad_calls where phase = 'before' and kind = 'all' and status = 'ok' and call like 'direct %' group by 1
union all
select substr(call, 6), max((val #>> '{}')::bigint) from ad_calls where phase = 'before' and kind = 'all' and status = 'ok' and call like 'view %' group by 1;

insert into ad_res(step, who, expected, actual, ok)
select a.call, a.who,
  case when a.call like 'view %' then 'refused 42501'
       when a.kind = 'all' and a.call not like 'safe %' and a.call <> 'ai_clip_overview' then 'identical to before'
       when a.kind = 'all' and a.call = 'ai_clip_overview' then 'before + money_hidden false (or the same refusal)'
       when a.kind = 'all' then 'money_hidden false'
       when a.call like 'direct %' then 'no row'
       when a.call like 'safe %' then 'money_hidden, same row count as the money roles, no money key'
       when a.call like 'limits %' then 'no row'
       else 'no EGP / USD key (or the same refusal as before)' end,
  a.status || ' ' || left(coalesce(a.val::text, ''), 110),
  case when a.call like 'view %' then a.status = 'error 42501'
       when a.kind = 'all' and a.call not like 'safe %' and a.call <> 'ai_clip_overview' then a.status = b.status and a.val = b.val
       when a.kind = 'all' and a.call = 'ai_clip_overview' then a.status = b.status and (a.status <> 'ok' or a.val = b.val || jsonb_build_object('money_hidden', false))
       when a.kind = 'all' then a.status = 'ok' and a.val -> 'money_hidden' = 'false'::jsonb
       when a.call = 'direct ad_campaigns' then a.status = 'ok' and (a.val ->> 'rows')::int = 0
       when a.call like 'direct %' then a.status = 'ok' and (a.val #>> '{}')::int = 0
       when a.call like 'safe %' then a.status = 'ok' and a.val -> 'money_hidden' = 'true'::jsonb
         and jsonb_array_length(a.val -> 'rows') = coalesce((select n from ad_rowcount r where r.src = substr(a.call, 6)), jsonb_array_length(a.val -> 'rows'))
         and not exists (select 1 from jsonb_path_query(a.val -> 'rows', 'strict $.**') o, jsonb_path_query(o, '$.keyvalue()') kv
                          where jsonb_typeof(o) = 'object' and public.ads_money_key(kv ->> 'key') and jsonb_typeof(kv -> 'value') <> 'boolean')
       when a.call like 'limits %' then a.status = 'ok' and jsonb_array_length(a.val) = 0
       else (a.status <> 'ok' and a.status = b.status)
         or (a.status = 'ok' and a.val -> 'money_hidden' = 'true'::jsonb and not exists (select 1 from jsonb_path_query(a.val, 'strict $.**') o, jsonb_path_query(o, '$.keyvalue()') kv
                          where jsonb_typeof(o) = 'object' and (kv ->> 'key') ~ '(_egp|usd)')) end
  from ad_calls a left join ad_calls b on b.who = a.who and b.call = a.call and b.phase = 'before' where a.phase = 'after';
-- money roles: ads_safe_rows = the direct read (same row count)
insert into ad_res(step, who, expected, actual, ok)
select 'money role: safe rows = direct rows', a.who || ' / ' || substr(a.call, 6), coalesce(r.n::text, '?') || ' rows', jsonb_array_length(a.val -> 'rows')::text,
       r.n is null or jsonb_array_length(a.val -> 'rows') = r.n
  from ad_calls a left join ad_rowcount r on r.src = substr(a.call, 6) where a.phase = 'after' and a.kind = 'all' and a.call like 'safe %' and a.status = 'ok';
-- the approver still imports
do $imp$
declare u uuid := (select user_id from ad_people where label = 'approver'); st text := 'ok'; n int;
begin
  if u is null then return; end if;
  begin
    perform set_config('request.jwt.claim.sub', u::text, true);
    execute 'set local role authenticated';
    insert into public.ad_campaigns(campaign_name, amount_spent) values ('dry-run import', 1);
    n := public.ad_campaigns_clear();
    execute 'reset role';
  exception when others then st := 'error ' || sqlstate || ' ' || left(sqlerrm, 80);
  end;
  execute 'reset role';
  insert into ad_res(step, who, expected, actual, ok) values ('approver: insert + ad_campaigns_clear (rolled back)', 'approver', 'ok', st || coalesce(' cleared ' || n, ''), st = 'ok' and n >= 1);
end
$imp$;
insert into ad_res(step, who, expected, actual, ok)
select 'report_access removed', coalesce(string_agg(b.report_code || '/' || b.role, ', '), 'none'), 'page_manager ad_funnel + patient_sources only',
       count(*)::text, coalesce(bool_and(b.role = 'page_manager' and b.report_code in ('ad_funnel', 'patient_sources')), true)
  from ad_reports_before b where not exists (select 1 from public.report_access r where r.report_code = b.report_code and r.role = b.role);
insert into ad_res(step, who, expected, actual, ok)
select 'invoker reading money (review)', n.nspname || '.' || p.proname, 'none, or used only by money roles', 'SECURITY INVOKER', true
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where not p.prosecdef and n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'EXECUTE')
   and p.prosrc ~ '(ad_campaigns|meta_ad_performance_lifetime|media_buyer_plans|media_buyer_actions|vw_meta_ad_performance|vw_meta_specialty_performance|vw_meta_creative_performance|vw_content_meta_performance|vw_content_intelligence_patterns)\M';
insert into ad_res(step, who, expected, actual, ok)
select 'VERDICT', count(*) || ' checks', 'all ok', count(*) filter (where not coalesce(ok, false)) || ' failed', bool_and(coalesce(ok, false)) from ad_res;
select n, step, who, expected, actual, ok from ad_res order by coalesce(ok, false), n;
rollback;
