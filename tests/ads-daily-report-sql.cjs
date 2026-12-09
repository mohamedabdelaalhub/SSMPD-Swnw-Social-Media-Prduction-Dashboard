// ci:fast
// «التقرير اليومي للإعلانات» (20261209120000, PGlite): the REAL migration + rollback, with the real ads_money_strip / ads_num /
// money_scope from 20261205220000 and the real meta_ads_daily table definition.
//   who:   page manager / approver / GM / super (primary or extra role) get the report; designer, customer service, reception,
//          an account with no admin row, and the AI assistant account are refused (42501);
//   money: GM / super get spend and costs; page manager / approver get the same counts with no money key anywhere;
//   numbers: the day / the day before / the 7-day average per page, the lead rule of ads_roi_by_campaign (received day, wide «booked»),
//          stopped / started ads, the three alerts, the last successful sync; nothing is written; the rollback drops the function.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role;
    create table public.admins(id uuid primary key, role text, active boolean default true);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
    create function public.has_role(p text) returns boolean language sql stable security definer as $$
      select exists(select 1 from public.admins where id=public.my_admin_id() and active and role=p)
          or exists(select 1 from public.admin_extra_roles r join public.admins a on a.id=r.admin_id where a.id=public.my_admin_id() and a.active and r.role=p)$$;
    create function public.can_manage_all_content() returns boolean language sql stable security definer as $$select public.has_role('super_admin') or public.has_role('general_manager')$$;
    create function public.instinct_not_ai() returns boolean language sql stable as $$select coalesce(current_setting('test.ai',true),'') <> 'yes'$$;
    create table public.leads(id uuid primary key default gen_random_uuid(), received_at timestamptz, current_status text, booking_date date, booking_reference text,
      meta_ad_id text, meta_campaign_id text, cs_booked boolean default false, cs_attended boolean default false);
    -- stand-ins for the live public.lead_counts_booked / lead_counts_attended (20261205300000: only when customer service really
    -- brought the booking). Here a fixture flag, so the test proves the report asks THEM and not the lead status.
    create function public.lead_counts_booked(p uuid) returns boolean language sql stable security definer as $$select cs_booked from public.leads where id = p$$;
    create function public.lead_counts_attended(p uuid) returns boolean language sql stable security definer as $$select cs_attended from public.leads where id = p$$;
    alter table public.leads enable row level security;
    create table public.meta_ads(id uuid primary key default gen_random_uuid(), platform_ad_id text unique, status text);
    alter table public.meta_ads enable row level security;`);
  // the real table definitions (meta_ads_daily, meta_ads_sync_runs) and the real money helpers
  const base = fs.readFileSync('supabase/migrations/20261113120000_ads_leads_ingest_and_spend.sql', 'utf8');
  const cut = (src, a, b) => src.slice(src.indexOf(a), src.indexOf(';', src.indexOf(b)) + 1);
  const fn = (src, a) => { const i = src.indexOf(a); assert.ok(i >= 0, 'found ' + a); return src.slice(i, src.indexOf('\n$$;', i) + 4); };
  await db.exec(cut(base, 'create table if not exists public.meta_ads_daily', 'create policy meta_ads_daily_read'));
  await db.exec(cut(base, 'create table if not exists public.meta_ads_sync_runs', 'create policy meta_ads_sync_runs_read'));
  const ms = fs.readFileSync('supabase/migrations/20261201140000_money_scope_leads.sql', 'utf8');
  await db.exec(fn(ms, 'create function public.money_scope()'));
  const ma = fs.readFileSync('supabase/migrations/20261205220000_money_scope_ads.sql', 'utf8');
  for (const f of ['create function public.ads_money_key(k text)', 'create function public.ads_money_strip(', 'create function public.ads_num(j jsonb)']) await db.exec(fn(ma, f));
  await db.exec(`revoke all on function public.ads_num(jsonb) from public, anon, authenticated;
    revoke all on function public.ads_money_key(text) from public, anon, authenticated;
    revoke all on function public.ads_money_strip(jsonb, int) from public, anon, authenticated;
    grant select on all tables in schema public to authenticated;`);

  const U = (n) => '00000000-0000-0000-0000-0000000000' + n;
  const P = { pm: U('01'), des: U('02'), appr: U('03'), gm: U('04'), sup: U('05'), cs: U('06'), rec: U('07'), des_pm: U('08'), ghost: U('99') };
  await db.exec(`insert into public.admins values ('${P.pm}','page_manager',true),('${P.des}','designer',true),('${P.appr}','approver',true),('${P.gm}','general_manager',true),
      ('${P.sup}','super_admin',true),('${P.cs}','customer_service',true),('${P.rec}','reception',true),('${P.des_pm}','designer',true);
    insert into public.admin_extra_roles values ('${P.des_pm}','page_manager');`);
  // Day under test: 2026-12-08 (the real two ads of that week, Meta spend). The 7 days before: 2026-12-01 … 2026-12-07.
  await db.exec(`insert into public.meta_ads_daily(ad_account_id, day, ad_id, ad_name, campaign_id, campaign_name, brand, spend, impressions, reach, clicks, msg_started, leads) values
      ('A','2026-12-08','ad_ortho','ريل تقويم ولا زراعة — بوست أصلي','c_ortho','ريل تقويم — واتساب — ديسمبر 2026','sono',111.60,9000,7000,150,17,0),
      ('A','2026-12-08','ad_ins','ريل التأمين والتعاقدات — واتساب','c_ins','ريل التأمين — واتساب — ثابت','sono',36.27,3000,2500,40,0,0),
      ('A','2026-12-07','ad_ortho','ريل تقويم ولا زراعة — بوست أصلي','c_ortho','ريل تقويم — واتساب — ديسمبر 2026','sono',143.43,11000,9000,180,24,0),
      ('A','2026-12-07','ad_ins','ريل التأمين والتعاقدات — واتساب','c_ins','ريل التأمين — واتساب — ثابت','sono',35.08,3100,2600,42,3,0),
      ('A','2026-12-07','ad_laser','LZF1-F ريل ليزر — موجة 1','c_laser','SONO | LZF1-F | ليزر كانديلا - فورم فيسبوك | موجة 1','sono',60,5000,4000,60,0,2),
      ('A','2026-12-04','ad_laser','LZF1-F ريل ليزر — موجة 1','c_laser','SONO | LZF1-F | ليزر كانديلا - فورم فيسبوك | موجة 1','sono',73.44,6000,5000,70,0,3),
      ('A','2026-12-03','ad_phy','PHY1 ريل علاج طبيعي — موجة 1','c_phy','SONO | PHY1 | علاج طبيعي - ماسنجر | موجة 1','dr_dina',104.72,7000,6000,90,12,0),
      ('A','2026-12-08','ad_rej','عرض الأسنان — كاروسيل','c_den','DEN1 | أسنان','dr_dina',0,0,0,0,0,0);
    insert into public.meta_ads(platform_ad_id, status) values ('ad_ortho','ACTIVE'),('ad_ins','active'),('ad_laser','CAMPAIGN_PAUSED'),('ad_rej','DISAPPROVED');
    -- leads (Cairo days): 2026-12-08 22:30 UTC is 2026-12-09 in Cairo, so it does NOT count on the 8th
    insert into public.leads(received_at, current_status, booking_date, meta_ad_id, meta_campaign_id, cs_booked, cs_attended) values
      ('2026-12-08 08:00+00','booked_on_system',null,'ad_ortho',null,true,false),
      ('2026-12-08 09:00+00','service_done','2026-12-08',null,'c_ortho',true,true),
      ('2026-12-08 10:00+00','booked_on_system','2026-12-10','ad_ins',null,false,false),
      ('2026-12-08 11:00+00','new',null,'ad_ins',null,false,false),
      ('2026-12-08 12:00+00','new',null,null,null,true,false),
      ('2026-12-08 22:30+00','booked_on_system',null,'ad_ortho',null,true,false),
      ('2026-12-07 10:00+00','booked_on_system',null,'ad_laser',null,true,false),
      ('2026-12-03 10:00+00','new',null,'ad_phy',null,false,false);
    insert into public.meta_ads_sync_runs(started_at, finished_at, status, rows_upserted) values
      ('2026-12-09 04:00+00','2026-12-09 04:00:20+00','success',3),('2026-12-08 04:00+00','2026-12-08 04:00:15+00','success',7);`);

  const M = fs.readFileSync('supabase/migrations/20261209120000_ads_daily_report.sql', 'utf8');
  assert.ok(!/\b(insert|update|delete)\s+(into\s+)?public\./i.test(M.replace(/--.*$/gm, '')), 'the migration writes nothing');
  assert.ok(/public\.lead_counts_booked\(l\.id\)/.test(M) && /public\.lead_counts_attended\(l\.id\)/.test(M) && !/booking_reference|'service_done'/.test(M), 'the live booking rule only');
  assert.ok(!/\b(alter|drop)\s+(table|policy|view)\b/i.test(M.replace(/--.*$/gm, '')) && !/create\s+policy/i.test(M), 'no table / policy / view is touched');
  const LIVE = fs.readFileSync('tests/ads-daily-report-live-rollback.sql', 'utf8');
  assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
  await db.exec(M);
  await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');

  const as = async (who, sql, ai) => {
    await db.exec(`reset role; select set_config('test.admin','${who}',false); select set_config('test.ai','${ai ? 'yes' : ''}',false); set role authenticated;`);
    try { return (await db.query(sql)).rows; } finally { await db.exec('reset role'); }
  };
  const rep = async (who, extra) => (await as(who, `select public.ads_daily_report('2026-12-08'::date, '{"LZF1-F": 45, "PHY1": 120, "DEN1": 105}'::jsonb${extra || ''}) r`))[0].r;
  const deny = async (who, ai) => assert.rejects(() => as(who, `select public.ads_daily_report('2026-12-08'::date)`, ai), (e) => e.code === '42501', 'refused: ' + who);
  for (const w of [P.des, P.cs, P.rec, P.ghost, '']) await deny(w);
  await deny(P.gm, true);

  const gm = await rep(P.gm);
  assert.equal(gm.money_hidden, false); assert.equal(gm.day, '2026-12-08');
  const B = (r, b) => r.brands.find((x) => x.brand === b);
  const all = B(gm, 'all');
  assert.equal(Number(all.day.spend), 147.87, 'day spend = the two real ads');
  assert.equal(Number(all.prev.spend), 238.51, 'the day before');
  assert.equal(Number(all.avg7.spend), Number(((238.51 + 73.44 + 104.72) / 7).toFixed(2)), '7-day average (÷ 7, days with no spend count as 0)');
  assert.equal(Number(all.day.msg_started), 17);
  assert.equal(Number(all.day.leads), 4, 'ad leads received that Cairo day (the 22:30 UTC one is the 9th, the one with no ad is not counted)');
  assert.equal(Number(all.day.booked), 2, 'booked = lead_counts_booked (the live CS rule), NOT the lead status: the booked_on_system lead with no CS credit does not count');
  assert.equal(Number(all.day.attended), 1);
  assert.equal(Number(all.day.cost_per_booking), 73.94); assert.equal(Number(all.day.cost_per_msg), 8.70);
  assert.equal(Number(B(gm, 'sono').day.spend), 147.87); assert.equal(Number(B(gm, 'dr_dina').day.spend), 0);
  assert.equal(Number(B(gm, 'dr_dina').avg7.msg_started), Number((12 / 7).toFixed(1)));
  const ad = (r, id) => r.ads.find((a) => a.ad_id === id);
  assert.equal(ad(gm, 'ad_ortho').status, 'ACTIVE'); assert.equal(ad(gm, 'ad_ins').status, 'ACTIVE', 'status upper-cased');
  assert.equal(ad(gm, 'ad_laser').stopped, true, 'spent the day before, nothing today = stopped'); assert.equal(ad(gm, 'ad_laser').status, 'CAMPAIGN_PAUSED');
  assert.equal(ad(gm, 'ad_ortho').stopped, false); assert.equal(Number(ad(gm, 'ad_ortho').cost_per_result), 6.56);
  assert.equal(gm.ads[0].ad_id, 'ad_ortho', 'highest spend first'); assert.equal(gm.ads.length, 4);
  const kinds = gm.alerts.map((a) => a.kind + ':' + (a.ad_name || a.code));
  assert.ok(kinds.includes('no_results:ريل التأمين والتعاقدات — واتساب'), 'spent ≥ 25 with no result: ' + kinds);
  assert.ok(kinds.includes('rejected:عرض الأسنان — كاروسيل'), 'rejected by Meta: ' + kinds);
  assert.ok(kinds.includes('over_target:LZF1-F'), 'laser: 133.44 spent over 7 days, 1 booking > 45: ' + kinds);
  assert.ok(!kinds.some((k) => k.startsWith('over_target:PHY1')), 'PHY1 spent on the 3rd only (outside the last 7 days of the 8th? no: 2nd–8th) — 104.72 < 120 with 0 bookings is not over');
  const lz = gm.alerts.find((a) => a.code === 'LZF1-F'); assert.equal(Number(lz.cost_per_booking), 133.44); assert.equal(Number(lz.target_cost), 45);
  assert.equal(gm.last_sync_at.slice(0, 16), '2026-12-09T04:00'.replace('T', 'T'));
  assert.deepEqual(await rep(P.sup), gm, 'super = GM');

  // page manager / approver / a designer with an extra page-manager role: same counts, no money anywhere
  const MONEY = /"(spend|prev_spend|cost_per_[a-z_]+|target_cost)"/;
  for (const w of [P.pm, P.appr, P.des_pm]) {
    const r = await rep(w);
    assert.equal(r.money_hidden, true, 'money hidden for ' + w);
    assert.ok(!MONEY.test(JSON.stringify(r)), 'no money key for ' + w + ': ' + JSON.stringify(r).match(MONEY));
    assert.equal(Number(B(r, 'all').day.booked), 2); assert.equal(Number(B(r, 'all').day.msg_started), 17);
    assert.equal(r.ads.length, 4); assert.equal(r.alerts.length, gm.alerts.length, 'the same alerts, without amounts');
  }
  // default day = yesterday (Cairo); a future day is refused
  const y = (await as(P.gm, `select public.ads_daily_report() r`))[0].r;
  assert.equal(y.day, (await db.query(`select ((now() at time zone 'Africa/Cairo')::date - 1)::text d`)).rows[0].d);
  await assert.rejects(() => as(P.gm, `select public.ads_daily_report(((now() at time zone 'Africa/Cairo')::date + 1))`), /يوم غير صالح/);
  // nothing written
  assert.equal((await db.query('select count(*)::int n from public.meta_ads_daily')).rows[0].n, 8);
  assert.equal((await db.query('select count(*)::int n from public.leads')).rows[0].n, 8);
  // anon has no execute
  await db.exec(`set role anon`); await assert.rejects(() => db.query(`select public.ads_daily_report()`), /permission denied/); await db.exec('reset role');

  await db.exec(fs.readFileSync('supabase/rollbacks/20261209120000_ads_daily_report.rollback.sql', 'utf8'));
  assert.equal((await db.query(`select to_regprocedure('public.ads_daily_report(date,jsonb)') p`)).rows[0].p, null, 'rollback drops the function');
  console.log('ads-daily-report-sql: OK');
})().catch((e) => { console.error(e); process.exit(1); });
