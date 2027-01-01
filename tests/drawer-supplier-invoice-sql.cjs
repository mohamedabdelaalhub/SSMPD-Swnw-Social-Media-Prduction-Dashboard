// ci:fast
// 20261224390000 — «فاتورة مورد» paid from a drawer names its invoice(s): held while the request waits, linked at «اتصرف», less paid = less linked, an approval
// without an invoice refused, the list of old payments with none. PGlite: the REAL bodies of the drawer request (both layers), of the supplier invoice rows, of the
// opening balance and of «طلب سداد مورد», over small stand-in tables. It runs the live dry-run file as written (its row 01 sees the fault first), then the guards.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), MG = 'supabase/migrations/', NAME = '20261224390000_drawer_supplier_invoice';
const M = R(MG + NAME + '.sql'), RB = R('supabase/rollbacks/' + NAME + '.rollback.sql'), L = R('tests/drawer-supplier-invoice-live-rollback.sql');
const between = (s, k) => s.split('-- >>> ' + k + ' >>>\n')[1].split('-- <<< ' + k + ' <<<')[0];
assert.equal(between(L, 'body'), between(M, 'body'), 'live file body == migration body'); assert.equal(between(L, 'rollback'), between(RB, 'rollback'), 'live file rollback == rollback file');
assert.ok(/\nrollback;\s*$/.test(L) && !/^commit;/m.test(L), 'the live file ends in rollback');
const cut = (src, start, end) => { const i = src.lastIndexOf(start); assert.ok(i >= 0, start); return src.slice(i, src.indexOf(end, i) + end.length) + '\n'; };
const DRW = R(MG + '20261126100000_drawer_payout_requests.sql'), LESS = R(MG + '20261127140000_review_before_money.sql'), INV = R(MG + '20261216420000_supplier_pay_by_invoice_cheques.sql'),
  OPEN = R(MG + '20261217020000_supplier_pay_opening.sql');
const REAL = [cut(INV, 'create function clinic_finance.supplier_invoice_rows()', '\n$$;'), cut(INV, 'create function clinic_finance.supplier_invoice_open', '\n$$;'),
  ...['supplier_opening_of', 'supplier_opening_reserved', 'supplier_opening_open'].map(n => cut(OPEN, 'create function clinic_finance.' + n, '\n$$;')),
  cut(R(MG + '20261220050000_supplier_pay_amount_wht.sql'), 'create function clinic_finance.supplier_open_lines', '\n$$;'), cut(OPEN, 'create or replace function public.clinic_finance_supplier_pay', 'end $$;'),
  cut(DRW, 'create table clinic_finance.drawer_requests', '\n);'), cut(DRW, 'create function clinic_finance.drawer_payout_ok', '\n$$;'), cut(DRW, 'create function clinic_finance.drawer_row(', '\n$$;'),
  cut(DRW, 'create function public.clinic_finance_drawer_request', 'end $$;'), cut(LESS, 'create table clinic_finance.drawer_pay_less', '\n);'), cut(LESS, 'create function clinic_finance.drawer_row_merge', 'end $$;'),
  'alter function public.clinic_finance_drawer_request(text, jsonb) rename to drawer_request_before_pay_less; alter function public.drawer_request_before_pay_less(text, jsonb) set schema clinic_finance;',
  cut(LESS, 'create function public.clinic_finance_drawer_request', 'end $$;')].join('\n');
