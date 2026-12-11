// ci:fast
// 20261211800000 «حجز جديد ← بيع مستلزمات» (owner 2026-12-11 «موافق، 1 ب و 2 أ»). Runs the REAL 20261211600000 body, then this file,
// with the REAL clinic_reception.consume / sync_stock / mirror_stock / due on stand-in tables (PGlite):
//   - the sale stores are seeded with exactly the stores allowed before (nothing changes by itself);
//   - «مخازن البيع»: 'stores' / 'set_stores' for super_admin / general_manager only (reception refused), unknown store refused;
//   - sell from TWO stores in one invoice (no payload store): each line out of its own store, its own store on the postings,
//     the sale row lists both; same item twice from the same store refused, from two stores allowed; a non-sale store refused;
//   - return puts the stock back into the LINE's store; an old line (no store of its own) goes back to the sale's store;
//   - rollback: refused while a mixed-store sale exists; exact otherwise (the three bodies back byte-identical, column + table gone);
//   - the live dry-run carries the migration body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG1 = R('supabase/migrations/20261211600000_reception_supply_sale.sql');
const MIG = R('supabase/migrations/20261211800000_reception_sale_stores.sql'), RB = R('supabase/rollbacks/20261211800000_reception_sale_stores.rollback.sql');
const LIVE = R('tests/reception-sale-stores-live-rollback.sql');
const body = s => s.slice(s.indexOf('begin;\n') + 7, s.lastIndexOf('\ncommit;')).trim();
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), body(MIG), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const ANCHOR = 'coalesce(sum(least(al.amount / nullif(i.amount, 0), 1) * c.supplies), 0)';

const fn = (path, name) => { const s = R(path), i = s.indexOf('create or replace function ' + name + '('); assert.ok(i >= 0, name); return s.slice(i, s.indexOf('end $$;', i) + 7); };
const BR = 'supabase/migrations/20261017044739_reception_system_bridge.sql', SP = 'supabase/migrations/20261017041727_reception_services_packages.sql';
const SYNC = fn(BR, 'clinic_reception.sync_stock'), MIRROR = fn(BR, 'clinic_reception.mirror_stock'), CONSUME = fn(SP, 'clinic_reception.consume');
const DUE = (() => { const s = R(SP), i = s.indexOf('create or replace function clinic_reception.due('); return s.slice(i, s.indexOf('$$;', s.indexOf('$$', i) + 2) + 3); })();
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const WS = U(1), TRIAL = U(2), ME = U(9), IT_A = U(11), IT_B = U(12), RX_A = U(21), RX_B = U(22), INV_NURSE = U(31), INV_OTHER = U(32),
  LOC_NURSE = U(41), LOC_OTHER = U(42), LOT_A1 = U(51), LOT_A2 = U(52), LOT_B = U(53), PAT = U(61), APPT = U(71), VIS = U(72), OTHER_INV = U(81);
