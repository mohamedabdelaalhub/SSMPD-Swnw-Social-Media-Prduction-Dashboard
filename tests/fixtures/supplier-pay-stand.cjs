// The small stand-ins with the REAL bodies of the supplier payment functions (request wrapper, supplier_command, post, the inbox) as they were just before
// 20261224150000. LIVE_NOT_NULL: the NOT NULLs the live tables have (test copy of the live schema, 2026-12-24), so an insert the live
// server would refuse is refused here too (branch_id is left out: live triggers stamp it). Used by tests/supplier-pay-review-window-sql.cjs and tests/supplier-pay-earlier-requests-sql.cjs. Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const R = f => fs.readFileSync(path.join(__dirname, '../..', f), 'utf8'), MG = 'supabase/migrations/';
const LIVE_NOT_NULL = {
  'public.admins': 'email role active', 'public.admin_branches': 'admin_id branch_id', 'public.inventory_suppliers': 'name active tax_registration_no', 'public.inventory_movements': 'item_id movement_type quantity_delta',
  'clinic_finance.accounts': 'code name kind', 'clinic_finance.account_config': 'code is_system is_postable', 'clinic_finance.registers': 'name petty_limit created_by treasury_kind',
  'clinic_finance.shifts': 'register_id cashier_id token status opening_book', 'clinic_finance.entries': 'source source_id description created_by event_no', 'clinic_finance.lines': 'entry_id account debit credit',
  'clinic_finance.requests': 'kind amount status', 'clinic_finance.audit': 'actor action detail', 'clinic_finance.supplier_events': 'supplier_id amount description created_at',
  'clinic_finance.supplier_receipts': 'supplier_id order_id reference payload created_by token created_at', 'clinic_finance.supplier_actions': 'kind amount cost reference note payload created_by token created_at status',
  'clinic_finance.supplier_payment_invoices': 'amount created_by', 'clinic_finance.supplier_cheques': 'action_id cheque_no bank_name due_date payee status', 'clinic_finance.supplier_wht': 'action_id supplier_id kind rate paid base amount supplier_tax_no created_by' };
