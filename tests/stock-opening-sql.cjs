// ci:fast
// 20261226160000: the opening value of the stock enters the books once. The real migration text over small stand-ins (invented people and amounts):
// request → approval by another person, Dr 1131 / Cr 3199, every movement once, a changed figure is refused, who may not; the exact rollback.
const { PGlite } = require('@electric-sql/pglite'), fs = require('fs'), assert = require('node:assert/strict');
const R = f => fs.readFileSync(f, 'utf8'), V = '20261226160000_stock_opening_entry', up = R(`supabase/migrations/${V}.sql`), down = R(`supabase/rollbacks/${V}.rollback.sql`), live = R('tests/stock-opening-live-rollback.sql');
const cut = (s, m) => s.split(`-- >>> ${m} >>>\n`)[1].split(`-- <<< ${m} <<<`)[0], id = n => '00000000-0000-4000-8000-0000000000' + n;
const [DESK, ACC, FM, GM, OWNER] = ['a1', 'a2', 'a3', 'a4', 'a5'].map(id), BR = id('b1'), L1 = id('c1'), L2 = id('c2'), I1 = id('d1'), I2 = id('d2'), T = n => '00000000-0000-4000-9000-0000000000' + n;
(async () => {
  assert.equal(cut(live, 'body'), cut(up, 'body'), 'the live test holds the migration body'); assert.equal(cut(live, 'rollback'), cut(down, 'rollback'), 'and the rollback body');
  const db = new PGlite();
  await db.exec(`set check_function_bodies=off; create role anon; create role authenticated; create schema clinic_finance;
    create table public.admins(id uuid primary key, name text, role text);
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('t.me', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create function clinic_finance.allowed(a text) returns boolean language sql stable as $$ select public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager') or (public.has_role('accountant') and a <> 'review') $$;
    create function clinic_finance.require_access(a text) returns uuid language plpgsql stable as $$ begin if not clinic_finance.allowed(a) then raise exception 'no access'; end if; return public.my_admin_id(); end $$;
    create function clinic_finance.lock_day() returns void language sql as $$ select pg_advisory_xact_lock(1) $$;
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${BR}'::uuid $$;
    create function clinic_finance.supplier_opening_branch_ok() returns boolean language sql stable as $$ select coalesce(current_setting('t.other_branch', true), '') <> 'on' $$;
    create table clinic_finance.accounts(code text primary key); insert into clinic_finance.accounts values ('1131'), ('3199');
    create table clinic_finance.entries(id uuid primary key default gen_random_uuid(), source text, source_id uuid, description text, created_by uuid, branch_id uuid, event_no int generated always as identity, unique(source, source_id));
    create table clinic_finance.lines(entry_id uuid, account text, debit numeric, credit numeric);
    create table clinic_finance.audit(actor uuid not null, action text, entity_id uuid, detail jsonb);
    create table clinic_finance.manual_batches(kind text, status text, payload jsonb);
    create table public.inventory_items(id uuid primary key, name text, base_unit text); create table public.inventory_locations(id uuid primary key, name text);
    create table public.inventory_movements(id uuid primary key default gen_random_uuid(), item_id uuid, location_id uuid, lot_id uuid, movement_type text, quantity_delta numeric(14,3), unit_cost numeric(14,2), reference_type text default '', occurred_at timestamptz default now());
    create function public.clinic_review_inbox() returns jsonb language sql stable as $$ select jsonb_build_object('visible', true, 'requests', '[]'::jsonb, 'counts', jsonb_build_object('requests', 0, 'total', 0)) $$;
    revoke all on function public.clinic_review_inbox() from public, anon; grant execute on function public.clinic_review_inbox() to authenticated;
    insert into public.admins values ('${DESK}','استقبال','reception'),('${ACC}','محاسب','accountant'),('${FM}','مالي','financial_manager'),('${GM}','عام','general_manager'),('${OWNER}','مالك','super_admin');
    insert into public.inventory_items values ('${I1}','صنف أ','علبة'),('${I2}','صنف ب','قطعة'); insert into public.inventory_locations values ('${L1}','مخزن 1'),('${L2}','مخزن 2');
    insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type) values
      ('${I1}','${L1}','opening_balance',10,60,'opening'),('${I2}','${L1}','opening_balance',100,1.25,'opening'),('${I2}','${L2}','opening_balance',5,0,'opening'),('${I1}','${L2}','opening_balance',2,50,'import'),
      ('${I1}','${L1}','receipt',4,60,'purchase'),('${I1}','${L1}','issue',-3,60,''),('${I1}','${L1}','transfer_out',-1,60,'transfer');
    insert into clinic_finance.lines values (null,'1131',240,0),(null,'1131',0,180);`);
  const one = async (q, p) => (await db.query(q, p)).rows[0];
  const snap = async () => (await db.query(`select p.oid::regprocedure::text s, md5(pg_get_functiondef(p.oid)) h, (select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x) a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public','clinic_finance') order by 1`)).rows;
  const as = who => db.query("select set_config('t.me', $1, false)", [who]);
  const call = async (who, action, p = {}, tok = null) => { await as(who); try { return (await one('select public.clinic_finance_stock_opening($1,$2::jsonb,$3) v', [action, JSON.stringify(p), tok])).v; } catch (e) { return { error: e.message, hint: e.hint }; } };
  const inbox = async who => { await as(who); return (await one('select public.clinic_review_inbox() v')).v; };
  const count = async t => Number((await one(`select count(*) n from ${t}`)).n), before = await snap();
  await db.exec(up); await assert.rejects(db.exec(up), /من قبل/); await db.exec('rollback');

  let s = await call(ACC, 'state');
  assert.deepEqual([s.amount, s.moves, s.no_cost, s.file_moves, s.file_amount, s.can_request, s.can_review, s.pending, s.done.length], [825, 4, 1, 1, 100, true, false, null, 0]);
  assert.deepEqual([s.stores, s.moving, s.ledger], [825, 60, 60], 'stores + on the way = books + opening'); assert.equal(s.stores + s.moving, s.ledger + s.amount);
  assert.match((await call(DESK, 'state')).error, /no access/);
  const list = await call(FM, 'moves'); assert.equal(list.length, 4); assert.equal(list.reduce((a, r) => a + r.value, 0), 825); assert.deepEqual([list[0].item, list[0].unit], ['صنف أ', 'علبة']);

  assert.match((await call(GM, 'request', { mark: s.mark }, T('01'))).error, /للمحاسب أو المدير المالي/); assert.match((await call(ACC, 'request', { mark: s.mark })).error, /مفتاح/);
  assert.equal((await call(ACC, 'request', { mark: 'x' }, T('01'))).hint, 'stale'); assert.equal((await call(ACC, 'request', {}, T('01'))).hint, 'stale');
  await db.exec(`insert into clinic_finance.manual_batches values ('opening','pending','{"lines":[{"account":"1131","debit":5}]}')`); assert.match((await call(ACC, 'request', { mark: s.mark }, T('01'))).error, /القيد الافتتاحي العام/); await db.exec('delete from clinic_finance.manual_batches');
  const q = await call(ACC, 'request', { mark: s.mark }, T('01')); assert.deepEqual([q.status, q.amount, q.moves], ['pending', 825, 4]); assert.equal((await call(ACC, 'request', { mark: s.mark }, T('01'))).id, q.id, 'the same press again');
  assert.match((await call(FM, 'request', { mark: s.mark }, T('01'))).error, /مكرر/); assert.match((await call(FM, 'request', { mark: s.mark }, T('02'))).error, /متقدّم/);

  let v = await inbox(GM); assert.deepEqual([v.requests.length, v.requests[0].source, v.requests[0].amount, v.requests[0].count, v.requests[0].mine, v.counts.requests, v.counts.total], [1, 'stock_opening', 825, 4, false, 1, 1]);
  v = await inbox(ACC); assert.deepEqual([v.requests[0].mine, v.counts.requests], [true, 0]); assert.equal((await inbox(FM)).requests.length, 0, 'who cannot decide does not get it');
  s = await call(GM, 'state'); assert.deepEqual([s.pending.by, s.pending.mine, s.pending.changed, s.can_review], ['محاسب', false, false, true]);

  const yes = { id: q.id, approve: true };
  assert.match((await call(FM, 'review', yes)).error, /للمدير العام/); assert.match((await call(ACC, 'review', yes)).error, /no access/); assert.match((await call(GM, 'review', { id: q.id })).error, /مش موجود/); assert.match((await call(GM, 'review', { id: T('09'), approve: true })).error, /مش موجود/);
  await db.query("update public.admins set role='general_manager' where id=$1", [ACC]); assert.match((await call(ACC, 'review', yes)).error, /غير اللي طلب/); await db.query("update public.admins set role='accountant' where id=$1", [ACC]);
  await db.exec("select set_config('t.other_branch','on',false)"); assert.match((await call(GM, 'review', yes)).error, /للفرع الرئيسي/); assert.equal((await inbox(GM)).requests.length, 0); await db.exec("select set_config('t.other_branch','',false)");
  await db.exec(`insert into public.inventory_movements(id, item_id, location_id, movement_type, quantity_delta, unit_cost) values ('${T('aa')}','${I1}','${L1}','opening_balance',1,60)`);
  assert.equal((await call(GM, 'review', yes)).hint, 'stale'); assert.equal((await call(GM, 'state')).pending.changed, true); await db.exec(`delete from public.inventory_movements where id='${T('aa')}'`);
  assert.match((await call(GM, 'review', { id: q.id, approve: false, note: 'x' })).error, /سبب الرفض/); assert.equal(await count('clinic_finance.entries'), 0, 'nothing posted by any refusal'); assert.equal(await count('clinic_finance.stock_opening_moves'), 0);
  assert.equal((await call(GM, 'review', { id: q.id, approve: false, note: 'راجعوا الكميات' })).status, 'rejected'); assert.equal((await call(OWNER, 'review', yes)).hint, 'stale');

  const q2 = await call(FM, 'request', { mark: s.mark }, T('03')); assert.equal(q2.status, 'pending');
  const ok = await call(OWNER, 'review', { id: q2.id, approve: true }); assert.deepEqual([ok.status, ok.amount, ok.moves], ['approved', 825, 4], ok.error); assert.equal((await call(OWNER, 'review', { id: q2.id, approve: true })).status, 'approved');
  assert.equal(await count('clinic_finance.entries'), 1, 'a second press posts nothing more'); const e = await one('select * from clinic_finance.entries'); assert.deepEqual([e.source, e.source_id, e.created_by, e.branch_id], ['stock_opening', q2.id, OWNER, BR]);
  assert.deepEqual((await db.query('select account, debit::float d, credit::float c from clinic_finance.lines where entry_id=$1 order by 1', [e.id])).rows, [{ account: '1131', d: 825, c: 0 }, { account: '3199', d: 0, c: 825 }]);
  s = await call(ACC, 'state'); assert.deepEqual([s.amount, s.moves, s.pending, s.done.length, s.done[0].approved_by, s.done[0].by, s.done[0].moves, s.stores + s.moving - s.ledger], [0, 0, null, 1, 'مالك', 'مالي', 4, 0]);
  assert.match((await call(ACC, 'request', { mark: s.mark }, T('04'))).error, /مفيش رصيد/); assert.equal((await call(ACC, 'moves', { id: q2.id })).length, 4); assert.equal((await call(ACC, 'moves')).length, 0);
  // a later opening file is offered alone
  await db.exec(`insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type) values ('${I2}','${L2}','opening_balance',8,2.5,'import')`);
  s = await call(ACC, 'state'); assert.deepEqual([s.amount, s.moves, s.done.length], [20, 1, 1]);
  assert.equal(await count('clinic_finance.audit'), 4);
  for (const t of ['stock_openings', 'stock_opening_moves']) assert.equal((await one(`select has_table_privilege('authenticated','clinic_finance.${t}','select') v`)).v, false);
  assert.equal((await one("select has_function_privilege('anon','public.clinic_finance_stock_opening(text,jsonb,uuid)','execute') v")).v, false);

  await assert.rejects(db.exec(down), /ممنوع/, 'an approved opening is in the books'); await db.exec('rollback'); await db.exec('delete from clinic_finance.stock_opening_moves; delete from clinic_finance.stock_openings'); await db.exec(down);
  assert.deepEqual(await snap(), before, 'the rollback leaves every function and grant as it was'); await assert.rejects(db.exec(down), /مش متطبّق/);
  console.log('stock opening sql ✓'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
