// ci:fast
// 20261228150000 «نظرة على المخزن» for all the stores (public.inventory_stores_overview) on PGlite, over the real inventory chain (module, batches and suppliers, stores and transfers)
// with the real «who may see the cost» rule and the real snapshot wrapper. The proof: for every person, every store row = what the screen of today computes from that person's
// snapshot of the store (the screen's own formulas; «low» only for the items the store has or had), and the total = the sum of those rows. Also: no cost for whoever has none today, no store that is not the person's,
// nothing written, no existing function changed, the exact rollback. Invented people, stores, items and amounts.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { PGlite } = require('@electric-sql/pglite');
const root = path.resolve(__dirname, '..'), R = f => fs.readFileSync(path.join(root, f), 'utf8');
const V = '20261228150000_store_overview_all', up = R('supabase/migrations/' + V + '.sql'), down = R('supabase/rollbacks/' + V + '.rollback.sql'), live = R('tests/store-overview-all-live-rollback.sql');
const between = (s, m) => s.split('-- >>> ' + m + ' >>>\n')[1].split('-- <<< ' + m + ' <<<')[0], cut = (s, a, b) => { const i = s.indexOf(a), j = s.indexOf(b, i); assert(i >= 0 && j > i, 'marker moved: ' + a); return s.slice(i, j + b.length); };
assert.equal(between(live, 'body'), between(up, 'body'), 'the live test holds the migration body'); assert.equal(between(live, 'rollback'), between(down, 'rollback'), 'and the rollback body');
const id = n => '10000000-0000-4000-8000-' + String(n).padStart(12, '0'), CENTRAL = '00000000-0000-4000-8000-000000000001';
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon;create role authenticated;create schema auth;create schema clinic_reception;
    create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
    create table admins(id uuid primary key,name text,email text,role text,active boolean default true,user_id uuid references auth.users(id));
    create function my_admin_id() returns uuid language sql stable as $$select coalesce(nullif(current_setting('test.admin',true),'')::uuid,(select id from admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid))$$;
    create function has_role(r text) returns boolean language sql stable as $$select exists(select 1 from admins where id=my_admin_id() and role=r and active)$$;
    create table task_projects(id uuid primary key default gen_random_uuid(),title text,description text,created_by uuid,manager_id uuid,archived_at timestamptz);
    create table task_project_members(project_id uuid,admin_id uuid,role_name text,unique(project_id,admin_id));
    create table tasks(id uuid primary key default gen_random_uuid(),project_id uuid,title text,description text,expected_output text,assignee_id uuid,created_by uuid,status text,priority text,due_at timestamptz,completed_at timestamptz,updated_at timestamptz);
    create table task_updates(task_id uuid,author_id uuid,body text,status_from text,status_to text);create table task_notifications(recipient_id uuid,task_id uuid,kind text,message text);
    grant usage on schema public to authenticated;grant select on admins to authenticated;`);
  await db.exec(R('supabase/migrations/202610130003_inventory_module.sql').replace('create extension if not exists pgcrypto;', '').split('-- التنبيهات والجرد الدوري يعملان تلقائياً')[0]);
  await db.exec(R('supabase/migrations/202610160001_inventory_lots_suppliers.sql')); await db.exec(R('supabase/migrations/202610160003_inventory_locations_transfers.sql'));
  await db.exec('alter table public.inventory_requests add column if not exists staff_supply boolean not null default false');
  // the cost rule and the two wrappers of the snapshot, from their own files
  const HC = R('supabase/migrations/20261128140000_hide_supply_cost.sql'), MS = R('supabase/migrations/20261205230000_money_scope_contracts_flags.sql');
  await db.exec(cut(HC, 'create or replace function clinic_reception.can_see_cost()', 'to authenticated;')); await db.exec(cut(HC, 'create or replace function clinic_reception.strip_cost(', 'from public, anon;'));
  await db.exec(`alter function public.inventory_workspace_snapshot(uuid) set schema clinic_reception;alter function clinic_reception.inventory_workspace_snapshot(uuid) rename to inventory_snapshot_full;`);
  await db.exec(cut(MS, 'create or replace function public.inventory_workspace_snapshot(', 'to authenticated;'));

  const q = async (s, a) => (await db.query(s, a || [])).rows;
  const as = async (n, s, a) => { await db.query("select set_config('test.admin',$1,false)", [n ? id(n) : '']); await db.exec('set role authenticated'); try { return await q(s, a); } finally { await db.exec('reset role'); } };
  const all = n => as(n, 'select public.inventory_stores_overview() v').then(r => r[0].v), snap = (n, l) => as(n, 'select public.inventory_workspace_snapshot($1) v', [l]).then(r => r[0].v);
  const people = [[1, 'super_admin'], [2, 'general_manager'], [3, 'accountant'], [4, 'accountant'], [5, 'nursing'], [6, 'nursing'], [7, 'nursing'], [8, 'accountant'], [9, 'financial_manager'], [10, 'super_admin', false]];
  for (const [n, r, a] of people) await q('insert into admins(id,role,name,active) values($1,$2,$3,$4)', [id(n), r, 'تجربة ' + n, a !== false]);

  // four stores in two branches, one stopped
  const B1 = (await q("insert into inventory_branches(name) values('فرع تجريبي 1') returning id"))[0].id, B2 = (await q("insert into inventory_branches(name) values('فرع تجريبي 2') returning id"))[0].id;
  await q('delete from inventory_locations where id<>$1', [CENTRAL]);
  const store = async (n, b, on) => (await q("insert into inventory_locations(branch_id,name,kind,active) values($1,$2,'substore',$3) returning id", [b, n, on !== false]))[0].id;
  const S1 = await store('مخزن تجريبي أ', B1), S2 = await store('مخزن تجريبي ب', B1), S3 = await store('مخزن تجريبي ج', B2), OFF = await store('مخزن موقوف', B2, false);
  const staff = (l, n, r) => q('insert into inventory_location_staff(location_id,admin_id,responsibility) values($1,$2,$3)', [l, id(n), r]);
  await staff(S1, 3, 'storekeeper'); await staff(S2, 3, 'receiver');          // cost viewer: manages one, only sees another
  await staff(S3, 4, 'manager');                                              // cost viewer of branch 2 only
  await staff(S1, 5, 'storekeeper'); await staff(S2, 5, 'manager');           // manages two but has no cost right
  await staff(S1, 6, 'receiver'); await staff(OFF, 6, 'storekeeper');         // sees one, manages a stopped one
  await staff(S1, 9, 'counter'); await staff(CENTRAL, 9, 'manager');

  const item = async (n, min, on) => (await q("insert into inventory_items(name,category,base_unit,minimum_quantity,current_sale_price,active,created_by) values($1,'عام','قطعة',$2,10,$3,$4) returning id", [n, min, on !== false, id(1)]))[0].id;
  const A = await item('صنف أ', 10), B = await item('صنف ب', 0), C = await item('صنف ج', 5), D = await item('صنف د', 3), OLD = await item('صنف موقوف', 4, false);
  const lot = async (i, d) => (await q('insert into inventory_lots(item_id,lot_number,expiry_date,received_quantity,unit_cost,created_by) values($1,$2,$3,1000,1,$4) returning id', [i, 'T' + Math.random(), d, id(1)]))[0].id;
  let tick = 0; const mv = (i, l, t, k, n, c, p) => q("insert into inventory_movements(item_id,location_id,lot_id,movement_type,quantity_delta,unit_cost,profit_amount,created_by,created_at) values($1,$2,$3,$4,$5,$6,$7,$8,now()-interval '30 days'+$9*interval '1 second')", [i, l, t || null, k, n, c, p || 0, id(1), ++tick]);
  const today = (await q("select (now() at time zone 'Africa/Cairo')::date::text d"))[0].d, day = n => new Date(Date.parse(today) + n * 864e5).toISOString().slice(0, 10);
  const near = await lot(A, day(30)), far = await lot(A, day(31)), gone = await lot(C, day(-2)), used = await lot(D, day(3)), oldLot = await lot(OLD, day(1));
  await mv(A, S1, near, 'receipt', 7, 3.33); await mv(A, S1, far, 'receipt', 3, 4.1); await mv(A, S1, near, 'issue', -1, 3.33); await mv(B, S1, null, 'receipt', 11, 0.78);
  await mv(A, S2, far, 'receipt', 40, 2.01); await mv(C, S2, gone, 'receipt', 6, 9.99); await mv(D, S2, used, 'receipt', 4, 5); await mv(D, S2, used, 'sale', -4, 5, 12.345);   // sold out: neither stock nor expiry
  await mv(C, S3, null, 'receipt', 5, 1.12); await mv(B, S3, null, 'receipt', 2, 7); await mv(B, S3, null, 'issue', -3, 7);                                                       // a balance below zero, as the screen counts it
  await mv(OLD, S1, oldLot, 'receipt', 50, 100); await mv(A, OFF, null, 'receipt', 500, 100);                                                                                     // a stopped item and a stopped store: in no figure
  await mv(B, S1, null, 'sale', -1, 0.78, 5.5); for (let k = 0; k < 505; k++) await mv(B, S1, null, 'sale', -0.001, 0.78, 0.01);                                                 // past the 500 movements the screen receives
  const count = (l, n, s) => q("insert into inventory_count_sessions(title,location_id,assigned_to,status,due_at,created_by) values('جرد تجربة',$1,$2,$3,now(),$4)", [l, id(n), s, id(1)]);
  await count(S1, 6, 'open'); await count(S1, 3, 'open'); await count(S2, 5, 'open'); await count(S2, 5, 'approved'); await count(CENTRAL, 2, 'open');
  const req = (n, s, staffSupply) => q("insert into inventory_requests(request_type,requester_id,status,staff_supply) values('issue',$1,$2,$3)", [id(n), s, !!staffSupply]);
  await req(6, 'pending'); await req(6, 'approved'); await req(5, 'pending'); await req(1, 'pending', true);

  const fns = () => q("select p.oid::regprocedure::text s, md5(pg_get_functiondef(p.oid)) h, p.proacl::text a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_reception') and p.prokind='f' order by 1");
  const rowsOf = () => q("select (select md5(string_agg(m::text,'|' order by m.id)) from inventory_movements m) a, (select count(*) from inventory_requests) b, (select count(*) from inventory_count_sessions) c, (select md5(string_agg(i::text,'|' order by i.id)) from inventory_items i) d");
  const before = await fns(), data = await rowsOf();
  await db.exec(up); await assert.rejects(() => db.exec(up), /من قبل/); await db.exec('rollback');

  // ---------- today's screen, from the snapshot it receives: the formulas of assets/js/inventory/render-inventory.js
  const src = R('assets/js/inventory/render-inventory.js');
  assert(src.includes('items().reduce(function(sum,i){return sum+n(i.on_hand)*n(i.current_average_cost);},0)') && src.includes("return m.movement_type==='sale';}).reduce(function(sum,m){return sum+n(m.profit_amount);},0)")
    && src.includes('return n(i.minimum_quantity)>0&&n(i.on_hand)<=n(i.minimum_quantity);') && src.includes("d.can_manage&&!noCost()?'<button class=\"inv-kpi\" data-kpi=\"items\"><span>قيمة المخزون بالتكلفة") && src.includes('NEAR_DAYS=30'), 'the formulas of the screen moved: update this proof');
  const num = v => Number.isFinite(Number(v)) ? Number(v) : 0, r2 = v => Math.round((v + Number.EPSILON) * 100) / 100, r2s = v => Number(num(v).toFixed(2));
  const screen = d => {
    const first = {}; for (const l of d.lots) if (l.expiry_date && num(l.remaining) > 0 && (!first[l.item_id] || l.expiry_date < first[l.item_id])) first[l.item_id] = l.expiry_date;
    const money = d.can_manage && d.can_see_cost !== false;
    return { items: d.items.length, in_stock: d.items.filter(i => num(i.on_hand) > 0).length, low: d.items.filter(i => num(i.minimum_quantity) > 0 && num(i.on_hand) <= num(i.minimum_quantity) && d.balances.some(b => b.location_id === d.location_id && b.item_id === i.id)).length,
      expiring: d.items.filter(i => first[i.id] && Math.round((Date.parse(first[i.id]) - Date.parse(today)) / 864e5) <= 30).length, counts: d.counts.filter(c => c.status === 'open' && (c.assigned_to === d.me || d.can_manage)).length,
      pending: d.requests.filter(r => !r.staff_supply && r.status === 'pending').length,
      value: money ? r2(d.items.reduce((s, i) => s + num(i.on_hand) * num(i.current_average_cost), 0)) : null, profit: money ? r2(d.movements.filter(m => m.movement_type === 'sale').reduce((s, m) => s + num(m.profit_amount), 0)) : null };
  };
  const seen = {};
  for (const n of [1, 2, 3, 4, 5, 6, 9]) {
    const v = await all(n), stores = (await as(n, 'select id from inventory_locations where active order by kind,name')).map(x => x.id);   // the stores the table's own policy shows the person
    assert.deepEqual(v.stores.map(s => s.id), stores, n + ': the person\'s stores, no other'); assert(!v.stores.some(s => s.id === OFF));
    const sum = { low: 0, expiring: 0, counts: 0, value: null, profit: null }; let pending = 0;
    for (const s of v.stores) {
      const t = screen(await snap(n, s.id)), got = { items: v.items, in_stock: s.in_stock, low: s.low, expiring: s.expiring, counts: s.counts, value: s.value, profit: s.profit };
      pending = Math.max(pending, t.pending); const { pending: _, ...want } = t; assert.deepEqual(got, want, n + ' ' + s.name + ': the row is the figure of today\'s screen');
      for (const k of ['low', 'expiring', 'counts']) sum[k] += t[k]; for (const k of ['value', 'profit']) if (t[k] != null) sum[k] = r2s(num(sum[k]) + t[k]);
    }
    const { cost_stores, ...total } = v.total; assert.deepEqual(total, sum, n + ': the total is the sum of the stores\' figures'); assert.equal(v.pending, pending, n + ': the requests are counted once'); assert.equal(cost_stores, v.stores.filter(s => s.value != null).length);
    seen[n] = v;
  }
  // the figures themselves, by hand
  const of = (n, l) => seen[n].stores.find(s => s.id === l);
  assert.equal(seen[1].stores.length, 4); assert.equal(seen[1].items, 4); assert.deepEqual([of(1, S1).in_stock, of(1, S1).low, of(1, S1).expiring, of(1, S1).counts], [2, 1, 1, 2]);
  assert.deepEqual([of(1, S2).in_stock, of(1, S2).low, of(1, S2).expiring], [2, 1, 1], 'sold out = at the minimum, and its batch no longer expires'); assert.equal(of(1, S2).value, 140.34); assert.equal(of(1, S2).profit, 12.35);
  assert.deepEqual([of(1, CENTRAL).in_stock, of(1, CENTRAL).value, of(1, CENTRAL).low], [0, 0, 0], 'the empty central store is a row of its own, at zero, and what it never held is not low there');
  assert.equal(of(1, S1).profit, 5, 'the last 500 movements, as today'); assert(seen[1].total.value > 0);
  assert.deepEqual(seen[1].expiry.map(x => [x.item_id, x.expiry_date]), [[C, day(-2)], [A, day(30)]]);
  // ---------- who
  assert.deepEqual([of(3, S1).value != null, of(3, S2).value], [true, null], 'the cost only where the person manages the store'); assert.deepEqual([seen[3].total.value, seen[3].total.cost_stores], [of(3, S1).value, 1]);
  assert.deepEqual(seen[4].stores.map(s => s.id), [S3], 'one branch only');
  for (const n of [5, 6]) { assert.equal(seen[n].can_see_cost, false); assert(seen[n].stores.every(s => s.value === null && s.profit === null) && seen[n].total.value === null && seen[n].total.profit === null, n + ': no cost, no profit'); }
  assert.equal(seen[6].pending, 1, 'a person who manages no working store counts their own requests only'); assert.equal(seen[1].pending, 2);
  assert(!/unit_cost|average_cost|purchase/.test(JSON.stringify(seen)), 'no cost of an item');
  for (const [n, m] of [[7, /لم تُحدد/], [8, /لم تُحدد/], [10, /سجّل الدخول/], [0, /سجّل الدخول/]]) await assert.rejects(() => all(n), m, 'refused: ' + n);
  await q('update admins set active=false where id=$1', [id(3)]); await assert.rejects(() => all(3), /سجّل الدخول/); await q('update admins set active=true where id=$1', [id(3)]);
  const g = (await q("select has_function_privilege('anon','public.inventory_stores_overview()','execute') a, has_function_privilege('authenticated','public.inventory_stores_overview()','execute') b, provolatile v, prosecdef d, proconfig::text c from pg_proc where proname='inventory_stores_overview'"))[0];
  assert.deepEqual(g, { a: false, b: true, v: 's', d: true, c: '{"search_path=pg_catalog, public"}' });

  // ---------- nothing written, nothing else changed, the exact rollback
  assert.deepEqual(await rowsOf(), data); assert.deepEqual((await fns()).filter(f => !f.s.startsWith('inventory_stores_overview')), before);
  await db.exec(down); assert.deepEqual(await fns(), before); await assert.rejects(() => db.exec(down), /مش متطبّق/); await db.exec('rollback');
  // ---------- the live dry-run itself, on this data (admins.user_id must be an account, as on the server)
  await assert.rejects(() => q("insert into admins(id,role,user_id) values($1,'nursing',$1)", [id(99)]), /foreign key/);
  //: every line right, and nothing stays
  await db.query("select set_config('test.admin','',false)"); const out = (await db.exec(live)).flatMap(r => r.rows).filter(r => r.result);
  assert(out.length >= 18 && out.every(r => r.result === 'PASS'), JSON.stringify(out.filter(r => r.result !== 'PASS'))); assert.deepEqual(await fns(), before); assert.deepEqual(await rowsOf(), data);
  console.log('store-overview-all-sql passed'); await db.close();
})().catch(e => { console.error(e); process.exit(1); });
