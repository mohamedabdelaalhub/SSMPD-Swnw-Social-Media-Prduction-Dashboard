// ci:fast
// 20261210995000 reception sees no-lot stock (PGlite) — owner report 2026-12-10: a laser session refused «المخزون المتاح غير كاف أو منتهي
// الصلاحية» for «سكين بروتيكتور» (90 pcs, item without lot tracking, received without a lot). Runs the REAL clinic_reception.sync_stock /
// mirror_stock (20261017044739) and clinic_reception.consume (20261017041727) on stand-in tables:
//   - before: the no-lot stock never reaches reception → consume refuses with exactly the owner's message;
//   - after: one «بدون تشغيلة» reception lot per item; consume works; the inventory issue is written with lot_id NULL; the no-lot balance
//     goes down; a re-sync adds nothing; more than the stock is still refused; a changed real balance is still refused by the mirror;
//   - the lotted path is unchanged (same rows as before the migration);
//   - anchors guarded; second run refused; rollback refused after a real consumption, exact otherwise (bodies byte-identical, column gone);
//   - the live dry-run carries the migration body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210995000_reception_unlotted_stock.sql'), RB = R('supabase/rollbacks/20261210995000_reception_unlotted_stock.rollback.sql');
const LIVE = R('tests/reception-unlotted-stock-live-rollback.sql');
const body = s => s.slice(s.indexOf('begin;\n') + 7, s.lastIndexOf('\ncommit;')).trim();
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), body(MIG), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const fn = (path, name) => { const s = R(path), i = s.indexOf('create or replace function ' + name + '('); assert.ok(i >= 0, name); return s.slice(i, s.indexOf('end $$;', i) + 7); };
const BR = 'supabase/migrations/20261017044739_reception_system_bridge.sql';
const SYNC = fn(BR, 'clinic_reception.sync_stock'), MIRROR = fn(BR, 'clinic_reception.mirror_stock');
const CONSUME = fn('supabase/migrations/20261017041727_reception_services_packages.sql', 'clinic_reception.consume');
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const WS = U(1), IT_N = U(11), IT_L = U(12), RX_N = U(21), RX_L = U(22), INV_LOC = U(31), RX_LOC = U(41), LOT_L = U(51), ORD = U(61), ME = U(9);
const SETUP = (mirror = MIRROR, sync = SYNC) => `create role anon; create role authenticated; create schema clinic_reception; create schema clinic_finance;
  create table public.admins(id uuid primary key); insert into public.admins values ('${ME}');
  create function public.my_admin_id() returns uuid language sql stable as $$ select '${ME}'::uuid $$;
  create function clinic_finance.lock_day() returns void language sql as $$ select $$;
  create table public.inventory_items(id uuid primary key, active boolean default true, track_lots boolean default false);
  create table public.inventory_lots(id uuid primary key default gen_random_uuid(), item_id uuid, lot_number text default '', expiry_date date, received_quantity numeric, unit_cost numeric default 0, supplier_name text default '', received_at timestamptz default now(), created_by uuid);
  create table public.inventory_movements(id uuid primary key default gen_random_uuid(), item_id uuid, location_id uuid, lot_id uuid, movement_type text, quantity_delta numeric, unit_cost numeric, unit_sale_price numeric, reference_type text, reference_id uuid, note text, created_by uuid, occurred_at timestamptz default now());
  create or replace function public.inventory_location_balance(p_location uuid,p_item uuid,p_lot uuid default null,p_all_lots boolean default true)
  returns numeric language sql stable security definer set search_path=public as $$
   select coalesce(sum(quantity_delta),0) from public.inventory_movements where location_id=p_location and item_id=p_item and (p_all_lots or lot_id is not distinct from p_lot);
  $$;
  create table clinic_reception.workspaces(id uuid primary key, mode text);
  create table clinic_reception.items(id uuid primary key, workspace_id uuid, inventory_item_id uuid, sale_price numeric default 0, highest_cost numeric default 0, markup numeric default 0);
  create table clinic_reception.locations(id uuid primary key, workspace_id uuid, inventory_location_id uuid);
  create table clinic_reception.lots(id uuid primary key default gen_random_uuid(),workspace_id uuid not null,item_id uuid not null,purchase_line_id uuid,number text not null default '',expiry_date date,unit_cost numeric(14,4) not null check(unit_cost>=0),inventory_lot_id uuid,received_at timestamptz not null default now());
  create table clinic_reception.movements(id uuid primary key default gen_random_uuid(), workspace_id uuid, item_id uuid, location_id uuid, lot_id uuid, kind text, quantity numeric, unit_cost numeric, sale_price numeric default 0, source_id uuid, actor_id uuid, inventory_movement_id uuid, created_at timestamptz default now());
  create table clinic_reception.suppliers(id uuid, name text); create table clinic_reception.purchases(id uuid, supplier_id uuid);
  create table clinic_reception.posts(n serial, src text, amount numeric);
  create function clinic_reception.number(p text, p_scale int, p_zero boolean default false) returns numeric language sql immutable as $$ select p::numeric $$;
  create function clinic_reception.post(p_workspace uuid,p_source text,p_id uuid,p_description text,p_debit text,p_credit text,p_amount numeric,p_dimensions jsonb default '{}') returns void language sql as $$ insert into clinic_reception.posts(src, amount) values (p_source, p_amount) $$;
  ${CONSUME}
  ${sync}
  ${mirror}
  create trigger reception_stock_bridge after insert on clinic_reception.movements for each row execute function clinic_reception.mirror_stock();
  insert into clinic_reception.workspaces values ('${WS}','live');
  insert into public.inventory_items(id, track_lots) values ('${IT_N}', false), ('${IT_L}', true);
  insert into clinic_reception.items(id, workspace_id, inventory_item_id, sale_price) values ('${RX_N}','${WS}','${IT_N}',50), ('${RX_L}','${WS}','${IT_L}',10);
  insert into clinic_reception.locations values ('${RX_LOC}','${WS}','${INV_LOC}');
  -- «سكين بروتيكتور»: 90 pcs received WITHOUT a lot; a lotted item: 20 pcs in lot L
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost) values ('${IT_N}','${INV_LOC}',null,'receipt',100,4.5),('${IT_N}','${INV_LOC}',null,'issue',-10,4.5);
  insert into public.inventory_lots(id, item_id, lot_number, received_quantity, unit_cost) values ('${LOT_L}','${IT_L}','L1',20,2);
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost) values ('${IT_L}','${INV_LOC}','${LOT_L}','receipt',20,2);`;
(async () => {
  const db = new PGlite();
  await db.exec(SETUP());
  const q = async (s, p) => (await db.query(s, p)).rows;
  const sync = () => db.exec(`select clinic_reception.sync_stock('${WS}')`);
  const consume = (item, qty) => db.query(`select clinic_reception.consume('${WS}','${item}','${RX_LOC}',${qty},'included','${ORD}') c`);
  const rxQty = async item => +(await q(`select coalesce(sum(quantity),0) s from clinic_reception.movements where item_id = $1`, [item]))[0].s;
  const noLot = async () => +(await q(`select public.inventory_location_balance('${INV_LOC}','${IT_N}',null,false) b`))[0].b;
  const defs = async () => (await q(`select pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure) s, pg_get_functiondef('clinic_reception.mirror_stock()'::regprocedure) m`))[0];
  // before
  await sync();
  assert.equal(await rxQty(RX_N), 0, 'before: the no-lot 90 never reaches reception');
  assert.equal(await rxQty(RX_L), 20, 'lotted stock synced');
  await assert.rejects(consume(RX_N, 1), /المخزون المتاح غير كاف أو منتهي الصلاحية/, 'the owner\'s message, reproduced');
  await consume(RX_L, 1);
  const lottedBefore = await q(`select movement_type, quantity_delta, unit_cost, lot_id from public.inventory_movements where item_id = '${IT_L}' order by occurred_at, quantity_delta`);
  const defs0 = await defs();

  await db.exec(MIG);
  await sync();
  const lot = await q(`select id, number, expiry_date, unit_cost::float c, inventory_lot_id, inventory_unlotted from clinic_reception.lots where item_id = '${RX_N}'`);
  assert.equal(lot.length, 1, 'one «بدون تشغيلة» lot');
  assert.deepEqual({ n: lot[0].number, e: lot[0].expiry_date, c: lot[0].c, i: lot[0].inventory_lot_id, u: lot[0].inventory_unlotted }, { n: 'بدون تشغيلة', e: null, c: 4.5, i: null, u: true });
  assert.equal(await rxQty(RX_N), 90, 'reception now sees the 90');
  const r = (await consume(RX_N, 3)).rows[0];
  assert.equal(+r.c, 13.5, 'cost 3 × 4.5');
  const iss = await q(`select movement_type, quantity_delta::float d, lot_id, reference_type from public.inventory_movements where item_id = '${IT_N}' and reference_type = 'reception'`);
  assert.deepEqual(iss, [{ movement_type: 'issue', d: -3, lot_id: null, reference_type: 'reception' }], 'mirrored as a no-lot issue');
  assert.equal(await noLot(), 87, 'no-lot balance 90 → 87');
  const before = (await q(`select count(*)::int n from clinic_reception.movements`))[0].n;
  await sync();
  assert.equal((await q(`select count(*)::int n from clinic_reception.movements`))[0].n, before, 're-sync adds nothing');
  assert.equal(await rxQty(RX_N), 87);
  await assert.rejects(consume(RX_N, 200), /المخزون المتاح غير كاف/, 'more than the stock still refused');
  // the real no-lot balance changed outside (an issue in the inventory screen) and reception was not synced → the mirror refuses
  await db.exec(`insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost) values ('${IT_N}','${INV_LOC}',null,'issue',-85,4.5)`);
  await assert.rejects(consume(RX_N, 5), /الرصيد الفعلي تغير/, 'mirror balance check still guards the no-lot stock');
  await sync(); assert.equal(await rxQty(RX_N), 2, 're-sync follows the real balance');
  // the lotted path is unchanged
  await consume(RX_L, 1);
  const lottedAfter = await q(`select movement_type, quantity_delta, unit_cost, lot_id from public.inventory_movements where item_id = '${IT_L}' order by occurred_at, quantity_delta`);
  assert.equal(lottedAfter.length, lottedBefore.length + 1); assert.deepEqual(lottedAfter[lottedAfter.length - 1], lottedBefore[lottedBefore.length - 1], 'lotted issue row identical in shape');
  await assert.rejects(db.exec(MIG), /already exists/); await db.exec('rollback');
  // rollback refused after a real consumption on the no-lot lot
  await assert.rejects(db.exec(RB), /بدون تشغيلة/); await db.exec('rollback');

  // exact rollback when nothing was consumed
  const db2 = new PGlite(); await db2.exec(SETUP());
  const d0 = (await db2.query(`select pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure) s, pg_get_functiondef('clinic_reception.mirror_stock()'::regprocedure) m`)).rows[0];
  await db2.exec(MIG); await db2.exec(`select clinic_reception.sync_stock('${WS}')`);
  assert.equal(+(await db2.query(`select count(*) n from clinic_reception.lots where inventory_unlotted`)).rows[0].n, 1);
  await db2.exec(RB);
  const d1 = (await db2.query(`select pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure) s, pg_get_functiondef('clinic_reception.mirror_stock()'::regprocedure) m`)).rows[0];
  assert.equal(d1.s, d0.s, 'sync_stock byte-identical'); assert.equal(d1.m, d0.m, 'mirror_stock byte-identical');
  assert.equal((await db2.query(`select count(*)::int n from information_schema.columns where table_schema='clinic_reception' and table_name='lots' and column_name='inventory_unlotted'`)).rows[0].n, 0);
  assert.equal(+(await db2.query(`select coalesce(sum(quantity),0) s from clinic_reception.movements where item_id = '${RX_N}'`)).rows[0].s, 0, 'the no-lot sync rows are gone');
  await assert.rejects(db2.exec(RB), /مش متطبّق/); await db2.exec('rollback');
  // anchors guarded
  const db3 = new PGlite(); await db3.exec(SETUP(MIRROR.replace("'التشغيلة غير مربوطة بالمخزون الفعلي'", "'التشغيلة مش مربوطة'")));
  await assert.rejects(db3.exec(MIG), /mirror_stock anchor found 0 times/); await db3.exec('rollback');
  assert.equal((await db3.query(`select to_regclass('clinic_reception.unlotted_stock_saved_defs') t`)).rows[0].t, null, 'nothing left on refusal');
  console.log('PASS reception no-lot stock: reproduced the refusal, then one «بدون تشغيلة» lot per item, consume + no-lot issue mirrored, balances guarded, lotted path unchanged, anchors guarded, rollback exact / refused after use.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
