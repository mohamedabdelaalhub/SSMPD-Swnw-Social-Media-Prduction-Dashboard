-- «تسوية استرداد اتدفع خلاص» + «الأتعاب على مين؟» + the doctor's debts on «حساب الطبيب» (owner 2026-12-07 «نفّذ الاسترداد» on the mockup
-- docs/ui-references/mockups/refund-settlement.html, PR #1264; earlier words: «الحركات المالية وارد جدا تتعمل بره السيستم… ياخد فلوسه ويمشي
-- وبعدين احنا نسوي الحدوته» and «خلي بالك ممكن الحالة تطلب فلوسها في نفس اليوم او في يوم تاني او في وردية تانية في نفس اليوم»).
--   * A refund that ALREADY left (the patient took the money) is recorded after the fact: the case (a service invoice), the amount, when it
--     was paid (date + time), who paid it, from where — «درج وردية فلان» (that person's OPEN shift) / «إنستا باي» / «تحويل بنكي» /
--     «من جيب فلان» (custody the centre owes back to that person, account 2135, paid back later from a treasury with a printed receipt) —
--     and a REQUIRED reason (type: service / price / wait / other + text).
--   * It is filed as an ordinary «إشعار دائن» request (clinic_reception.requests kind 'credit_note', payload.settlement) and rides the SAME
--     approval chain (finance only — financial manager / GM / super admin; maker ≠ checker; > 30 days → owner). Nothing posts before it.
--   * «امتى اتدفع الاسترداد؟» is detected, never typed: same shift still open / another shift the same day / another day.
--     Everything is booked on the APPROVAL day (journal rows are created then): the credit note, the money out and the doctor debt. The
--     service day, a closed shift and a closed month are never edited (a drawer refund needs the paying shift OPEN at approval).
--   * «الأتعاب على مين؟»: 'center' — the doctor fee is NOT reversed (the credit note's fee line gives 0, like scope 'materials');
--     'doctor' — the existing credit-note fee reversal (pro-rata, clinic_reception.doctor_reduction); the part the doctor had ALREADY been
--     paid for this case (approved desk payouts, clinic_finance.desk_payout_rx) becomes a debt on him: Dr 1194 / Cr 2120
--     (source 'doctor_receivable_refund', dims case + reason). It does not change clinic_finance.doctor_balance (both accounts are in it);
--     the existing offset in clinic_reception.post nets 1194 off his next doctor_fee / referral_fee automatically.
--   * Money out on approval (source 'refund_settlement', patient credit 2150 → the channel): drawer Dr 2150 / Cr 1111 on that shift (the
--     drawer's expected cash goes down; ONE narrow exemption in cash_line_guard, like employee_debt / drawer_payout); InstaPay / bank
--     Dr 2150 / Cr 1112 (reference checked); pocket Dr 2150 / Cr 2135 «مستحقات العاملين» + custody row → «رجّعها» (finance staff, never the
--     person owed) Dr 2135 / Cr main-treasury cash or 1112 with a printed receipt.
--   * clinic_finance.doctor_debts(doctor_key): READ-ONLY, ONE list of what the doctor owes, whatever made it: the 1194 debts (this file,
--     corrections, credit-note overage, platform, nurse re-route …) AND a void / credit note on a case whose fee had already been paid
--     out (e.g. RX-189: «إلغاء بعد الصرف», netted through doctor_balance). Each debt once (a request that has a 1194 row is not counted
--     again). The deductions: his later fees (doctor_fee / referral_fee / home nurse fee), oldest debt first, one log row each; whatever
--     doctor_balance already absorbed from dues that were not paid out yet is one more row. public.clinic_reception_doctor_debts serves it
--     to «حساب الطبيب» (same access as the doctor's account: reception 'book' + money scope, or the accounts).
-- Patches (exact anchors, count-checked, old bodies saved in clinic_reception.refund_settlement_saved_defs for the rollback):
--   clinic_finance.cash_line_guard() — one exemption for source 'reception_refund_settlement';
--   clinic_reception.financial_review_operation() — the credit-note fee line also gives 0 when payload.settlement.fee_policy = 'center'.
-- Wrap (saved, nothing removed): clinic_reception.review_operation → clinic_reception.review_operation_before_refund_settlement.
-- New: clinic_reception.refund_settlements, public.clinic_reception_refund_settlement(ws, action, payload, token),
--      public.clinic_reception_doctor_debts(ws, provider), clinic_finance.doctor_debts(text). Nothing existing is removed.
-- Rollback: supabase/rollbacks/20261207850000_refund_settlement.rollback.sql — Live dry-run: tests/refund-settlement-live-rollback.sql
begin;
-- >>> body (copied verbatim into tests/refund-settlement-live-rollback.sql) >>>
set local lock_timeout = '5s';

do $$
declare d text; n int;
  a constant text := $a$and e.source<>'treasury_transfer_out'$a$;
  f constant text := $f$fee:=case when r.kind='credit_note' and coalesce(r.payload->>'scope','service')='materials' then 0 else$f$;
begin
  if to_regprocedure('clinic_reception.review_operation(uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.financial_review_operation(uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null
     or to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('clinic_reception.due(uuid)') is null
     or to_regprocedure('clinic_reception.balance(uuid,text,text,text)') is null
     or to_regprocedure('clinic_reception.check_money_reference(uuid,text,text,text,uuid)') is null
     or to_regprocedure('clinic_reception.cairo_day(timestamptz)') is null or to_regprocedure('clinic_reception.admin_name(uuid)') is null
     or to_regprocedure('clinic_reception.correction_staff()') is null or to_regprocedure('clinic_reception.account(text)') is null
     or to_regprocedure('clinic_reception.doctor_reduction(uuid,numeric,numeric)') is null
     or to_regprocedure('clinic_finance.cash_limit(uuid)') is null or to_regprocedure('clinic_finance.cash_line_guard()') is null
     or to_regprocedure('clinic_finance.lock_day()') is null or to_regprocedure('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)') is null
     or to_regprocedure('clinic_finance.allowed(text)') is null or to_regprocedure('clinic_finance.doctor_balance(text)') is null
     or to_regprocedure('public.money_scope()') is null or to_regprocedure('public.has_role(text)') is null
     or to_regclass('clinic_finance.desk_payout_rx') is null or to_regclass('clinic_finance.doctor_payouts') is null
     or not exists (select 1 from clinic_finance.accounts where code = '2135') or not exists (select 1 from clinic_finance.accounts where code = '1194')
     or not exists (select 1 from clinic_finance.accounts where code = '2150') then
    raise exception 'مكونات الاسترداد / الأتعاب / الخزينة الحالية مش موجودة'; end if;
  if to_regclass('clinic_reception.refund_settlements') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  d := pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في cash_line_guard اتغيّرت (md5 %)', md5(d); end if;
  d := pg_get_functiondef('clinic_reception.financial_review_operation(uuid,jsonb,uuid)'::regprocedure);
  n := (length(d) - length(replace(d, f, ''))) / length(f);
  if n not in (1, 2) then raise exception 'سطر أتعاب الإشعار الدائن اتغيّر (% مرة، md5 %)', n, md5(d); end if;
end $$;

create table clinic_reception.refund_settlement_saved_defs(name text primary key, def text not null);
alter table clinic_reception.refund_settlement_saved_defs enable row level security;
revoke all on clinic_reception.refund_settlement_saved_defs from public, anon, authenticated;
insert into clinic_reception.refund_settlement_saved_defs values
  ('cash_line_guard', pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure)),
  ('financial_review_operation', pg_get_functiondef('clinic_reception.financial_review_operation(uuid,jsonb,uuid)'::regprocedure));

-- ---------------------------------------------------------------- the settlements
create table clinic_reception.refund_settlements (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  token uuid not null,
  request_id uuid not null unique references clinic_reception.requests(id),
  invoice_id uuid not null references clinic_reception.invoices(id),
  amount numeric(14,2) not null check (amount > 0),
  paid_at timestamptz not null,
  paid_by uuid not null references public.admins(id),
  channel text not null check (channel in ('shift', 'instapay', 'bank', 'pocket')),
  shift_id uuid references clinic_reception.shifts(id),
  reference text,
  reason_kind text not null check (reason_kind in ('service', 'price', 'wait', 'other')),
  reason text not null check (length(btrim(reason)) >= 5),
  fee_policy text not null check (fee_policy in ('center', 'doctor')),
  timing text not null check (timing in ('same_shift', 'other_shift', 'other_day')),
  origin_shift_id uuid references clinic_reception.shifts(id),
  quote jsonb not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  decided_by uuid references public.admins(id), decided_at timestamptz,
  journal_id uuid,
  debt_amount numeric(14,2) not null default 0,
  custody_status text check (custody_status in ('owed', 'repaid')),
  repaid_at timestamptz, repaid_by uuid references public.admins(id), repay_method text check (repay_method in ('cash', 'bank', 'instapay')),
  repay_reference text, repay_entry_id uuid, repay_no text,
  unique (workspace_id, created_by, token),
  check ((channel = 'shift') = (shift_id is not null)),
  check (channel not in ('instapay', 'bank') or length(btrim(coalesce(reference, ''))) >= 2));
create index refund_settlements_ws on clinic_reception.refund_settlements(workspace_id, created_at desc);
create index refund_settlements_invoice on clinic_reception.refund_settlements(invoice_id);
create index refund_settlements_custody on clinic_reception.refund_settlements(custody_status) where custody_status = 'owed';
alter table clinic_reception.refund_settlements enable row level security;
revoke all on clinic_reception.refund_settlements from public, anon, authenticated;

-- ---------------------------------------------------------------- small helpers
create function clinic_reception.refund_rx(p_invoice uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select 'RX-' || i.invoice_no from clinic_reception.invoices i where i.id = p_invoice
$$;
create function clinic_reception.refund_reason_label(p_kind text) returns text
language sql immutable set search_path = pg_catalog as $$
  select case p_kind when 'service' then 'شكوى من الخدمة' when 'price' then 'السعر' when 'wait' then 'الانتظار' else 'غيره' end
$$;
create function clinic_reception.refund_channel_label(p_channel text, p_who text) returns text
language sql immutable set search_path = pg_catalog as $$
  select case p_channel when 'shift' then 'درج وردية ' || coalesce(p_who, '') when 'instapay' then 'إنستا باي' when 'bank' then 'تحويل بنكي'
                        else 'من جيب ' || coalesce(p_who, '') || ' — عهدة تترجعله' end
$$;
revoke all on function clinic_reception.refund_rx(uuid), clinic_reception.refund_reason_label(text), clinic_reception.refund_channel_label(text, text)
  from public, anon, authenticated;

-- the ONLY door through cash_line_guard for this feature: an approved drawer settlement's own journal row, its own open shift, its amount
create function clinic_reception.refund_drawer_ok(p_journal uuid, p_fin_shift uuid, p_amount numeric) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.refund_settlements x join clinic_reception.shifts rs on rs.id = x.shift_id
                  where x.channel = 'shift' and x.journal_id = p_journal and rs.finance_shift_id = p_fin_shift and rs.status = 'open'
                    and (p_amount is null or p_amount = x.amount))
$$;
revoke all on function clinic_reception.refund_drawer_ok(uuid, uuid, numeric) from public, anon, authenticated;

do $$ begin
  execute replace(pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure),
    $a$and e.source<>'treasury_transfer_out'$a$,
    $b$and e.source<>'treasury_transfer_out' and not (e.source='reception_refund_settlement' and clinic_reception.refund_drawer_ok(e.source_id,e.shift_id,new.credit))$b$);
  execute replace(pg_get_functiondef('clinic_reception.financial_review_operation(uuid,jsonb,uuid)'::regprocedure),
    $a$fee:=case when r.kind='credit_note' and coalesce(r.payload->>'scope','service')='materials' then 0 else$a$,
    $b$fee:=case when r.kind='credit_note' and (coalesce(r.payload->>'scope','service')='materials' or r.payload#>>'{settlement,fee_policy}'='center') then 0 else$b$);
end $$;

-- ---------------------------------------------------------------- the numbers (read only): case, fee math, timing
create function clinic_reception.refund_settlement_quote(p_workspace uuid, p jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v_inv clinic_reception.invoices%rowtype; v_ord clinic_reception.orders%rowtype; v_prov clinic_reception.providers%rowtype;
  v_pay clinic_reception.payments%rowtype; v_osh clinic_reception.shifts%rowtype; v_psh clinic_reception.shifts%rowtype;
  v_paid numeric; v_credited numeric; v_claim numeric; v_refundable numeric; v_amt numeric; v_fee numeric := 0; v_prior numeric := 0; v_rev numeric := 0;
  v_out numeric := 0; v_debt numeric := 0; v_pol text; v_ch text; v_at timestamptz; v_who uuid; v_sid uuid; v_timing text; v_origin_at timestamptz;
  v_pt record;
begin
  select * into v_inv from clinic_reception.invoices where id = nullif(p->>'invoice_id', '')::uuid and workspace_id = p_workspace and kind = 'service';
  if not found then raise exception 'اختار الحالة (فاتورة خدمة اتنفذت)'; end if;
  select * into v_ord from clinic_reception.orders where id = v_inv.order_id;
  select * into v_prov from clinic_reception.providers where id = v_ord.provider_id;
  select pt.name, pt.file_no, pt.phone into v_pt from clinic_reception.patients pt where pt.id = v_inv.patient_id;
  v_paid := coalesce((select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = v_inv.id), 0);
  v_credited := coalesce((select sum(q.amount) from clinic_reception.requests q where q.workspace_id = p_workspace and q.subject_id = v_inv.id
                            and q.kind in ('credit_note', 'service_void') and q.status = 'approved'), 0);
  v_claim := coalesce((select c.amount from clinic_reception.claims c where c.invoice_id = v_inv.id), 0);
  v_refundable := greatest(0, least(v_paid - v_credited, v_inv.amount - v_claim - v_credited));
  v_amt := coalesce(nullif(p->>'amount', '')::numeric, v_refundable);
  v_pol := coalesce(nullif(p->>'fee_policy', ''), 'doctor');
  v_fee := coalesce(v_ord.doctor_fee, 0);
  v_prior := coalesce((select sum(l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                        where j.workspace_id = p_workspace and j.source in ('doctor_credit_note', 'service_void_doctor')
                          and j.dimensions->>'invoice_id' = v_inv.id::text), 0);
  if v_pol = 'doctor' and v_amt > 0 and v_fee > 0 then v_rev := clinic_reception.doctor_reduction(v_inv.id, v_fee, v_amt); end if;
  if v_prov.doctor_key is not null then
    v_out := coalesce((select sum(k.fee) from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts dp on dp.id = k.payout_id
                        where k.rx_invoice_id = v_inv.id and k.doctor_key = v_prov.doctor_key and dp.status = 'approved'), 0);
  end if;
  v_debt := least(v_rev, greatest(0, v_out - greatest(0, v_fee - v_prior - v_rev)));
  -- where the money came in (the newest receipt on this case) and where it went out
  select py.* into v_pay from clinic_reception.allocations al join clinic_reception.payments py on py.id = al.payment_id
   where al.invoice_id = v_inv.id order by py.created_at desc limit 1;
  v_origin_at := coalesce(v_pay.created_at, v_inv.created_at);
  if v_pay.shift_id is not null then select * into v_osh from clinic_reception.shifts where id = v_pay.shift_id; end if;
  v_at := coalesce(nullif(p->>'paid_at', '')::timestamptz, now());
  v_who := nullif(p->>'paid_by', '')::uuid; v_ch := nullif(p->>'channel', ''); v_sid := nullif(p->>'shift_id', '')::uuid;
  -- the paying drawer is ONLY the shift chosen for a drawer refund (never «the payer's / caller's open shift»): «same shift» = that drawer
  -- shift IS the shift that collected the receipt, and it is still open; pocket / InstaPay / bank on the same day = «another shift»
  if v_ch = 'shift' and v_sid is not null then
    select * into v_psh from clinic_reception.shifts where id = v_sid and workspace_id = p_workspace;
  end if;
  v_timing := case when clinic_reception.cairo_day(v_at) <> clinic_reception.cairo_day(v_origin_at) then 'other_day'
                   when v_ch = 'shift' and v_osh.id is not null and v_psh.id = v_osh.id and v_osh.status = 'open' then 'same_shift'
                   else 'other_shift' end;
  return jsonb_build_object(
    'invoice_id', v_inv.id, 'reference', clinic_reception.refund_rx(v_inv.id), 'patient', v_pt.name, 'file_no', v_pt.file_no,
    'service', coalesce(v_ord.snapshot->>'name', v_inv.description), 'doctor', v_prov.name, 'provider_id', v_prov.id, 'doctor_key', v_prov.doctor_key,
    'invoice_amount', v_inv.amount, 'invoice_at', v_inv.created_at, 'paid', v_paid, 'already_credited', v_credited, 'refundable', v_refundable,
    'amount', v_amt, 'fee_policy', v_pol, 'fee', v_fee, 'fee_prior_reversed', v_prior, 'fee_reversed', v_rev, 'paid_out', v_out,
    'debt', v_debt, 'fee_cancelled', greatest(0, v_rev - v_debt), 'center_loss', greatest(0, v_amt - v_rev),
    'fee_if_center', jsonb_build_object('kept', v_fee - v_prior, 'still_due', greatest(0, v_fee - v_prior - v_out), 'loss', v_amt),
    'fee_if_doctor', (select jsonb_build_object('reversed', rr, 'debt', dd, 'cancelled', greatest(0, rr - dd), 'loss', greatest(0, v_amt - rr))
                        from (select x.rr, least(x.rr, greatest(0, v_out - greatest(0, v_fee - v_prior - x.rr))) dd
                                from (select case when v_amt > 0 and v_fee > 0 then clinic_reception.doctor_reduction(v_inv.id, v_fee, v_amt) else 0 end rr) x) y),
    'paid_at', v_at, 'timing', v_timing, 'book_day', clinic_reception.cairo_day(now()), 'service_day', clinic_reception.cairo_day(v_origin_at),
    'origin', jsonb_build_object('at', v_origin_at, 'method', v_pay.method, 'shift_id', v_osh.id, 'owner', case when v_osh.id is not null then clinic_reception.admin_name(v_osh.cashier_id) end,
                                 'register', (select rg.name from clinic_reception.registers rg where rg.id = v_osh.register_id), 'open', v_osh.status = 'open'),
    'paying', jsonb_build_object('shift_id', v_psh.id, 'owner', case when v_psh.id is not null then clinic_reception.admin_name(v_psh.cashier_id) end,
                                 'register', (select rg.name from clinic_reception.registers rg where rg.id = v_psh.register_id), 'open', v_psh.status = 'open'),
    'needs_owner', clinic_reception.cairo_day(now()) - clinic_reception.cairo_day(v_origin_at) > 30);
end $$;
revoke all on function clinic_reception.refund_settlement_quote(uuid, jsonb) from public, anon, authenticated;

create function clinic_reception.refund_settlement_row(x clinic_reception.refund_settlements) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', x.id, 'request_id', x.request_id, 'invoice_id', x.invoice_id, 'reference', clinic_reception.refund_rx(x.invoice_id),
    'patient', (select pt.name from clinic_reception.invoices i join clinic_reception.patients pt on pt.id = i.patient_id where i.id = x.invoice_id),
    'service', x.quote->>'service', 'doctor', x.quote->>'doctor', 'amount', x.amount, 'paid_at', x.paid_at, 'paid_by', x.paid_by,
    'paid_by_name', clinic_reception.admin_name(x.paid_by), 'channel', x.channel, 'shift_id', x.shift_id, 'reference_no', x.reference,
    'reason_kind', x.reason_kind, 'reason_label', clinic_reception.refund_reason_label(x.reason_kind), 'reason', x.reason, 'fee_policy', x.fee_policy,
    'timing', x.timing, 'quote', x.quote, 'status', x.status, 'created_by', x.created_by, 'created_by_name', clinic_reception.admin_name(x.created_by),
    'created_at', x.created_at, 'decided_by_name', case when x.decided_by is not null then clinic_reception.admin_name(x.decided_by) end, 'decided_at', x.decided_at,
    'debt_amount', x.debt_amount, 'custody_status', x.custody_status, 'repaid_at', x.repaid_at, 'repay_method', x.repay_method,
    'repay_reference', x.repay_reference, 'repay_no', x.repay_no,
    'repaid_by_name', case when x.repaid_by is not null then clinic_reception.admin_name(x.repaid_by) end,
    'needs_owner', coalesce((select (q.payload->>'needs_owner')::boolean from clinic_reception.requests q where q.id = x.request_id), false))
$$;
revoke all on function clinic_reception.refund_settlement_row(clinic_reception.refund_settlements) from public, anon, authenticated;

-- ---------------------------------------------------------------- on approval: money out + the doctor debt (booked today)
create function clinic_reception.refund_settlement_apply(p_id uuid, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare s clinic_reception.refund_settlements%rowtype; v_inv clinic_reception.invoices%rowtype; v_ord clinic_reception.orders%rowtype;
  v_prov clinic_reception.providers%rowtype; v_sh clinic_reception.shifts%rowtype; v_live boolean; v_credit numeric; v_dims jsonb; v_j uuid; v_e uuid;
  v_rx text; v_rev numeric := 0; v_prior numeric := 0; v_out numeric := 0; v_debt numeric := 0; v_had numeric := 0; v_descr text; v_who text; v_fee numeric;
begin
  select * into s from clinic_reception.refund_settlements where id = p_id for update;
  select * into v_inv from clinic_reception.invoices where id = s.invoice_id;
  select * into v_ord from clinic_reception.orders where id = v_inv.order_id;
  select * into v_prov from clinic_reception.providers where id = v_ord.provider_id;
  select mode = 'live' into v_live from clinic_reception.workspaces where id = s.workspace_id;
  v_rx := clinic_reception.refund_rx(v_inv.id); v_who := clinic_reception.admin_name(s.paid_by);
  v_credit := greatest(-clinic_reception.balance(s.workspace_id, '2150', 'patient_id', v_inv.patient_id::text), 0);
  if s.amount > v_credit then raise exception 'رصيد المريض بعد الإشعار (% ج) أقل من المبلغ اللي رجع — راجع الحالة', v_credit; end if;
  v_dims := jsonb_build_object('patient_id', v_inv.patient_id, 'invoice_id', v_inv.id, 'request_id', s.request_id, 'settlement_id', s.id,
              'channel', s.channel, 'paid_by', s.paid_by, 'paid_at', s.paid_at, 'timing', s.timing);
  v_descr := 'تسوية استرداد اتدفع خلاص — ' || v_rx || ' — ' || clinic_reception.refund_channel_label(s.channel, v_who);
  if s.channel = 'shift' then
    select * into v_sh from clinic_reception.shifts where id = s.shift_id and status = 'open';
    if not found then raise exception 'وردية الدرج اللي اتدفع منه اتقفلت — الوردية المقفولة ما بتتعدلش'; end if;
    v_dims := v_dims || jsonb_build_object('shift_id', v_sh.id, 'register_id', v_sh.register_id, 'method', 'cash');
    if v_live then
      if v_sh.finance_shift_id is null then raise exception 'الوردية الفعلية غير مربوطة'; end if;
      if s.amount > clinic_finance.cash_limit(v_sh.finance_shift_id) then
        raise exception 'الكاش المثبت في الدرج (% ج) أقل من المبلغ — راجع الدرج', clinic_finance.cash_limit(v_sh.finance_shift_id); end if;
      perform clinic_finance.lock_day();
      insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions, actor_id)
        values (s.workspace_id, 'refund_settlement', s.id, v_descr, v_dims, p_me) returning id into v_j;
      insert into clinic_reception.journal_lines values (v_j, '2150', s.amount, 0), (v_j, '1111', 0, s.amount);
      update clinic_reception.refund_settlements set journal_id = v_j where id = s.id;
      insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
        values ('reception_refund_settlement', v_j, v_descr, v_sh.finance_shift_id, p_me) returning id into v_e;
      insert into clinic_finance.lines(entry_id, account, debit, credit)
        values (v_e, clinic_reception.account('2150'), s.amount, 0), (v_e, clinic_reception.account('1111'), 0, s.amount);
      update clinic_reception.journal set finance_entry_id = v_e where id = v_j;
    else
      v_j := clinic_reception.post(s.workspace_id, 'refund_settlement', s.id, v_descr, '2150', '1111', s.amount, v_dims);
    end if;
  elsif s.channel in ('instapay', 'bank') then
    perform clinic_reception.check_money_reference(s.workspace_id, s.channel, s.reference, 'out', s.id);
    v_j := clinic_reception.post(s.workspace_id, 'refund_settlement', s.id, v_descr, '2150', '1112', s.amount, v_dims || jsonb_build_object('method', s.channel, 'reference', s.reference));
  else
    v_j := clinic_reception.post(s.workspace_id, 'refund_settlement', s.id, v_descr, '2150', '2135', s.amount, v_dims || jsonb_build_object('person_admin_id', s.paid_by));
  end if;
  -- «تتحصّل من الطبيب»: the part already paid out to him becomes his debt (tagged with the case + reason)
  if s.fee_policy = 'doctor' and v_prov.doctor_key is not null then
    v_fee := coalesce(v_ord.doctor_fee, 0);
    v_rev := coalesce((select sum(l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                        where j.workspace_id = s.workspace_id and j.source = 'doctor_credit_note' and j.source_id = s.request_id), 0);
    v_prior := coalesce((select sum(l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                          where j.workspace_id = s.workspace_id and j.source in ('doctor_credit_note', 'service_void_doctor')
                            and j.dimensions->>'invoice_id' = v_inv.id::text and j.source_id <> s.request_id), 0);
    v_out := coalesce((select sum(k.fee) from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts dp on dp.id = k.payout_id
                        where k.rx_invoice_id = v_inv.id and k.doctor_key = v_prov.doctor_key and dp.status = 'approved'), 0);
    v_debt := least(v_rev, greatest(0, v_out - greatest(0, v_fee - v_prior - v_rev)));
    v_had := coalesce((select sum(l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '1194'
                        where j.workspace_id = s.workspace_id and (j.source_id = s.request_id or j.dimensions->>'request_id' = s.request_id::text)), 0);
    v_debt := greatest(0, v_debt - v_had);
    if v_debt > 0 then
      perform clinic_reception.post(s.workspace_id, 'doctor_receivable_refund', s.id,
        'مديونية على الطبيب: استرداد ' || v_rx || ' — ' || clinic_reception.refund_reason_label(s.reason_kind) || ': ' || s.reason,
        '1194', '2120', v_debt, v_dims || jsonb_build_object('provider_id', v_prov.id, 'reason_kind', s.reason_kind));
    end if;
  end if;
  update clinic_reception.refund_settlements set status = 'approved', decided_by = p_me, decided_at = now(), debt_amount = v_debt + v_had,
         custody_status = case when channel = 'pocket' then 'owed' end, journal_id = coalesce(journal_id, v_j)
   where id = s.id;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (s.workspace_id, p_me, 'refund_settlement_approved', s.id, jsonb_build_object('amount', s.amount, 'channel', s.channel, 'debt', v_debt + v_had, 'timing', s.timing));
  return jsonb_build_object('settlement_id', s.id, 'debt', v_debt + v_had, 'channel', s.channel);
end $$;
revoke all on function clinic_reception.refund_settlement_apply(uuid, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- the approval chain (wrap: the settlement rides «إشعار دائن»)
alter function clinic_reception.review_operation(uuid, jsonb, uuid) rename to review_operation_before_refund_settlement;
revoke all on function clinic_reception.review_operation_before_refund_settlement(uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.review_operation(p_workspace uuid, p_payload jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare s clinic_reception.refund_settlements%rowtype; res jsonb; st text; ok boolean;
begin
  select x.* into s from clinic_reception.refund_settlements x
   where x.request_id = nullif(p_payload->>'id', '')::uuid and x.workspace_id = p_workspace and x.status = 'pending' for update;
  if not found then return clinic_reception.review_operation_before_refund_settlement(p_workspace, p_payload, p_me); end if;
  ok := lower(coalesce(p_payload->>'approve', '')) = 'true';
  if s.created_by = p_me then raise exception 'اللي سجّل التسوية مينفعش يقرر فيها — لازم حد تاني (المدير المالي)' using errcode = '42501'; end if;
  if ok and s.channel = 'shift' and not exists (select 1 from clinic_reception.shifts sh where sh.id = s.shift_id and sh.status = 'open') then
    raise exception 'وردية الدرج اللي اتدفع منه اتقفلت — الوردية المقفولة ما بتتعدلش. ارفض الطلب وسجّله تاني (من جيب الموظف مثلاً)';
  end if;
  res := clinic_reception.review_operation_before_refund_settlement(p_workspace, p_payload, p_me);
  select q.status into st from clinic_reception.requests q where q.id = s.request_id;
  if st = 'approved' then res := coalesce(res, '{}'::jsonb) || clinic_reception.refund_settlement_apply(s.id, p_me);
  elsif st = 'rejected' then
    update clinic_reception.refund_settlements set status = 'rejected', decided_by = p_me, decided_at = now() where id = s.id;
  end if;
  return res;
end $$;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- the doctor's debts (read only, ONE list)
create function clinic_finance.doctor_debts(p_doctor text) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v_debts jsonb := '[]'::jsonb; v_rem numeric[] := '{}'; v_at timestamptz[] := '{}'; v_case uuid[] := '{}'; v_logs jsonb[] := '{}'; v_n int; k int; v_take numeric;
  v_left numeric; x record; ac record; v_fifo numeric := 0; v_owed numeric; v_gap numeric; v_out jsonb := '[]'::jsonb; v_total numeric := 0;
begin
  if p_doctor is null or btrim(p_doctor) = '' then return jsonb_build_object('debts', '[]'::jsonb, 'total', 0, 'remaining', 0); end if;
  select coalesce(jsonb_agg(d order by (d->>'at')::timestamptz, d->>'id'), '[]'::jsonb) into v_debts from (
    -- (A) every explicit 1194 debt row of his providers
    select jsonb_build_object('id', j.id, 'at', j.created_at, 'amount', l.debit, 'source', j.source,
             'kind', case when j.source = 'doctor_receivable_refund' then 'refund' when j.source = 'doctor_receivable_correction' then 'correction'
                          when j.source = 'doctor_receivable_doctor_credit_note' then 'credit_after_payout' else 'other' end,
             'invoice_id', coalesce(nullif(j.dimensions->>'invoice_id', '')::uuid, rq.subject_id),
             'reference', clinic_reception.refund_rx(coalesce(nullif(j.dimensions->>'invoice_id', '')::uuid, rq.subject_id)),
             'request_id', coalesce(nullif(j.dimensions->>'request_id', '')::uuid, rq.id),
             'reason_kind', coalesce(st.reason_kind, j.dimensions->>'reason_kind'), 'reason_label', case when st.id is not null then clinic_reception.refund_reason_label(st.reason_kind) end,
             'reason', coalesce(st.reason, rq.reason, j.description), 'description', j.description,
             'settlement', case when st.id is not null then jsonb_build_object('paid_at', st.paid_at, 'paid_by_name', clinic_reception.admin_name(st.paid_by),
                                  'channel', st.channel, 'timing', st.timing, 'amount', st.amount) end) d
      from clinic_reception.journal j
      join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '1194' and l.debit > 0
      join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
      join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id and p.doctor_key = p_doctor
      left join clinic_reception.refund_settlements st on st.id = j.source_id and j.source = 'doctor_receivable_refund'
      left join clinic_reception.requests rq on rq.id = coalesce(st.request_id, case when j.source <> 'doctor_receivable_refund' then j.source_id end)
    union all
    -- (B) a void / credit note on a case whose fee had already been paid out, with no 1194 row (netted through doctor_balance)
    select jsonb_build_object('id', z.request_id, 'at', z.at, 'amount', z.debt, 'source', z.kind,
             'kind', case when z.kind = 'service_void' then 'void_after_payout' else 'credit_after_payout' end,
             'invoice_id', z.invoice_id, 'reference', clinic_reception.refund_rx(z.invoice_id), 'request_id', z.request_id,
             'reason_kind', null, 'reason_label', null, 'reason', z.reason, 'description', null, 'settlement', null) d
      from (select q.id request_id, q.kind, q.reason, i.id invoice_id, rv.at, rv.rev,
                   least(rv.rev, greatest(0, po.paid_out - greatest(0, coalesce(o.doctor_fee, 0) - coalesce(pr.prior, 0) - rv.rev))) debt
              from clinic_reception.requests q
              join clinic_reception.workspaces w on w.id = q.workspace_id and w.mode = 'live'
              join clinic_reception.invoices i on i.id = q.subject_id
              join clinic_reception.orders o on o.id = i.order_id
              join clinic_reception.providers p on p.id = o.provider_id and p.doctor_key = p_doctor
              cross join lateral (select coalesce(sum(l.debit), 0) rev, min(j.created_at) at from clinic_reception.journal j
                                    join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120' and l.debit > 0
                                   where j.workspace_id = q.workspace_id and j.source_id = q.id and j.source in ('service_void_doctor', 'doctor_credit_note')) rv
              cross join lateral (select coalesce(sum(k.fee), 0) paid_out from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts dp on dp.id = k.payout_id
                                   where k.rx_invoice_id = i.id and k.doctor_key = p_doctor and dp.status = 'approved') po
              cross join lateral (select coalesce(sum(l.debit), 0) prior from clinic_reception.journal j
                                    join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120' and l.debit > 0
                                   where j.workspace_id = q.workspace_id and j.source in ('service_void_doctor', 'doctor_credit_note')
                                     and j.dimensions->>'invoice_id' = i.id::text and j.source_id <> q.id and j.created_at < rv.at) pr
             where q.status = 'approved' and q.kind in ('service_void', 'credit_note') and rv.rev > 0 and po.paid_out > 0
               and not exists (select 1 from clinic_reception.journal j2 join clinic_reception.journal_lines l2 on l2.entry_id = j2.id and l2.account = '1194' and l2.debit > 0
                                where j2.workspace_id = q.workspace_id and (j2.source_id = q.id or j2.dimensions->>'request_id' = q.id::text))) z
     where z.debt > 0) t;
  v_n := jsonb_array_length(v_debts);
  if v_n = 0 then return jsonb_build_object('debts', '[]'::jsonb, 'total', 0, 'remaining', 0); end if;
  for k in 0 .. v_n - 1 loop
    v_rem := v_rem || (v_debts->k->>'amount')::numeric; v_at := v_at || (v_debts->k->>'at')::timestamptz; v_logs := v_logs || '[]'::jsonb;
    v_case := v_case || nullif(v_debts->k->>'invoice_id', '')::uuid;
    v_total := v_total + (v_debts->k->>'amount')::numeric;
  end loop;
  -- his later fees pay the debts back, oldest debt first
  for ac in select j.id, j.created_at, l.credit amount, j.source, coalesce(i1.id, i2.id) invoice_id
              from clinic_reception.journal j
              join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120' and l.credit > 0
              join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
              join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id and p.doctor_key = p_doctor
              left join clinic_reception.invoices i1 on i1.id = nullif(j.dimensions->>'invoice_id', '')::uuid
              left join clinic_reception.invoices i2 on i2.order_id = j.source_id
             where j.source in ('doctor_fee', 'referral_fee', 'home_nurse_fee') and j.created_at >= v_at[1]
             order by j.created_at, j.id loop
    v_left := ac.amount;
    for k in 1 .. v_n loop
      exit when v_left <= 0;
      -- a later fee pays the debt back; never the debt's own case fee (same timestamp inside one transaction / clock tick)
      continue when v_rem[k] <= 0 or v_at[k] > ac.created_at or ac.invoice_id is not distinct from v_case[k];
      v_take := least(v_left, v_rem[k]); v_rem[k] := v_rem[k] - v_take; v_left := v_left - v_take;
      v_logs[k] := v_logs[k] || jsonb_build_array(jsonb_build_object('kind', 'fee', 'amount', v_take, 'at', ac.created_at, 'invoice_id', ac.invoice_id,
                     'reference', clinic_reception.refund_rx(ac.invoice_id),
                     'service', (select coalesce(o.snapshot->>'name', i.description) from clinic_reception.invoices i left join clinic_reception.orders o on o.id = i.order_id where i.id = ac.invoice_id),
                     'fee', ac.amount, 'left', v_rem[k]));
    end loop;
  end loop;
  -- what doctor_balance already took from dues that were not paid out yet (the books net the debt at once)
  for k in 1 .. v_n loop v_fifo := v_fifo + v_rem[k]; end loop;
  v_owed := greatest(0, -clinic_finance.doctor_balance(p_doctor));
  v_gap := v_fifo - v_owed;
  if v_gap > 0 then
    for k in 1 .. v_n loop
      exit when v_gap <= 0;
      continue when v_rem[k] <= 0;
      v_take := least(v_gap, v_rem[k]); v_rem[k] := v_rem[k] - v_take; v_gap := v_gap - v_take;
      v_logs[k] := v_logs[k] || jsonb_build_array(jsonb_build_object('kind', 'earlier_dues', 'amount', v_take, 'at', v_at[k], 'invoice_id', null, 'reference', null,
                     'service', null, 'fee', null, 'left', v_rem[k]));
    end loop;
  end if;
  v_fifo := 0;
  for k in 1 .. v_n loop
    v_out := v_out || jsonb_build_array((v_debts->(k - 1)) || jsonb_build_object('remaining', v_rem[k], 'deductions', v_logs[k],
               'case', (select pt.name from clinic_reception.invoices i join clinic_reception.patients pt on pt.id = i.patient_id where i.id = nullif(v_debts->(k - 1)->>'invoice_id', '')::uuid),
               'service', (select coalesce(o.snapshot->>'name', i.description) from clinic_reception.invoices i left join clinic_reception.orders o on o.id = i.order_id
                            where i.id = nullif(v_debts->(k - 1)->>'invoice_id', '')::uuid)));
    v_fifo := v_fifo + v_rem[k];
  end loop;
  return jsonb_build_object('debts', v_out, 'total', v_total, 'remaining', v_fifo);
end $$;
revoke all on function clinic_finance.doctor_debts(text) from public, anon, authenticated;

create function public.clinic_reception_doctor_debts(p_workspace uuid, p_provider uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_prov clinic_reception.providers%rowtype;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول'; end if;
  if public.money_scope() = 'none' then raise exception 'حساب الطبيب متاح للاستقبال والحسابات بس' using errcode = '42501'; end if;
  if not clinic_reception.correction_staff() then perform clinic_reception.access(p_workspace, 'book'); end if;
  select * into v_prov from clinic_reception.providers where id = p_provider and workspace_id = p_workspace;
  if not found then raise exception 'الطبيب غير موجود'; end if;
  return clinic_finance.doctor_debts(v_prov.doctor_key) || jsonb_build_object('provider_id', v_prov.id, 'name', v_prov.name);
end $$;
revoke all on function public.clinic_reception_doctor_debts(uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_debts(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------- the screen's server
create function public.clinic_reception_refund_settlement(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb, p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); p jsonb := coalesce(p_payload, '{}'::jsonb); ws uuid := p_workspace; fin boolean; q text; v jsonb;
  s clinic_reception.refund_settlements%rowtype; v_inv clinic_reception.invoices%rowtype; v_sh clinic_reception.shifts%rowtype;
  v_amt numeric; v_at timestamptz; v_who uuid; v_ch text; v_ref text; v_kind text; v_reason text; v_pol text; v_rid uuid; v_sid uuid;
  v_fs uuid; v_m text; v_e uuid; v_no text;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if public.money_scope() = 'none' then raise exception 'الشاشة دي للاستقبال والحسابات بس' using errcode = '42501'; end if;
  fin := clinic_reception.correction_staff();
  if not fin and not public.has_role('reception') then raise exception 'الشاشة دي للاستقبال والحسابات بس' using errcode = '42501'; end if;
  if ws is null then select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1; end if;
  if ws is null then raise exception 'مساحة الاستقبال مش موجودة'; end if;
  if not fin then perform clinic_reception.access(ws, 'book'); end if;

  if p_action = 'cases' then
    q := nullif(btrim(coalesce(p->>'q', '')), '');
    return jsonb_build_object('workspace_id', ws, 'cases', coalesce((select jsonb_agg(c order by (c->>'created_at') desc) from (
      select jsonb_build_object('invoice_id', i.id, 'reference', 'RX-' || i.invoice_no, 'patient', pt.name, 'file_no', pt.file_no, 'phone', pt.phone,
               'service', coalesce(o.snapshot->>'name', i.description), 'doctor', pr.name, 'amount', i.amount, 'created_at', i.created_at,
               'paid', (select coalesce(sum(al.amount), 0) from clinic_reception.allocations al where al.invoice_id = i.id)) c
        from clinic_reception.invoices i
        join clinic_reception.patients pt on pt.id = i.patient_id
        left join clinic_reception.orders o on o.id = i.order_id
        left join clinic_reception.providers pr on pr.id = o.provider_id
       where i.workspace_id = ws and i.kind = 'service'
         and exists (select 1 from clinic_reception.allocations al where al.invoice_id = i.id)
         and (q is null and i.created_at > now() - interval '60 days'
              or q is not null and ('RX-' || i.invoice_no = upper(q) or i.invoice_no::text = q or pt.name ilike '%' || q || '%' or pt.file_no ilike '%' || q || '%'
                                    or pt.phone like '%' || q || '%' or coalesce(o.snapshot->>'name', i.description) ilike '%' || q || '%'))
       order by i.created_at desc limit 40) t), '[]'::jsonb));

  elsif p_action = 'options' then
    return jsonb_build_object('workspace_id', ws, 'me', me, 'finance', fin, 'can_decide', clinic_finance.allowed('review'),
      'staff', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'name', clinic_reception.admin_name(a.id), 'role', a.role) order by clinic_reception.admin_name(a.id))
                          from public.admins a where a.active), '[]'::jsonb),
      'shifts', coalesce((select jsonb_agg(jsonb_build_object('id', sh.id, 'cashier_id', sh.cashier_id, 'owner', clinic_reception.admin_name(sh.cashier_id),
                                  'register', rg.name, 'opened_at', sh.opened_at) order by sh.opened_at desc)
                          from clinic_reception.shifts sh join clinic_reception.registers rg on rg.id = sh.register_id
                         where sh.workspace_id = ws and sh.status = 'open'), '[]'::jsonb));

  elsif p_action = 'quote' then
    return clinic_reception.refund_settlement_quote(ws, p);

  elsif p_action = 'file' then
    if p_token is null then raise exception 'مفتاح الطلب مطلوب'; end if;
    select * into s from clinic_reception.refund_settlements x where x.workspace_id = ws and x.created_by = me and x.token = p_token;
    if found then return clinic_reception.refund_settlement_row(s); end if;
    v_amt := nullif(p->>'amount', '')::numeric; v_at := nullif(p->>'paid_at', '')::timestamptz; v_who := nullif(p->>'paid_by', '')::uuid;
    v_ch := p->>'channel'; v_ref := nullif(btrim(coalesce(p->>'reference', '')), ''); v_kind := p->>'reason_kind';
    v_reason := btrim(coalesce(p->>'reason', '')); v_pol := p->>'fee_policy'; v_sid := nullif(p->>'shift_id', '')::uuid;
    if v_amt is null or v_amt <= 0 or v_amt <> round(v_amt, 2) then raise exception 'اكتب المبلغ اللي رجع'; end if;
    if v_at is null or v_at > now() + interval '5 minutes' then raise exception 'اكتب امتى اتدفع (التاريخ والساعة) — مش في المستقبل'; end if;
    if v_who is null or not exists (select 1 from public.admins a where a.id = v_who and a.active) then raise exception 'اختار مين اللي دفع'; end if;
    if v_ch is null or v_ch not in ('shift', 'instapay', 'bank', 'pocket') then raise exception 'اختار اتدفع منين'; end if;
    if v_kind is null or v_kind not in ('service', 'price', 'wait', 'other') then raise exception 'اختار سبب الاسترداد' using hint = 'reason_required'; end if;
    if length(v_reason) < 5 then raise exception 'اكتب السبب (5 حروف على الأقل)' using hint = 'reason_required'; end if;
    if v_pol is null or v_pol not in ('center', 'doctor') then raise exception 'اختار الأتعاب على مين'; end if;
    select * into v_inv from clinic_reception.invoices where id = nullif(p->>'invoice_id', '')::uuid and workspace_id = ws and kind = 'service' for update;
    if not found then raise exception 'اختار الحالة (فاتورة خدمة اتنفذت)'; end if;
    if v_at < v_inv.created_at - interval '1 minute' then raise exception 'وقت الدفع قبل الحالة نفسها — راجع التاريخ'; end if;
    if exists (select 1 from clinic_reception.requests x where x.workspace_id = ws and x.subject_id = v_inv.id and x.kind in ('service_void', 'credit_note') and x.status = 'pending') then
      raise exception 'فيه طلب على نفس الحالة مستني المراجعة'; end if;
    if v_ch = 'shift' then
      select * into v_sh from clinic_reception.shifts where id = v_sid and workspace_id = ws;
      if not found or v_sh.status <> 'open' then raise exception 'الدرج ده اتقفل — الوردية المقفولة ما بتتعدلش. اختار «من جيب» الموظف أو اتكلم مع الحسابات'; end if;
      if v_sh.cashier_id <> v_who then raise exception 'الدرج ده مش وردية الموظف اللي دفع'; end if;
    else v_sid := null; end if;
    if v_ch in ('instapay', 'bank') then
      if v_ref is null or length(v_ref) < 2 then raise exception 'اكتب رقم العملية / التحويل'; end if;
      perform clinic_reception.check_money_reference(ws, v_ch, v_ref, 'out');
    end if;
    v := clinic_reception.refund_settlement_quote(ws, p || jsonb_build_object('amount', v_amt, 'fee_policy', v_pol, 'channel', v_ch, 'shift_id', v_sid, 'paid_by', v_who, 'paid_at', v_at));
    if v_amt > (v->>'refundable')::numeric then raise exception 'المبلغ أكبر من اللي ينفع يرجع على الحالة دي (% ج)', v->>'refundable'; end if;
    insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
      values (ws, 'credit_note', v_inv.id, v_amt,
              jsonb_build_object('scope', 'service', 'settlement', jsonb_build_object('fee_policy', v_pol, 'channel', v_ch, 'paid_at', v_at, 'paid_by', v_who,
                                 'timing', v->>'timing', 'reason_kind', v_kind)),
              'تسوية استرداد اتدفع خلاص — ' || clinic_reception.refund_reason_label(v_kind) || ': ' || v_reason || ' — '
                || clinic_reception.refund_channel_label(v_ch, clinic_reception.admin_name(v_who)) || ' — الأتعاب: ' || case v_pol when 'center' then 'المركز يتحمّل' else 'تتحصّل من الطبيب' end,
              coalesce(v_ref, clinic_reception.refund_channel_label(v_ch, clinic_reception.admin_name(v_who))), me)
      returning id into v_rid;
    insert into clinic_reception.refund_settlements(workspace_id, token, request_id, invoice_id, amount, paid_at, paid_by, channel, shift_id, reference,
        reason_kind, reason, fee_policy, timing, origin_shift_id, quote, created_by)
      values (ws, p_token, v_rid, v_inv.id, v_amt, v_at, v_who, v_ch, v_sid, v_ref, v_kind, v_reason, v_pol, v->>'timing',
              nullif(v#>>'{origin,shift_id}', '')::uuid, v, me) returning * into s;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (ws, me, 'refund_settlement_filed', s.id, jsonb_build_object('request_id', v_rid, 'amount', v_amt, 'channel', v_ch, 'fee_policy', v_pol));
    return clinic_reception.refund_settlement_row(s);

  elsif p_action = 'list' then
    return jsonb_build_object('rows', coalesce((select jsonb_agg(clinic_reception.refund_settlement_row(x) order by x.created_at desc) from (
      select * from clinic_reception.refund_settlements y where y.workspace_id = ws and (fin or y.created_by = me or y.paid_by = me)
       order by y.created_at desc limit 80) x), '[]'::jsonb), 'me', me, 'can_decide', clinic_finance.allowed('review'));

  elsif p_action = 'custody' then
    if not fin then raise exception 'العهد بتاعة الموظفين للحسابات بس' using errcode = '42501'; end if;
    return jsonb_build_object('rows', coalesce((select jsonb_agg(clinic_reception.refund_settlement_row(x) order by x.decided_at) from clinic_reception.refund_settlements x
                                                  where x.custody_status = 'owed'), '[]'::jsonb), 'me', me,
      'treasuries', coalesce((select jsonb_agg(jsonb_build_object('id', fs.id, 'register', rg.name, 'owner', clinic_reception.admin_name(fs.cashier_id)) order by rg.name)
                               from clinic_finance.shifts fs join clinic_finance.registers rg on rg.id = fs.register_id
                              where fs.status = 'open' and fs.ended_at is null and rg.treasury_kind = 'main'), '[]'::jsonb));

  elsif p_action = 'repay' then
    if not fin then raise exception 'رجوع العهدة للحسابات بس' using errcode = '42501'; end if;
    select * into s from clinic_reception.refund_settlements where id = nullif(p->>'id', '')::uuid and status = 'approved' and channel = 'pocket' for update;
    if not found then raise exception 'العهدة دي مش موجودة'; end if;
    if s.custody_status = 'repaid' then return clinic_reception.refund_settlement_row(s); end if;
    if s.paid_by = me then raise exception 'مينفعش ترجّع العهدة لنفسك — حد تاني من الحسابات يصرفها' using errcode = '42501'; end if;
    v_m := p->>'method'; v_ref := nullif(btrim(coalesce(p->>'reference', '')), '');
    if v_m is null or v_m not in ('cash', 'bank', 'instapay') then raise exception 'اختار هترجّعها إزاي'; end if;
    if v_m = 'cash' then
      v_fs := nullif(p->>'treasury_shift_id', '')::uuid;
      if v_fs is null then raise exception 'اختار الخزينة اللي هتصرف منها'; end if;
      v_e := clinic_finance.post('refund_custody_repay', s.id, 'رجوع عهدة ' || clinic_reception.admin_name(s.paid_by) || ' — استرداد ' || clinic_reception.refund_rx(s.invoice_id),
                                 v_fs, '2135', '1111', s.amount);
    else
      if v_ref is null or length(v_ref) < 2 then raise exception 'اكتب رقم العملية / التحويل'; end if;
      perform clinic_reception.check_money_reference(s.workspace_id, v_m, v_ref, 'out', s.id);
      v_e := clinic_finance.post('refund_custody_repay', s.id, 'رجوع عهدة ' || clinic_reception.admin_name(s.paid_by) || ' — استرداد ' || clinic_reception.refund_rx(s.invoice_id)
                                 || ' — ' || v_ref, null, '2135', '1112', s.amount);
    end if;
    v_no := 'RSC-' || upper(left(replace(s.id::text, '-', ''), 8));
    update clinic_reception.refund_settlements set custody_status = 'repaid', repaid_at = now(), repaid_by = me, repay_method = v_m, repay_reference = v_ref,
           repay_entry_id = v_e, repay_no = v_no where id = s.id returning * into s;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (s.workspace_id, me, 'refund_custody_repaid', s.id, jsonb_build_object('amount', s.amount, 'method', v_m, 'to', s.paid_by));
    return clinic_reception.refund_settlement_row(s);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_refund_settlement(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_refund_settlement(uuid, text, jsonb, uuid) to authenticated;
-- <<< body <<<

notify pgrst, 'reload schema';
commit;