const STAND = `create role anon; create role authenticated; create role service_role; create schema auth; create schema storage; create schema clinic_finance; set check_function_bodies = off;
  create table auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);
  create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  create table storage.objects(id uuid default gen_random_uuid(), bucket_id text, name text);
  create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid unique, email text, name text, role text, active boolean default true);
  create table public.admin_branches(admin_id uuid, branch_id uuid, primary key(admin_id, branch_id));
  create function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  create function public.has_role(p text) returns boolean language sql stable security definer as $$ select exists(select 1 from public.admins where id = public.my_admin_id() and role = p) $$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable security definer as $$ select exists(select 1 from public.admins where id = public.my_admin_id() and role in ('super_admin','financial_manager')) $$;
  create function clinic_finance.require_access(p text) returns uuid language plpgsql stable security definer as $$ begin if not clinic_finance.allowed(p) then raise exception 'غير مسموح' using errcode = '42501'; end if; return public.my_admin_id(); end $$;
  create function clinic_finance.lock_day() returns void language sql as $$ select $$;
  create table clinic_finance.accounts(code text primary key, name text, kind text); create table clinic_finance.account_config(code text, is_system boolean, is_postable boolean);
  create table clinic_finance.registers(id uuid primary key default gen_random_uuid(), name text, petty_limit numeric, created_by uuid, created_at timestamptz default now(), treasury_kind text, account_code text, assigned_to uuid, parent_register_id uuid, branch_id uuid);
  create table clinic_finance.shifts(id uuid primary key default gen_random_uuid(), register_id uuid, cashier_id uuid, token uuid, opened_at timestamptz default now(), ended_at timestamptz, status text default 'open', is_main boolean default false, opening_book numeric);
  create table clinic_finance.entries(id uuid primary key default gen_random_uuid(), source text, source_id uuid, description text, shift_id uuid, created_by uuid);
  create table clinic_finance.lines(entry_id uuid, account text, debit numeric, credit numeric);
  create function clinic_finance.cash_limit(p uuid) returns numeric language sql stable as $$ select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.shift_id = p and l.account = '1111' $$;
  create function clinic_finance.post(p_source text, p_id uuid, p_text text, p_shift uuid, p_d text, p_c text, p_amount numeric) returns uuid language plpgsql as $$ declare v uuid; begin
    if p_source = 'drawer_payout' and not clinic_finance.drawer_payout_ok(p_id, p_shift, p_amount) then raise exception 'الخزينة للاستلام فقط'; end if;
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values (p_source, p_id, p_text, p_shift, public.my_admin_id()) returning id into v;
    insert into clinic_finance.lines values (v, p_d, p_amount, 0), (v, p_c, 0, p_amount); return v; end $$;
  create table clinic_finance.audit(actor uuid, action text, entity_id uuid, detail jsonb);
  create table clinic_finance.business_requests(id uuid default gen_random_uuid(), kind text, subject text, reference text, amount numeric, payload jsonb, created_by uuid, token uuid, created_at timestamptz default now(), status text, reviewed_by uuid, review_note text);
  create function clinic_finance.employee_advance(text) returns numeric language sql as $$ select 0::numeric $$;
  create table public.inventory_suppliers(id uuid primary key default gen_random_uuid(), name text, active boolean default true);
  create table public.inventory_items(id uuid primary key default gen_random_uuid(), name text, created_by uuid);
  create table public.inventory_locations(id uuid primary key default gen_random_uuid(), kind text); insert into public.inventory_locations(kind) values ('central');
  create table public.inventory_requests(id uuid primary key default gen_random_uuid(), request_type text, status text, requester_id uuid, supplier_name text, requested_at timestamptz default now());
  create table public.inventory_movements(id uuid primary key default gen_random_uuid(), item_id uuid, movement_type text, quantity_delta numeric, unit_cost numeric, reference_type text, reference_id uuid, created_by uuid, location_id uuid, created_at timestamptz default now());
  create table clinic_finance.supplier_events(id uuid primary key default gen_random_uuid(), supplier_id uuid, movement_id uuid, amount numeric, description text, created_at timestamptz default now());
  create function public.receive_() returns trigger language plpgsql as $$ begin insert into clinic_finance.supplier_events(supplier_id, movement_id, amount, description)
    select s.id, new.id, round(new.quantity_delta * new.unit_cost, 2), 'توريد' from public.inventory_requests r join public.inventory_suppliers s on s.name = r.supplier_name where r.id = new.reference_id; return new; end $$;
  create trigger receive_ after insert on public.inventory_movements for each row execute function public.receive_();
  create table clinic_finance.supplier_receipts(id uuid primary key default gen_random_uuid(), supplier_id uuid, order_id uuid, reference text, payload jsonb, created_by uuid, token uuid, created_at timestamptz default now(), invoice_date date, document_url text default '');
  create table clinic_finance.supplier_actions(id uuid primary key default gen_random_uuid(), kind text, supplier_id uuid, movement_id uuid, refund_id uuid, quantity numeric, amount numeric, cost numeric, method text, shift_id uuid, reference text, note text, payload jsonb,
    created_by uuid, token uuid, created_at timestamptz default now(), status text default 'pending', reviewed_by uuid, reviewed_at timestamptz, review_note text);
  create table clinic_finance.supplier_cheques(action_id uuid, cheque_no text, bank_name text, due_date date, payee text, status text default 'open', settled_at timestamptz, settled_by uuid, settle_note text);
  create table clinic_finance.supplier_payment_invoices(id uuid primary key default gen_random_uuid(), action_id uuid, event_id uuid, receipt_id uuid, opening_id uuid, amount numeric, created_by uuid, created_at timestamptz default now(), unique (action_id, receipt_id));
  create function clinic_finance.supplier_balance(p uuid) returns numeric language sql stable as $$ select coalesce((select sum(amount) from clinic_finance.supplier_events where supplier_id = p), 0)
    - coalesce((select sum(amount) from clinic_finance.supplier_actions where supplier_id = p and status = 'approved' and kind = 'supplier_payment'), 0) $$;
  ${REAL}
  insert into clinic_finance.registers(name, treasury_kind, branch_id) values ('الرئيسية', 'main', gen_random_uuid());
  revoke all on function public.clinic_finance_drawer_request(text, jsonb) from public; grant execute on function public.clinic_finance_drawer_request(text, jsonb), public.clinic_finance_supplier_pay(text, jsonb) to authenticated;
  grant usage on schema auth to authenticated;`;
