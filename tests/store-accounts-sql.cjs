// ci:fast
// 20270103230000: one account per store, step 1 (off). The real migration text over small stand-ins (invented people, stores and amounts): the whole live dry-run, then which store
// every kind of entry on 1131 belongs to, a divided opening entry to the cent, an entry whose store cannot be read, two entities, the exact rollback and when it is refused.
const { PGlite } = require('@electric-sql/pglite'), fs = require('fs'), assert = require('node:assert/strict');
const R = f => fs.readFileSync(f, 'utf8'), V = '20270103230000_store_accounts', up = R(`supabase/migrations/${V}.sql`), down = R(`supabase/rollbacks/${V}.rollback.sql`), live = R('tests/store-accounts-live-rollback.sql');
const cut = (s, m) => s.split(`-- >>> ${m} >>>\n`)[1].split(`-- <<< ${m} <<<`)[0], id = n => '00000000-0000-4000-8000-0000000000' + n;
const [B1, B2, A, B, Z, FM, IT] = ['b1', 'b2', 'c1', 'c2', 'c9', 'a1', 'd1'].map(id);
(async () => {
  assert.equal(cut(live, 'body'), cut(up, 'body'), 'the live test holds the migration body'); assert.equal(cut(live, 'rollback'), cut(down, 'rollback'), 'and the rollback body');
  assert(/^begin;$/m.test(live) && /\nrollback;\s*$/.test(live) && !/^commit;/m.test(live), 'one transaction that ends in rollback');
  assert(!/enabled = true|set enabled/.test(up), 'nothing in the file turns it on');
  const db = new PGlite(), chart = R('supabase/migrations/20261018205000_accountant_chart_treasury.sql'), real = (a, b) => { const i = chart.indexOf(a), j = chart.indexOf(b, i); assert(i >= 0 && j > i, a); return chart.slice(i, j + b.length); };
  await db.exec(`set check_function_bodies=off; create role anon; create role authenticated; create schema clinic_finance; create schema clinic_reception; create schema auth; grant usage on schema public to authenticated;
    create table auth.users(id uuid, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);
    create table public.admins(id uuid primary key, user_id uuid, email text, name text, role text, active boolean default true); create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable security definer as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create function public.inventory_is_manager() returns boolean language sql stable as $$ select public.has_role('super_admin') or public.has_role('general_manager') $$;
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${B1}'::uuid $$;
    create function public.branch_read_ids() returns uuid[] language sql stable security definer as $$ select case when branch_id is not null then array[branch_id] end from (select 1) o left join public.admin_active_branch on admin_id = public.my_admin_id() $$;
    create function public.inventory_stores(a text, b jsonb) returns jsonb language sql as $$ select null::jsonb $$;
    create function clinic_finance.try_uuid(p text) returns uuid language plpgsql immutable as $$ begin return p::uuid; exception when others then return null; end $$;
    create function clinic_finance.is_cash_account(p text) returns boolean language sql immutable as $$ select p = '1111' $$;
    create table clinic_finance.accounts(code text primary key, name text, kind text); create table clinic_finance.account_config(code text primary key, parent_code text, is_system boolean not null default false, active boolean not null default true, archived boolean not null default false, is_postable boolean not null default true);
    create table clinic_finance.entries(id uuid primary key default gen_random_uuid(), source text, source_id uuid, branch_id uuid default '${B1}', unique (source, source_id));
    create table clinic_finance.lines(id uuid primary key default gen_random_uuid(), entry_id uuid, account text references clinic_finance.accounts(code), debit numeric(14,2), credit numeric(14,2)); create table clinic_finance.shifts(id uuid);
    create table clinic_finance.supplier_actions(id uuid, movement_id uuid); create table clinic_finance.bill_items(id uuid, location_id uuid); create table clinic_finance.stock_opening_moves(movement_id uuid, opening_id uuid, amount numeric);
    create table clinic_reception.journal(id uuid, source text, source_id uuid, dimensions jsonb default '{}'); create table clinic_reception.movements(id uuid, location_id uuid); create table clinic_reception.locations(id uuid, inventory_location_id uuid);
    create table public.inventory_locations(id uuid primary key default gen_random_uuid(), branch_id uuid, name text, kind text, active boolean default true, created_at timestamptz default now(), is_main boolean default false);
    create table public.inventory_location_staff(location_id uuid, admin_id uuid, responsibility text); create table public.inventory_count_sessions(location_id uuid, status text, approved_at timestamptz);
    create table public.inventory_items(id uuid, name text, base_unit text, created_by uuid);
    create table public.inventory_movements(id uuid primary key default gen_random_uuid(), item_id uuid, location_id uuid, lot_id uuid, movement_type text, quantity_delta numeric(14,3), unit_cost numeric(14,2), reference_type text default '', reference_id uuid, note text, created_by uuid);
    create function clinic_finance.post(p_source text, p_id uuid, p_text text, p_shift uuid, p_debit text, p_credit text, p_amount numeric) returns uuid language plpgsql security definer as $$ declare v uuid; begin
      insert into clinic_finance.entries(source, source_id, branch_id) select p_source, p_id, coalesce((select l.branch_id from public.inventory_movements m join public.inventory_locations l on l.id = m.location_id where m.id = p_id), '${B1}') returning id into v;
      insert into clinic_finance.lines(entry_id, account, debit, credit) values (v, p_debit, p_amount, 0), (v, p_credit, 0, p_amount); return v; end $$;
    create function clinic_finance.usage() returns trigger language plpgsql security definer as $$ declare a numeric := round(abs(new.quantity_delta * new.unit_cost), 2); begin
      if new.movement_type = 'issue' and new.reference_type not in ('supplier_return', 'asset_classification', 'reception') then perform clinic_finance.post('inventory_usage', new.id, '', null, '5123', '1131', a);
      elsif new.movement_type = 'waste' then perform clinic_finance.post('inventory_waste', new.id, '', null, '5217', '1131', a);
      elsif new.movement_type = 'count_adjustment' then perform clinic_finance.post('inventory_count', new.id, '', null, '1131', '4117', a);
      elsif new.movement_type = 'receipt' and new.reference_type = 'purchase' then perform clinic_finance.post('inventory_purchase', new.id, '', null, '1131', '2111', a); end if; return null; end $$;
    create trigger usage after insert on public.inventory_movements for each row execute function clinic_finance.usage();
    insert into clinic_finance.accounts select c, c, 'asset' from unnest(array['1131','1111','2111','3199','4117','5121','5122','5123','5217','5226']) c;
    -- the chart as on the server, with its real guard: 1131 takes postings and stands under the group «المخزون»
    ${real('create function clinic_finance.account_level(', '$$;')}
    create function clinic_finance.account_in_use(p text) returns boolean language sql stable as $$ select exists (select 1 from clinic_finance.lines where account = p) $$;
    ${real('create function clinic_finance.account_hierarchy_guard()', 'execute function clinic_finance.account_hierarchy_guard();')}
    insert into clinic_finance.accounts values ('01', 'الأصول', 'asset'), ('0102', 'الأصول المتداولة', 'asset'), ('010202', 'المخزون', 'asset');
    insert into clinic_finance.account_config(code, parent_code, is_postable) values ('01', null, false), ('0102', '01', false), ('010202', '0102', false); insert into clinic_finance.account_config(code, parent_code, is_system) values ('1131', '010202', true);
    insert into public.inventory_locations(id, branch_id, name, kind, created_at) values ('${A}', null, 'مركزي تجريبي', 'central', '2026-01-01'), ('${B}', '${B1}', 'مخزن ب', 'substore', '2026-01-02'), ('${Z}', '${B2}', 'مخزن آخر', 'substore', '2026-01-03');
    insert into public.admins values ('${FM}', '${FM}', 'x', 'مالي تجريبي', 'financial_manager', true); insert into public.admin_active_branch values ('${FM}', '${B1}'); insert into public.inventory_items values ('${IT}', 'صنف', 'قطعة');`);
  const q = async (s, p) => (await db.query(s, p)).rows, state = async () => JSON.stringify(await q(`select p.oid::regprocedure::text s, md5(pg_get_functiondef(p.oid)) h, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname in ('public','clinic_finance','clinic_reception') union all select tgrelid::regclass::text, tgname, null from pg_trigger where not tgisinternal union all select relname, null, null from pg_class where relnamespace = 'clinic_finance'::regnamespace and relkind in ('r','i') order by 1, 2`));
  const before = await state(), rows = (await db.exec(live)).flatMap(r => r.rows).filter(r => r.result);
  if (process.env.SHOW) console.table(rows);
  assert.deepEqual(rows.filter(r => r.result !== 'PASS'), []); assert.equal(rows.length, 19, 'the 18 checks and their count'); assert.equal(await state(), before, 'nothing stays');

  // every kind of entry, before the file is applied: history is read, never rewritten
  const mv = async (loc, type, qty, cost, ref = '', rid = null) => (await q('insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id) values ($1,$2,$3,$4,$5,$6,$7) returning id', [IT, loc, type, qty, cost, ref, rid]))[0].id;
  const post = (src, sid, d, c, a) => q('select clinic_finance.post($1,$2,$3,null,$4,$5,$6)', [src, sid, '', d, c, a]);
  const P = await mv(B, 'receipt', 100, 2, 'purchase'), act = id('e1'), bill = id('e2'), ph = id('e3'), as = id('e4'), op = id('e5'), jr = id('e6'), jm = id('e7'), rm = id('e8'), rl = id('e9'), ls = id('f1');
  await mv(B, 'issue', -5, 2, 'supplier_return', act); await db.exec(`insert into clinic_finance.supplier_actions values ('${act}', '${P}'); insert into clinic_finance.bill_items values ('${bill}', '${B}'); insert into clinic_reception.locations values ('${rl}', '${B}');
    insert into clinic_reception.journal values ('${jr}', 'count', '${id('f8')}', '{"location_id":"${rl}"}'), ('${jm}', 'stock_cost_reversal', '${rm}', '{"location_id":"not an id"}'), ('${ls}', 'transfer_loss', '${id('f9')}', '{}'); insert into clinic_reception.movements values ('${rm}', '${rl}');`);
  await post('supplier_return_credit', act, '2111', '1131', 10); await post('supplier_return_variance', act, '1131', '5122', 1); await post('patient_stock_return', act, '1131', '5121', 3);
  await post('stock_cost', bill, '5121', '1131', 7); await mv(B, 'receipt', 4, 5, 'pharmacy_purchase', ph); await post('pharmacy_purchase', ph, '1131', '1111', 20);
  await mv(B, 'issue', -1, 2, 'asset_classification', as); await post('asset_classification', as, '5226', '1131', 2);
  await post('reception_count', jr, '1131', '4117', 4); await post('reception_stock_cost_reversal', jm, '1131', '5123', 6); await post('reception_transfer_loss', ls, '5217', '1131', 1.5); await post('manual_correction', id('f2'), '1131', '3199', 9);
  const o1 = await mv(A, 'opening_balance', 1, 0.33), o2 = await mv(B, 'opening_balance', 1, 0.33), o3 = await mv(Z, 'receipt', 5, 2, 'purchase');
  await db.exec(`insert into clinic_finance.stock_opening_moves values ('${o1}', '${op}', 1.005), ('${o2}', '${op}', 2.005)`); await post('stock_opening', op, '1131', '3199', 3.01);
  await db.exec(`insert into public.inventory_count_sessions values ('${B}', 'approved', '2026-12-31'); insert into public.inventory_location_staff values ('${B}', '${FM}', 'manager')`);
  const fixed = await q('select * from clinic_finance.lines order by id');
  await db.exec(up); await assert.rejects(db.exec(up), /من قبل/); await db.exec('rollback'); assert.deepEqual(await q('select * from clinic_finance.lines order by id'), fixed);
  await db.query("select set_config('request.jwt.claim.sub', $1, false)", [FM]);
  const see = async () => (await q('select public.store_accounts_preview() v'))[0].v, v = await see(), by = x => v.stores.find(s => s.id === x);
  // 200 -10 +1 +3 -7 +20 -2 +4 +6 = 215, and the opening entry 3.01 = 1.01 + 2.00 whatever the cents
  assert.deepEqual([by(B).opening, by(A).opening], [217, 1.01], 'each kind of entry is in the store that made it, a divided one to the cent');
  assert.deepEqual([v.unread, v.unread_from], [7.5, [{ source: 'manual_correction', entries: 1, amount: 9 }, { source: 'reception_transfer_loss', entries: 1, amount: -1.5 }]], 'what has no store is shown apart');
  assert.deepEqual([v.total, v.ledger, v.difference, v.on], [225.51, 225.51, 0, false]); assert.equal(by(Z), undefined, 'the other entity is not on the screen');
  assert.deepEqual([by(B).counted_at.slice(0, 10), by(B).approvers, by(A).account, by(B).account], ['2026-12-31', ['مالي تجريبي'], '113101', '113102']); assert.deepEqual([v.needs.count, v.needs.approver, v.needs.unread, v.needs.opening_entry], [1, 1, true, false]);
  await db.exec(`update public.admin_active_branch set branch_id = '${B2}'`); { const z = await see(); assert.deepEqual([z.stores.map(s => s.id), z.ledger, z.difference], [[Z], 10, 0]); }
  await db.exec('delete from public.admin_active_branch'); { const z = await see(); assert.deepEqual([z.stores.length, z.ledger, z.difference], [3, 235.51, 0]); }
  // the way back: exact, and refused once a store has its account
  await db.exec(`insert into clinic_finance.accounts values ('113102', 'ب', 'asset'); insert into clinic_finance.account_config(code, parent_code, is_system) values ('113102', '010202', true); insert into clinic_finance.store_accounts(location_id, account) values ('${B}', '113102')`); await assert.rejects(db.exec(down), /مستخدمة بالفعل/); await db.exec('rollback'); { const w = await see(); assert.deepEqual(w.stores.map(s => s.account), ['113101', '113102', '113104'], 'a code in use is not proposed again'); } await db.exec('delete from clinic_finance.store_accounts');
  await db.exec(down); assert.equal(await state(), before); await assert.rejects(db.exec(down), /غير مطبّق/); await db.exec('rollback');
  console.log('store accounts sql ✓'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
