// ci:fast
// «تسوية استرداد اتدفع خلاص» + «الأتعاب على مين؟» + the doctor's debts (20261207850000, PGlite, check_function_bodies on): the REAL migration
// and rollback over stand-ins of the live pieces (requests + the credit-note branch of financial_review_operation with the real fee line,
// clinic_reception.post with the real 1194 offset rule, cash_line_guard with its real anchor, desk payouts, doctor_balance).
//   - quote: the three timings (same open shift / another shift the same day / another day), both fee policies (center: fee kept, loss 600;
//     doctor: 225 reversed, 25 cancelled, debt 200, loss 375);
//   - file: reason required, customer service refused, closed drawer refused, idempotent per token; it is a pending «إشعار دائن»;
//   - approval: maker ≠ checker; FM approves → credit note + money out (pocket → 2135 custody, InstaPay → 1112, drawer → 1111 on the
//     open receive-only drawer through ONE exemption) + debt 1194 tagged with the case + reason; booked today; a drawer whose shift closed
//     before the approval is refused and nothing changes;
//   - «المركز يتحمّل»: no fee reversal at all;
//   - doctor_debts: the refund debt, the next fee 140 nets it (log «140 من RX-350 · فاضل 60»), the next 225 clears it; a void after the
//     payout (RX-189) shows as «إلغاء بعد الصرف» once;
//   - custody: the accountant pays Shorouk back from the main treasury; nobody repays himself;
//   - grants, re-apply refused, rollback (refused while approved; else back to the saved bodies), the live test's DO blocks compile.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const MIG = fs.readFileSync('supabase/migrations/20261207850000_refund_settlement.sql', 'utf8');
const RB = fs.readFileSync('supabase/rollbacks/20261207850000_refund_settlement.rollback.sql', 'utf8');
const LIVE = fs.readFileSync('tests/refund-settlement-live-rollback.sql', 'utf8');
const U = n => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');
const WS = U(1), REC = U(101), SHO = U(102), FM = U(103), ACC = U(104), CS = U(105);
const P1 = U(201), P2 = U(202), PAT = U(301);
const STUBS = `
create role authenticated; create role anon; create role service_role;
create schema auth; create schema clinic_reception; create schema clinic_finance;
set check_function_bodies = on;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
grant usage on schema auth, clinic_reception, clinic_finance to authenticated, anon;
grant execute on function auth.uid() to authenticated;
create table public.admins(id uuid primary key, user_id uuid, role text, active boolean default true, name text, created_at timestamptz default now());
create table public.admin_extra_roles(admin_id uuid, role text);
create function public.my_admin_id() returns uuid language sql stable security definer set search_path = pg_catalog, public as $$ select id from public.admins where user_id = auth.uid() and active $$;
create function public.has_role(p text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.admins a where a.user_id = auth.uid() and a.active and (a.role = p or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = p))) $$;
create function public.money_scope() returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.my_admin_id() is null then 'none' when public.has_role('financial_manager') or public.has_role('accountant') or public.has_role('super_admin') then 'all'
              when public.has_role('reception') then 'reception' else 'none' end $$;
create table clinic_reception.workspaces(id uuid primary key, mode text);
create table clinic_reception.providers(id uuid primary key, workspace_id uuid, name text, doctor_key text);
create table clinic_reception.patients(id uuid primary key, workspace_id uuid, name text, file_no text, phone text default '');
create table clinic_reception.registers(id uuid primary key, workspace_id uuid, name text);
create table clinic_reception.shifts(id uuid primary key, workspace_id uuid, register_id uuid, cashier_id uuid, status text, opened_at timestamptz, closed_at timestamptz, finance_shift_id uuid);
create table clinic_reception.orders(id uuid primary key, provider_id uuid, doctor_fee numeric, snapshot jsonb);
create table clinic_reception.invoices(id uuid primary key, workspace_id uuid, patient_id uuid, order_id uuid, kind text, amount numeric, description text,
  created_at timestamptz, invoice_no bigint, credit_amount numeric default 0, payer_amount numeric default 0);
create table clinic_reception.payments(id uuid primary key, workspace_id uuid, patient_id uuid, method text, shift_id uuid, amount numeric, created_at timestamptz);
create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(), invoice_id uuid, payment_id uuid, source text default 'payment', amount numeric);
create table clinic_reception.claims(invoice_id uuid, amount numeric);
create table clinic_reception.requests(id uuid primary key default gen_random_uuid(), workspace_id uuid, kind text, subject_id uuid, amount numeric, payload jsonb not null,
  reason text not null, evidence text not null, status text not null default 'pending' check (status in ('pending','approved','rejected')), created_by uuid not null,
  reviewed_by uuid, created_at timestamptz default now(), review_note text);
create table clinic_reception.journal(id uuid primary key default gen_random_uuid(), workspace_id uuid, source text, source_id uuid, description text, dimensions jsonb default '{}',
  actor_id uuid, created_at timestamptz default clock_timestamp(), finance_entry_id uuid, unique(workspace_id, source, source_id));
create table clinic_reception.journal_lines(entry_id uuid, account text, debit numeric, credit numeric);
create table clinic_reception.audit(workspace_id uuid, actor_id uuid, action text, entity_id uuid, detail jsonb);
create table clinic_finance.accounts(code text primary key, name text, kind text);
insert into clinic_finance.accounts values ('2135','مستحقات العاملين','liability'), ('1194','مبالغ مستحقة من الأطباء','asset'), ('2150','أرصدة دائنة للمرضى','liability');
create table clinic_finance.registers(id uuid primary key, name text, treasury_kind text);
create table clinic_finance.shifts(id uuid primary key, register_id uuid, cashier_id uuid, status text, ended_at timestamptz, receive_only boolean);
create table clinic_finance.entries(id uuid primary key default gen_random_uuid(), source text, source_id uuid, description text, shift_id uuid, created_by uuid);
create table clinic_finance.lines(entry_id uuid, account text, debit numeric, credit numeric);
create table clinic_finance.doctor_payouts(id uuid primary key, doctor_key text, status text, gross numeric);
create table clinic_finance.desk_payout_rx(payout_id uuid, rx_invoice_id uuid, doctor_key text, fee numeric);
create function clinic_reception.cairo_day(t timestamptz) returns date language sql immutable as $$ select (t at time zone 'Africa/Cairo')::date $$;
create function clinic_reception.admin_name(p uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$ select coalesce((select name from public.admins where id = p), 'موظف') $$;
create function clinic_reception.access(p_workspace uuid, p_action text) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
  begin if not public.has_role('reception') then raise exception 'مش مسموح'; end if; return public.my_admin_id(); end $$;
create function clinic_reception.correction_staff() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('accountant') or public.has_role('financial_manager') or public.has_role('super_admin')) $$;
create function clinic_finance.allowed(p text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.has_role('financial_manager') or public.has_role('super_admin') $$;
create function clinic_reception.account(p text) returns text language sql immutable as $$ select p $$;
create function clinic_reception.balance(p_workspace uuid, p_account text, p_dimension text default null, p_value text default null) returns numeric
  language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(l.debit - l.credit), 0) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id
   where j.workspace_id = p_workspace and l.account = p_account and (p_dimension is null or j.dimensions->>p_dimension = p_value) $$;
create function clinic_reception.due(p uuid) returns numeric language sql stable as $$
  select i.amount - i.credit_amount - coalesce((select sum(amount) from clinic_reception.allocations where invoice_id = i.id), 0) from clinic_reception.invoices i where i.id = p $$;
create function clinic_reception.doctor_reduction(p_invoice uuid, p_fee numeric, p_amount numeric) returns numeric language sql stable as $$
  select least(p_fee, round(p_fee * p_amount / (select amount from clinic_reception.invoices where id = p_invoice), 2)) $$;
create function clinic_reception.check_money_reference(p_workspace uuid, p_method text, p_reference text, p_direction text, p_exclude uuid default null) returns void
  language plpgsql stable as $$ begin if p_reference = 'DUP' then raise exception 'مرجع العملية مستخدم بالفعل'; end if; end $$;
create function clinic_finance.lock_day() returns void language sql as $$ select $$;
create function clinic_finance.cash_limit(p uuid) returns numeric language sql stable as $$ select 10000::numeric $$;
create function clinic_finance.doctor_balance(p_key text) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
                    join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid where p.doctor_key = p_key and l.account in ('2120', '1194')), 0)
       - coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key = p_key and status = 'approved'), 0) $$;
create function clinic_finance.cash_line_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$declare e clinic_finance.entries%rowtype;begin
 select * into e from clinic_finance.entries where id=new.entry_id;
 if new.account='1111' and new.credit>0 and coalesce((select receive_only from clinic_finance.shifts where id=e.shift_id),false) and e.source<>'treasury_transfer_out' then raise exception 'الصرف من الخزينة الرئيسية فقط';end if;
 return new;
end $$;
create trigger treasury_cash_line before insert on clinic_finance.lines for each row execute function clinic_finance.cash_line_guard();
create function clinic_finance.post(p_source text, p_source_id uuid, p_description text, p_shift uuid, p_debit text, p_credit text, p_amount numeric) returns uuid
  language plpgsql security definer set search_path = pg_catalog, public as $$ declare v uuid; begin
  if p_credit = '1111' and not exists (select 1 from clinic_finance.shifts where id = p_shift and status = 'open') then raise exception 'اختر وردية مفتوحة'; end if;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values (p_source, p_source_id, p_description, p_shift, public.my_admin_id()) returning id into v;
  insert into clinic_finance.lines values (v, p_debit, p_amount, 0), (v, p_credit, 0, p_amount); return v; end $$;
-- clinic_reception.post: the journal row + the REAL offset rule (a new doctor_fee / referral_fee nets an existing 1194 debt)
create function clinic_reception.post(p_workspace uuid, p_source text, p_id uuid, p_description text, p_debit text, p_credit text, p_amount numeric, p_dimensions jsonb default '{}')
  returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$ declare v uuid; debt numeric; adj numeric; begin
  if p_amount = 0 then return null; end if;
  if p_credit = '2120' then debt := clinic_reception.balance(p_workspace, '1194', 'provider_id', p_dimensions->>'provider_id'); end if;
  insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions, actor_id) values (p_workspace, p_source, p_id, p_description, p_dimensions, public.my_admin_id()) returning id into v;
  insert into clinic_reception.journal_lines values (v, p_debit, p_amount, 0), (v, p_credit, 0, p_amount);
  if p_credit = '2120' and p_source in ('doctor_fee', 'referral_fee') then adj := least(p_amount, greatest(debt, 0));
    if adj > 0 then perform clinic_reception.post(p_workspace, 'doctor_receivable_offset', p_id, 'تسوية المبلغ المدين من أتعاب جديدة مستحقة', '2120', '1194', adj, p_dimensions); end if; end if;
  return v; end $$;
-- the credit-note branch of the live financial_review_operation, with its REAL fee line
create function clinic_reception.financial_review_operation(p_workspace uuid,p_payload jsonb,p_me uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare r clinic_reception.requests%rowtype;i clinic_reception.invoices%rowtype;o clinic_reception.orders%rowtype;fee numeric;v_amount numeric;due numeric;value numeric;dims jsonb;begin
 select * into r from clinic_reception.requests where id=(p_payload->>'id')::uuid and workspace_id=p_workspace for update;
 if r.created_by=p_me or r.status<>'pending' or length(trim(coalesce(p_payload->>'note','')))<3 then raise exception 'الطلب يحتاج مراجعًا آخر غير اللي قدّمه، وسبب القرار';end if;
 if not (p_payload->>'approve')::boolean then update clinic_reception.requests set status='rejected',reviewed_by=p_me,review_note=p_payload->>'note' where id=r.id;return jsonb_build_object('id',r.id);end if;
 v_amount:=r.amount;
 if r.kind='credit_note' then
  select * into i from clinic_reception.invoices where id=r.subject_id;dims:=jsonb_build_object('patient_id',i.patient_id,'invoice_id',i.id,'request_id',r.id);due:=clinic_reception.due(i.id);value:=least(due,v_amount);
  if value>0 then perform clinic_reception.post(p_workspace,'credit_note_ar',r.id,'إشعار دائن للمريض','4192','1122',value,dims);update clinic_reception.invoices set credit_amount=credit_amount+value where id=i.id;end if;
  if v_amount>value then perform clinic_reception.post(p_workspace,'credit_note_credit',r.id,'رصيد إشعار دائن للمريض','4192','2150',v_amount-value,dims);end if;
  select * into o from clinic_reception.orders where id=i.order_id;fee:=case when r.kind='credit_note' and coalesce(r.payload->>'scope','service')='materials' then 0 else clinic_reception.doctor_reduction(i.id,o.doctor_fee,v_amount) end;
  if fee>0 then perform clinic_reception.post(p_workspace,'doctor_credit_note',r.id,'تسوية أتعاب الإشعار الدائن','2120','5111',fee,dims||jsonb_build_object('provider_id',o.provider_id));end if;
 end if;
 update clinic_reception.requests set status='approved',reviewed_by=p_me,review_note=p_payload->>'note' where id=r.id;return jsonb_build_object('id',r.id);
end $$;
create function clinic_reception.review_operation(p_workspace uuid, p_payload jsonb, p_me uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
  begin if not clinic_finance.allowed('review') then raise exception 'القرار ده للمدير المالي أو الإدارة بس'; end if;
  return clinic_reception.financial_review_operation(p_workspace, p_payload, p_me); end $$;
`;
const SEED = `
insert into clinic_reception.workspaces values ('${WS}', 'live');
insert into public.admins(id, user_id, role, name) values ('${U(11)}', '${REC}', 'reception', 'منار'), ('${U(12)}', '${SHO}', 'reception', 'شروق'),
  ('${U(13)}', '${FM}', 'financial_manager', 'مدير مالي'), ('${U(14)}', '${ACC}', 'accountant', 'مريم'), ('${U(15)}', '${CS}', 'customer_service', 'خدمة عملاء');
insert into clinic_reception.providers values ('${P1}', '${WS}', 'د. منى حسن (اسم وهمي)', 'EMP-46'), ('${P2}', '${WS}', 'د. دينا (اسم وهمي)', 'EMP-000046');
insert into clinic_reception.patients values ('${PAT}', '${WS}', 'مريض تجريبي', 'F-1', '0100');
insert into clinic_reception.registers values ('${U(401)}', '${WS}', 'خزينة الاستقبال');
insert into clinic_finance.registers values ('${U(501)}', 'خزينة الاستقبال', 'collection'), ('${U(502)}', 'الخزينة الرئيسية', 'main');
insert into clinic_finance.shifts values ('${U(511)}', '${U(501)}', '${U(12)}', 'open', null, true), ('${U(512)}', '${U(502)}', '${U(13)}', 'open', null, false), ('${U(513)}', '${U(501)}', '${U(11)}', 'open', null, true);
-- Zeina's closed shift (5 Dec), Shorouk's open shift (today), Manar's open shift (today)
insert into clinic_reception.shifts values ('${U(601)}', '${WS}', '${U(401)}', '${U(11)}', 'reviewed', '2026-12-05T10:00Z', '2026-12-05T20:00Z', null),
  ('${U(602)}', '${WS}', '${U(401)}', '${U(12)}', 'open', '2026-12-07T08:00Z', null, '${U(511)}'),
  ('${U(603)}', '${WS}', '${U(401)}', '${U(11)}', 'open', '2026-12-07T08:30Z', null, '${U(513)}');
`;
// a case: invoice + order (fee) + receipt + the fee accrual
const kase = (n, no, amount, fee, prov, at, method, shift) => `
insert into clinic_reception.orders values ('${U(700 + n)}', '${prov}', ${fee}, '{"name":"كشف الاستشاري"}');
insert into clinic_reception.invoices(id, workspace_id, patient_id, order_id, kind, amount, description, created_at, invoice_no) values ('${U(800 + n)}', '${WS}', '${PAT}', '${U(700 + n)}', 'service', ${amount}, 'كشف', ${at}, ${no});
insert into clinic_reception.payments values ('${U(900 + n)}', '${WS}', '${PAT}', '${method}', ${shift ? `'${shift}'` : 'null'}, ${amount}, ${at});
insert into clinic_reception.allocations(invoice_id, payment_id, amount) values ('${U(800 + n)}', '${U(900 + n)}', ${amount});
select clinic_reception.post('${WS}', 'doctor_fee', '${U(700 + n)}', 'أتعاب', '5111', '2120', ${fee}, jsonb_build_object('provider_id', '${prov}', 'invoice_id', '${U(800 + n)}'));`;
(async () => {
  const db = new PGlite(), q = (s, p) => db.query(s, p || []);
  const as = async (uid, sql, params) => {
    await db.exec(`reset role; select set_config('request.jwt.claim.sub', '${uid || ''}', false); set role authenticated;`);
    try { return (await q(sql, params)).rows; } finally { await db.exec('reset role'); }
  };
  const rs = (uid, action, payload, token) => as(uid, 'select public.clinic_reception_refund_settlement($1, $2, $3::jsonb, $4) v', [WS, action, JSON.stringify(payload || {}), token || null]).then(r => r[0].v);
  const review = async (uid, id, approve, note) => {
    await db.exec(`select set_config('request.jwt.claim.sub', '${uid}', false)`);
    return (await q('select clinic_reception.review_operation($1, $2::jsonb, (select id from public.admins where user_id = $3)) v', [WS, JSON.stringify({ id, approve, note: note || 'مراجعة تجربة' }), uid])).rows[0].v;
  };
  const refused = async (p, re, msg) => { let e = null; try { await p; } catch (x) { e = x; } assert.ok(e, 'refused: ' + msg); if (re) assert.match(e.message + ' ' + (e.hint || ''), re, msg); };
  const lines = async (source, sid) => (await q(`select l.account, l.debit::float d, l.credit::float c from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
    where j.source = $1 and j.source_id = $2 order by l.debit desc`, [source, sid])).rows;
  await db.exec(STUBS); await db.exec(SEED);
  await db.exec(kase(3, 303, 600, 225, P1, "'2026-12-05T17:40Z'", 'instapay', U(601)));     // RX-303, 5 Dec, Zeina's shift (closed)
  await db.exec(kase(4, 304, 400, 150, P1, "'2026-12-07T10:00Z'", 'cash', U(602)));   // RX-304, today, Shorouk's open shift
  await db.exec(kase(5, 305, 300, 100, P1, "'2026-12-07T10:00Z'", 'cash', U(603)));   // RX-305, today, Manar's open shift
  // the doctor took 200 of RX-303's 225 (approved desk payout)
  await db.exec(`insert into clinic_finance.doctor_payouts values ('${U(1001)}', 'EMP-46', 'approved', 200); insert into clinic_finance.desk_payout_rx values ('${U(1001)}', '${U(803)}', 'EMP-46', 200);`);
  const guardBefore = (await q(`select md5(pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure)) a, md5(pg_get_functiondef('clinic_reception.financial_review_operation(uuid,jsonb,uuid)'::regprocedure)) b`)).rows[0];

  await db.exec(MIG); await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');

  // ---- quote: three timings + both fee policies
  let v = await rs(REC, 'quote', { invoice_id: U(803), amount: 600, fee_policy: 'doctor', channel: 'pocket', paid_by: U(12), paid_at: new Date().toISOString() });
  assert.deepEqual([v.reference, v.timing, +v.fee, +v.fee_reversed, +v.paid_out, +v.debt, +v.fee_cancelled, +v.center_loss, v.origin.owner, v.origin.open],
    ['RX-303', 'other_day', 225, 225, 200, 200, 25, 375, 'منار', false], 'RX-303 refunded another day: 225 reversed, debt 200, 25 cancelled, loss 375');
  assert.deepEqual([+v.fee_if_center.loss, +v.fee_if_center.still_due, +v.fee_if_doctor.debt], [600, 25, 200], 'center: loss 600, the 25 still due to him');
  v = await rs(REC, 'quote', { invoice_id: U(804), amount: 400, channel: 'shift', shift_id: U(602), paid_by: U(12), paid_at: '2026-12-07T11:00:00Z' });
  assert.equal(v.timing, 'same_shift', 'same open shift');
  v = await rs(REC, 'quote', { invoice_id: U(804), amount: 400, channel: 'shift', shift_id: U(603), paid_by: U(11), paid_at: '2026-12-07T11:00:00Z' });
  assert.deepEqual([v.timing, v.origin.owner, v.paying.owner], ['other_shift', 'شروق', 'منار'], 'another shift the same day: «حصّلها شروق — رجّعها منار»');
  v = await rs(REC, 'quote', { invoice_id: U(804), amount: 400, channel: 'pocket', paid_by: U(12), paid_at: '2026-12-07T11:00:00Z' });
  assert.deepEqual([v.timing, v.paying.shift_id], ['other_shift', null], 'a pocket refund by the collecting cashier is NOT «same shift» (only the drawer shift id counts, never the owner)');
  v = await rs(REC, 'quote', { invoice_id: U(803), amount: 300, fee_policy: 'doctor' });
  assert.deepEqual([+v.fee_reversed, +v.debt], [112.5, 87.5], 'half refund: half the fee reversed, debt = 200 − 112.5');

  // ---- who may file
  await refused(rs(CS, 'quote', { invoice_id: U(803) }), /للاستقبال والحسابات بس/, 'customer service refused');
  const base = { invoice_id: U(803), amount: 600, paid_at: '2026-12-07T18:15:00Z', paid_by: U(12), channel: 'pocket', reason_kind: 'service',
    reason: 'المريض اشتكى إن الكشف كان سريع ومفيش شرح', fee_policy: 'doctor' };
  await refused(rs(REC, 'file', { ...base, reason: '' }, U(2001)), /reason_required/, 'reason text required');
  await refused(rs(REC, 'file', { ...base, reason_kind: null }, U(2001)), /reason_required/, 'reason type required');
  await refused(rs(REC, 'file', { ...base, channel: 'shift', shift_id: U(601), paid_by: U(11) }, U(2001)), /اتقفل/, 'a closed drawer is never edited');
  await refused(rs(REC, 'file', { ...base, amount: 700 }, U(2001)), /أكبر من/, 'not more than paid');
  const s1 = await rs(REC, 'file', base, U(2001));
  assert.deepEqual([s1.status, s1.timing, s1.channel, s1.reference, s1.paid_by_name], ['pending', 'other_day', 'pocket', 'RX-303', 'شروق']);
  assert.equal((await rs(REC, 'file', base, U(2001))).id, s1.id, 'idempotent per token');
  const req = (await q('select * from clinic_reception.requests where id = $1', [s1.request_id])).rows[0];
  assert.deepEqual([req.kind, req.status, req.payload.settlement.fee_policy, req.payload.scope], ['credit_note', 'pending', 'doctor', 'service'], 'a pending «إشعار دائن»');
  assert.match(req.reason, /شكوى من الخدمة: المريض اشتكى/);
  await refused(rs(REC, 'file', { ...base, amount: 100 }, U(2002)), /مستني المراجعة/, 'one pending request per case');
  assert.equal((await q("select count(*)::int n from clinic_reception.journal where source in ('refund_settlement','credit_note_credit')")).rows[0].n, 0, 'nothing posted before approval');

  // ---- approval: maker ≠ checker, then the financial manager
  await refused(review(REC, s1.request_id, true), /مينفعش يقرر|للمدير المالي/, 'the maker cannot decide');
  await db.exec("select set_config('request.jwt.claim.sub', '', false)");
  await review(FM, s1.request_id, true);
  const a1 = (await q('select * from clinic_reception.refund_settlements where id = $1', [s1.id])).rows[0];
  assert.deepEqual([a1.status, +a1.debt_amount, a1.custody_status], ['approved', 200, 'owed']);
  assert.deepEqual(await lines('credit_note_credit', s1.request_id), [{ account: '4192', d: 600, c: 0 }, { account: '2150', d: 0, c: 600 }], 'credit note → patient credit');
  assert.deepEqual(await lines('doctor_credit_note', s1.request_id), [{ account: '2120', d: 225, c: 0 }, { account: '5111', d: 0, c: 225 }], 'fee reversed');
  assert.deepEqual(await lines('refund_settlement', s1.id), [{ account: '2150', d: 600, c: 0 }, { account: '2135', d: 0, c: 600 }], 'out of the patient credit → custody owed to Shorouk');
  assert.deepEqual(await lines('doctor_receivable_refund', s1.id), [{ account: '1194', d: 200, c: 0 }, { account: '2120', d: 0, c: 200 }], 'debt 200 on the doctor');
  const dj = (await q("select description, dimensions, (created_at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date today from clinic_reception.journal where source = 'doctor_receivable_refund'")).rows[0];
  assert.match(dj.description, /استرداد RX-303 — شكوى من الخدمة: المريض اشتكى/); assert.equal(dj.dimensions.invoice_id, U(803)); assert.equal(dj.today, true, 'booked on the approval day');
  assert.equal(+(await q("select clinic_finance.doctor_balance('EMP-46') b")).rows[0].b, -200 + 150 + 100, 'the 1194 reclass leaves doctor_balance as the reversal made it');

  // ---- doctor_debts: the refund debt; RX-304 / RX-305 fees came BEFORE it (already in his balance) → «من أتعاب كانت لسه ما اتصرفتش»
  let dd = (await q("select clinic_finance.doctor_debts('EMP-46') v")).rows[0].v;
  assert.equal(dd.debts.length, 1); assert.deepEqual([dd.debts[0].kind, dd.debts[0].reference, +dd.debts[0].amount, dd.debts[0].reason_label], ['refund', 'RX-303', 200, 'شكوى من الخدمة']);
  assert.equal(+dd.remaining, 0, 'his unpaid 250 (RX-304 + RX-305) already absorbed it in the books');
  assert.deepEqual(dd.debts[0].deductions.map(x => [x.kind, +x.amount, +x.left]), [['earlier_dues', 200, 0]]);
  // pay those two out, then the next fees net the debt: 140 then 225
  await db.exec(`insert into clinic_finance.doctor_payouts values ('${U(1002)}', 'EMP-46', 'approved', 250);`);
  dd = (await q("select clinic_finance.doctor_debts('EMP-46') v")).rows[0].v;
  assert.deepEqual([+dd.remaining, dd.debts[0].deductions.length], [200, 0], 'paid out → he owes the 200');
  await db.exec(kase(6, 350, 400, 140, P1, 'now()', 'cash', U(602)));
  dd = (await q("select clinic_finance.doctor_debts('EMP-46') v")).rows[0].v;
  assert.deepEqual(dd.debts[0].deductions.map(x => [x.kind, x.reference, +x.amount, +x.left]), [['fee', 'RX-350', 140, 60]], '«اتخصم 140 من RX-350 · فاضل 60»');
  assert.equal(+dd.remaining, 60);
  assert.equal((await q("select count(*)::int n from clinic_reception.journal where source = 'doctor_receivable_offset' and source_id = $1", [U(706)])).rows[0].n, 1, 'the real offset row');
  await db.exec(kase(7, 361, 600, 225, P1, 'now()', 'cash', U(602)));
  dd = (await q("select clinic_finance.doctor_debts('EMP-46') v")).rows[0].v;
  assert.deepEqual(dd.debts[0].deductions.map(x => [x.reference, +x.amount, +x.left]), [['RX-350', 140, 60], ['RX-361', 60, 0]]); assert.equal(+dd.remaining, 0, 'cleared');
  const pub = await as(REC, 'select public.clinic_reception_doctor_debts($1, $2) v', [WS, P1]);
  assert.equal(pub[0].v.name, 'د. منى حسن (اسم وهمي)'); assert.equal(pub[0].v.debts.length, 1);
  await refused(as(CS, 'select public.clinic_reception_doctor_debts($1, $2) v', [WS, P1]), /للاستقبال والحسابات بس/, 'debts refused without a money scope');

  // ---- «المركز يتحمّل» + InstaPay: no fee reversal
  const s2 = await rs(REC, 'file', { ...base, invoice_id: U(804), amount: 400, channel: 'instapay', reference: 'IP-77', paid_at: new Date(Date.now() - 600000).toISOString(), fee_policy: 'center', reason_kind: 'price', reason: 'السعر كان أعلى من المتفق عليه' }, U(2003));
  await review(FM, s2.request_id, true);
  assert.deepEqual(await lines('doctor_credit_note', s2.request_id), [], 'center bears it: the fee is NOT reversed');
  assert.deepEqual(await lines('refund_settlement', s2.id), [{ account: '2150', d: 400, c: 0 }, { account: '1112', d: 0, c: 400 }], 'InstaPay → 1112');
  await refused(rs(REC, 'file', { ...base, invoice_id: U(805), amount: 300, channel: 'bank', reference: 'DUP', paid_at: new Date().toISOString() }, U(2004)), /مستخدم بالفعل/, 'a used bank reference is refused');

  // ---- drawer, same open shift (receive-only drawer: only this exemption passes the guard)
  const s3 = await rs(REC, 'file', { ...base, invoice_id: U(805), amount: 300, channel: 'shift', shift_id: U(603), paid_by: U(11), paid_at: '2026-12-07T11:00:00Z', fee_policy: 'center', reason_kind: 'wait', reason: 'انتظر ساعتين ومشي' }, U(2005));
  assert.equal(s3.timing, 'same_shift');
  await review(FM, s3.request_id, true);
  const fe = (await q("select e.shift_id, l.account, l.credit::float c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source = 'reception_refund_settlement' and l.credit > 0")).rows;
  assert.deepEqual(fe, [{ shift_id: U(513), account: '1111', c: 300 }], 'the drawer’s expected cash goes down on its open shift');
  await refused(db.exec(`insert into clinic_finance.entries(id, source, shift_id) values ('${U(3001)}', 'expense', '${U(513)}'); insert into clinic_finance.lines values ('${U(3001)}', '1111', 0, 5);`), /الخزينة الرئيسية فقط/, 'any other cash-out from the drawer is still refused');

  // ---- drawer whose shift closed before the approval → refused, nothing changes
  await db.exec(kase(8, 370, 200, 80, P1, 'now()', 'cash', U(602)));
  const s4 = await rs(SHO, 'file', { ...base, invoice_id: U(808), amount: 200, channel: 'shift', shift_id: U(602), paid_by: U(12), paid_at: new Date().toISOString(), fee_policy: 'doctor' }, U(2006));
  await db.exec(`update clinic_reception.shifts set status = 'submitted', closed_at = now() where id = '${U(602)}'`);
  await refused(review(FM, s4.request_id, true), /اتقفلت/, 'closed before approval');
  assert.equal((await q('select status from clinic_reception.requests where id = $1', [s4.request_id])).rows[0].status, 'pending', 'nothing changed');
  await review(FM, s4.request_id, false, 'هيتسجل تاني');
  assert.equal((await q('select status from clinic_reception.refund_settlements where id = $1', [s4.id])).rows[0].status, 'rejected');

  // ---- RX-189: a service voided after its fee was paid out (no 1194 row) → one «إلغاء بعد الصرف» line
  await db.exec(kase(9, 189, 1000, 500, P2, "'2026-12-01T10:00Z'", 'cash', U(601)));
  await db.exec(`insert into clinic_finance.doctor_payouts values ('${U(1003)}', 'EMP-000046', 'approved', 500); insert into clinic_finance.desk_payout_rx values ('${U(1003)}', '${U(809)}', 'EMP-000046', 500);
    insert into clinic_reception.requests(id, workspace_id, kind, subject_id, amount, payload, reason, evidence, status, created_by) values ('${U(4001)}', '${WS}', 'service_void', '${U(809)}', 1000, '{}', 'الخدمة اتسجلت بالغلط', 'x', 'approved', '${U(11)}');
    select clinic_reception.post('${WS}', 'service_void_doctor', '${U(4001)}', 'عكس أتعاب خدمة ملغاة', '2120', '5111', 500, jsonb_build_object('provider_id', '${P2}', 'invoice_id', '${U(809)}'));`);
  dd = (await q("select clinic_finance.doctor_debts('EMP-000046') v")).rows[0].v;
  assert.deepEqual(dd.debts.map(x => [x.kind, x.reference, +x.amount, x.reason]), [['void_after_payout', 'RX-189', 500, 'الخدمة اتسجلت بالغلط']], 'RX-189 once, as «إلغاء بعد الصرف»');
  assert.equal(+dd.remaining, 500);

  // ---- custody: the accountant pays Shorouk back from the main treasury; nobody repays himself
  const cu = await rs(ACC, 'custody', {});
  assert.deepEqual(cu.rows.map(r => [r.reference, r.paid_by_name, +r.amount]), [['RX-303', 'شروق', 600]]); assert.equal(cu.treasuries[0].register, 'الخزينة الرئيسية');
  await refused(rs(REC, 'custody', {}), /للحسابات بس/, 'reception does not repay custody');
  await refused(rs(ACC, 'repay', { id: s1.id, method: 'bank' }), /رقم العملية/, 'bank needs a reference');
  const rp = await rs(ACC, 'repay', { id: s1.id, method: 'cash', treasury_shift_id: U(512) });
  assert.deepEqual([rp.custody_status, rp.repay_method, rp.repaid_by_name, /^RSC-/.test(rp.repay_no)], ['repaid', 'cash', 'مريم', true]);
  assert.deepEqual((await q("select l.account, l.debit::float d, l.credit::float c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source = 'refund_custody_repay' order by l.debit desc")).rows,
    [{ account: '2135', d: 600, c: 0 }, { account: '1111', d: 0, c: 600 }], 'Dr 2135 / Cr main treasury');
  await db.exec(kase(10, 390, 100, 0, P1, 'now()', 'cash', U(603)));
  const s5 = await rs(REC, 'file', { ...base, invoice_id: U(810), amount: 100, paid_by: U(14), fee_policy: 'center', paid_at: new Date().toISOString() }, U(2007));
  await review(FM, s5.request_id, true);
  await refused(rs(ACC, 'repay', { id: s5.id, method: 'cash', treasury_shift_id: U(512) }), /لنفسك/, 'nobody repays himself');
  const ls = await rs(FM, 'list', {}); assert.ok(ls.rows.length >= 5 && ls.can_decide === true);

  // ---- grants
  const g = (await q(`select has_function_privilege('authenticated','public.clinic_reception_refund_settlement(uuid,text,jsonb,uuid)','execute') a,
      has_function_privilege('anon','public.clinic_reception_refund_settlement(uuid,text,jsonb,uuid)','execute') b,
      has_function_privilege('authenticated','public.clinic_reception_doctor_debts(uuid,uuid)','execute') c,
      has_function_privilege('authenticated','clinic_finance.doctor_debts(text)','execute') d,
      has_function_privilege('authenticated','clinic_reception.refund_settlement_apply(uuid,uuid)','execute') e,
      has_function_privilege('authenticated','clinic_reception.review_operation_before_refund_settlement(uuid,jsonb,uuid)','execute') f,
      has_function_privilege('authenticated','clinic_reception.refund_drawer_ok(uuid,uuid,numeric)','execute') h`)).rows[0];
  assert.deepEqual(g, { a: true, b: false, c: true, d: false, e: false, f: false, h: false }, 'grants');

  // ---- rollback: refused while approved; on a fresh copy with only a pending one → the saved bodies again
  await assert.rejects(() => db.exec(RB), /اتعتمدت/); await db.exec('rollback');
  const db2 = new PGlite(); await db2.exec(STUBS); await db2.exec(SEED); await db2.exec(kase(3, 303, 600, 225, P1, "'2026-12-05T17:40Z'", 'instapay', U(601)));
  await db2.exec(MIG);
  await db2.exec(`select set_config('request.jwt.claim.sub', '${REC}', false)`);
  await db2.query('select public.clinic_reception_refund_settlement($1, $2, $3::jsonb, $4)', [WS, 'file', JSON.stringify(base), U(2001)]);
  await db2.exec(RB);
  const after = (await db2.query(`select md5(pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure)) a, md5(pg_get_functiondef('clinic_reception.financial_review_operation(uuid,jsonb,uuid)'::regprocedure)) b,
     to_regclass('clinic_reception.refund_settlements') t, to_regprocedure('clinic_reception.review_operation_before_refund_settlement(uuid,jsonb,uuid)') w,
     (select status from clinic_reception.requests limit 1) st`)).rows[0];
  assert.deepEqual(after, { ...guardBefore, t: null, w: null, st: 'rejected' }, 'rollback: saved bodies back, table gone, the pending request rejected');
  await db2.exec(MIG); await db2.close();

  // ---- the live test: body verbatim + every DO block compiles as plpgsql
  const body = s => s.slice(s.indexOf('-- >>> body'), s.indexOf('-- <<< body <<<'));
  assert.ok(LIVE.includes(body(MIG)), 'the live test carries the migration body verbatim');
  assert.ok(!/^\s*(begin|commit);\s*$/m.test(body(MIG)), 'no begin/commit inside the body');
  assert.match(LIVE.trim(), /rollback;$/);
  const blocks = [...LIVE.matchAll(/do \$(\w*)\$([\s\S]*?)\$\1\$;/g)].map(m => m[2]);
  assert.ok(blocks.length >= 3, 'DO blocks found');
  await db.exec('create temp table rs_result(step text, ok boolean, detail text)');
  for (const [k, b] of blocks.entries()) await db.exec(`create function pg_temp.rs_live_${k}() returns void language plpgsql as $c$ ${b} $c$;`);
  await db.close();
  console.log('PASS refund settlement (mig 20261207850000, PGlite): quote (3 timings, both fee policies, half refund), file (reason required, closed drawer / CS refused, idempotent, one pending per case), maker ≠ checker, FM approval (credit note + pocket custody 2135 / InstaPay 1112 / drawer 1111 through one exemption + debt 1194 tagged, booked today), center = no fee reversal, closed-before-approval refused, doctor_debts (earlier dues, 140 → 60, 225 → 0, RX-189 «إلغاء بعد الصرف» once), custody repay (no self-repay), grants, re-apply refused, rollback, live DO blocks compile.');
})().catch(e => { console.error(e); process.exit(1); });