const SETUP = `create role anon; create role authenticated; create schema clinic_reception; create schema clinic_finance;
  create table public.admins(id uuid primary key); insert into public.admins values ('${ME}');
  create function public.my_admin_id() returns uuid language sql stable as $$ select '${ME}'::uuid $$;
  create function clinic_finance.lock_day() returns void language sql as $$ select $$;
  create table public.inventory_items(id uuid primary key, active boolean default true, track_lots boolean default false);
  create table public.inventory_lots(id uuid primary key default gen_random_uuid(), item_id uuid, lot_number text default '', expiry_date date, received_quantity numeric, unit_cost numeric default 0, supplier_name text default '', received_at timestamptz default now(), created_by uuid);
  create table public.inventory_movements(id uuid primary key default gen_random_uuid(), item_id uuid, location_id uuid, lot_id uuid, movement_type text, quantity_delta numeric, unit_cost numeric, unit_sale_price numeric, reference_type text, reference_id uuid, note text, patient_invoice_ref text, created_by uuid, occurred_at timestamptz default now());
  create or replace function public.inventory_location_balance(p_location uuid,p_item uuid,p_lot uuid default null,p_all_lots boolean default true)
  returns numeric language sql stable security definer set search_path=public as $$
   select coalesce(sum(quantity_delta),0) from public.inventory_movements where location_id=p_location and item_id=p_item and (p_all_lots or lot_id is not distinct from p_lot);
  $$;
  create table clinic_reception.workspaces(id uuid primary key, mode text);
  create function clinic_reception.access(p_workspace uuid, p_action text) returns uuid language sql as $$ select '${ME}'::uuid $$;
  create function clinic_reception.admin_name(p uuid) returns text language sql as $$ select 'مازن'::text $$;
  create function clinic_reception.business_day(t timestamptz) returns date language sql as $$ select (t at time zone 'Africa/Cairo')::date $$;
  create table clinic_reception.patients(id uuid primary key, workspace_id uuid, file_no text, name text, phone text default '');
  create table clinic_reception.appointments(id uuid primary key, workspace_id uuid, patient_id uuid);
  create table clinic_reception.visits(id uuid primary key, workspace_id uuid, appointment_id uuid, patient_id uuid);
  create table clinic_reception.orders(id uuid primary key);
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(), workspace_id uuid, patient_id uuid references clinic_reception.patients(id), visit_id uuid references clinic_reception.visits(id), order_id uuid unique references clinic_reception.orders(id), kind text check (kind in ('service','installment')), amount numeric(14,2) not null check (amount >= 0), payer_amount numeric(14,2) not null default 0, description text not null, invoice_no bigint generated always as identity, created_at timestamptz default now());
  create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(), invoice_id uuid, payment_id uuid, amount numeric);
  create table clinic_reception.payments(id uuid primary key, amount numeric);
  ${DUE}
  create table clinic_reception.items(id uuid primary key, workspace_id uuid, name text, unit text default 'قطعة', inventory_item_id uuid, sale_price numeric default 0, highest_cost numeric default 0, markup numeric default 0);
  create table clinic_reception.locations(id uuid primary key, workspace_id uuid, name text, inventory_location_id uuid);
  create table clinic_reception.consume_locations(workspace_id uuid, section text, location_id uuid);
  create table clinic_reception.lots(id uuid primary key default gen_random_uuid(),workspace_id uuid not null,item_id uuid not null,purchase_line_id uuid,number text not null default '',expiry_date date,unit_cost numeric(14,4) not null check(unit_cost>=0),inventory_lot_id uuid,received_at timestamptz not null default now());
  create table clinic_reception.movements(id uuid primary key default gen_random_uuid(), workspace_id uuid, item_id uuid, location_id uuid, lot_id uuid, kind text, quantity numeric check (quantity <> 0), unit_cost numeric, sale_price numeric default 0, source_id uuid, actor_id uuid, inventory_movement_id uuid, created_at timestamptz default clock_timestamp());
  create table clinic_reception.suppliers(id uuid, name text); create table clinic_reception.purchases(id uuid, supplier_id uuid);
  create table clinic_reception.commands(workspace_id uuid, actor_id uuid, token uuid, action text, payload jsonb, response jsonb, primary key(workspace_id, actor_id, token));
  create table clinic_reception.audit(id serial, workspace_id uuid, actor_id uuid, action text, entity_id uuid, detail jsonb);
  create table clinic_reception.journal(id uuid primary key default gen_random_uuid(), workspace_id uuid, source text, source_id uuid, description text, dimensions jsonb, unique(workspace_id, source, source_id));
  create table clinic_reception.journal_lines(entry_id uuid, account text, debit numeric, credit numeric);
  create function clinic_reception.number(p text, p_scale int default 2, p_zero boolean default false) returns numeric language plpgsql immutable as $$
   declare n numeric; begin n := p::numeric; if n is null or (n = 0 and not p_zero) or n < 0 or round(n, p_scale) <> n then raise exception 'رقم غير صالح'; end if; return n; end $$;
  create function clinic_reception.post(p_workspace uuid,p_source text,p_id uuid,p_description text,p_debit text,p_credit text,p_amount numeric,p_dimensions jsonb default '{}') returns uuid language plpgsql as $$
   declare v uuid; begin if p_amount = 0 then return null; end if;
   insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions) values (p_workspace, p_source, p_id, p_description, p_dimensions) returning id into v;
   insert into clinic_reception.journal_lines values (v, p_debit, p_amount, 0), (v, p_credit, 0, p_amount); return v; end $$;
  ${CONSUME}
  ${SYNC}
  ${MIRROR}
  create trigger reception_stock_bridge after insert on clinic_reception.movements for each row execute function clinic_reception.mirror_stock();
  -- dept_net_month stand-in carrying the live anchor; order_direct_costs as live (0 for no order)
  create function clinic_finance.order_direct_costs(p_order uuid, out fees numeric, out cuts numeric, out supplies numeric) language sql stable as $$ select 0::numeric, 0::numeric, 0::numeric $$;
  create function clinic_finance.dept_net_month(p_month date, p_branch uuid default null) returns table(dept text, supplies numeric) language plpgsql security definer set search_path = pg_catalog, public as $$
  begin
    return query select 'reception'::text, ${ANCHOR}
      from clinic_reception.allocations al left join clinic_reception.invoices i on i.id = al.invoice_id
      left join lateral clinic_finance.order_direct_costs(i.order_id) c on true;
  end $$;
  insert into clinic_reception.workspaces values ('${WS}','live'), ('${TRIAL}','trial');
  insert into public.inventory_items(id, track_lots) values ('${IT_A}', true), ('${IT_B}', true);
  insert into clinic_reception.items(id, workspace_id, name, inventory_item_id, markup) values ('${RX_A}','${WS}','جوانتي','${IT_A}',100), ('${RX_B}','${WS}','شاش','${IT_B}',50);
  insert into clinic_reception.locations values ('${LOC_NURSE}','${WS}','فرعي مستلزمات تمريض','${INV_NURSE}'), ('${LOC_OTHER}','${WS}','فندقة','${INV_OTHER}');
  insert into clinic_reception.patients values ('${PAT}','${WS}','F-100','مريض تجربة','01000000000');
  insert into clinic_reception.appointments values ('${APPT}','${WS}','${PAT}');
  insert into clinic_reception.visits values ('${VIS}','${WS}','${APPT}','${PAT}');
  -- item A: two lots (cost 2 expiring first, cost 3 later); item B: one lot cost 4. All in the nurse store; B also in the other store.
  insert into public.inventory_lots(id, item_id, lot_number, expiry_date, received_quantity, unit_cost) values ('${LOT_A1}','${IT_A}','A1',current_date + 30,3,2), ('${LOT_A2}','${IT_A}','A2',current_date + 300,10,3), ('${LOT_B}','${IT_B}','B1',null,20,4);
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost) values
    ('${IT_A}','${INV_NURSE}','${LOT_A1}','receipt',3,2), ('${IT_A}','${INV_NURSE}','${LOT_A2}','receipt',10,3),
    ('${IT_B}','${INV_NURSE}','${LOT_B}','receipt',15,4), ('${IT_B}','${INV_OTHER}','${LOT_B}','receipt',5,4);
  select clinic_reception.sync_stock('${WS}');`;
