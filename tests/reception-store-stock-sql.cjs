// ci:fast
// 20261211400000 «مخزن الصرف» shows whether the supply is there (PGlite) — owner 2026-12-11. Runs the REAL migration on stand-in tables:
//   - live + linked item/store: the REAL inventory balance (a receipt not yet synced to reception counts; a stale reception copy is ignored),
//     per lot (a negative lot does not hide another lot), expired lots left out, no-lot stock counted;
//   - unlinked item / store and a trial workspace: the reception ledger (expired reception lots left out);
//   - only item / store / quantity; nothing at 0; empty list → []; more than 100 items refused; no access → refused (the stand-in access);
//   - migration twice refused; rollback exact (function gone) and refused when not applied; the live dry-run carries the body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261211400000_reception_store_stock.sql'), RB = R('supabase/rollbacks/20261211400000_reception_store_stock.rollback.sql');
const LIVE = R('tests/reception-store-stock-live-rollback.sql');
const body = s => s.slice(s.indexOf('begin;\n') + 7, s.lastIndexOf('\ncommit;')).trim();
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), body(MIG), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
assert.doesNotMatch(body(MIG), /unit_cost|sale_price|\bnumber\b/, 'no cost / price / lot number in the answer');
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const WS = U(1), WS2 = U(2), NOPE = U(3);
const IT_N = U(11), IT_L = U(12), RX_N = U(21), RX_L = U(22), RX_X = U(23), RX2 = U(24);
const INV_A = U(31), INV_B = U(32), LOC_A = U(41), LOC_B = U(42), LOC_T = U(43), LOC2 = U(44);
const L1 = U(51), L0 = U(52), L2 = U(53), L3 = U(54), RL = U(61), RL_OLD = U(62), RL_N = U(63), RL2 = U(64);
const SETUP = `create role anon; create role authenticated; create schema clinic_reception;
  create table clinic_reception.workspaces(id uuid primary key, mode text);
  create function clinic_reception.access(p_workspace uuid, p_action text) returns uuid language plpgsql as $$
   begin if p_workspace not in ('${WS}','${WS2}') or p_action <> 'view' then raise exception 'غير مصرح'; end if; return '${U(9)}'::uuid; end $$;
  create table public.inventory_lots(id uuid primary key, item_id uuid, expiry_date date);
  create table public.inventory_movements(id uuid primary key default gen_random_uuid(), item_id uuid, location_id uuid, lot_id uuid, quantity_delta numeric);
  create table clinic_reception.items(id uuid primary key, workspace_id uuid, inventory_item_id uuid);
  create table clinic_reception.locations(id uuid primary key, workspace_id uuid, inventory_location_id uuid);
  create table clinic_reception.lots(id uuid primary key, workspace_id uuid, item_id uuid, expiry_date date, unit_cost numeric default 7);
  create table clinic_reception.movements(id uuid primary key default gen_random_uuid(), workspace_id uuid, item_id uuid, location_id uuid, lot_id uuid, quantity numeric);
  insert into clinic_reception.workspaces values ('${WS}','live'), ('${WS2}','trial');
  insert into clinic_reception.items values ('${RX_N}','${WS}','${IT_N}'), ('${RX_L}','${WS}','${IT_L}'), ('${RX_X}','${WS}',null), ('${RX2}','${WS2}','${IT_N}');
  insert into clinic_reception.locations values ('${LOC_A}','${WS}','${INV_A}'), ('${LOC_B}','${WS}','${INV_B}'), ('${LOC_T}','${WS}',null), ('${LOC2}','${WS2}','${INV_A}');
  -- real inventory: «سكين بروتيكتور» 100 in − 10 out with no lot at A (+ 5 just received, not yet synced to reception)
  insert into public.inventory_movements(item_id, location_id, lot_id, quantity_delta) values
    ('${IT_N}','${INV_A}',null,100), ('${IT_N}','${INV_A}',null,-10), ('${IT_N}','${INV_A}',null,5);
  -- a lotted item: L1 (good) 20 at A; L0 (expired) 5 at B; L2 (good) 6 at B; L3 (good) −3 at B (a wrong row must not hide L2)
  insert into public.inventory_lots values ('${L1}','${IT_L}',current_date + 30), ('${L0}','${IT_L}',current_date - 1), ('${L2}','${IT_L}',null), ('${L3}','${IT_L}',current_date + 5);
  insert into public.inventory_movements(item_id, location_id, lot_id, quantity_delta) values
    ('${IT_L}','${INV_A}','${L1}',20), ('${IT_L}','${INV_B}','${L0}',5), ('${IT_L}','${INV_B}','${L2}',6), ('${IT_L}','${INV_B}','${L3}',-3);
  -- reception ledger: a stale copy of the no-lot item (ignored: live + linked), an unlinked item at the unlinked store (4 good + 2 expired)
  insert into clinic_reception.lots values ('${RL_N}','${WS}','${RX_N}',null), ('${RL}','${WS}','${RX_X}',null), ('${RL_OLD}','${WS}','${RX_X}',current_date - 3), ('${RL2}','${WS2}','${RX2}',null);
  insert into clinic_reception.movements(workspace_id, item_id, location_id, lot_id, quantity) values
    ('${WS}','${RX_N}','${LOC_A}','${RL_N}',10), ('${WS}','${RX_X}','${LOC_T}','${RL}',4), ('${WS}','${RX_X}','${LOC_T}','${RL_OLD}',2),
    ('${WS2}','${RX2}','${LOC2}','${RL2}',3);`;
