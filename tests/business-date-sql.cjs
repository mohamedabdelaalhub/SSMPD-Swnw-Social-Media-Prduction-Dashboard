// ci:fast
// 20261214240000 «يوم الشغل» on the ledgers (PGlite, the real reception migrations + small stand-ins for the later report / doctor
// functions the patch anchors on):
//  * back-fill: journal rows = business_day(created_at); existing finance entries are NOT re-dated (history untouched);
//  * stamp: no posting_day → today; posting_day inside the window → that day (journal, finance, the reception mirror copies);
//    future / older than 7 days / a locked day (post_today) → today + a note; 'refuse' → refused; a doctor fee of a doctor already
//    settled through that day → today + {after_settlement, work_day} + a note, never refused (also with 'refuse' on a locked day);
//  * doctor_settled_through from a desk payout (visit work day) and an old period payout; rejected payouts settle nothing;
//  * the real «تنفيذ» (trial workspace) under posting_day: its journal rows carry that day, no note (trial);
//  * the doctor desk / dues wrappers flag the case; reports move to the work day; the owner RPC (FM / SA yes, reception no; set_mode SA only);
//  * double apply refused; rollback refused under a later wrap, then exact (defs, entry dates, journal column gone).
const fs = require('fs'), assert = require('node:assert/strict'), boot = require('./helpers/reception-bridge.cjs');
const MIG = fs.readFileSync('supabase/migrations/20261214240000_business_date.sql', 'utf8'), RB = fs.readFileSync('supabase/rollbacks/20261214240000_business_date.rollback.sql', 'utf8');
{ const L = fs.readFileSync('tests/business-date-live-rollback.sql', 'utf8');
  assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0], MIG.split('\nbegin;\n')[1].split('\ncommit;')[0], 'live dry-run body == migration body');
  assert(/\nrollback;\s*$/.test(L), 'live dry-run ends with rollback'); }
