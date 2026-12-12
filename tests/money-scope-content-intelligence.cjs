// ci:fast
// «فصل الأرقام المالية» PR3 (owner answer 3 (أ): «السيرفر يحسب الترتيب ويبعت درجة من غير فلوس، والشاشة والـprompt يستخدموا الدرجة»).
// The REAL workflow.js Content Intelligence brief (getContentAIBrief → ranking engine) is built twice on the same ads + patterns:
//   1) a money role: the rows with spend / cost per message / CPM …;
//   2) a page manager: what the REAL public.ads_safe_rows (migration 20261205220000, PGlite) sends — cost indices + spend levels,
//      no money.
// The ranking (order of the ads and patterns, their grade ⭐/🟢/🟡/🔴, confidence) must be identical; the page manager's brief must
// carry no amount (Spend / Cost/Message / CPL / CPC / CPM read «—»).
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const ADS = [
  ['a1', 'هايفو - شد الوش', 'سؤال', 'قبل/بعد', 'صورة', 'رسالة', 2400, 120, 20],
  ['a2', 'هايفو - العرض', 'رقم', 'عرض سعر', 'فيديو', 'رسالة', 900, 30, 30],
  ['a3', 'هايفو - الدكتور', 'قصة', 'ثقة', 'فيديو', 'رسالة', 350, 7, 50],
  ['a4', 'هايفو - تجربة', 'سؤال', 'ألم', 'صورة', 'رسالة', 120, 1, 120],
  ['a5', 'هايفو - شد 2', 'سؤال', 'قبل/بعد', 'صورة', 'رسالة', 2600, 125, 20.8],
].map(([id, name, hook, angle, type, cta, spend, msgs, cpm]) => ({
  ad_id: id, ad_name: name, campaign_name: 'هايفو', specialty: 'تجميل', objective: 'MESSAGES', status: 'ACTIVE', creative_group_id: 'g-' + id,
  hook_type: hook, content_angle: angle, creative_type: type, cta_type: cta, creative_title: 'عنوان ' + name, creative_body: 'نص إعلان طويل كفاية ' + name,
  spend, msg_conv: msgs, cost_per_msg_conv: Math.round((spend / msgs) * 100) / 100, leads: 0, cost_per_lead: null, impressions: msgs * 900, ctr: 1.1, cpc: 2.1, cpm }));