(async () => {
  const db = new PGlite();
  await db.exec(SETUP);
  const call = async (ws, items) => (await db.query(`select public.clinic_reception_store_stock($1, $2::uuid[]) r`, [ws, items])).rows[0].r;
  const short = a => a.map(x => [x.item_id.slice(-2), x.location_id.slice(-2), +x.quantity]);
  await assert.rejects(call(WS, [RX_N]), /does not exist/, 'not there before the migration');
  await db.exec(MIG);
  const all = await call(WS, [RX_N, RX_L, RX_X]);
  assert.deepEqual(short(all), [['21', '41', 95], ['22', '41', 20], ['22', '42', 6], ['23', '43', 4]],
    'live: real balance (95 with the fresh receipt, stale 10 ignored), expired L0 out, negative L3 does not hide L2, unlinked → ledger (expired out)');
  assert.ok(all.every(x => Object.keys(x).sort().join() === 'item_id,location_id,quantity'), 'only item / store / quantity');
  assert.deepEqual(short(await call(WS, [RX_N])), [['21', '41', 95]], 'only the items asked');
  assert.deepEqual(await call(WS, []), [], 'empty list');
  assert.deepEqual(await call(WS, null), [], 'null list');
  assert.deepEqual(short(await call(WS2, [RX2])), [['24', '44', 3]], 'trial workspace: the reception ledger, never the real inventory');
  await assert.rejects(call(NOPE, [RX_N]), /غير مصرح/, 'no access → refused');
  await assert.rejects(call(WS, Array.from({ length: 101 }, (_, i) => U(1000 + i))), /طلب غير صالح/, 'more than 100 items refused');
  // a sale at A in the real inventory is seen at once
  await db.exec(`insert into public.inventory_movements(item_id, location_id, lot_id, quantity_delta) values ('${IT_N}','${INV_A}',null,-95)`);
  assert.deepEqual(short(await call(WS, [RX_N])), [], 'nothing left → not listed (the screen shows «مش موجود»)');
  // anon cannot call it
  assert.equal((await db.query(`select has_function_privilege('anon', 'public.clinic_reception_store_stock(uuid,uuid[])', 'execute') a`)).rows[0].a, false);
  assert.equal((await db.query(`select has_function_privilege('authenticated', 'public.clinic_reception_store_stock(uuid,uuid[])', 'execute') a`)).rows[0].a, true);
  await assert.rejects(db.exec(MIG), /already exists/); await db.exec('rollback');
  await db.exec(RB);
  assert.equal((await db.query(`select to_regprocedure('public.clinic_reception_store_stock(uuid,uuid[])') f`)).rows[0].f, null, 'rollback drops it');
  await assert.rejects(db.exec(RB), /مش متطبّق/); await db.exec('rollback');
  console.log('PASS reception store stock: real balance per store (fresh receipt counted, expired / negative lots handled), ledger for unlinked and trial, access + limits, rollback exact.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
