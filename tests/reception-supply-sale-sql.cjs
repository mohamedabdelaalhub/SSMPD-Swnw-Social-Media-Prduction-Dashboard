// ci:fast
// 20261211600000 «بيع مستلزمات» from reception (owner 2026-12-11). Runs the REAL public.clinic_reception_supply_sale with the REAL
// clinic_reception.consume / sync_stock / mirror_stock / due on stand-in tables (PGlite):
//   - context: allowed stores + items with stock; patients search;
//   - sell: ONE separate invoice (no order, no visit), stock out FEFO and mirrored, revenue 1122/4116 + cost 5121/1131 with
//     dimensions WITHOUT order / provider / department; replay with the same token = same answer; another payload on it refused;
//   - refused: changed price, repeated item, no patient OK, store outside the supplies map, trial workspace, bad quantity;
//   - return: unpaid part only → stock back to the same lot (mirrored), cost + revenue reversed, invoice reduced; more than due or
//     more than sold refused;
//   - dept_net_month: the reception row's supplies add the supply-sale cost pro-rata (anchor present once in the live body);
//   - rollback: refused while a sale exists; exact otherwise (dept_net_month body back, objects gone);
//   - the live dry-run carries the migration body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261211600000_reception_supply_sale.sql'), RB = R('supabase/rollbacks/20261211600000_reception_supply_sale.rollback.sql');
const LIVE = R('tests/reception-supply-sale-live-rollback.sql');
const body = s => s.slice(s.indexOf('begin;\n') + 7, s.lastIndexOf('\ncommit;')).trim();
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), body(MIG), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
// the dept_net_month anchor is in the live body exactly once (20261207800000, untouched by the branch patch 20261210110000)
const ANCHOR = 'coalesce(sum(least(al.amount / nullif(i.amount, 0), 1) * c.supplies), 0)';
const DNM = R('supabase/migrations/20261207800000_dept_net_nursing_indicative.sql');
assert.equal(DNM.split(ANCHOR).length - 1, 1, 'anchor once in dept_net_month');
assert.ok(!R('supabase/migrations/20261210110000_branch_report_source.sql').includes('c.supplies'), 'branch patch leaves the anchor alone');
const later = fs.readdirSync('supabase/migrations').filter(f => f.slice(0, 14) > '20261207800000' && f.slice(0, 14) < '20261211600000' && R('supabase/migrations/' + f).includes('dept_net_month'));
assert.deepEqual(later, ['20261210110000_branch_report_source.sql'], 'no other change of dept_net_month in between');
assert.ok(MIG.includes(ANCHOR), 'migration patches that anchor');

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
  const db = new PGlite();
  await db.exec(SETUP);
  const q = async (s, p) => (await db.query(s, p)).rows;
  const call = async (ws, a, p) => (await q(`select public.clinic_reception_supply_sale($1, $2, $3::jsonb) r`, [ws, a, JSON.stringify(p || {})]))[0].r;
  const refuse = async (ws, a, p, re, label) => { await assert.rejects(call(ws, a, p), e => re.test(e.message), label); };
  // prices from the existing markup rule: A = 3 × 2 = 6, B = 4 × 1.5 = 6
  assert.deepEqual((await q(`select name, sale_price::float p from clinic_reception.items order by name`)).map(r => [r.name, r.p]), [['جوانتي', 6], ['شاش', 6]]);
  await db.exec(body(MIG));
  await assert.rejects(db.exec(body(MIG)), /تم تطبيق هذا الملف من قبل/, 'second run refused');

  // context / patients
  let ctx = await call(WS, 'context', { appointment_id: APPT });
  assert.equal(ctx.patient.id, PAT);
  assert.deepEqual(ctx.locations.map(l => l.name), ['فرعي مستلزمات تمريض', 'فندقة'], 'no supplies map yet → every mapped store');
  const stock = Object.fromEntries(ctx.items.map(i => [i.name, i.stock]));
  assert.equal(stock['جوانتي'][LOC_NURSE], 13); assert.equal(stock['شاش'][LOC_OTHER], 5);
  await db.exec(`insert into clinic_reception.consume_locations values ('${WS}','general','${LOC_NURSE}')`);
  ctx = await call(WS, 'context', {});
  assert.deepEqual(ctx.locations.map(l => l.name), ['فرعي مستلزمات تمريض'], 'only the supplies-map stores');
  assert.equal(ctx.patient, null);
  assert.equal((await call(WS, 'patients', { q: 'تجربة' })).length, 1);
  assert.equal((await call(WS, 'patients', { q: 'F-100' }))[0].id, PAT);
  assert.deepEqual(await call(WS, 'patients', { q: 'x' }), []);

  // refusals before anything moves
  const base = { patient_id: PAT, location_id: LOC_NURSE, patient_confirmed: true, appointment_id: APPT };
  const T = n => U(900 + n);
  await refuse(TRIAL, 'context', {}, /المساحة الفعلية بس/, 'trial refused');
  await refuse(WS, 'sell', { ...base, token: T(1), lines: [{ item_id: RX_A, quantity: '1', sale_price: '5' }] }, /اتغير/, 'changed price');
  await refuse(WS, 'sell', { ...base, token: T(2), lines: [{ item_id: RX_A, quantity: '1', sale_price: '6' }, { item_id: RX_A, quantity: '1', sale_price: '6' }] }, /متكرر/, 'repeated item');
  await refuse(WS, 'sell', { ...base, patient_confirmed: false, token: T(3), lines: [{ item_id: RX_A, quantity: '1', sale_price: '6' }] }, /موافق/, 'no patient OK');
  await refuse(WS, 'sell', { ...base, location_id: LOC_OTHER, token: T(4), lines: [{ item_id: RX_B, quantity: '1', sale_price: '6' }] }, /المخزن/, 'store outside the map');
  await refuse(WS, 'sell', { ...base, token: T(5), lines: [] }, /صنف واحد/, 'no lines');
  await refuse(WS, 'sell', { ...base, token: T(6), lines: [{ item_id: RX_A, quantity: '99', sale_price: '6' }] }, /غير كاف/, 'more than stock');
  assert.equal((await q(`select count(*)::int n from clinic_reception.invoices`))[0].n, 0, 'a refused sale leaves no invoice');

  // sell: A × 4 (3 from lot A1 at 2 + 1 from A2 at 3 = cost 9), B × 2 (cost 8) → 24 + 12 = 36
  const sale = { ...base, token: T(10), note: 'طلبها بعد الجلسة', lines: [{ item_id: RX_A, quantity: '4', sale_price: '6' }, { item_id: RX_B, quantity: '2', sale_price: '6' }] };
  const r1 = await call(WS, 'sell', sale);
  assert.equal(Number(r1.amount), 36); assert.equal(Number(r1.due), 36); assert.equal(r1.lines.length, 2);
  const inv = (await q(`select * from clinic_reception.invoices where id = $1`, [r1.invoice_id]))[0];
  assert.equal(inv.visit_id, null, 'no visit on the invoice'); assert.equal(inv.order_id, null, 'no order on the invoice'); assert.equal(inv.kind, 'service');
  assert.match(inv.description, /بيع مستلزمات — جوانتي، شاش/);
  assert.equal((await q(`select visit_id from clinic_reception.supply_sales`))[0].visit_id, VIS, 'the visit is kept on the sale as a reference');
  assert.deepEqual((await q(`select cost::float c from clinic_reception.supply_sale_lines order by cost`)).map(r => r.c), [8, 9]);
  const j = await q(`select j.source, j.dimensions d, l.account, l.debit::float dr, l.credit::float cr from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id order by j.source, l.account`);
  const rev = j.filter(x => x.source === 'extra_material'), cost = j.filter(x => x.source === 'stock_cost');
  assert.equal(rev.filter(x => x.account === '4116').reduce((a, x) => a + x.cr, 0), 36);
  assert.equal(cost.filter(x => x.account === '5121').reduce((a, x) => a + x.dr, 0), 17);
  for (const x of j) for (const k of ['order_id', 'provider_id', 'department', 'visit_id']) assert.ok(!(k in x.d), x.source + ' has no ' + k);
  assert.ok(j.every(x => x.d.invoice_id === r1.invoice_id && x.d.patient_id === PAT), 'every posting points at the sale invoice');
  const pm = await q(`select movement_type, quantity_delta::float d, note, patient_invoice_ref ref from public.inventory_movements where reference_type = 'reception' order by quantity_delta`);
  assert.equal(pm.length, 3, 'three lot movements mirrored'); assert.ok(pm.every(x => x.movement_type === 'sale' && /بيع مستلزمات من الاستقبال — ملف F-100/.test(x.note) && x.ref === 'RX-' + inv.invoice_no));
  const bal = async (it, loc) => Number((await q(`select public.inventory_location_balance($1, $2) b`, [loc, it]))[0].b);
  assert.equal(await bal(IT_A, INV_NURSE), 9); assert.equal(await bal(IT_B, INV_NURSE), 13);
  // replay / reused token
  assert.deepEqual(await call(WS, 'sell', sale), r1, 'same token → same answer');
  assert.equal((await q(`select count(*)::int n from clinic_reception.invoices`))[0].n, 1);
  await refuse(WS, 'sell', { ...sale, note: 'غير' }, /مرتبط بطلب آخر/, 'token reused with another payload');
  // list
  assert.equal((await call(WS, 'list', { patient_id: PAT })).length, 1);
  assert.equal((await call(WS, 'list', {})).length, 1, 'today');

  // return: unpaid part only
  const lineA = r1.lines.find(l => l.item === 'جوانتي'), lineB = r1.lines.find(l => l.item === 'شاش');
  await refuse(WS, 'return', { token: T(20), line_id: lineA.id, quantity: '1', reason: '' }, /سبب/, 'reason required');
  await refuse(WS, 'return', { token: T(21), line_id: lineA.id, quantity: '5', reason: 'زيادة' }, /ممكن ترجع/, 'more than sold');
  const r2 = await call(WS, 'return', { token: T(22), line_id: lineA.id, quantity: '2', reason: 'المريض رجّعها' });
  assert.equal(Number(r2.amount), 24); assert.equal(Number(r2.lines.find(l => l.id === lineA.id).returned_qty), 2);
  // newest consumption first: the 1 piece of A2 (cost 3) then 1 of A1 (cost 2) → cost back 5
  const ret = (await q(`select cost::float c, amount::float a from clinic_reception.supply_sale_returns`))[0];
  assert.deepEqual(ret, { c: 5, a: 12 });
  assert.equal(await bal(IT_A, INV_NURSE), 11, 'stock back');
  assert.deepEqual((await q(`select lot_id, sum(quantity)::float n from clinic_reception.movements where source_id = $1 group by lot_id order by lot_id`, [lineA.id])).map(r => [r.lot_id, r.n]), [[LOT_A1, -2], [LOT_A2, 0]]);
  const back = await q(`select j.source, l.account, l.debit::float dr, l.credit::float cr from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.source in ('supply_sale_return','supply_stock_return') order by j.source, l.account`);
  assert.equal(back.filter(x => x.source === 'supply_sale_return' && x.account === '4116').reduce((a, x) => a + x.dr, 0), 12);
  assert.equal(back.filter(x => x.source === 'supply_stock_return' && x.account === '1131').reduce((a, x) => a + x.dr, 0), 5);
  assert.equal(Number((await q(`select clinic_reception.supply_sale_cost($1) c`, [r1.invoice_id]))[0].c), 12, 'net cost 17 − 5');
  assert.equal(Number((await q(`select clinic_reception.supply_sale_cost($1) c`, [OTHER_INV]))[0].c), 0);
  // the patient pays 20 of the 24 due → only 4 is returnable
  await db.exec(`insert into clinic_reception.payments values ('${U(500)}', 20); insert into clinic_reception.allocations(invoice_id, payment_id, amount) values ('${r1.invoice_id}', '${U(500)}', 20)`);
  await refuse(WS, 'return', { token: T(23), line_id: lineB.id, quantity: '1', reason: 'مش محتاجه' }, /لسه متدفعش بس/, 'paid part refused');
  // dept_net_month: 20 of 24 collected → supplies 20/24 × 12 = 10
  assert.equal(Number((await q(`select supplies from clinic_finance.dept_net_month(current_date)`))[0].supplies), 10);

  // rollback: refused while a sale exists, exact otherwise
  const before = (await q(`select def from clinic_finance.supply_sale_saved_defs`))[0].def;
  await assert.rejects(db.exec(body(RB)), /فيه بيع مستلزمات متسجّل/);
  const db2 = new PGlite(); await db2.exec(SETUP);
  const def0 = (await db2.query(`select pg_get_functiondef('clinic_finance.dept_net_month(date,uuid)'::regprocedure) d`)).rows[0].d;
  await db2.exec(body(MIG)); await db2.exec(body(RB));
  assert.equal((await db2.query(`select pg_get_functiondef('clinic_finance.dept_net_month(date,uuid)'::regprocedure) d`)).rows[0].d, def0, 'dept_net_month back byte-identical');
  assert.equal(before, def0, 'the saved body is the old one');
  assert.equal((await db2.query(`select to_regclass('clinic_reception.supply_sales') t, to_regprocedure('public.clinic_reception_supply_sale(uuid,text,jsonb)') f`)).rows[0].t, null);
  console.log('PASS reception supply sale: separate invoice (no order / visit), FEFO stock + clean postings, idempotent, unpaid-only return back to the same lots, dept_net supplies, exact rollback');
})().catch(e => { console.error(e); process.exit(1); });
