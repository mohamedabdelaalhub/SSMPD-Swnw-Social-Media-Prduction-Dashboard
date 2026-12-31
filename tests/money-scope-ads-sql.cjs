// ci:fast
// «فصل الأرقام المالية» PR3 (20261205220000, PGlite): the REAL migration + rollback over the real setup.sql ad policies
// («active admins read …» + the approver / GM / super FOR ALL write policies), an owner-rights view, the spend-limit functions.
//   page manager / designer / approver: no direct row of the money tables, no direct read of the views, ads_safe_rows gives the
//     same rows without spend / cost per result / budgets (also inside the jsonb payload); the approver still INSERTs / UPDATEs /
//     DELETEs ad_campaigns (CSV import) — the write policies were split, not removed;
//   GM / accountant / an extra finance role: direct rows + ads_safe_rows with money;
//   ads_*limits_status: empty for a page manager, rows for GM and for a server job (no employee);
//   report_access: the page manager's ad_funnel / patient_sources grants go; rollback restores policies, grants and report rows.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role;
    create table public.admins(id uuid primary key, role text, active boolean default true);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
    create function public.my_role() returns text language sql stable security definer as $$select role from public.admins where id=public.my_admin_id()$$;
    create function public.has_role(p text) returns boolean language sql stable security definer as $$
      select exists(select 1 from public.admins where id=public.my_admin_id() and active and role=p)
          or exists(select 1 from public.admin_extra_roles r join public.admins a on a.id=r.admin_id where a.id=public.my_admin_id() and a.active and r.role=p)$$;
    create function public.has_any_role(p text[]) returns boolean language sql stable security definer as $$select exists(select 1 from unnest(p) x where public.has_role(x))$$;
    create function public.is_super() returns boolean language sql stable security definer as $$select public.has_role('super_admin')$$;
    create function public.can_manage_all_content() returns boolean language sql stable security definer as $$select public.has_role('super_admin') or public.has_role('general_manager')$$;
    create function public.money_scope() returns text language sql stable security definer as $$
      select case when public.my_admin_id() is null then 'none'
        when public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager') or public.has_role('accountant') then 'all'
        when public.has_role('reception') then 'reception' else 'none' end$$;
    create table public.ad_campaigns(id uuid primary key default gen_random_uuid(), campaign_name text, amount_spent numeric, impressions bigint, reach bigint, results numeric, cost_per_result numeric, ctr numeric, link_clicks bigint, report_batch_id uuid, created_at timestamptz default now());
    create table public.meta_ad_performance_lifetime(ad_id text primary key, spend numeric, cpc numeric, cpm numeric, cost_per_lead numeric, leads int, impressions bigint, msg_conv int, cost_per_msg_conv numeric);
    create table public.media_buyer_plans(id uuid primary key default gen_random_uuid(), title text, daily_budget numeric, total_budget numeric, status text, created_at timestamptz default now());
    create table public.media_buyer_actions(id uuid primary key default gen_random_uuid(), action_type text, proposed_payload jsonb, metrics_snapshot jsonb, status text, created_at timestamptz default now());
    create view public.vw_meta_ad_performance as select p.ad_id, p.spend, p.cpc, p.cpm, p.cost_per_lead, p.leads, p.impressions, p.msg_conv, p.cost_per_msg_conv from public.meta_ad_performance_lifetime p;
    create view public.vw_meta_specialty_performance as select 'جلدية'::text specialty, sum(spend) spend, sum(leads) leads from public.meta_ad_performance_lifetime;
    create view public.vw_meta_creative_performance as select 'صورة'::text creative_type, sum(spend) spend from public.meta_ad_performance_lifetime;
    create view public.vw_content_meta_performance as select gen_random_uuid() content_id, now() linked_at, p.ad_id, p.spend from public.meta_ad_performance_lifetime p;
    create view public.vw_content_intelligence_patterns as select 'hook'::text pattern, sum(spend) total_spend, sum(leads) total_leads, avg(cost_per_msg_conv) weighted_cost_per_message, avg(cost_per_lead) weighted_cost_per_lead from public.meta_ad_performance_lifetime;
    create table public.ads_spend_limits(id uuid primary key default gen_random_uuid(), label text, brand text, period text, amount numeric, starts_on date, ends_on date, active boolean default true, created_at timestamptz default now());
    create table public.meta_ads_daily(day date, brand text, spend numeric);
    create function public.ads_plan_spend_in(q public.media_buyer_plans, a date, b date) returns numeric language sql as $$select coalesce(q.daily_budget,0)$$;
    create table public.report_access(report_code text, role text);
    insert into public.report_access values ('ad_funnel','page_manager'),('ad_funnel','general_manager'),('patient_sources','page_manager'),('lead_response','page_manager');
    grant select, insert, update, delete on all tables in schema public to authenticated;`);
  // the live policies (setup.sql) and the live limit functions
  const setup = fs.readFileSync('supabase/setup.sql', 'utf8');
  await db.exec(`alter table public.ad_campaigns enable row level security; alter table public.meta_ad_performance_lifetime enable row level security;
    alter table public.media_buyer_plans enable row level security; alter table public.media_buyer_actions enable row level security; alter table public.ads_spend_limits enable row level security;
    create policy "active admins read ad campaigns" on public.ad_campaigns for select to authenticated using (public.my_admin_id() is not null);
    create policy "approver writes ad campaigns" on public.ad_campaigns for all to authenticated
      using (public.has_role('approver') or public.has_role('general_manager') or public.has_role('super_admin'))
      with check (public.has_role('approver') or public.has_role('general_manager') or public.has_role('super_admin'));
    create policy "active admins read meta_ad_performance_lifetime" on public.meta_ad_performance_lifetime for select to authenticated using (public.my_admin_id() is not null);
    create policy "approver writes meta_ad_performance_lifetime" on public.meta_ad_performance_lifetime for all to authenticated using (has_any_role(ARRAY['approver','general_manager','super_admin'])) with check (has_any_role(ARRAY['approver','general_manager','super_admin']));
    create policy "active admins read media_buyer_plans" on public.media_buyer_plans for select to authenticated using (public.my_admin_id() is not null);
    create policy "active admins read media_buyer_actions" on public.media_buyer_actions for select to authenticated using (public.my_admin_id() is not null);`);
  assert.ok(setup.includes('create policy "active admins read ad campaigns"') && setup.includes('create policy "approver writes ad campaigns"'), 'fixture mirrors setup.sql');
  const cut = (src, a, b) => src.slice(src.indexOf(a), src.indexOf(';', src.indexOf(b)) + 1);
  const lim1 = fs.readFileSync('supabase/migrations/20261113120000_ads_leads_ingest_and_spend.sql', 'utf8');
  await db.exec(cut(lim1, 'create or replace function public.ads_actual_limits_status()', 'grant execute on function public.ads_actual_limits_status() to authenticated, service_role'));
  const lim2 = fs.readFileSync('supabase/migrations/20261027000200_ads_spend_limits.sql', 'utf8');
  await db.exec(cut(lim2, 'create or replace function public.ads_limits_status()', 'grant execute on function public.ads_limits_status() to authenticated, service_role'));
  const U = (n) => '00000000-0000-0000-0000-0000000000' + n;
  const P = { pm: U('01'), des: U('02'), appr: U('03'), gm: U('04'), acc: U('05'), pm_fm: U('06'), cs: U('07') };
  await db.exec(`insert into public.admins values ('${P.pm}','page_manager',true),('${P.des}','designer',true),('${P.appr}','approver',true),('${P.gm}','general_manager',true),
      ('${P.acc}','accountant',true),('${P.pm_fm}','page_manager',true),('${P.cs}','customer_service',true);
    insert into public.admin_extra_roles values ('${P.pm_fm}','financial_manager');
    insert into public.ad_campaigns(campaign_name, amount_spent, reach, results, cost_per_result, ctr) values ('ليزر', 5000, 9000, 50, 100, 1.2), ('أسنان', 3000, 4000, 20, 150, 0.9);
    insert into public.meta_ad_performance_lifetime values ('a1', 800, 2.5, 40, 60, 13, 20000, 40, 20), ('a2', 2500, 3, 50, 90, 28, 50000, 50, 50), ('a3', 100, 4, 80, 150, 1, 2000, 2, 50);
    insert into public.media_buyer_plans(title, daily_budget, total_budget, status) values ('خطة', 300, 9000, 'approved');
    insert into public.media_buyer_actions(action_type, proposed_payload, metrics_snapshot, status) values ('increase_budget', '{"new_budget": 400, "reason": "أداء كويس"}', '{"spend": 800, "leads": 13, "cost_per_lead": 60}', 'proposed');
    insert into public.ads_spend_limits(label, period, amount) values ('حد الشهر', 'month', 20000);
    insert into public.meta_ads_daily values ((now() at time zone 'Africa/Cairo')::date, null, 700);`);
  const as = async (who, sql) => { await db.exec(`reset role; select set_config('test.admin','${who}',false); set role authenticated;`); try { return (await db.query(sql)).rows; } finally { await db.exec('reset role'); } };
  const count = async (who, t) => (await as(who, `select count(*)::int n from public.${t}`))[0].n;
  assert.equal(await count(P.pm, 'ad_campaigns'), 2, 'before: page manager reads spend rows');
  assert.equal(Number((await as(P.pm, 'select * from public.ads_actual_limits_status()'))[0].spent), 700, 'before: page manager reads spend limits');

  const M = fs.readFileSync('supabase/migrations/20261205220000_money_scope_ads.sql', 'utf8');
  const LIVE = fs.readFileSync('tests/money-scope-ads-live-rollback.sql', 'utf8');
  assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
  await db.exec(M); await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');

  for (const t of ['ad_campaigns', 'meta_ad_performance_lifetime', 'media_buyer_plans', 'media_buyer_actions']) {
    for (const k of ['pm', 'des', 'appr', 'cs']) assert.equal(await count(P[k], t), 0, k + ': no direct row of ' + t);
    for (const k of ['gm', 'acc', 'pm_fm']) assert.ok(await count(P[k], t) > 0, k + ': direct rows of ' + t);
  }
  for (const v of ['vw_meta_ad_performance', 'vw_meta_specialty_performance', 'vw_meta_creative_performance', 'vw_content_meta_performance', 'vw_content_intelligence_patterns'])
    await assert.rejects(() => as(P.gm, `select * from public.${v}`), /permission denied/, v + ' closed to direct reads');
  // the approver still imports (insert / update / delete) — writes not removed
  await as(P.appr, `insert into public.ad_campaigns(campaign_name, amount_spent) values ('جديدة', 100)`);
  assert.equal((await as(P.gm, `select count(*)::int n from public.ad_campaigns`))[0].n, 3, 'approver insert landed');
  assert.equal((await as(P.appr, `select public.ad_campaigns_clear() n`))[0].n, 3, 'approver clears the old report (import keeps working)');
  assert.equal((await as(P.gm, `select count(*)::int n from public.ad_campaigns`))[0].n, 0);
  await as(P.appr, `insert into public.ad_campaigns(campaign_name, amount_spent, reach, results, cost_per_result, ctr) values ('ليزر', 5000, 9000, 50, 100, 1.2), ('أسنان', 3000, 4000, 20, 150, 0.9)`);
  await assert.rejects(() => as(P.pm, `select public.ad_campaigns_clear()`), /للمعتمد والمدير العام/, 'page manager cannot clear');
  await assert.rejects(() => as(P.pm, `insert into public.ad_campaigns(campaign_name) values ('x')`), /row-level security/, 'page manager still cannot write');
  // ads_safe_rows
  const safe = async (who, src, f) => (await as(who, `select public.ads_safe_rows('${src}'${f ? ", '" + JSON.stringify(f) + "'" : ''}) r`))[0].r;
  let r = await safe(P.pm, 'ad_campaigns');
  assert.equal(r.money_hidden, true); assert.deepEqual(r.rows.map((x) => x.campaign_name), ['ليزر', 'أسنان'], 'same rows, server order');
  assert.ok(r.rows.every((x) => !('amount_spent' in x) && !('cost_per_result' in x) && x.reach > 0 && x.results > 0 && x.ctr > 0), 'counts kept, money gone');
  r = await safe(P.des, 'media_buyer_actions');
  assert.deepEqual(r.rows[0].proposed_payload, { reason: 'أداء كويس' }); assert.deepEqual(r.rows[0].metrics_snapshot, { leads: 13 }, 'money inside the jsonb payloads gone');
  // Content Intelligence (answer 3 (أ)): ratio-preserving indices + spend levels, no amount
  r = await safe(P.pm, 'vw_meta_ad_performance');
  const byId = Object.fromEntries(r.rows.map((x) => [x.ad_id, x]));
  assert.deepEqual([byId.a1.rel_cost_per_msg_conv, byId.a2.rel_cost_per_msg_conv, byId.a1.rel_cost_per_lead, byId.a3.rel_cost_per_lead, byId.a1.rel_cpm, byId.a3.rel_cpm].map(Number), [1, 2.5, 1, 2.5, 1, 2], 'cost ÷ the lowest cost of its kind');
  assert.deepEqual([byId.a1.spend_level, byId.a2.spend_level, byId.a3.spend_level], [1, 2, 0], 'spend level 300+ / 2000+ / under');
  assert.ok(r.rows.every((x) => !('spend' in x) && !('cost_per_msg_conv' in x) && !('cost_per_lead' in x) && !('cpm' in x)));
  const pat = (await safe(P.des, 'vw_content_intelligence_patterns')).rows[0];
  assert.equal(Number(pat.rel_weighted_cost_per_message), 2, 'patterns use the SAME divisor as ads (avg 40 ÷ lowest ad cost 20)');
  assert.equal(pat.total_spend_level, 2); assert.ok(!('total_spend' in pat) && !('weighted_cost_per_message' in pat));
  const gmAds = (await safe(P.gm, 'vw_meta_ad_performance')).rows; assert.ok(gmAds.every((x) => !('rel_cost_per_msg_conv' in x) && 'spend' in x), 'money roles: real costs, no indices');
  r = await safe(P.appr, 'media_buyer_plans'); assert.ok(!('daily_budget' in r.rows[0]) && !('total_budget' in r.rows[0]) && r.rows[0].status === 'approved');
  for (const src of ['vw_meta_ad_performance', 'vw_meta_specialty_performance', 'vw_meta_creative_performance', 'vw_content_meta_performance', 'vw_content_intelligence_patterns', 'meta_ad_performance_lifetime']) {
    const x = await safe(P.pm, src); assert.equal(x.money_hidden, true);
    assert.ok(x.rows.length > 0 && x.rows.every((y) => !('spend' in y) && !('cpc' in y) && !('cpm' in y) && !('cost_per_lead' in y)), src + ' without money');
  }
  for (const k of ['gm', 'acc', 'pm_fm']) {
    const x = await safe(P[k], 'ad_campaigns'); assert.equal(x.money_hidden, false); assert.equal(Number(x.rows[0].amount_spent), 5000, k);
    assert.equal(Number((await safe(P[k], 'vw_meta_ad_performance')).rows[0].spend), 2500, 'ordered by spend');
  }
  await assert.rejects(() => safe(P.pm, 'admins'), /مصدر غير معروف/, 'only the listed sources');
  await assert.rejects(() => as('', `select public.ads_safe_rows('ad_campaigns')`), /سجل الدخول/);
  // limits
  assert.equal((await as(P.pm, 'select count(*)::int n from public.ads_actual_limits_status()'))[0].n, 0, 'page manager: no limits');
  assert.equal((await as(P.pm, 'select count(*)::int n from public.ads_limits_status()'))[0].n, 0);
  assert.equal(Number((await as(P.gm, 'select spent from public.ads_actual_limits_status()'))[0].spent), 700, 'GM: limits');
  assert.equal(Number((await as('', 'select spent from public.ads_actual_limits_status()'))[0].spent), 700, 'server job (no employee): limits');
  // reports
  assert.deepEqual((await db.query(`select report_code, role from public.report_access order by 1, 2`)).rows.map((x) => x.report_code + '/' + x.role),
    ['ad_funnel/general_manager', 'lead_response/page_manager'], 'page manager loses ad_funnel / patient_sources only');

  // rollback
  await db.exec(fs.readFileSync('supabase/rollbacks/20261205220000_money_scope_ads.rollback.sql', 'utf8'));
  assert.equal(await count(P.pm, 'ad_campaigns'), 2, 'rollback: page manager reads again');
  assert.equal(await count(P.appr, 'meta_ad_performance_lifetime'), 3, 'rollback: approver FOR ALL policy back');
  assert.equal((await as(P.gm, 'select count(*)::int n from public.vw_meta_ad_performance'))[0].n, 3, 'rollback: view grant back');
  assert.equal((await as(P.pm, 'select count(*)::int n from public.ads_actual_limits_status()'))[0].n, 1, 'rollback: limits open again');
  assert.equal((await db.query(`select count(*)::int n from public.report_access where role = 'page_manager'`)).rows[0].n, 3, 'rollback: report grants back');
  assert.deepEqual((await db.query(`select polname from pg_policy where polrelid = 'public.ad_campaigns'::regclass order by 1`)).rows.map((x) => x.polname),
    ['active admins read ad campaigns', 'approver writes ad campaigns'], 'rollback: exactly the old policies');
  // ads-expenses-proxy
  const px = fs.readFileSync('supabase/functions/ads-expenses-proxy/index.ts', 'utf8');
  assert.match(px, /const ALLOWED_ROLES = \["super_admin", "general_manager", "financial_manager", "accountant"\];/, 'proxy: money roles only, no page manager');
  console.log('PASS money scope ads (PGlite, real migration/rollback): money tables / views closed to non-money roles, approver writes kept, ads_safe_rows same rows without spend / cost / budgets (also in jsonb), money roles unchanged; limits empty for page manager, kept for GM / server jobs; page manager ad report grants removed; proxy money roles only; rollback exact.');
})().catch((e) => { console.error(e); process.exit(1); });
