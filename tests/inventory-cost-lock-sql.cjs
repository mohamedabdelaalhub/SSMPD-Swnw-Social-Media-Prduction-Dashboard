// ci:fast
// 20261201130000_inventory_cost_columns_lock: PGlite with the real migration + rollback over the real inventory column
// lists. Checks: anon loses everything; authenticated keeps SELECT on non-money columns (RLS still filters rows) and
// loses SELECT on cost / price / markup / margin / profit columns; INSERT/UPDATE/DELETE kept; a SECURITY DEFINER RPC that
// reads unit_cost (how every inventory screen works) still answers for a nurse; RLS on; the live dry-run carries the same
// body; no browser file reads a money column of these tables directly; rollback restores the old grants.
const fs = require('fs'), assert = require('node:assert/strict'), path = require('path'), { PGlite } = require('@electric-sql/pglite');
const MIG = 'supabase/migrations/20261201130000_inventory_cost_columns_lock.sql';
const RB = 'supabase/rollbacks/20261201130000_inventory_cost_columns_lock.rollback.sql';
const LIVE = 'tests/inventory-cost-lock-live-rollback.sql';
const body = (s) => s.slice(s.indexOf('do $lock$'), s.indexOf('$lock$;', s.indexOf('do $lock$')) + 7);

(async () => {
  const M = fs.readFileSync(MIG, 'utf8'), R = fs.readFileSync(RB, 'utf8'), L = fs.readFileSync(LIVE, 'utf8');
  assert.ok(body(M).length > 500, 'migration body found');
  assert.equal(body(L), body(M), 'live dry-run applies the exact migration body');
  assert.match(L, /^rollback;\s*$/m, 'live dry-run ends in rollback');
  assert.doesNotMatch(L.replace(/--.*$/gm, ''), /^\s*commit\s*;/im, 'live dry-run never commits');

  // the browser never reads a money column of these tables directly (only RPCs do)
  const files = [];
  const walk = (d) => fs.readdirSync(d, { withFileTypes: true }).forEach((e) => {
    const p = path.join(d, e.name);
    if (e.isDirectory()) { if (!/node_modules|\.git/.test(p)) walk(p); } else if (/\.(js|html|mjs)$/.test(e.name)) files.push(p);
  });
  ['assets', 'patient-portal'].forEach((d) => fs.existsSync(d) && walk(d));
  fs.readdirSync('.').filter((f) => /\.html$/.test(f)).forEach((f) => files.push(f));
  const direct = [];
  for (const f of files) {
    const s = fs.readFileSync(f, 'utf8'), re = /from\(\s*['"](inventory_(?:items|lots|request_lines|movements|price_history))['"]\s*\)\s*\.select\(\s*['"]([^'"]*)['"]/g;
    let m; while ((m = re.exec(s))) direct.push([f, m[1], m[2]]);
    assert.doesNotMatch(s, /from\(\s*['"]inventory_(?:items|lots|request_lines|movements|price_history)['"]\s*\)\s*\.select\(\s*\)/, f + ': select() = * on a money table');
  }
  for (const [f, t, cols] of direct) {
    assert.ok(cols.trim() !== '*' && !/(cost|price|markup|margin|profit)/i.test(cols), `${f} reads money columns of ${t} directly: ${cols}`);
  }
  assert.ok(direct.some(([f, t, c]) => /render-accounting\.js$/.test(f) && t === 'inventory_items' && c === 'id,name,base_unit'), 'known direct read still non-money');

  const db = new PGlite(), q = (s, p) => db.query(s, p), one = async (s, p) => (await q(s, p)).rows[0];
  await db.exec(`create role authenticated; create role anon; create schema auth;
    create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
    create table admins(id uuid primary key, user_id uuid, role text, active boolean default true);
    create function my_admin_id() returns uuid language sql stable security definer as $$select id from admins where user_id=auth.uid()$$;
    create function inventory_can_view() returns boolean language sql stable security definer as $$select my_admin_id() is not null$$;
    create function inventory_can_manage() returns boolean language sql stable security definer as $$select exists(select 1 from admins where user_id=auth.uid() and role='super_admin')$$;
    create table inventory_items(id uuid primary key default gen_random_uuid(), sku text, name text, category text, base_unit text, units_per_pack numeric,
      minimum_quantity numeric, markup_percent numeric not null default 0, current_sale_price numeric not null default 0, active boolean default true,
      created_by uuid, created_at timestamptz default now(), updated_at timestamptz default now(), fixed_sale_price numeric, patient_billable boolean,
      track_lots boolean, pack_unit text, pricing_kind text, use_standard_markup boolean default false);
    create table inventory_lots(id uuid primary key default gen_random_uuid(), item_id uuid references inventory_items(id), lot_number text, expiry_date date,
      received_quantity numeric, unit_cost numeric not null default 0, supplier_name text, received_at timestamptz default now(), created_by uuid,
      lot_code_missing boolean default false, production_date date);
    create table inventory_request_lines(id uuid primary key default gen_random_uuid(), request_id uuid, item_id uuid, quantity numeric,
      package_cost numeric default 0, received_quantity numeric default 0, fulfilled_quantity numeric default 0, requested_unit_cost numeric,
      expiry_date date, lot_id uuid, lot_number text, lot_code_missing boolean, production_date date);
    create table inventory_movements(id uuid primary key default gen_random_uuid(), item_id uuid, movement_type text, quantity_delta numeric,
      unit_cost numeric default 0, unit_sale_price numeric default 0, margin_percent numeric default 0, profit_amount numeric default 0,
      reference_type text, location_id uuid, lot_id uuid, occurred_at timestamptz);
    create table inventory_price_history(id uuid primary key default gen_random_uuid(), item_id uuid, previous_price numeric, new_price numeric,
      previous_markup numeric, new_markup numeric, changed_by uuid, changed_at timestamptz default now());
    create table inventory_locations(id uuid primary key default gen_random_uuid(), name text);
    alter table inventory_items enable row level security; alter table inventory_lots enable row level security;
    alter table inventory_request_lines enable row level security; alter table inventory_movements enable row level security;
    alter table inventory_price_history enable row level security;
    create policy r on inventory_items for select to authenticated using (inventory_can_view());
    create policy m on inventory_items for all to authenticated using (inventory_can_manage()) with check (inventory_can_manage());
    create policy r on inventory_lots for select using (inventory_can_view());
    create policy r on inventory_request_lines for select to authenticated using (inventory_can_view());
    create policy r on inventory_movements for select to authenticated using (inventory_can_manage());
    create policy r on inventory_price_history for select to authenticated using (inventory_can_manage());
    grant all on all tables in schema public to anon, authenticated;
    grant usage on schema auth to anon, authenticated;
    create function inventory_cost_rpc() returns numeric language sql stable security definer as $$select sum(unit_cost) from inventory_lots$$;
    grant execute on function inventory_cost_rpc() to authenticated;
    insert into admins values ('00000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','nursing',true),
                              ('00000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','super_admin',true);
    insert into inventory_items(id,name,base_unit,markup_percent,current_sale_price) values ('20000000-0000-4000-8000-000000000001','شاش','علبة',25,50);
    insert into inventory_lots(item_id,received_quantity,unit_cost) values ('20000000-0000-4000-8000-000000000001',10,40);`);

  const as = async (who, sql) => {
    await db.exec('begin');
    try {
      if (who === 'anon') await db.exec(`set local role anon`);
      else { await db.exec(`select set_config('request.jwt.claim.sub','${who}',true)`); await db.exec('set local role authenticated'); }
      const r = await q(sql); await db.exec('rollback'); return { ok: true, rows: r.rows };
    } catch (e) { await db.exec('rollback'); return { ok: false, err: String(e.message) }; }
  };
  const NURSE = '10000000-0000-4000-8000-000000000001', SUPER = '10000000-0000-4000-8000-000000000002';

  // before: the leak this PR closes
  assert.equal((await as(NURSE, 'select unit_cost from inventory_lots')).rows[0].unit_cost, '40', 'before: nurse reads purchase cost directly');
  assert.ok((await as('anon', 'select count(*) from inventory_items')).ok, 'before: anon holds SELECT (RLS returns 0 rows)');

  await db.exec(M.replace(/^\s*begin;\s*$/m, '').replace(/^\s*commit;\s*$/m, ''));

  for (const who of [NURSE, SUPER]) {
    const label = who === NURSE ? 'nurse' : 'super';
    for (const [t, c] of [['inventory_lots', 'unit_cost'], ['inventory_items', 'markup_percent'], ['inventory_items', 'current_sale_price'],
      ['inventory_items', 'fixed_sale_price'], ['inventory_request_lines', 'package_cost'], ['inventory_request_lines', 'requested_unit_cost'],
      ['inventory_movements', 'profit_amount'], ['inventory_price_history', 'new_price']]) {
      const r = await as(who, `select ${c} from ${t}`);
      assert.equal(r.ok, false, `${label}: ${t}.${c} refused`); assert.match(r.err, /permission denied/);
    }
    assert.ok(!(await as(who, 'select * from inventory_lots')).ok, `${label}: select * refused (would include unit_cost)`);
    assert.equal((await as(who, 'select sum(x) from (select inventory_cost_rpc() x) s')).rows[0].sum, '40', `${label}: definer RPC still reads cost`);
  }
  const ids = await as(NURSE, 'select id, item_id, lot_number, expiry_date, received_quantity from inventory_lots');
  assert.ok(ids.ok && ids.rows.length === 1, 'nurse keeps the non-money columns (RLS still applies)');
  assert.equal((await as(NURSE, 'select id, name, base_unit from inventory_items')).rows[0].name, 'شاش', 'render-accounting direct read still works');
  assert.equal((await as(NURSE, 'select pricing_kind, use_standard_markup is null as x from inventory_items')).ok, false, 'use_standard_markup is treated as money (name has markup)');
  assert.ok((await as(NURSE, 'select pricing_kind from inventory_items')).ok, 'pricing_kind (not money) still readable');
  // writes unchanged: super still updates through RLS; nurse still filtered by RLS (0 rows), not by a grant error
  assert.ok((await as(SUPER, `update inventory_items set name='شاش طبي' where id='20000000-0000-4000-8000-000000000001'`)).ok, 'super UPDATE kept');
  assert.ok((await as(NURSE, `update inventory_items set name='x' where id='20000000-0000-4000-8000-000000000001'`)).ok, 'nurse UPDATE grant kept (RLS filters)');
  for (const t of ['inventory_items', 'inventory_lots', 'inventory_locations', 'inventory_movements']) {
    const r = await as('anon', `select count(*) from ${t}`);
    assert.equal(r.ok, false, `anon refused on ${t}`);
    const p = await one(`select has_table_privilege('anon','${t}','INSERT') i, has_table_privilege('anon','${t}','DELETE') d, has_table_privilege('authenticated','${t}','TRUNCATE') tr`);
    assert.deepEqual([p.i, p.d, p.tr], [false, false, false], `${t}: anon writes + authenticated truncate gone`);
  }
  assert.equal((await one(`select bool_and(relrowsecurity) ok from pg_class where relname like 'inventory\\_%' and relkind='r'`)).ok, true, 'RLS on everywhere');

  // rollback restores the previous grants
  await db.exec(R.replace(/^\s*begin;\s*$/m, '').replace(/^\s*commit;\s*$/m, ''));
  assert.equal((await as(NURSE, 'select unit_cost from inventory_lots')).rows[0].unit_cost, '40', 'rollback: old behaviour back');
  assert.ok((await as('anon', 'select count(*) from inventory_items')).ok, 'rollback: anon grant back');
  console.log('inventory-cost-lock-sql: ok');
})().catch((e) => { console.error(e); process.exit(1); });