const SONO = '00000000-0000-4000-8000-000000000002';
(async () => {
  const { db, as, call, key, id } = await boot();
  await db.exec('reset role');
  const q = async (s, p) => { await db.exec('reset role'); return (await db.query(s, p)).rows; };
  const one = async (s, p) => (await q(s, p))[0];
  // stand-ins for what the live database already has (later migrations)
  await db.exec(`
    create function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable as $b$select ((p_at at time zone 'Africa/Cairo') - time '04:00')::date$b$;
    create function public.default_branch_id() returns uuid language sql stable as $b$select '${SONO}'::uuid$b$;
    alter table clinic_reception.workspaces add column branch_id uuid;
    alter table clinic_finance.entries add column branch_id uuid not null default '${SONO}';
    alter table clinic_finance.doctor_payouts add column branch_id uuid not null default '${SONO}';
    create table clinic_finance.desk_payout_rx(payout_id uuid not null references clinic_finance.doctor_payouts(id), rx_invoice_id uuid not null references clinic_reception.invoices(id), doctor_key text not null, fee numeric(14,2) not null check (fee > 0), created_at timestamptz not null default now(), primary key (payout_id, rx_invoice_id));
    create table clinic_finance.doctor_payout_invoices(payout_id uuid not null references clinic_finance.doctor_payouts(id), invoice_id uuid not null references clinic_finance.invoices(id), doctor_key text not null, fee numeric(14,2) not null check (fee > 0), created_at timestamptz not null default now(), primary key (payout_id, invoice_id));
    create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb language plpgsql security definer as $b$
    begin return jsonb_build_object('payable', 1, 'invoices', coalesce(p_payload->'test_invoices', '[]'::jsonb)); end $b$;
    create function clinic_finance.doctor_dues(p_doctor text, p_from date, p_to date) returns jsonb language plpgsql stable security definer as $b$
    begin return jsonb_build_object('doctor', p_doctor, 'invoices', jsonb_build_array(jsonb_build_object('invoice_id', 'none'))); end $b$;
    create function public.report_orders(p_from date, p_to date, p_branch uuid) returns table(order_id uuid, day date) language sql stable security definer as $b$
      select o.id, (coalesce(o.completed_at, o.created_at) at time zone 'Africa/Cairo')::date from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
       where o.status = 'completed' and (coalesce(o.completed_at, o.created_at) at time zone 'Africa/Cairo')::date between p_from and p_to $b$;
    create function public.report_doctor_dues_before_balances(p_from date, p_to date, p_branch uuid default null, p_provider uuid default null) returns jsonb language plpgsql stable security definer as $b$
    declare v jsonb; begin
      select coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'day', (j.created_at at time zone 'Africa/Cairo')::date)), '[]') into v from clinic_reception.journal j
       where (j.created_at at time zone 'Africa/Cairo')::date between p_from and p_to; return jsonb_build_object('lines', v); end $b$;
    create function public.report_doctor_dues(p_from date, p_to date, p_branch uuid default null, p_provider uuid default null) returns jsonb language plpgsql stable security definer as $b$
    declare v jsonb := public.report_doctor_dues_before_balances(p_from, p_to, p_branch, p_provider); begin
      return v || jsonb_build_object('after', (select count(*) from clinic_reception.journal j where (j.created_at at time zone 'Africa/Cairo')::date > p_to)); end $b$;`);
  const today = (await one('select clinic_reception.business_day(now()) d')).d.toISOString().slice(0, 10);
  const D = n => { const t = new Date(today + 'T00:00:00Z'); t.setUTCDate(t.getUTCDate() + n); return t.toISOString().slice(0, 10); };
  // ---------------------------------------------------------------- the real «تنفيذ» flow (trial workspace) + rows before the apply
  await as(1); const w = await call('clinic_reception_bootstrap');
  const cmd = (a, p, k = key()) => call('clinic_reception_command', [w, a, p, k]), snapF = () => call('clinic_reception_snapshot', [w, D(-1), D(1)]);   // ±1 day: between 00:00 and 04:00 Cairo the work day («today») is the calendar yesterday, while the visit is on the calendar today
  let snap = await snapF(); const pat = snap.patients[0].id, P1 = snap.providers[0];
  await cmd('member', { admin_id: id(2), capabilities: ['view', 'manage', 'review', 'execute', 'collect', 'book'] });
  await cmd('service', { code: 'BDS', name: 'كشف يوم الشغل', department: P1.department, price: 400, minutes: 15, bom: [] });
  snap = await snapF(); const svc = snap.services.find(x => x.code === 'BDS').id;
  const ag = (await cmd('agreement', { provider_id: P1.id, service_code: 'BDS', rate: 50, from: today, to: '2030-01-01', reference: 'BD-1' })).id;
  await as(2); await cmd('agreement_review', { id: ag, approve: true }); await as(1);
  await cmd('availability', { provider_id: P1.id, starts_at: today + 'T05:00Z', ends_at: today + 'T20:00Z' });
  let hour = 5; const visit = async () => { const a = (await cmd('book', { patient_id: pat, provider_id: P1.id, service_id: svc, starts_at: today + 'T' + String(++hour).padStart(2, '0') + ':00Z' })).id;
    const v = (await cmd('arrive', { id: a })).id; return { v, o: (await snapF()).orders.find(x => x.visit_id === v).id }; };
  // live workspace for direct ledger rows (notes are kept for live only)
  const LW = (await one("insert into clinic_reception.workspaces(name, mode, owner_id) values ('فرع اختبار', 'live', $1) returning id", [id(3)])).id;
  const PR = (await one("insert into clinic_reception.providers(workspace_id, name, doctor_key, department, branch) values ($1, 'دكتور يوم الشغل', 'DK1', 'عام', 'الرئيسي') returning id", [LW])).id;
  const jrow = (src, at, dims) => one(`insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions, actor_id${at ? ', created_at' : ''}) values ($1, $2, gen_random_uuid(), 'تجربة', $3, $4${at ? ', $5' : ''}) returning *`, at ? [LW, src, dims || {}, id(3), at] : [LW, src, dims || {}, id(3)]);
  const erow = (src, sid, at, bd) => one(`insert into clinic_finance.entries(source, source_id, description, created_by${at ? ', created_at, business_date' : ''}) values ($1, $2, 'تجربة', $3${at ? ', $4, $5' : ''}) returning id, business_date`, at ? [src, sid, id(3), at, bd] : [src, sid, id(3)]);
  const small = today + 'T01:30:00+02:00';   // Cairo 01:30 on the calendar «today» → business_day = yesterday unless it is before 04:00 now
  const preJ = await jrow('doctor_fee', small, { provider_id: PR });
  const preE = await erow('manual', preJ.id, small, (await one(`select (timestamptz '${small}' at time zone 'Africa/Cairo')::date d`)).d);
  await q("insert into clinic_finance.periods(closed_through, created_by) values ('2026-01-10', $1)", [id(1)]);
  const lockedE = await erow('manual', preJ.id === null ? null : key(), '2026-01-11T01:30:00+02:00', '2026-01-11');
  const defsBefore = {};
  for (const s of ['public.report_orders(date,date,uuid)', 'public.report_doctor_dues_before_balances(date,date,uuid,uuid)', 'public.report_doctor_dues(date,date,uuid,uuid)', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)', 'clinic_finance.doctor_dues(text,date,date)'])
    defsBefore[s] = (await one('select pg_get_functiondef($1::regprocedure) d', [s])).d;
  // ---------------------------------------------------------------- apply
  await db.exec(MIG); await assert.rejects(() => db.exec(MIG), /تم تطبيق/); await db.exec('rollback');
  const bdOf = async at => (await one('select clinic_reception.business_day($1::timestamptz)::text d', [at])).d;
  assert.equal((await one('select business_date::text d from clinic_reception.journal where id = $1', [preJ.id])).d, await bdOf(small), 'journal back-filled');
  assert.equal((await one('select business_date::text d from clinic_finance.entries where id = $1', [preE.id])).d, (await one(`select (timestamptz '${small}' at time zone 'Africa/Cairo')::date::text d`)).d, 'existing entry NOT re-dated');
  assert.notEqual((await one(`select (timestamptz '${small}' at time zone 'Africa/Cairo')::date::text d`)).d, await bdOf(small), 'fixture: calendar ≠ business day');
  assert.equal((await one('select business_date::text d from clinic_finance.entries where id = $1', [lockedE.id])).d, '2026-01-11', 'closed-period entry untouched');
  assert.equal((await one('select count(*)::int n from clinic_reception.journal where business_date is null')).n, 0);
  const notes = async () => (await q('select reason, wanted_day::text w, used_day::text u, ledger from clinic_finance.business_date_exceptions order by id'));
  const setDay = v => q("select set_config('clinic_finance.posting_day', $1, false)", [v]);
  // ---------------------------------------------------------------- stamping
  assert.equal((await jrow('service')).business_date.toISOString().slice(0, 10), today, 'no posting_day → today');
  await setDay(D(-2)); const j2 = await jrow('service'); assert.equal(j2.business_date.toISOString().slice(0, 10), D(-2), 'posting_day → work day');
  const mirror = await erow('reception_service', j2.id); assert.equal(mirror.business_date.toISOString().slice(0, 10), D(-2), 'reception mirror copies the journal day');
  assert.equal((await erow('manual', key())).business_date.toISOString().slice(0, 10), D(-2), 'finance entry under posting_day');
  assert.equal((await notes()).length, 0, 'no note inside the window');
  await setDay(D(1)); assert.equal((await jrow('service')).business_date.toISOString().slice(0, 10), today, 'future → today');
  await setDay(D(-9)); assert.equal((await jrow('service')).business_date.toISOString().slice(0, 10), today, '> 7 days → today');
  assert.deepEqual((await notes()).map(n => n.reason), ['future', 'too_old']);
  await q("insert into clinic_finance.periods(closed_through, created_by) values ($1, $2)", [D(-3), id(1)]);
  await setDay(D(-4)); assert.equal((await jrow('service')).business_date.toISOString().slice(0, 10), today, 'locked → today (post_today)');
  assert.equal((await notes()).at(-1).reason, 'locked');
  await q("update clinic_finance.business_date_settings set locked_day_mode = 'refuse'");
  await assert.rejects(() => jrow('service'), /مقفول في الحسابات/, "'refuse' refuses a locked day");
  // a doctor settled through D(-3) (old period payout); a rejected one settles nothing
  await q("insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, reference, period_from, period_to, payload, created_by, token, status) values ('DK1', 5, 0, 'bank', 'BD-REJ', $1, $2, '{}', $3, gen_random_uuid(), 'rejected')", [D(-9), D(-1), id(3)]);
  assert.equal((await one("select clinic_finance.doctor_settled_through('DK1') d")).d, null, 'rejected settles nothing');
  await q("insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, reference, period_from, period_to, payload, created_by, token, status) values ('DK1', 5, 0, 'bank', 'BD-OK', $1, $2, '{}', $3, gen_random_uuid(), 'approved')", [D(-9), D(-3), id(3)]);
  assert.equal((await one("select clinic_finance.doctor_settled_through('DK1')::text d")).d, D(-3));
  assert.equal((await one("select clinic_finance.doctor_settled_through('DK1', gen_random_uuid())::text d")).d, null, 'other branch');
  const fee = await jrow('doctor_fee', null, { provider_id: PR, invoice_id: '11111111-1111-4111-8111-111111111111' });   // refuse mode + locked + settled → never refused
  assert.equal(fee.business_date.toISOString().slice(0, 10), today);
  const fd = (await one('select dimensions d from clinic_reception.journal where id = $1', [fee.id])).d;
  assert.equal(fd.after_settlement, true); assert.equal(fd.work_day, D(-4));
  assert.deepEqual((await notes()).at(-1), { reason: 'after_settlement', w: D(-4), u: today, ledger: 'reception' });
  await q("update clinic_finance.business_date_settings set locked_day_mode = 'post_today'");
  await setDay(D(-2)); const fee2 = await jrow('doctor_fee', null, { provider_id: PR });
  assert.equal(fee2.business_date.toISOString().slice(0, 10), D(-2), 'a day after the settlement stays on its work day');
  assert.equal((await one('select dimensions ? $2 b from clinic_reception.journal where id = $1', [fee2.id, 'after_settlement'])).b, false);
  await setDay('');
  // the real «تنفيذ» under posting_day (trial workspace: dated, no note)
  await as(1); const A = await visit(); const n0 = (await notes()).length;
  await setDay(D(-1)); await as(1); await cmd('execute', { id: A.o, provider_id: P1.id, materials: [] }); await setDay('');
  const rows = await q("select source, business_date::text d from clinic_reception.journal where dimensions->>'order_id' = $1", [A.o]);
  assert(rows.length >= 2 && rows.some(r => r.source === 'doctor_fee') && rows.every(r => r.d === D(-1)), JSON.stringify(rows));
  assert.equal((await notes()).length, n0, 'trial: no note');
  // desk payout → settled through the visit's work day
  await q("update clinic_reception.providers set doctor_key = 'DK2' where id = $1", [P1.id]);
  const inv = (await one('select id from clinic_reception.invoices where order_id = $1', [A.o])).id;
  const po = (await one("insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, reference, period_from, period_to, payload, created_by, token) values ('DK2', 5, 0, 'bank', 'BD-DESK', '2030-01-01', '2030-01-02', '{}', $1, gen_random_uuid()) returning id", [id(3)])).id;
  await q("insert into clinic_finance.desk_payout_rx(payout_id, rx_invoice_id, doctor_key, fee) values ($1, $2, 'DK2', 5)", [po, inv]);
  assert.equal((await one("select clinic_finance.doctor_settled_through('DK2')::text d")).d, today, 'desk payout: the visit work day (period ignored)');
  // ---------------------------------------------------------------- wrappers + reports
  await as(3);
  const det = await call('clinic_reception_doctor_payout', ['detail', { provider_id: PR, test_invoices: [{ invoice_id: '11111111-1111-4111-8111-111111111111' }, { invoice_id: 'x' }] }, null]);
  assert.equal(det.invoices[0].after_settlement, true); assert.equal(det.invoices[0].after_settlement_label, 'حالة بعد التسوية — يوم ' + D(-4));
  assert.equal(det.invoices[1].after_settlement, undefined); assert.equal(det.payable, 1);
  assert.equal(det.after_settlement_cases.length, 1); assert.equal(det.after_settlement_cases[0].work_day, D(-4));
  const dues = await one("select clinic_finance.doctor_dues('DK1', null, null) d");
  assert.equal(dues.d.after_settlement_cases.length, 1); assert.equal(dues.d.doctor, 'DK1');
  await q("update clinic_reception.visits set opened_at = now() - interval '2 days' where id = $1", [A.v]);
  assert.equal((await one('select day::text d from public.report_orders($1, $2, null) where order_id = $3', [D(-7), today, A.o])).d, await bdOf((await one("select (now() - interval '2 days')::text t")).t), 'revenue on the arrival day');
  await q("update clinic_reception.visits set opened_at = now() - interval '10 days' where id = $1", [A.v]);
  assert.equal((await one('select day::text d from public.report_orders($1, $2, null) where order_id = $3', [D(-30), today, A.o])).d, today, 'older than 7 days → the day it was done');
  const rd = await one('select public.report_doctor_dues($1, $2) r', [D(-2), D(-2)]);
  assert(rd.r.lines.some(l => l.id === fee2.id) && !rd.r.lines.some(l => l.id === fee.id), 'doctor dues by business_date');
  // ---------------------------------------------------------------- the owner RPC
  await as(3); const L = await call('clinic_finance_business_date', ['list', { from: D(-30), to: D(1) }]);   // explicit window: the RPC's default ends at the work day, which before 04:00 Cairo is the calendar yesterday
  assert.equal(L.settings.locked_day_mode, 'post_today'); assert.equal(L.settings.can_set, false);
  assert.deepEqual(L.rows.map(r => r.reason).sort(), ['after_settlement', 'future', 'locked', 'too_old']);
  assert.equal(L.rows.find(r => r.reason === 'after_settlement').doctor, 'دكتور يوم الشغل');
  await assert.rejects(() => call('clinic_finance_business_date', ['set_mode', { locked_day_mode: 'refuse', reason: 'تجربة' }]), /السوبر أدمن/);
  await as(4); await assert.rejects(() => call('clinic_finance_business_date', ['list', {}]), /والمدير المالي بس/);
  await as(1); await assert.rejects(() => call('clinic_finance_business_date', ['set_mode', { locked_day_mode: 'refuse', reason: '' }]), /سبب التغيير/);
  assert.equal((await call('clinic_finance_business_date', ['set_mode', { locked_day_mode: 'refuse', reason: 'تجربة الإعداد' }])).changed, true);
  assert.equal((await call('clinic_finance_business_date', ['list', {}])).settings.can_set, true);
  // ---------------------------------------------------------------- rollback
  await db.exec('reset role'); await db.exec(`alter function clinic_finance.doctor_dues(text, date, date) rename to dd_later; create function clinic_finance.doctor_dues(p text, f date, t date) returns jsonb language sql as $b$select clinic_finance.dd_later(p, f, t)$b$`);
  await assert.rejects(() => db.exec(RB), /ارجعه الأول/); await db.exec('rollback');
  await db.exec('reset role'); await db.exec('drop function clinic_finance.doctor_dues(text, date, date); alter function clinic_finance.dd_later(text, date, date) rename to doctor_dues');
  await db.exec(RB);
  for (const [s, d] of Object.entries(defsBefore)) assert.equal((await one('select pg_get_functiondef($1::regprocedure) d', [s])).d, d, 'restored ' + s);
  assert.equal((await one('select business_date::text d from clinic_finance.entries where id = $1', [preE.id])).d, (await one(`select (timestamptz '${small}' at time zone 'Africa/Cairo')::date::text d`)).d, 'entry date unchanged after rollback');
  assert.equal((await one("select count(*)::int n from pg_attribute where attrelid = 'clinic_reception.journal'::regclass and attname = 'business_date' and not attisdropped")).n, 0);
  assert.equal((await one("select count(*)::int n from clinic_reception.journal where dimensions ? 'after_settlement'")).n, 0);
  assert.equal((await one("select to_regclass('clinic_finance.business_date_settings') r")).r, null);
  await db.exec(MIG);   // re-apply after the rollback works
  console.log('business-date-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
