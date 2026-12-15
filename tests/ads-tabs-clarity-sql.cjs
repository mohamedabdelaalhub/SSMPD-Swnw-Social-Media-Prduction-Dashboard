// ci:fast
// «توضيح تابي الإعلانات» — migration 20261214300000 on a small PGlite stand-in (real chain: tests/ads-tabs-clarity-live-rollback.sql):
// ads_live_state (spent in the last 3 Cairo days = live, July ad = not live, never-spent ad absent, roles), mediabuyer_close_old_escalations
// (only open/reviewing older than N days, note required, 7..365, deciders only, nothing deleted), rollback drops both.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon;
  create table public.admins(id uuid primary key, role text);
  insert into public.admins values('00000000-0000-4000-8000-000000000001','general_manager'),('00000000-0000-4000-8000-000000000002','page_manager'),('00000000-0000-4000-8000-000000000003','designer');
  create function public.my_admin_id() returns uuid language sql as $$select nullif(current_setting('test.admin', true),'')::uuid$$;
  create function public.has_role(r text) returns boolean language sql as $$select exists(select 1 from public.admins where id = public.my_admin_id() and role = r)$$;
  create table public.meta_ads_daily(day date, ad_id text, campaign_id text, spend numeric, synced_at timestamptz default now(), campaign_name text, brand text, msg_started int default 0, leads int default 0);
  create table public.meta_ads(id uuid default gen_random_uuid(), updated_at timestamptz default now()); insert into public.meta_ads(updated_at) values (now() - interval '30 days');
  create function public.money_scope() returns text language sql as $$select case when public.has_role('general_manager') then 'all' else 'none' end$$;
  -- the days are CAIRO days, like ads_live_state's «today» (fixture used UTC current_date → red 22:00–24:00 UTC, 2026-12-15)
  create function cd() returns date language sql as $$select (now() at time zone 'Africa/Cairo')::date$$;
  insert into public.meta_ads_daily(day,ad_id,campaign_id,spend,campaign_name,msg_started) values (cd(),'AD1','C1',100,'ريل تقويم — ديسمبر',3),(cd()-1,'AD1','C1',50,'ريل تقويم — ديسمبر',2),(cd()-1,'AD4','C1',20,'ريل تقويم — ديسمبر',0),(cd()-140,'AD2','C2',900,'حملة قديمة',0),(cd(),'AD3','C3',0,'حملة من غير صرف',0);
  create table public.meta_ads_sync_runs(id uuid default gen_random_uuid(), started_at timestamptz default now(), finished_at timestamptz, status text);
  insert into public.meta_ads_sync_runs(status, finished_at) values ('success', now()), ('failed', now());
  create table public.media_buyer_worker_runs(started_at timestamptz, status text); insert into public.media_buyer_worker_runs values (now() - interval '2 hours','success');
  create table public.media_buyer_actions(id uuid default gen_random_uuid(), status text, created_at timestamptz, error_message text, updated_at timestamptz default now());
  insert into public.media_buyer_actions(status, created_at) values ('proposed', now()-interval '3 days'),('proposed', now()-interval '90 days'),('proposed', now()-interval '60 days'),('approved', now()-interval '90 days');
  create table public.media_buyer_escalations(id uuid default gen_random_uuid(), status text, created_at timestamptz, resolution_notes text, resolved_by uuid, resolved_at timestamptz, updated_at timestamptz default now());
  insert into public.media_buyer_escalations(status, created_at) values ('open', now()-interval '1 day'),('open', now()-interval '20 days'),('reviewing', now()-interval '40 days'),('resolved', now()-interval '50 days');`);
  await db.exec(fs.readFileSync('supabase/migrations/20261214300000_ads_tabs_clarity.sql', 'utf8'));
  const as = n => db.query("select set_config('test.admin', $1, false)", ['00000000-0000-4000-8000-00000000000' + n]);
  await as(2);
  const r = (await db.query('select public.ads_live_state(3) r')).rows[0].r;
  const by = Object.fromEntries(r.ads.map(a => [a.ad_id, a]));
  assert.equal(by.AD1.live, true); assert.equal(by.AD2.live, false); assert.equal(by.AD2.last_spend_day < r.today, true); assert.ok(!by.AD3, 'never spent → absent');
  assert.ok(r.last_sync_ok && r.last_sync_run.status && r.agent_last_ok && r.last_data_day);
  assert.equal(/"spend"|"cost|"amount|"budget/.test(JSON.stringify(r)), false, 'no money in the answer');
  // the live campaigns come straight from the spend table; money only for the 'all' scope; the structure date is the (old) meta_ads one
  assert.equal(r.money, false); assert.equal(r.live_campaigns.length, 1, 'only the campaign that spent in the last 3 days'); const lc = r.live_campaigns[0];
  assert.equal(lc.campaign_id, 'C1'); assert.equal(lc.ads, 2); assert.equal(lc.msg_window, 5); assert.equal(lc.spend_window, null, 'no money for a page manager'); assert.equal(lc.spend_today, null);
  assert.ok(new Date(r.structure_updated_at) < new Date(Date.now() - 20 * 864e5), 'structure date is the old meta_ads one');
  await as(1); const rg = (await db.query('select public.ads_live_state(3) r')).rows[0].r; assert.equal(rg.money, true); assert.equal(Number(rg.live_campaigns[0].spend_window), 170); assert.equal(Number(rg.live_campaigns[0].spend_today), 100);
  await as(2);
  await as(3); await assert.rejects(db.query('select public.ads_live_state(3)'), /لموظف الصفحات/);
  await as(2); await assert.rejects(db.query("select public.mediabuyer_close_old_escalations(14,'ملاحظة')"), /للمدير العام/);
  await as(1);
  await assert.rejects(db.query("select public.mediabuyer_close_old_escalations(14,'ab')"), /ملاحظة/);
  await assert.rejects(db.query("select public.mediabuyer_close_old_escalations(3,'ملاحظة قفل')"), /من 7 لـ 365/);
  const c = (await db.query("select public.mediabuyer_close_old_escalations(14,'اتقفلت بقرار المالك') r")).rows[0].r;
  assert.equal(c.closed, 2);
  const st = (await db.query('select status, count(*)::int n from public.media_buyer_escalations group by 1 order by 1')).rows;
  assert.deepEqual(st.map(x => x.status + ':' + x.n), ['dismissed:2', 'open:1', 'resolved:1'], 'old open/reviewing closed, recent + resolved untouched, nothing deleted');
  assert.equal((await db.query("select count(*)::int n from public.media_buyer_escalations where status='dismissed' and resolution_notes='اتقفلت بقرار المالك' and resolved_by is not null")).rows[0].n, 2);
  assert.ok(r.campaigns.length >= 0 && Array.isArray(r.campaigns));
  // group close: only the listed open/reviewing ones; recommendations: only proposed older than N days
  const ids = (await db.query("select id from public.media_buyer_escalations where status='open'")).rows.map(x => x.id);
  await as(2); await assert.rejects(db.query("select public.mediabuyer_close_escalations($1,'ملاحظة')", [ids]), /للمدير العام/); await assert.rejects(db.query("select public.mediabuyer_close_old_actions(30,'ملاحظة')"), /للمدير العام/);
  await as(1);
  await assert.rejects(db.query("select public.mediabuyer_close_escalations($1,'x')", [ids]), /ملاحظة/); await assert.rejects(db.query("select public.mediabuyer_close_escalations('{}'::uuid[],'ملاحظة')"), /اختار/);
  assert.equal((await db.query("select public.mediabuyer_close_escalations($1,'قفل مجموعة') r", [ids])).rows[0].r.closed, ids.length);
  assert.equal((await db.query("select public.mediabuyer_close_escalations($1,'قفل مجموعة') r", [ids])).rows[0].r.closed, 0, 'again = 0');
  assert.equal((await db.query("select public.mediabuyer_close_old_actions(30,'قديمة') r")).rows[0].r.closed, 2);
  assert.deepEqual((await db.query("select status||':'||count(*) s from public.media_buyer_actions group by status order by 1")).rows.map(x => x.s), ['approved:1', 'cancelled:2', 'proposed:1']);
  await db.exec(fs.readFileSync('supabase/rollbacks/20261214300000_ads_tabs_clarity.rollback.sql', 'utf8'));
  assert.equal((await db.query("select to_regprocedure('public.ads_live_state(integer)') f")).rows[0].f, null);
  console.log('PASS ads tabs clarity SQL: live = spent in the last 3 days (July ad not live, no money), close-old (deciders only, note required, 7..365, only open/reviewing older than N, nothing deleted), rollback.');
})().catch(e => { console.error(e); process.exit(1); });