const NOT_NULL = Object.entries(LIVE_NOT_NULL).map(([t, c]) => `alter table ${t} ${c.split(' ').map(x => `alter column ${x} set not null`).join(', ')};`).join('\n  ');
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
  insert into public.admins(id, user_id, email, name, role, test_branch) values ('${U(1)}','${U(901)}','u1@invalid.test','مالك تجربة','super_admin',null),('${U(2)}','${U(902)}','u2@invalid.test','مدير تجربة','financial_manager',null),('${U(3)}','${U(903)}','u3@invalid.test','محاسب تجربة','accountant',null),
    ('${U(4)}','${U(904)}','u4@invalid.test','موظف تجربة','reception','${B1}'),('${U(5)}','${U(905)}','u5@invalid.test','محاسب الفرع التاني','accountant','${B2}');
  create function public.my_admin_id() returns uuid language sql stable as $$ select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  create function public.is_supervisor() returns boolean language sql stable as $$ select false $$;
  create function public.can_see_branch(uuid) returns boolean language sql stable as $$ select true $$;
  create function clinic_finance.branch_visible(p uuid) returns boolean language sql stable as $$ select coalesce((select test_branch is null or test_branch = p from public.admins where id = public.my_admin_id()), false) $$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable as $$ select exists(select 1 from public.admins where id = public.my_admin_id() and (role in ('super_admin','general_manager','financial_manager') or role = 'accountant' and p <> 'review')) $$;
  create function clinic_finance.require_access(p text) returns uuid language plpgsql stable as $$ begin if not clinic_finance.allowed(p) then raise exception 'غير مسموح' using errcode = '42501'; end if; return public.my_admin_id(); end $$;
  create function clinic_finance.lock_day() returns void language sql as $$ select $$;
  create table clinic_finance.accounts(code text primary key, name text, kind text); create table clinic_finance.account_config(code text, is_system boolean, is_postable boolean);
  create table clinic_finance.registers(id uuid primary key default gen_random_uuid(), name text, petty_limit numeric, created_by uuid, created_at timestamptz default now(), treasury_kind text, account_code text, assigned_to uuid, parent_register_id uuid, branch_id uuid);
  create table clinic_finance.shifts(id uuid primary key default gen_random_uuid(), register_id uuid, cashier_id uuid, token uuid, opened_at timestamptz default now(), closed_at timestamptz, status text default 'open', opening_book numeric, counted numeric, close_event_no bigint);
  create table clinic_finance.entries(id uuid primary key default gen_random_uuid(), event_no bigserial, source text, source_id uuid, description text, shift_id uuid, created_by uuid, created_at timestamptz default now());
  create table clinic_finance.lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
  create function clinic_finance.is_cash_account(p text) returns boolean language sql stable as $$ select p = '1111' $$;
  create function clinic_finance.treasury_balance(p_register uuid) returns numeric language sql stable as $$ select coalesce(sum(l.debit-l.credit),0) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id join clinic_finance.shifts s on s.id=e.shift_id where s.register_id=p_register and clinic_finance.is_cash_account(l.account) $$;
  create function clinic_finance.check_shift(p uuid, p_own boolean default true) returns void language plpgsql as $$ begin if not exists(select 1 from clinic_finance.shifts where id = p and status = 'open') then raise exception 'اختر وردية مفتوحة تخصك'; end if; end $$;
  create function clinic_finance.register_direction(uuid, text) returns void language sql as $$ select $$;
  ${['pharmacy_drawer_ok', 'drawer_payout_ok', 'instapay_deposit_ok', 'float_refill_ok'].map(f => `create function clinic_finance.${f}(uuid,uuid,numeric) returns boolean language sql as $$ select false $$;`).join(' ')}
  ${['intermediate_pay_ok', 'platform_custody_pay_ok'].map(f => `create function clinic_finance.${f}(text,uuid,uuid,numeric) returns boolean language sql as $$ select false $$;`).join(' ')}
  create function clinic_finance.desk_payout_from_collection(uuid,uuid) returns boolean language sql as $$ select false $$;
  create table public.inventory_suppliers(id uuid primary key default gen_random_uuid(), name text, active boolean default true, tax_registration_no text default '');
  create table public.inventory_movements(id uuid, item_id uuid, location_id uuid, lot_id uuid, movement_type text, quantity_delta numeric, unit_cost numeric, unit_sale_price numeric, reference_type text, reference_id uuid);
  create table clinic_finance.requests(id uuid, kind text, status text, invoice_id uuid, amount numeric);
  create table clinic_finance.audit(actor uuid, action text, entity_id uuid, detail jsonb default '{}');
  create table clinic_finance.supplier_events(id uuid primary key default gen_random_uuid(), supplier_id uuid, movement_id uuid, amount numeric, description text, created_at timestamptz default now());
  create table clinic_finance.supplier_receipts(id uuid primary key default gen_random_uuid(), supplier_id uuid, reference text, invoice_date date, total numeric, order_id uuid, payload jsonb, created_by uuid, token uuid, created_at timestamptz default now());
  create table clinic_finance.supplier_actions(id uuid primary key default gen_random_uuid(), kind text, supplier_id uuid, movement_id uuid, refund_id uuid, quantity numeric, amount numeric default 0, method text, shift_id uuid, reference text, note text, payload jsonb, created_by uuid, token uuid,
    created_at timestamptz default now(), status text default 'pending', reviewed_by uuid, reviewed_at timestamptz, review_note text, cost numeric default 0);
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
  ${NOT_NULL}
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, branch_id) values ('${U(10)}','الخزينة الرئيسية تجربة',0,'${U(1)}','main','${B1}'),('${U(11)}','درج تجربة',0,'${U(1)}','collection','${B1}');
  -- the main treasury: 1,000 in the book; the last count found 700, then 50 came in → 1,050 in the book, 750 to spend
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book, status, closed_at, counted, close_event_no) values ('${U(20)}','${U(10)}','${U(2)}',gen_random_uuid(),0,'reviewed','2026-12-20 10:00+02',700,1);
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book) values ('${U(21)}','${U(10)}','${U(2)}',gen_random_uuid(),0),('${U(22)}','${U(11)}','${U(4)}',gen_random_uuid(),0);
  insert into clinic_finance.entries(id, event_no, source, source_id, description, created_by, shift_id) values ('${U(31)}',1,'t',gen_random_uuid(),'x','${U(2)}','${U(20)}'),('${U(32)}',2,'t',gen_random_uuid(),'x','${U(2)}','${U(21)}'),('${U(33)}',3,'t',gen_random_uuid(),'x','${U(2)}','${U(22)}'); select setval('clinic_finance.entries_event_no_seq', 10);
  insert into clinic_finance.lines values ('${U(31)}','1111',1000,0),('${U(32)}','1111',50,0),('${U(33)}','1111',30,0);
  -- supplier 40: invoices 500 + 300 still open, but an old payment of 800 was never linked: balance 0. Supplier 41: 500 for one invoice of 500. Supplier 42: 600 / 600
  insert into public.inventory_suppliers(id, name) values ('${U(40)}','مورد تجربة'),('${U(41)}','مورد تاني تجربة'),('${U(42)}','مورد تالت تجربة');
  insert into clinic_finance.supplier_receipts(id, supplier_id, reference, invoice_date, total, order_id, payload, created_by, token) values ('${U(50)}','${U(40)}','T-A','2026-11-01',500,gen_random_uuid(),'{}','${U(3)}',gen_random_uuid()),('${U(51)}','${U(40)}','T-B','2026-11-02',300,gen_random_uuid(),'{}','${U(3)}',gen_random_uuid()),('${U(52)}','${U(41)}','T-C','2026-11-03',500,gen_random_uuid(),'{}','${U(3)}',gen_random_uuid()),('${U(53)}','${U(41)}','T-D','2026-11-04',400,gen_random_uuid(),'{}','${U(3)}',gen_random_uuid()),('${U(54)}','${U(42)}','T-E','2026-11-04',2000,gen_random_uuid(),'{}','${U(3)}',gen_random_uuid());
  insert into clinic_finance.supplier_events(supplier_id, amount, description) values ('${U(40)}',800,'فواتير'),('${U(40)}',-800,'سداد قديم'),('${U(41)}',500,'فواتير'),('${U(42)}',2000,'فواتير');
  grant usage on schema clinic_finance to authenticated;`;
module.exports = { STAND, U };