(async () => {
  const EXTRA = `create table public.inventory_locations(id uuid primary key, active boolean default true);
    insert into public.inventory_locations values ('${INV_NURSE}', true), ('${INV_OTHER}', true);
    create function public.has_role(r text) returns boolean language sql stable as $$ select r = any(string_to_array(coalesce(current_setting('t.roles', true), ''), ',')) $$;`;
  const db = new PGlite();
  await db.exec(SETUP); await db.exec(EXTRA);
  const q = async (s, p) => (await db.query(s, p)).rows;
  const call = async (ws, a, p) => (await q(`select public.clinic_reception_supply_sale($1, $2, $3::jsonb) r`, [ws, a, JSON.stringify(p || {})]))[0].r;
  const refuse = async (ws, a, p, re, label) => { await assert.rejects(call(ws, a, p), e => re.test(e.message), label); };
  const roles = async r => db.exec(`set t.roles = '${r}'`);
  const bal = async (it, loc) => Number((await q(`select public.inventory_location_balance($1, $2) b`, [loc, it]))[0].b);
  const T = n => U(900 + n);
  await db.exec(body(MIG1));
  await db.exec(`insert into clinic_reception.consume_locations values ('${WS}','general','${LOC_NURSE}')`);
  // an OLD sale (before this file): A × 1 from the nurse store, its line has no store of its own
  const old = await call(WS, 'sell', { token: T(1), patient_id: PAT, location_id: LOC_NURSE, patient_confirmed: true, lines: [{ item_id: RX_A, quantity: '1', sale_price: '6' }] });
  assert.equal(await bal(IT_A, INV_NURSE), 12);

  await db.exec(body(MIG));
  await assert.rejects(db.exec(body(MIG)), /تم تطبيق هذا الملف من قبل/, 'second run refused');
  assert.deepEqual((await q(`select location_id from clinic_reception.sale_locations where workspace_id = $1`, [WS])).map(r => r.location_id), [LOC_NURSE], 'seeded with the stores allowed before');
  assert.equal((await q(`select count(*)::int n from clinic_reception.sale_locations where workspace_id = $1`, [TRIAL]))[0].n, 0, 'trial workspace not seeded');
  let ctx = await call(WS, 'context', {});
  assert.deepEqual(ctx.locations.map(l => l.name), ['فرعي مستلزمات تمريض']); assert.equal(ctx.stores_admin, false, 'reception is not stores admin');

  // «مخازن البيع»: management only
  await refuse(WS, 'stores', {}, /للإدارة بس/, 'reception cannot list sale stores');
  await refuse(WS, 'set_stores', { location_ids: [LOC_NURSE, LOC_OTHER] }, /للإدارة بس/, 'reception cannot set sale stores');
  await roles('general_manager');
  assert.equal((await call(WS, 'context', {})).stores_admin, true);
  assert.deepEqual((await call(WS, 'stores', {})).map(s => [s.name, s.sellable]), [['فرعي مستلزمات تمريض', true], ['فندقة', false]]);
  await refuse(WS, 'set_stores', { location_ids: [U(4040)] }, /مخزن غير معروف/, 'unknown store');
  await refuse(WS, 'set_stores', { location_ids: 'x' }, /طلب غير صالح/, 'not a list');
  assert.deepEqual((await call(WS, 'set_stores', { location_ids: [LOC_NURSE, LOC_OTHER] })).map(s => s.sellable), [true, true]);
  assert.equal((await q(`select count(*)::int n from clinic_reception.audit where action = 'supply_sale_stores'`))[0].n, 1, 'audited');
  await roles('');
  ctx = await call(WS, 'context', {});
  assert.deepEqual(ctx.locations.map(l => l.name), ['فرعي مستلزمات تمريض', 'فندقة']);
  assert.equal(Object.fromEntries(ctx.items.map(i => [i.name, i.stock]))['شاش'][LOC_OTHER], 5);

  // one sale, two stores, no payload store: A × 2 (nurse) + B × 3 (other) + B × 1 (nurse) = 36
  await refuse(WS, 'sell', { token: T(2), patient_id: PAT, patient_confirmed: true, lines: [{ item_id: RX_B, location_id: LOC_OTHER, quantity: '1', sale_price: '6' }, { item_id: RX_B, location_id: LOC_OTHER, quantity: '1', sale_price: '6' }] }, /متكرر/, 'same item, same store');
  const sale = { token: T(3), patient_id: PAT, patient_confirmed: true, lines: [
    { item_id: RX_A, location_id: LOC_NURSE, quantity: '2', sale_price: '6' }, { item_id: RX_B, location_id: LOC_OTHER, quantity: '3', sale_price: '6' },
    { item_id: RX_B, location_id: LOC_NURSE, quantity: '1', sale_price: '6' }] };
  const r = await call(WS, 'sell', sale);
  assert.equal(Number(r.amount), 36); assert.equal(r.lines.length, 3);
  assert.equal(r.location, 'فرعي مستلزمات تمريض، فندقة', 'the row lists both stores');
  assert.deepEqual(r.lines.map(l => l.location).sort(), ['فرعي مستلزمات تمريض', 'فرعي مستلزمات تمريض', 'فندقة']);
  assert.equal((await q(`select location_id from clinic_reception.supply_sales where id = $1`, [r.id]))[0].location_id, LOC_NURSE, 'the sale store = the first line');
  assert.equal(await bal(IT_A, INV_NURSE), 10); assert.equal(await bal(IT_B, INV_OTHER), 2); assert.equal(await bal(IT_B, INV_NURSE), 14);
  const inv = (await q(`select * from clinic_reception.invoices where id = $1`, [r.invoice_id]))[0];
  assert.equal(inv.order_id, null); assert.equal(inv.visit_id, null);
  const lineOther = r.lines.find(l => l.location_id === LOC_OTHER);
  const dimsOther = await q(`select j.source, j.dimensions d from clinic_reception.journal j where j.dimensions->>'supply_sale_line_id' = $1`, [lineOther.id]);
  assert.ok(dimsOther.length >= 2 && dimsOther.every(x => x.d.location_id === LOC_OTHER), 'the other-store line posts with its own store');
  for (const x of await q(`select dimensions d from clinic_reception.journal where dimensions->>'invoice_id' = $1`, [r.invoice_id])) for (const k of ['order_id', 'provider_id', 'department', 'visit_id']) assert.ok(!(k in x.d), 'no ' + k);
  assert.deepEqual(await call(WS, 'sell', sale), r, 'same token → same answer');

  // a store that is not a sale store any more is refused
  await roles('super_admin'); await call(WS, 'set_stores', { location_ids: [LOC_NURSE] }); await roles('');
  await refuse(WS, 'sell', { token: T(4), patient_id: PAT, patient_confirmed: true, lines: [{ item_id: RX_B, location_id: LOC_OTHER, quantity: '1', sale_price: '6' }] }, /مخزن|المخزن/, 'non-sale store refused');
  // the old JS shape still works (payload store, lines without a store)
  const legacy = await call(WS, 'sell', { token: T(5), patient_id: PAT, location_id: LOC_NURSE, patient_confirmed: true, lines: [{ item_id: RX_B, quantity: '1', sale_price: '6' }] });
  assert.equal(legacy.lines[0].location_id, LOC_NURSE);

  // returns: to the line's own store; the old line back to the sale's store
  await call(WS, 'return', { token: T(6), line_id: lineOther.id, quantity: '1', reason: 'المريض رجّعها' });
  assert.equal(await bal(IT_B, INV_OTHER), 3, 'back into the other store'); assert.equal(await bal(IT_B, INV_NURSE), 13);
  await call(WS, 'return', { token: T(7), line_id: old.lines[0].id, quantity: '1', reason: 'مش محتاجه' });
  assert.equal(await bal(IT_A, INV_NURSE), 11, 'old line back into the sale store');
  assert.ok((await q(`select dimensions d from clinic_reception.journal where source = 'supply_sale_return'`)).some(x => x.d.location_id === LOC_OTHER));

  // rollback: refused while a mixed-store sale exists; exact otherwise
  await assert.rejects(db.exec(body(RB)), /أكتر من مخزن/);
  const db2 = new PGlite(); await db2.exec(SETUP); await db2.exec(EXTRA); await db2.exec(body(MIG1));
  const defs = async () => (await db2.query(`select pg_get_functiondef('public.clinic_reception_supply_sale(uuid,text,jsonb)'::regprocedure) a, pg_get_functiondef('clinic_reception.supply_sale_row(uuid)'::regprocedure) b, pg_get_functiondef('clinic_reception.supply_sale_location_ok(uuid,uuid)'::regprocedure) c`)).rows[0];
  const d0 = await defs();
  await db2.exec(body(MIG)); assert.notDeepEqual(await defs(), d0);
  await db2.exec(body(RB));
  assert.deepEqual(await defs(), d0, 'the three bodies back byte-identical');
  const gone = (await db2.query(`select to_regclass('clinic_reception.sale_locations') t, to_regclass('clinic_reception.sale_stores_saved_defs') s,
    (select count(*)::int from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'supply_sale_lines' and column_name = 'location_id') c`)).rows[0];
  assert.deepEqual(gone, { t: null, s: null, c: 0 });
  console.log('PASS reception sale stores: seeded as before, management-only «مخازن البيع», one invoice from two stores with per-line stock / postings, returns to the line store, exact rollback');
})().catch(e => { console.error(e); process.exit(1); });