(async () => {
  const db = new PGlite(); await db.exec(STAND);
  const q = async (s, a) => (await db.query(s, a || [])).rows, all = `select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance') order by 1`;
  const before = await q(all);
  const rows = (await db.exec(L)).find(x => x.fields.some(f => f.name === 'chk')).rows;
  for (const x of rows) assert.equal(x.ok, true, x.chk + ' — ' + x.detail); assert.equal(rows.length, 23);
  assert.equal((await q(`select to_regclass('clinic_finance.drawer_request_invoices') x`))[0].x, null, 'nothing is kept');
  await db.exec(M);
  await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  // ---------- the opening balance is held and linked like an invoice; an invoice of another supplier is refused ----------
  const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
  await db.exec(`insert into public.admins(id, user_id, name, role) values ('${U(1)}','${U(901)}','موظف تجربة','reception'),('${U(2)}','${U(902)}','محاسب تجربة','accountant');
    insert into storage.objects(bucket_id, name) values ('shift-expense-receipts','${U(901)}/a.jpg');
    insert into clinic_finance.shifts(id, cashier_id) values ('${U(3)}','${U(1)}'); insert into clinic_finance.entries(id, shift_id) values ('${U(4)}','${U(3)}'); insert into clinic_finance.lines values ('${U(4)}','1111',900,0);
    insert into public.inventory_suppliers(id, name) values ('${U(10)}','مورد تجربة'),('${U(11)}','مورد تاني تجربة');
    insert into clinic_finance.supplier_actions(id, kind, supplier_id, amount, status, payload) values ('${U(20)}','supplier_opening','${U(10)}',400,'approved','{"direction":"payable","as_of":"2026-11-01"}'),('${U(21)}','supplier_opening','${U(11)}',400,'approved','{"direction":"payable","as_of":"2026-11-01"}');
    insert into clinic_finance.supplier_events(supplier_id, amount, description) values ('${U(10)}',400,'رصيد افتتاحي'),('${U(11)}',400,'رصيد افتتاحي');`);
  const call = async (who, a, p) => { await q(`select set_config('request.jwt.claim.sub', $1, false)`, [U(900 + who)]); return (await q('select public.clinic_finance_drawer_request($1, $2::jsonb) r', [a, JSON.stringify(p)]))[0].r; };
  let k = 100; const ask = inv => call(1, 'request', { kind: 'supplier', supplier_id: U(10), amount: 150, reason: 'تجربة', evidence: U(901) + '/a.jpg', token: U(++k), ...(inv ? { invoices: inv } : {}) });
  const open = async id => +(await q('select clinic_finance.supplier_opening_open($1) v', [id]))[0].v, held = async id => +(await q('select clinic_finance.supplier_opening_reserved($1) v', [id]))[0].v;
  await assert.rejects(ask([{ id: U(21), amount: 150 }]), /الفاتورة مش للمورد ده/); await assert.rejects(ask([{ id: U(20), amount: 75 }, { id: U(20), amount: 75 }]), /متكررة/); await assert.rejects(ask([{ id: U(20), amount: 'x' }]), /راجع المبلغ/);
  for (const bad of ['NaN', -5, 1.005]) await assert.rejects(ask([{ id: U(20), amount: bad }]), /راجع المبلغ/);
  assert.equal((await q('select count(*)::int n from clinic_finance.drawer_requests'))[0].n, 0, 'a refused request leaves nothing');
  const tok = k + 1; let r = await ask([{ id: U(20), amount: 150 }]); assert.deepEqual([await open(U(20)), await held(U(20))], [250, 150], 'the opening balance is held');
  k = tok - 1; assert.equal((await ask([{ id: U(20), amount: 150 }])).id, r.id, 'the same token = the same request, not refused as already held');
  r = await call(2, 'review', { id: r.id, ok: true }); assert.equal(r.status, 'approved', 'the desk choice is kept when the accountant names nothing');
  r = await call(1, 'pay', { id: r.id }); assert.equal(r.status, 'paid'); assert.deepEqual(r.invoices.map(x => [x.id, x.kind, +x.amount]), [[U(20), 'opening', 150]]); assert.deepEqual([await open(U(20)), await held(U(20))], [250, 0]);
  // the invoice shrank between the approval and the payment: refused, nothing leaves the drawer
  r = await ask([{ id: U(20), amount: 150 }]); await call(2, 'review', { id: r.id, ok: true }); await db.exec(`update clinic_finance.supplier_actions set amount = 200 where id = '${U(20)}'`);
  await assert.rejects(call(1, 'pay', { id: r.id }), /الباقي على الفاتورة بقى أقل/); assert.equal(+(await q('select clinic_finance.cash_limit($1) v', [U(3)]))[0].v, 750, 'the cash is untouched');
  // approved before the file (no invoice): paid as before, and listed
  await db.exec(`update clinic_finance.supplier_actions set amount = 400 where id = '${U(20)}'; delete from clinic_finance.drawer_request_invoices where request_id = '${r.id}'`);
  assert.equal((await call(1, 'pay', { id: r.id })).status, 'paid'); assert.equal(await open(U(20)), 250, 'not guessed');
  // other kinds never meet the invoice rule
  await assert.rejects(call(1, 'request', { kind: 'advance', subject: 'X', amount: 5, reason: 'تجربة', token: U(999) }), /عقد معتمد/);
  // ---------- rollback ----------
  await db.exec(RB); assert.deepEqual(await q(all), before, 'rollback: every function byte for byte'); await assert.rejects(db.exec(RB), /مش متطبق/); await db.exec('rollback');
  await db.exec(M); await db.exec((await q(`select replace(pg_get_functiondef('clinic_finance.supplier_opening_open(uuid)'::regprocedure), 'select o.amount', 'select 0 + o.amount') d`))[0].d);
  await assert.rejects(db.exec(RB), /اتغيرت بعد الملف ده/, 'a newer body stops the rollback'); await db.exec('rollback');
  console.log('PASS drawer-supplier-invoice-sql: live file 22/22, opening balance, wrong supplier / repeated / bad amounts, same token, shrunk invoice, approved before the file, exact rollback, guards');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
