// ci:fast
// 20261224150000 — a supplier payment REQUEST above the supplier's balance (minus what his other pending payments hold) is refused with the numbers; the
// approval's refusals (supplier balance, cash) hold numbers, the cash ones only for who may see them; clinic_review_inbox() gains main_shifts beside an
// unchanged open_shifts. PGlite: the REAL bodies of the four patched functions, of cash_limit and of the request wrapper, over small stand-ins.
// Checked before the migration too, so every check is seen failing first. Then the live dry-run file as written, the exact rollback and the guards.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), MG = 'supabase/migrations/', NAME = '20261224150000_supplier_pay_review_window';
const M = R(MG + NAME + '.sql'), RB = R('supabase/rollbacks/' + NAME + '.rollback.sql'), L = R('tests/supplier-pay-review-window-live-rollback.sql');
const between = (s, k) => s.split('-- >>> ' + k + ' >>>\n')[1].split('-- <<< ' + k + ' <<<')[0];
assert.equal(between(L, 'body'), between(M, 'body'), 'live file body == migration body'); assert.equal(between(L, 'rollback'), between(RB, 'rollback'), 'live file rollback == rollback file');
assert.ok(/\nrollback;\s*$/.test(L) && !/^commit;/m.test(L), 'the live file ends in rollback');
const cut = (src, start, end) => { const i = src.lastIndexOf(start); assert.ok(i >= 0, start); return src.slice(i, src.indexOf(end, i) + end.length); };
const PAY = cut(R(MG + '20261217020000_supplier_pay_opening.sql'), 'create or replace function public.clinic_finance_supplier_pay', 'end $$;').replace('public.clinic_finance_supplier_pay', 'clinic_finance.supplier_pay_before_wht');
const WHT = R(MG + '20261220050000_supplier_pay_amount_wht.sql'), OPEN = R(MG + '20261217020000_supplier_pay_opening.sql');
const WRAP = cut(WHT, 'create function public.clinic_finance_supplier_pay', 'end $$;');
const OPF = ['supplier_opening_of', 'supplier_opening_reserved', 'supplier_opening_open'].map(n => cut(OPEN, 'create function clinic_finance.' + n, '$$;\n')).join('\n');
const LINES = ['supplier_open_lines', 'supplier_allocate'].map(n => cut(WHT, 'create function clinic_finance.' + n, '$$;\n')).join('\n');
const CMD = R('tests/fixtures/supplier-command-live.sql').replace('public.clinic_finance_supplier_command', 'clinic_finance.supplier_command_pre_opening');
const POST = R('tests/fixtures/finance-branch-scope-h3-functions-live.sql').split('\n-- ---\n').find(x => /FUNCTION clinic_finance\.post\(/.test(x));
const INBOX = cut(R(MG + '20261222180000_month_depreciation.sql'), 'create function public.clinic_review_inbox()', 'end $$;');
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0'), B1 = U(100), B2 = U(200);
const STAND = `create role anon; create role authenticated; create role service_role; create schema auth; create schema clinic_finance; create schema clinic_reception; set check_function_bodies = off;
  create table auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);
  create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid unique, email text, name text, role text, active boolean default true, test_branch uuid);
  create table public.admin_branches(admin_id uuid, branch_id uuid, primary key(admin_id, branch_id));
  insert into public.admins(id, user_id, name, role, test_branch) values ('${U(1)}','${U(901)}','مالك تجربة','super_admin',null),('${U(2)}','${U(902)}','مدير تجربة','financial_manager',null),('${U(3)}','${U(903)}','محاسب تجربة','accountant',null),
    ('${U(4)}','${U(904)}','موظف تجربة','reception','${B1}'),('${U(5)}','${U(905)}','محاسب الفرع التاني','accountant','${B2}');
  create function public.my_admin_id() returns uuid language sql stable as $$ select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  create function public.is_supervisor() returns boolean language sql stable as $$ select false $$;
  create function public.can_see_branch(uuid) returns boolean language sql stable as $$ select true $$;
  create function clinic_finance.branch_visible(p uuid) returns boolean language sql stable as $$ select coalesce((select test_branch is null or test_branch = p from public.admins where id = public.my_admin_id()), false) $$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable as $$ select exists(select 1 from public.admins where id = public.my_admin_id() and (role in ('super_admin','general_manager','financial_manager') or role = 'accountant' and p <> 'review')) $$;
  create function clinic_finance.require_access(p text) returns uuid language plpgsql stable as $$ begin if not clinic_finance.allowed(p) then raise exception 'غير مسموح' using errcode = '42501'; end if; return public.my_admin_id(); end $$;
  create function clinic_finance.lock_day() returns void language sql as $$ select $$;
  create table clinic_finance.accounts(code text primary key, name text, kind text); create table clinic_finance.account_config(code text, is_system boolean, is_postable boolean);
  create table clinic_finance.registers(id uuid primary key default gen_random_uuid(), name text, petty_limit numeric, created_by uuid, created_at timestamptz default now(), treasury_kind text, account_code text, assigned_to uuid, parent_register_id uuid, branch_id uuid);
  create table clinic_finance.shifts(id uuid primary key default gen_random_uuid(), register_id uuid, cashier_id uuid, token uuid default gen_random_uuid(), opened_at timestamptz default now(), closed_at timestamptz, status text default 'open', opening_book numeric default 0, counted numeric, close_event_no bigint);
  create table clinic_finance.entries(id uuid primary key default gen_random_uuid(), event_no bigserial, source text, source_id uuid, description text, shift_id uuid, created_by uuid, created_at timestamptz default now());
  create table clinic_finance.lines(entry_id uuid, account text, debit numeric, credit numeric);
  create function clinic_finance.is_cash_account(p text) returns boolean language sql stable as $$ select p = '1111' $$;
  create function clinic_finance.treasury_balance(p_register uuid) returns numeric language sql stable as $$ select coalesce(sum(l.debit-l.credit),0) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id join clinic_finance.shifts s on s.id=e.shift_id where s.register_id=p_register and clinic_finance.is_cash_account(l.account) $$;
  create function clinic_finance.check_shift(p uuid, p_own boolean default true) returns void language plpgsql as $$ begin if not exists(select 1 from clinic_finance.shifts where id = p and status = 'open') then raise exception 'اختر وردية مفتوحة تخصك'; end if; end $$;
  create function clinic_finance.register_direction(uuid, text) returns void language sql as $$ select $$;
  ${['pharmacy_drawer_ok', 'drawer_payout_ok', 'instapay_deposit_ok', 'float_refill_ok'].map(f => `create function clinic_finance.${f}(uuid,uuid,numeric) returns boolean language sql as $$ select false $$;`).join(' ')}
  ${['intermediate_pay_ok', 'platform_custody_pay_ok'].map(f => `create function clinic_finance.${f}(text,uuid,uuid,numeric) returns boolean language sql as $$ select false $$;`).join(' ')}
  create function clinic_finance.desk_payout_from_collection(uuid,uuid) returns boolean language sql as $$ select false $$;
  create table public.inventory_suppliers(id uuid primary key default gen_random_uuid(), name text, active boolean default true, tax_registration_no text);
  create table public.inventory_movements(id uuid, item_id uuid, location_id uuid, lot_id uuid, movement_type text, quantity_delta numeric, unit_cost numeric, unit_sale_price numeric, reference_type text, reference_id uuid);
  create table clinic_finance.requests(id uuid, kind text, status text, invoice_id uuid, amount numeric);
  create table clinic_finance.audit(actor uuid, action text, entity_id uuid, detail jsonb);
  create table clinic_finance.supplier_events(id uuid primary key default gen_random_uuid(), supplier_id uuid, movement_id uuid, amount numeric, description text, created_at timestamptz default now());
  create table clinic_finance.supplier_receipts(id uuid primary key default gen_random_uuid(), supplier_id uuid, reference text, invoice_date date, total numeric, created_at timestamptz default now());
  create table clinic_finance.supplier_actions(id uuid primary key default gen_random_uuid(), kind text, supplier_id uuid, movement_id uuid, refund_id uuid, quantity numeric, amount numeric, method text, shift_id uuid, reference text, note text, payload jsonb, created_by uuid, token uuid,
    created_at timestamptz default now(), status text default 'pending', reviewed_by uuid, reviewed_at timestamptz, review_note text, cost numeric);
  create table clinic_finance.supplier_payment_invoices(id uuid primary key default gen_random_uuid(), action_id uuid, event_id uuid, receipt_id uuid, opening_id uuid, amount numeric, created_by uuid);
  create table clinic_finance.supplier_cheques(action_id uuid, cheque_no text, bank_name text, due_date date, payee text, status text default 'open');
  create table clinic_finance.supplier_wht(action_id uuid, supplier_id uuid, kind text, rate numeric, paid numeric, base numeric, amount numeric, supplier_tax_no text, created_by uuid, notice_no text, issued_at timestamptz);
  create function clinic_finance.supplier_wht_amount(uuid) returns numeric language sql as $$ select 0::numeric $$;
  create function clinic_finance.supplier_balance(p_id uuid) returns numeric language sql stable as $$ select coalesce((select sum(amount) from clinic_finance.supplier_events where supplier_id=p_id),0)
    + coalesce((select sum(case when kind='supplier_refund' then amount else -amount end) from clinic_finance.supplier_actions where supplier_id=p_id and status='approved' and kind in ('supplier_payment','supplier_refund')),0) $$;
  create function clinic_finance.supplier_invoice_rows() returns table(id uuid, no text, supplier_id uuid, supplier text, reference text, invoice_date date, received_at timestamptz, total numeric, returns numeric, remaining numeric, paid numeric, reserved numeric) language sql stable as $$
    with pay as (select a.receipt_id rid, sum(a.amount) filter (where a.event_id is not null or x.status='approved') paid, sum(a.amount) filter (where x.status='pending') reserved from clinic_finance.supplier_payment_invoices a left join clinic_finance.supplier_actions x on x.id=a.action_id group by 1)
    select r.id, 'GRN', r.supplier_id, '', r.reference, r.invoice_date, r.created_at, r.total, 0::numeric, r.total-coalesce(pay.paid,0), coalesce(pay.paid,0), coalesce(pay.reserved,0) from clinic_finance.supplier_receipts r left join pay on pay.rid=r.id $$;
  create function clinic_finance.supplier_invoice_open(p uuid) returns numeric language sql stable as $$ select i.remaining-i.reserved from clinic_finance.supplier_invoice_rows() i where i.id=p $$;
  create function public.clinic_finance_supplier_command(p_action text, p_payload jsonb, p_token uuid) returns uuid language plpgsql security definer as $$ declare v uuid; begin
    if p_action='request' and p_payload->>'kind'='supplier_opening' then insert into clinic_finance.supplier_actions(kind,supplier_id,amount,reference,note,payload,created_by,token) values('supplier_opening',(p_payload->>'supplier_id')::uuid,(p_payload->>'amount')::numeric,'OB','x',p_payload,public.my_admin_id(),p_token) returning id into v; return v; end if;
    if p_action='review' and exists(select 1 from clinic_finance.supplier_actions where id=(p_payload->>'id')::uuid and kind='supplier_opening') then update clinic_finance.supplier_actions set status='approved' where id=(p_payload->>'id')::uuid returning id into v;
      insert into clinic_finance.supplier_events(supplier_id,amount,description) select supplier_id,amount,'رصيد افتتاحي' from clinic_finance.supplier_actions where id=v; return v; end if;
    return clinic_finance.supplier_command_pre_opening(p_action,p_payload,p_token); end $$;
  create table clinic_finance.depreciation_batches(id uuid, total numeric, created_at timestamptz, status text, branch_id uuid);
  create function clinic_finance.review_inbox_before_month_depreciation() returns jsonb language sql stable as $$ select jsonb_build_object('visible', public.my_admin_id() is not null, 'can_review', clinic_finance.allowed('review'), 'requests', '[]'::jsonb, 'counts', jsonb_build_object('total', 0),
    'open_shifts', case when clinic_finance.allowed('review') then (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'register', r.name) order by s.id), '[]') from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.status = 'open' and r.treasury_kind <> 'main') else '[]'::jsonb end) $$;
  create function clinic_finance.cash_limit(p_shift uuid) returns numeric language sql stable security definer as $$
 with reg as(select register_id from clinic_finance.shifts where id=p_shift),last_count as(select s.counted,s.close_event_no from clinic_finance.shifts s where s.register_id=(select register_id from reg) and s.closed_at is not null order by s.closed_at desc,s.id desc limit 1),book as(select coalesce(sum(l.debit-l.credit),0) v from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id join clinic_finance.shifts s on s.id=e.shift_id where s.register_id=(select register_id from reg) and clinic_finance.is_cash_account(l.account)),physical as(select c.counted+coalesce((select sum(l.debit-l.credit) from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id join clinic_finance.shifts s on s.id=e.shift_id where s.register_id=(select register_id from reg) and clinic_finance.is_cash_account(l.account) and e.event_no>c.close_event_no and s.closed_at is null),0) v from last_count c)
 select greatest(0,case when (select c.counted from last_count c)=0 then physical.v else least(book.v,coalesce(physical.v,book.v)) end) from book left join physical on true $$;
  ${OPF} ${LINES} ${PAY} ${WRAP} ${CMD}; ${POST}; ${INBOX}
  insert into clinic_finance.registers(id, name, treasury_kind, branch_id) values ('${U(10)}','الخزينة الرئيسية تجربة','main','${B1}'),('${U(11)}','درج تجربة','collection','${B1}');
  -- the main treasury: 1,000 in the book; the last count found 700, then 50 came in → 1,050 in the book, 750 to spend
  insert into clinic_finance.shifts(id, register_id, cashier_id, status, closed_at, counted, close_event_no) values ('${U(20)}','${U(10)}','${U(2)}','reviewed','2026-12-20 10:00+02',700,1);
  insert into clinic_finance.shifts(id, register_id, cashier_id) values ('${U(21)}','${U(10)}','${U(2)}'),('${U(22)}','${U(11)}','${U(4)}');
  insert into clinic_finance.entries(id, event_no, source, shift_id) values ('${U(31)}',1,'t','${U(20)}'),('${U(32)}',2,'t','${U(21)}'),('${U(33)}',3,'t','${U(22)}'); select setval('clinic_finance.entries_event_no_seq', 10);
  insert into clinic_finance.lines values ('${U(31)}','1111',1000,0),('${U(32)}','1111',50,0),('${U(33)}','1111',30,0);
  -- supplier 40: invoices 500 + 300 still open, but an old payment of 800 was never linked: balance 0. Supplier 41: 500 for one invoice of 500. Supplier 42: 600 / 600
  insert into public.inventory_suppliers(id, name) values ('${U(40)}','مورد تجربة'),('${U(41)}','مورد تاني تجربة'),('${U(42)}','مورد تالت تجربة');
  insert into clinic_finance.supplier_receipts(id, supplier_id, reference, invoice_date, total) values ('${U(50)}','${U(40)}','T-A','2026-11-01',500),('${U(51)}','${U(40)}','T-B','2026-11-02',300),('${U(52)}','${U(41)}','T-C','2026-11-03',500),('${U(53)}','${U(41)}','T-D','2026-11-04',400),('${U(54)}','${U(42)}','T-E','2026-11-04',2000);
  insert into clinic_finance.supplier_events(supplier_id, amount, description) values ('${U(40)}',800,'فواتير'),('${U(40)}',-800,'سداد قديم'),('${U(41)}',500,'فواتير'),('${U(42)}',2000,'فواتير');
  grant usage on schema clinic_finance to authenticated;`;
const SIGS = ['clinic_finance.supplier_pay_before_wht(text,jsonb)', 'clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', 'clinic_finance.post(text,uuid,text,uuid,text,text,numeric)', 'public.clinic_review_inbox()'];
let k = 5000;
(async () => {
  const fresh = async () => { const db = new PGlite(); await db.exec(STAND); return db; };
  const q = async (db, s, a) => (await db.query(s, a || [])).rows;
  const as = async (db, n, s, a) => { await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [U(900 + n)]); try { return Object.values((await q(db, s, a))[0])[0]; } catch (e) { return { error: e.message }; } finally { await db.query(`select set_config('request.jwt.claim.sub', '', false)`); } };
  const pay = (db, n, sup, p) => as(db, n, 'select public.clinic_finance_supplier_pay($1,$2::jsonb)', ['request', JSON.stringify({ supplier_id: sup, method: 'bank', reference: 'T-' + ++k, note: 'تجربة', token: U(k), ...p })]);
  const amount = (db, n, sup, a, o) => pay(db, n, sup, { mode: 'amount', amount: a, ...o });
  const review = (db, n, id) => as(db, n, 'select public.clinic_finance_supplier_command($1,$2::jsonb,gen_random_uuid())', ['review', JSON.stringify({ id, approve: true, note: 'تجربة' })]);
  const inbox = (db, n) => as(db, n, 'select public.clinic_review_inbox()');
  const defs = db => q(db, `select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p where p.oid = any($1::regprocedure[]::oid[]) order by 1`, [`{${SIGS.map(s => '"' + s + '"').join(',')}}`]);

  // ---------- before the migration: the bugs are there ----------
  { const db = await fresh();
    const r = await amount(db, 3, U(40), 500); assert.ok(r.id, 'before: a request on a supplier with balance 0 is accepted: ' + r.error);
    assert.equal((await review(db, 2, r.id)).error, 'السداد يتجاوز رصيد المورد', 'before: the approval refuses without a number');
    assert.equal((await inbox(db, 2)).main_shifts, undefined, 'before: the inbox knows nothing of the main treasury shift'); }

  const db = await fresh(), before = await defs(db), old = await inbox(db, 2); assert.equal(before.length, 4); await db.exec(M);
  // ---------- the request ----------
  let r = await amount(db, 3, U(40), 500);
  assert.match(r.error || '', /^السداد يتجاوز رصيد المورد: رصيد «مورد تجربة» عندنا 0\.00، والمطلوب 500\.00، ناقص 500\.00\. لو فيه فاتورة لسه مفتوحة/, 'balance 0 → refused with numbers');
  r = await pay(db, 3, U(40), { invoices: [{ id: U(50), amount: 200 }] }); assert.match(r.error || '', /عندنا 0\.00، والمطلوب 200\.00، ناقص 200\.00/, 'invoices picked by hand: refused too');
  r = await amount(db, 3, U(40), 500, { wht: { kind: 'supplies', tax_no: '123456789' } }); assert.match(r.error || '', /ناقص 500\.00/, 'with withholding too');
  assert.equal((await q(db, 'select count(*)::int n from clinic_finance.supplier_actions'))[0].n, 0, 'nothing saved');
  // two pending payments of one supplier (balance 500, open invoices 900)
  const p1 = await amount(db, 3, U(41), 300); assert.ok(p1.id, 'inside the balance: ' + p1.error);
  r = await amount(db, 3, U(41), 250); assert.match(r.error || '', /عندنا 500\.00، منه 300\.00 محجوز لطلبات سداد تانية مستنية الاعتماد، والمطلوب 250\.00، ناقص 50\.00/, 'the second counts what the first holds');
  const p2 = await amount(db, 3, U(41), 200); assert.ok(p2.id, 'exactly what is free passes: ' + p2.error);
  assert.ok((await amount(db, 3, U(42), 1234.5)).id, 'another supplier is not touched');
  // ---------- the approval ----------
  await db.exec(`insert into clinic_finance.supplier_events(supplier_id, amount, description) values ('${U(41)}', -250, 'x')`);
  assert.equal((await review(db, 2, p1.id)).error, 'السداد يتجاوز رصيد المورد: رصيد «مورد تاني تجربة» عندنا 250.00، والمطلوب 300.00، ناقص 50.00.', 'approval refusal: three numbers');
  assert.equal(await review(db, 2, p2.id), p2.id, 'a covered one is approved: only the balance counts at approval, not the other pending ones');
  // ---------- cash ----------
  const cash = (n, sh, a) => as(db, n, `select clinic_finance.post('deposit', gen_random_uuid(), 'x', $1::uuid, '1112', '1111', $2::numeric)`, [sh, a]), OLD = 'الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا';
  assert.equal((await cash(2, U(21), 2000)).error, 'الكاش المتاح لا يكفي للصرف: المتاح في «الخزينة الرئيسية تجربة» 750.00، والمطلوب 2,000.00، ناقص 1,250.00. الرصيد الدفتري 1,050.00، بس المتاح محسوب من آخر جرد يوم 20/12/2026.', 'both figures and the count date');
  assert.match((await cash(3, U(21), 800)).error, /750\.00/, 'the finance view reads the main treasury figure');
  assert.equal((await cash(2, U(22), 100)).error, 'الكاش المتاح لا يكفي للصرف: المتاح في «درج تجربة» 30.00، والمطلوب 100.00، ناقص 70.00.', 'a reviewer, a drawer: no count, no book sentence');
  assert.equal((await cash(4, U(22), 100)).error, OLD, 'the cashier: no figure'); assert.equal((await cash(4, U(21), 2000)).error, OLD); assert.equal((await cash(3, U(22), 100)).error, OLD, 'an accountant without review: no drawer figure');
  assert.equal(typeof (await cash(2, U(21), 750)), 'string', 'exactly what is available passes'); await db.exec(`delete from clinic_finance.lines where credit = 750; delete from clinic_finance.entries where source = 'deposit'`);
  // ---------- the inbox ----------
  let v = await inbox(db, 2); const { main_shifts, ...rest } = v; assert.deepEqual(rest, old, 'every old key, open_shifts included, is as it was');
  assert.equal(main_shifts.length, 1); const m = main_shifts[0]; assert.deepEqual([m.id, m.register, m.cashier, m.available, m.book, new Date(m.counted_at).toISOString()], [U(21), 'الخزينة الرئيسية تجربة', 'مدير تجربة', 750, 1050, '2026-12-20T08:00:00.000Z']);
  assert.equal((await inbox(db, 3)).main_shifts[0].available, 750, 'the finance view');
  for (const n of [4, 5]) assert.deepEqual((await inbox(db, n)).main_shifts, [{ id: U(21) }], 'no finance view, or another branch: open, without a figure');
  await db.exec(`update clinic_finance.shifts set status='submitted', closed_at=now(), counted=750, close_event_no=99 where id='${U(21)}'`); assert.deepEqual((await inbox(db, 2)).main_shifts, [], 'closed → not listed');
  // ---------- rights, second run, rollback ----------
  assert.deepEqual((await defs(db)).map(x => x.a), before.map(x => x.a), 'rights of the four functions unchanged');
  assert.equal((await q(db, `select relrowsecurity r from pg_class where oid = 'clinic_finance.supplier_review_saved_defs'::regclass`))[0].r, true);
  await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(RB); assert.deepEqual(await defs(db), before, 'rollback: byte for byte'); await assert.rejects(db.exec(RB), /مش متطبّق/); await db.exec('rollback');
  await db.exec(M); await db.exec((await q(db, `select replace(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure), 'month_depreciation wrapper', 'newer') d`))[0].d);
  await assert.rejects(db.exec(RB), /اتغيّرت بعد الملف ده/, 'a newer body stops the rollback'); await db.exec('rollback');
  // an anchor that is not there exactly once stops everything
  { const d2 = await fresh(); await d2.exec((await q(d2, `select replace(pg_get_functiondef('${SIGS[1]}'::regprocedure), 'السداد يتجاوز رصيد المورد', 'نص تاني') d`))[0].d);
    await assert.rejects(d2.exec(M), /نقطة التعديل في clinic_finance\.supplier_command_pre_opening\(text,jsonb,uuid\) لقيتها 0 مرة/); await d2.exec('rollback'); assert.equal((await q(d2, `select to_regclass('clinic_finance.supplier_review_saved_defs') x`))[0].x, null); }
  // the live dry-run file, as written
  { const d3 = await fresh(), rows = (await d3.exec(L)).find(x => x.fields.some(f => f.name === 'chk')).rows; for (const x of rows) assert.equal(x.ok, true, x.chk + ' — ' + x.detail); assert.equal(rows.length, 17);
    assert.equal((await q(d3, `select to_regclass('clinic_finance.supplier_review_saved_defs') x`))[0].x, null, 'nothing is kept'); }
  console.log('PASS supplier-pay-review-window-sql: request above the balance refused with numbers (amount, picked invoices, withholding), two pending payments, approval and cash refusals with numbers by permission, main_shifts beside unchanged keys, live file 16/16, exact rollback, guards');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
