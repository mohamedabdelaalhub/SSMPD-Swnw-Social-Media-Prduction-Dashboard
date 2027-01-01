// ci:fast
// 20270103210000: the stores screens. The real migration text over small stand-ins (invented people, stores and amounts): who reads which store, the value
// of each, adding / renaming / stopping by role, why a full or busy store does not stop, the exact rollback.
const { PGlite } = require('@electric-sql/pglite'), fs = require('fs'), assert = require('node:assert/strict');
const R = f => fs.readFileSync(f, 'utf8'), V = '20270103210000_stores_screens', up = R(`supabase/migrations/${V}.sql`), down = R(`supabase/rollbacks/${V}.rollback.sql`), live = R('tests/stores-screens-live-rollback.sql');
const cut = (s, m) => s.split(`-- >>> ${m} >>>\n`)[1].split(`-- <<< ${m} <<<`)[0], id = n => '00000000-0000-4000-8000-0000000000' + n;
const [DESK, ACC, FM, GM, OWNER, GONE] = ['a1', 'a2', 'a3', 'a4', 'a5', 'a6'].map(id), BR = id('b1'), C = '00000000-0000-4000-8000-000000000001', S1 = id('c1'), S2 = id('c2'), I1 = id('d1'), I2 = id('d2'), L1 = id('e1'), L2 = id('e2');
(async () => {
  assert.equal(cut(live, 'body'), cut(up, 'body'), 'the live test holds the migration body'); assert.equal(cut(live, 'rollback'), cut(down, 'rollback'), 'and the rollback body');
  const db = new PGlite();
  await db.exec(`set check_function_bodies=off; create role anon; create role authenticated; create schema clinic_finance; create schema clinic_reception; create schema hospital; create schema lab_rad;
    create table public.admins(id uuid primary key, name text, role text, active boolean default true);
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('t.me', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create function public.inventory_is_manager() returns boolean language sql stable as $$ select public.has_role('super_admin') or public.has_role('general_manager') $$;
    create function clinic_reception.can_see_cost() returns boolean language sql stable as $$ select public.inventory_is_manager() or public.has_role('accountant') or public.has_role('financial_manager') $$;
    create table clinic_finance.entries(id uuid primary key, branch_id uuid); create table clinic_finance.lines(entry_id uuid, account text, debit numeric, credit numeric);
    create table hospital.service_stores(location_id uuid); create table lab_rad.stores(location_id uuid);
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${BR}'::uuid $$;
    create function public.branch_read_ids() returns uuid[] language sql stable as $$ select string_to_array(nullif(current_setting('t.br', true), ''), ',')::uuid[] $$;
    create table public.inventory_branches(id uuid primary key, name text unique, active boolean not null default true);
    create table public.inventory_locations(id uuid primary key default gen_random_uuid(), branch_id uuid references public.inventory_branches(id), name text not null, kind text not null, active boolean not null default true, created_at timestamptz default now(), is_main boolean not null default false);
    create unique index inventory_location_name on public.inventory_locations(branch_id, name) where branch_id is not null;
    create table public.inventory_location_staff(location_id uuid, admin_id uuid);
    create function public.inventory_location_can(l uuid, a text) returns boolean language sql stable as $$ select exists (select 1 from public.inventory_locations x where x.id = l and x.active) and (public.inventory_is_manager() or exists (select 1 from public.inventory_location_staff s where s.location_id = l and s.admin_id = public.my_admin_id())) $$;
    create table public.inventory_items(id uuid primary key, name text, sku text, base_unit text); create table public.inventory_lots(id uuid primary key, item_id uuid, expiry_date date);
    create table public.inventory_movements(id uuid primary key default gen_random_uuid(), item_id uuid, location_id uuid, lot_id uuid, movement_type text, quantity_delta numeric(14,3), unit_cost numeric(14,2), reference_type text, reference_id uuid);
    create table public.inventory_audit_events(id bigint generated always as identity, entity_id uuid not null, kind text not null, actor_id uuid not null, detail text not null default '');
    create table public.inventory_transfers(id uuid, source_id uuid, destination_id uuid, status text); create table public.inventory_count_sessions(location_id uuid, status text); create table public.inventory_count_schedules(location_id uuid, active boolean);
    create table public.inventory_import_batches(location_id uuid, status text); create table public.inventory_requests(supply_location_id uuid, status text);
    create table clinic_reception.open_packs(location_id uuid, closed_at timestamptz); create table clinic_reception.consume_locations(location_id uuid); create table clinic_reception.locations(inventory_location_id uuid);
    insert into public.admins values ('${DESK}','استقبال','reception',true),('${ACC}','محاسب','accountant',true),('${FM}','مالي','financial_manager',true),('${GM}','عام','general_manager',true),('${OWNER}','مالك','super_admin',true),('${GONE}','قديم','financial_manager',false);
    insert into public.inventory_branches values ('${BR}','فرع تجريبي',true);
    insert into public.inventory_locations(id, branch_id, name, kind, is_main) values ('${C}',null,'مركزي تجريبي','central',true),('${S1}','${BR}','مخزن أ','substore',false),('${S2}','${BR}','مخزن ب','substore',false);
    insert into public.inventory_location_staff values ('${S1}','${ACC}');
    insert into public.inventory_items values ('${I1}','صنف أ','A1','علبة'),('${I2}','صنف ب','B2','قطعة'); insert into public.inventory_lots values ('${L1}','${I1}','2027-03-01'),('${L2}','${I1}','2027-09-01');
    insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost) values
      ('${I1}','${S1}','${L1}','receipt',10,60),('${I1}','${S1}','${L2}','receipt',15,60),('${I2}','${S1}',null,'receipt',100,1.25),('${I2}','${S1}',null,'receipt',100,1.75),('${I2}','${S1}',null,'transfer_out',-20,1.5),
      ('${I2}','${C}',null,'receipt',10,2),('${I1}','${C}','${L1}','issue',-1,60);
    insert into clinic_finance.entries values ('${id('f1')}','${BR}'); insert into clinic_finance.lines select '${id('f1')}', * from (values ('1131',2000,0),('1131',0,185),('4117',0,9)) v;`);
  const one = async (q, p) => (await db.query(q, p)).rows[0];
  const snap = async () => (await db.query(`select p.oid::regprocedure::text s, md5(pg_get_functiondef(p.oid)) h, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public','clinic_finance','clinic_reception') order by 1`)).rows;
  const call = async (who, action, p = {}) => { await db.query("select set_config('t.me', $1, false)", [who || '']); try { return (await one('select public.inventory_stores($1,$2::jsonb) v', [action, JSON.stringify(p)])).v; } catch (e) { return { error: e.message, hint: e.hint }; } };
  const save = (who, p) => call(who, 'save', p), before = await snap();
  await db.exec(up); await assert.rejects(db.exec(up), /من قبل/); await db.exec('rollback');

  // who reads what
  for (const who of [DESK, GONE, null]) for (const a of ['list', 'stock', 'save']) assert.match((await call(who, a, { id: S1, name: 'أي اسم' })).error, /المخازن وقيمتها/);
  let v = await call(FM, 'list'); assert.deepEqual(v.stores.map(x => [x.name, x.value, x.items, x.main, x.central]), [['مركزي تجريبي', 20, 2, true, true], ['مخزن أ', 1770, 2, false, false], ['مخزن ب', 0, 0, false, false]]);
  assert.deepEqual([v.value, v.moving, v.ledger, v.all, v.can_save, v.can_stop, v.branches.length], [1790, 30, 1815, true, true, false, 1]);
  v = await call(ACC, 'list'); assert.deepEqual([v.stores.map(x => x.name), v.value, v.all, v.moving, v.ledger, v.can_save, v.can_stop, v.branches], [['مخزن أ'], 1770, false, null, null, false, false, []], 'an accountant: their stores only, no comparison');
  assert.equal((await call(GM, 'list')).can_stop, true); assert.equal((await call(OWNER, 'list')).can_stop, true);
  v = await call(ACC, 'stock', { id: S1 }); assert.deepEqual(v.rows.map(r => [r.item, r.code, r.unit, r.expiry, r.quantity, r.cost, r.value]), [['صنف أ', 'A1', 'علبة', '2027-03-01', 10, 60, 600], ['صنف أ', 'A1', 'علبة', '2027-09-01', 15, 60, 900], ['صنف ب', 'B2', 'قطعة', null, 180, 1.5, 270]]);
  assert.deepEqual([v.value, v.items, v.branch], [1770, 2, 'فرع تجريبي']); assert.match((await call(ACC, 'stock', { id: S2 })).error, /غير مسموح/); assert.equal((await call(FM, 'stock', { id: S2 })).rows.length, 0);
  v = await call(FM, 'stock', { id: C }); assert.deepEqual([v.value, v.rows[0].quantity, v.rows[0].value], [20, -1, 0], 'a quantity below zero is shown and worth nothing, as in the list');

  // adding and renaming
  const add = { name: '  مخزن   العمليات ', branch: BR, main: false, notes: 'ملاحظة' };
  assert.match((await save(ACC, add)).error, /للمدير المالي/); assert.match((await save(FM, { ...add, name: 'م' })).error, /اسم المخزن/); assert.match((await save(FM, { ...add, branch: '' })).error, /الفرع/); assert.match((await save(FM, { ...add, notes: 'س'.repeat(501) })).error, /500/);
  const n = await save(FM, add); assert.equal(n.status, 'created'); assert.match((await save(FM, { ...add, name: 'مخزن العمليات' })).error, /بنفس الاسم/, 'the same press again does not add a second store');
  const st = async x => one('select name, notes, is_main, active, kind from public.inventory_locations where id=$1', [x]);
  assert.deepEqual(await st(n.id), { name: 'مخزن العمليات', notes: 'ملاحظة', is_main: false, active: true, kind: 'substore' });
  assert.equal((await save(FM, { id: n.id, name: 'مخزن الجراحة', notes: '' })).status, 'saved'); assert.match((await save(FM, { id: n.id, name: 'مخزن أ', notes: '' })).error, /بنفس الاسم/);
  assert.match((await save(FM, { id: n.id, name: 'مخزن الجراحة', main: true })).error, /للمدير العام/); assert.match((await save(FM, { id: n.id, name: 'مخزن الجراحة', active: false })).error, /للمدير العام/);
  assert.equal((await save(GM, { id: n.id, name: 'مخزن الجراحة', main: true })).status, 'saved'); assert.equal((await st(n.id)).is_main, true); assert.match((await save(GM, { id: id('99'), name: 'أي اسم' })).error, /غير موجود/);
  // stopping
  const stop = x => save(GM, { id: x, name: x === C ? 'مركزي تجريبي' : 'مخزن أ', active: false });
  assert.match((await stop(C)).error, /المركزي/); assert.match((await save(GM, { id: C, name: 'مركزي تجريبي', main: false })).error, /رئيسي/); assert.deepEqual([(await stop(S1)).hint, /بضاعة/.test((await stop(S1)).error)], ['busy', true]);
  const off = () => save(OWNER, { id: S2, name: 'مخزن ب', active: false });
  for (const [t, cols, val, why, clear] of [['public.inventory_transfers', 'source_id,destination_id,status', `'${S1}','${S2}','in_transit'`, /نقل/, "status='received'"], ['public.inventory_count_sessions', 'location_id,status', `'${S2}','open'`, /جرد مفتوح/, "status='approved'"],
    ['public.inventory_count_schedules', 'location_id,active', `'${S2}',true`, /دوري/, 'active=false'], ['public.inventory_import_batches', 'location_id,status', `'${S2}','pending'`, /ملف/, "status='rejected'"], ['public.inventory_requests', 'supply_location_id,status', `'${S2}','approved'`, /طلب/, "status='completed'"],
    ['clinic_reception.open_packs', 'location_id', `'${S2}'`, /عبوة/, 'closed_at=now()'], ['clinic_reception.consume_locations', 'location_id', `'${S2}'`, /مرتبط/, 'location_id=null'], ['clinic_reception.locations', 'inventory_location_id', `'${S2}'`, /مرتبط/, 'inventory_location_id=null'], ['hospital.service_stores', 'location_id', `'${S2}'`, /المستشفى/, 'location_id=null'], ['lab_rad.stores', 'location_id', `'${S2}'`, /المستشفى/, 'location_id=null']]) {
    await db.exec(`insert into ${t}(${cols}) values (${val})`); assert.match((await off()).error, why, t); await db.exec(`update ${t} set ${clear}`); }
  assert.equal((await off()).status, 'saved'); assert.equal((await st(S2)).active, false); v = await call(FM, 'list'); assert.deepEqual(v.stores.at(-1).active, false, 'a stopped store stays in the list, last');
  assert.match((await save(FM, { id: S2, name: 'مخزن ب', active: true })).error, /للمدير العام/); assert.equal((await save(GM, { id: S2, name: 'مخزن ب', active: true })).status, 'saved');
  assert.deepEqual((await db.query('select kind from public.inventory_audit_events order by id')).rows.map(r => r.kind), ['location_created', 'location_renamed', 'location_notes', 'location_kind', 'location_stopped', 'location_started']);
  assert.match((await call(FM, 'zz')).error, /غير معروف/);
  const g = await one("select has_function_privilege('anon','public.inventory_stores(text,jsonb)','execute') a, has_function_privilege('authenticated','public.inventory_stores(text,jsonb)','execute') b, has_function_privilege('authenticated','clinic_finance.store_busy(uuid)','execute') c"); assert.deepEqual(g, { a: false, b: true, c: false });
  // a second entity: each one sees its own stores, its own goods on the way and its own books
  const B2 = id('b2'), S9 = id('c9'), in_ = async b => { await db.query("select set_config('t.br', $1, false)", [b || '']); };
  await db.exec(`insert into public.inventory_branches values ('${B2}','فرع آخر',true); insert into public.inventory_locations(id, branch_id, name, kind) values ('${S9}','${B2}','مخزن آخر','substore');
    insert into public.inventory_transfers(id, source_id, destination_id, status) values ('${id('91')}','${S9}','${S1}','received');
    insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id) values ('${I2}','${S9}','receipt',50,2,null,null),('${I2}','${S9}','transfer_out',-10,2,'transfer','${id('91')}'),('${I2}','${S1}','transfer_in',4,2,'transfer','${id('91')}');
    insert into clinic_finance.entries values ('${id('f2')}','${B2}'); insert into clinic_finance.lines values ('${id('f2')}','1131',100,0);`);
  await in_(B2); v = await call(FM, 'list'); assert.deepEqual([v.stores.map(x => x.name), v.value, v.moving, v.ledger, v.branches.map(b => b.id)], [['مخزن آخر'], 80, 12, 100, [B2]], 'what it sent and did not arrive is on the way for it, not for the other one');
  for (const [a, p] of [['stock', { id: S1 }], ['save', { id: S1, name: 'مخزن أ' }], ['save', { name: 'مخزن جديد', branch: BR }]]) assert(((await call(FM, a, p)).error), a + ' of the other entity');
  await in_(BR); v = await call(FM, 'list'); assert.deepEqual([v.stores.some(x => x.id === S9), v.stores.some(x => x.id === C), v.moving, v.ledger], [false, true, 30, 1815], 'a store without a branch belongs to the main one'); assert((await call(FM, 'stock', { id: S9 })).error);
  await in_(''); assert.equal((await call(FM, 'list')).ledger, 1915);
  // rollback
  await save(FM, { id: n.id, name: 'مخزن الجراحة', notes: 'مهمة' }); await assert.rejects(db.exec(down), /يمسحها/); await db.exec('rollback'); await save(FM, { id: n.id, name: 'مخزن الجراحة', notes: '' });
  await db.exec(down); assert.deepEqual(await snap(), before); await assert.rejects(db.exec(down), /غير مطبّق/); await db.exec('rollback'); await db.exec(up);
  console.log('stores screens sql ✓'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