const PATTERNS = [
  { specialty: 'تجميل', objective: 'MESSAGES', hook_type: 'سؤال', content_angle: 'قبل/بعد', creative_type: 'صورة', cta_type: 'رسالة', ads_count: 3, total_spend: 5120, total_messages: 246, total_leads: 0, weighted_cost_per_message: 20.8 },
  { specialty: 'تجميل', objective: 'MESSAGES', hook_type: 'رقم', content_angle: 'عرض سعر', creative_type: 'فيديو', cta_type: 'رسالة', ads_count: 1, total_spend: 900, total_messages: 30, total_leads: 0, weighted_cost_per_message: 30 },
  { specialty: 'تجميل', objective: 'MESSAGES', hook_type: 'قصة', content_angle: 'ثقة', creative_type: 'فيديو', cta_type: 'رسالة', ads_count: 1, total_spend: 350, total_messages: 7, total_leads: 0, weighted_cost_per_message: 50 },
];
async function serverRows(source, rows) {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role;
    create table public.admins(id uuid primary key, role text, active boolean default true); create table public.admin_extra_roles(admin_id uuid, role text);
    create table public.report_access(report_code text, role text);
    create function public.my_admin_id() returns uuid language sql stable as $$select '00000000-0000-0000-0000-000000000001'::uuid$$;
    create function public.money_scope() returns text language sql stable as $$select 'none'$$;
    create function public.ads_actual_limits_status() returns table(id uuid, label text, brand text, period text, amount numeric, window_start date, window_end date, spent numeric, pct integer) language sql as $$select null::uuid,null,null,null,null::numeric,null::date,null::date,null::numeric,null::int where false$$;
    create function public.ads_limits_status() returns table(id uuid, label text, brand text, period text, amount numeric, window_start date, window_end date, committed numeric, remaining numeric, pct integer) language sql as $$select null::uuid,null,null,null,null::numeric,null::date,null::date,null::numeric,null::numeric,null::int where false$$;
    create table public.meta_ad_performance_lifetime(ad_id text, spend numeric, cost_per_msg_conv numeric, cost_per_lead numeric, cpm numeric);
    create table public.vw_meta_ad_performance(j jsonb); create table public.vw_content_intelligence_patterns(j jsonb);`);
  for (const a of ADS) await db.query('insert into public.meta_ad_performance_lifetime values ($1,$2,$3,$4,$5)', [a.ad_id, a.spend, a.cost_per_msg_conv, a.cost_per_lead, a.cpm]);
  const M = fs.readFileSync('supabase/migrations/20261205220000_money_scope_ads.sql', 'utf8');
  // only the helpers + the read path (the tables / policies / reports parts need the real schema)
  await db.exec(M.slice(M.indexOf('-- ---------- helpers ----------'), M.indexOf('-- ---------- 1) direct SELECT only for money roles')));
  // the views are stand-ins holding the rows as jsonb: expose them under the same names with the same columns
  await db.exec(`drop table public.vw_meta_ad_performance; drop table public.vw_content_intelligence_patterns;
    create table public.vw_meta_ad_performance_rows(j jsonb); create table public.vw_content_intelligence_patterns_rows(j jsonb);`);
  const cols = (o) => Object.keys(o).map((k) => `(j->>'${k}')${typeof o[k] === 'number' ? '::numeric' : ''} as ${k}`).join(', ');
  await db.exec(`create view public.vw_meta_ad_performance as select ${cols(ADS[0])}, j->>'cost_per_lead' as cost_per_lead_txt from public.vw_meta_ad_performance_rows;
    create view public.vw_content_intelligence_patterns as select ${cols(PATTERNS[0])} from public.vw_content_intelligence_patterns_rows;`);
  for (const r of ADS) await db.query('insert into public.vw_meta_ad_performance_rows values ($1)', [r]);
  for (const r of PATTERNS) await db.query('insert into public.vw_content_intelligence_patterns_rows values ($1)', [r]);
  return (await db.query(`select public.ads_safe_rows($1) r`, [source])).rows[0].r;
}
async function brief(ads, patterns, hidden) {
  const d = new JSDOM('<div></div>', { runScripts: 'outside-only', url: 'https://x.test/' }), w = d.window;
  w.SSMPDAdsMoneyHidden = hidden;
  w.SSMPDDb = { listContentIntelligencePatterns: async () => patterns, listContentSpecialtyMap: async () => [{ content_specialty_key: 'cosmetic', meta_specialty_label: 'تجميل' }],
    listMetaAdPerformance: async () => ads };
  w.SSMPDI18n = { textHtml: (x) => x };
  w.eval(fs.readFileSync('assets/js/workflow.js', 'utf8'));
  return w.SSMPDWorkflow.getContentAIBrief({ specialty: 'cosmetic', advertisingObjective: 'messages' });
}
(async () => {
  const adsSafe = await serverRows('vw_meta_ad_performance', ADS), patSafe = await serverRows('vw_content_intelligence_patterns', PATTERNS);
  assert.equal(adsSafe.money_hidden, true);
  assert.ok(adsSafe.rows.every((r) => !('spend' in r) && !('cost_per_msg_conv' in r) && !('cpm' in r) && !('cpc' in r) && r.rel_cost_per_msg_conv != null && r.spend_level != null), 'server: indices + levels, no money');
  assert.ok(patSafe.rows.every((r) => !('total_spend' in r) && !('weighted_cost_per_message' in r) && r.rel_weighted_cost_per_message != null));
  const money = await brief(ADS, PATTERNS, false), safe = await brief(adsSafe.rows, patSafe.rows, true);
  const ranking = (t) => t.split('\n').filter((l) => /^(#|\d+\.|Rank|Status|⭐|🟢|🟡|🔴)|ثقة|BEST|STRONG|PROMISING|WEAK|Ad:|Pattern|Hook:|Angle:/.test(l.trim()))
    .map((l) => l.replace(/\(~?[\d.]+×[^)]*\)/g, '(×)').trim());
  const rm = ranking(money), rs = ranking(safe);
  assert.ok(rm.length >= 6, 'the brief has a ranking: ' + money.slice(0, 400));
  assert.deepEqual(rs, rm, 'same order / grades / confidence for the page manager');
  assert.ok(!/(Spend|Cost\/Message|CPL|CPC|CPM): [\d]/.test(safe), 'no amount in the page manager brief');
  assert.ok(/(Spend|Cost\/Message): [\d]/.test(money), 'the money brief still has the amounts');
  console.log('PASS money scope Content Intelligence: the page manager brief (real ads_safe_rows indices + spend levels) ranks the ads and patterns exactly like the money brief, with no amount.');
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
