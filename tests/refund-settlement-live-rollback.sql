-- Live dry-run for 20261207850000_refund_settlement.sql («تسوية استرداد اتدفع خلاص» + «الأتعاب على مين؟» + doctor debts) — self-contained:
-- the migration body verbatim (without begin/commit), then the whole cycle with REAL roles (a plain reception user, Mariam = accountant,
-- the financial manager, and an account WITHOUT access — customer service, else any account whose money scope is 'none') on real live
-- cases, then ROLLBACK. Inside the transaction only: when no approved desk payout covers case A, one line «the doctor took 80 % of this
-- fee» is added to an existing approved payout; when no receipt of today sits on an open drawer, case B's receipt is moved to one (or a
-- test drawer is opened) for the same-shift / other-shift timings; a test doctor fee of 140 is posted to show the automatic netting.
-- Nothing stays: settlements, requests, postings (credit note, money out, custody, doctor debt, offset), fixtures — all rolled back.
begin;
set local lock_timeout = '5s';
-- ===== migration 20261207850000 body (verbatim, without begin/commit) =====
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

-- ===== the checks (REAL roles; everything below is rolled back) =====
create temp table rs_result(step text, ok boolean, detail text) on commit drop;
do $$
declare ws uuid; rec uuid; rec_u uuid; mar uuid := '55b4f324-bb44-4890-9a4c-e5b4fcb1f750'; mar_u uuid; fm uuid; fm_u uuid; na uuid; na_u uuid;
  invA uuid; provA uuid; keyA text; feeA numeric; amtA numeric; payA uuid; oshA uuid; oshA_row jsonb; invB uuid; amtB numeric; invC uuid; amtC numeric;
  sh_open uuid; sh_cashier uuid; sh2 uuid; qa jsonb; v_next numeric := 140; v_before numeric; po uuid; x jsonb; y jsonb; z jsonb; rid uuid; sid uuid; sid2 uuid; sid3 uuid; n int; e text; dbt numeric; t0 timestamptz;
  fee_id uuid; fee_inv uuid; drw clinic_reception.shifts%rowtype; v_ref text := 'TEST-RS-' || left(replace(gen_random_uuid()::text, '-', ''), 10);
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  select a.user_id into mar_u from public.admins a where a.id = mar and a.active;
  select a.id, a.user_id into fm, fm_u from public.admins a where a.active and a.role = 'financial_manager' and a.user_id is not null order by a.created_at, a.id limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec, rec_u
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec is null then raise exception 'no plain reception account to test with'; end if;
  -- a role WITHOUT access: customer service (plain), else any active signed-in account whose money scope is 'none' under its own claims
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'customer_service', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into na, na_u
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'customer_service' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if na is null then
    for na, na_u in select xr_a.id, xr_a.user_id from public.admins xr_a where xr_a.active and xr_a.user_id is not null
                       and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception'))
                     order by xr_a.created_at, xr_a.id loop
      perform set_config('request.jwt.claims', jsonb_build_object('sub', na_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', na_u::text, true);
      exit when public.money_scope() = 'none';
      na := null; na_u := null;
    end loop;
  end if;
  insert into rs_result values ('00 roles: live workspace, plain reception, Mariam (accountant), financial manager, a no-access account',
    ws is not null and rec_u is not null and mar_u is not null and fm_u is not null and na_u is not null,
    'rec ' || coalesce(rec::text, '-') || ' · fm ' || coalesce(fm::text, '-') || ' · no-access ' || coalesce(na::text, '-'));

  -- case A: a recent paid service of a doctor with a contract key, fee posted, nothing pending / approved on it, no insurer
  select i.id, o.provider_id, p.doctor_key, o.doctor_fee, least(i.amount, (select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = i.id))
    into invA, provA, keyA, feeA, amtA
    from clinic_reception.invoices i join clinic_reception.orders o on o.id = i.order_id join clinic_reception.providers p on p.id = o.provider_id
   where i.workspace_id = ws and i.kind = 'service' and o.status = 'completed' and o.doctor_fee > 0 and p.doctor_key is not null
     and coalesce(i.payer_amount, 0) = 0 and clinic_reception.due(i.id) = 0 and i.created_at < date_trunc('day', now() at time zone 'Africa/Cairo') at time zone 'Africa/Cairo'
     and i.created_at > now() - interval '25 days'
     and not exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id)
     and not exists (select 1 from clinic_reception.requests q where q.subject_id = i.id and q.status in ('pending', 'approved'))
     and exists (select 1 from clinic_reception.journal j where j.workspace_id = ws and j.source = 'doctor_fee' and j.source_id = o.id)
     and exists (select 1 from clinic_reception.allocations al join clinic_reception.payments py on py.id = al.payment_id where al.invoice_id = i.id and py.package_id is null)
   order by exists (select 1 from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts dp on dp.id = k.payout_id where k.rx_invoice_id = i.id and dp.status = 'approved') desc,
            i.created_at desc limit 1;
  if invA is null then raise exception 'no paid live case to test with'; end if;
  select py.id, py.shift_id into payA, oshA from clinic_reception.allocations al join clinic_reception.payments py on py.id = al.payment_id where al.invoice_id = invA order by py.created_at desc limit 1;
  select to_jsonb(sh) into oshA_row from clinic_reception.shifts sh where sh.id = oshA;
  -- the doctor «took» part of A's fee (in-txn only when no approved payout covers it): an approved payout row of ANY doctor + this case line
  if not exists (select 1 from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts dp on dp.id = k.payout_id where k.rx_invoice_id = invA and dp.status = 'approved') then
    select dp.id into po from clinic_finance.doctor_payouts dp where dp.status = 'approved' order by dp.created_at desc limit 1;
    insert into clinic_finance.desk_payout_rx(payout_id, rx_invoice_id, doctor_key, fee) values (po, invA, keyA, round(feeA * 0.8, 2));
  end if;

  -- 01 the no-access account is refused everywhere
  perform set_config('request.jwt.claims', jsonb_build_object('sub', na_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', na_u::text, true);
  n := 0;
  begin perform public.clinic_reception_refund_settlement(ws, 'quote', jsonb_build_object('invoice_id', invA), null); exception when others then n := n + 1; end;
  begin perform public.clinic_reception_refund_settlement(ws, 'file', jsonb_build_object('invoice_id', invA), gen_random_uuid()); exception when others then n := n + 1; end;
  begin perform public.clinic_reception_doctor_debts(ws, provA); exception when others then n := n + 1; end;
  insert into rs_result values ('01 no-access account refused (quote / file / doctor debts)', n = 3, n || ' of 3 refused');

  -- 02..04 the three timings (read only)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
  begin
    x := public.clinic_reception_refund_settlement(ws, 'quote', jsonb_build_object('invoice_id', invA, 'amount', amtA, 'fee_policy', 'doctor', 'channel', 'pocket', 'paid_by', rec, 'paid_at', now()), null);
    insert into rs_result values ('02 timing «يوم تاني» (case of an earlier day refunded today)', x->>'timing' = 'other_day' and (x->>'debt')::numeric >= 0
      and (x->>'debt')::numeric = least((x->>'fee_reversed')::numeric, greatest(0, (x->>'paid_out')::numeric - greatest(0, (x->>'fee')::numeric - (x->>'fee_prior_reversed')::numeric - (x->>'fee_reversed')::numeric))),
      x->>'reference' || ' fee ' || (x->>'fee') || ' reversed ' || (x->>'fee_reversed') || ' paid out ' || (x->>'paid_out') || ' debt ' || (x->>'debt'));
  exception when others then insert into rs_result values ('02 timing «يوم تاني» (case of an earlier day refunded today)', false, sqlerrm); end;
  -- a receipt of today on an open drawer (moved inside this transaction when there is none)
  select sh.id, sh.cashier_id into sh_open, sh_cashier from clinic_reception.shifts sh where sh.workspace_id = ws and sh.status = 'open' order by sh.opened_at desc limit 1;
  select i.id, least(i.amount, (select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = i.id)) into invB, amtB
    from clinic_reception.invoices i join clinic_reception.orders o on o.id = i.order_id
   where i.workspace_id = ws and i.kind = 'service' and i.id <> invA and coalesce(i.payer_amount, 0) = 0 and clinic_reception.due(i.id) = 0 and i.amount >= 20
     and not exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id)
     and not exists (select 1 from clinic_reception.requests q where q.subject_id = i.id and q.status in ('pending', 'approved'))
     and exists (select 1 from clinic_reception.allocations al join clinic_reception.payments py on py.id = al.payment_id where al.invoice_id = i.id and py.package_id is null)
   order by i.created_at desc limit 1;
  if sh_open is null then
    insert into clinic_reception.shifts(workspace_id, register_id, cashier_id, status, opened_at)
      select ws, rg.id, rec, 'open', now() - interval '1 hour' from clinic_reception.registers rg where rg.workspace_id = ws order by rg.name limit 1 returning id, cashier_id into sh_open, sh_cashier;
  end if;
  update clinic_reception.payments py set shift_id = sh_open, created_at = now() - interval '1 minute'
   where py.id = (select al.payment_id from clinic_reception.allocations al join clinic_reception.payments p2 on p2.id = al.payment_id where al.invoice_id = invB and p2.package_id is null order by p2.created_at desc limit 1);
  begin
    x := public.clinic_reception_refund_settlement(ws, 'quote', jsonb_build_object('invoice_id', invB, 'amount', amtB, 'channel', 'shift', 'shift_id', sh_open, 'paid_by', sh_cashier, 'paid_at', now()), null);
    insert into rs_result values ('03 timing «نفس الوردية ولسه مفتوحة»', x->>'timing' = 'same_shift', coalesce(x->>'timing', '-') || ' · ' || coalesce(x#>>'{origin,owner}', '-'));
    -- another drawer: an existing open shift other than the collecting one, else a test shift opened here on another register
    select sh.id into sh2 from clinic_reception.shifts sh where sh.workspace_id = ws and sh.status = 'open' and sh.id <> sh_open order by sh.opened_at desc limit 1;
    if sh2 is null then
      insert into clinic_reception.shifts(workspace_id, register_id, cashier_id, status, opened_at)
        select ws, rg.id, mar, 'open', now() - interval '1 minute' from clinic_reception.registers rg
         where rg.workspace_id = ws order by (rg.id = (select register_id from clinic_reception.shifts where id = sh_open)), rg.name limit 1
        returning id into sh2;
    end if;
    x := public.clinic_reception_refund_settlement(ws, 'quote', jsonb_build_object('invoice_id', invB, 'amount', amtB, 'channel', 'shift', 'shift_id', sh2, 'paid_by', fm, 'paid_at', now()), null);
    y := public.clinic_reception_refund_settlement(ws, 'quote', jsonb_build_object('invoice_id', invB, 'amount', amtB, 'channel', 'pocket', 'paid_by', sh_cashier, 'paid_at', now()), null);
    insert into rs_result values ('04 timing «وردية تانية في نفس اليوم» (another drawer; and a pocket refund by the collecting cashier)',
      x->>'timing' = 'other_shift' and y->>'timing' = 'other_shift' and x#>>'{origin,shift_id}' = sh_open::text and x#>>'{paying,shift_id}' = sh2::text,
      'drawer: ' || coalesce(x->>'timing', '-') || ' · حصّلها ' || coalesce(x#>>'{origin,owner}', '-') || ' (' || sh_open || ') ← رجّعها ' || coalesce(x#>>'{paying,owner}', '-') || ' (' || sh2 || ')'
      || ' · pocket: ' || coalesce(y->>'timing', '-'));
  exception when others then insert into rs_result values ('03/04 timings same shift / other shift', false, sqlerrm); end;

  -- 05 reason required
  begin
    perform public.clinic_reception_refund_settlement(ws, 'file', jsonb_build_object('invoice_id', invA, 'amount', amtA, 'paid_at', now() - interval '10 minutes', 'paid_by', rec,
      'channel', 'pocket', 'reason_kind', 'service', 'reason', '', 'fee_policy', 'doctor'), gen_random_uuid());
    insert into rs_result values ('05 reason required', false, 'filed without a reason');
  exception when others then insert into rs_result values ('05 reason required', sqlerrm like '%السبب%', sqlerrm); end;

  -- 06 the reception files A (refunded from her pocket, the doctor pays his share back)
  t0 := clock_timestamp();
  begin
    qa := public.clinic_reception_refund_settlement(ws, 'quote', jsonb_build_object('invoice_id', invA, 'amount', amtA, 'fee_policy', 'doctor', 'channel', 'pocket', 'paid_by', rec), null);
    x := public.clinic_reception_refund_settlement(ws, 'file', jsonb_build_object('invoice_id', invA, 'amount', amtA, 'paid_at', now() - interval '10 minutes', 'paid_by', rec,
      'channel', 'pocket', 'reason_kind', 'service', 'reason', 'تجربة: المريض اشتكى من الخدمة وأخد فلوسه', 'fee_policy', 'doctor'), gen_random_uuid());
    sid := (x->>'id')::uuid; rid := (x->>'request_id')::uuid;
    insert into rs_result values ('06 reception files it → a pending «إشعار دائن», nothing posted',
      x->>'status' = 'pending' and (select kind = 'credit_note' and status = 'pending' from clinic_reception.requests where id = rid)
      and not exists (select 1 from clinic_reception.journal j where j.source_id in (sid, rid)), x->>'reference' || ' ' || (x->>'timing'));
  exception when others then insert into rs_result values ('06 reception files it → a pending «إشعار دائن», nothing posted', false, sqlerrm); end;

  -- 07 maker ≠ checker (the reception itself) and the accountant cannot approve a money request
  n := 0;
  begin perform public.clinic_reception_command(ws, 'request_review', jsonb_build_object('id', rid, 'approve', true, 'note', 'تجربة'), gen_random_uuid()); exception when others then n := n + 1; e := sqlerrm; end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin perform public.clinic_reception_command(ws, 'request_review', jsonb_build_object('id', rid, 'approve', true, 'note', 'تجربة'), gen_random_uuid()); exception when others then n := n + 1; end;
  insert into rs_result values ('07 maker ≠ checker; the accountant cannot approve', n = 2 and (select status from clinic_reception.requests where id = rid) = 'pending', coalesce(e, '-'));

  -- 08 the financial manager approves → credit note + money out (pocket custody) + doctor debt, booked today
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin
    perform public.clinic_reception_command(ws, 'request_review', jsonb_build_object('id', rid, 'approve', true, 'note', 'تجربة اعتماد'), gen_random_uuid());
    select x2.debt_amount into dbt from clinic_reception.refund_settlements x2 where x2.id = sid;
    select jsonb_build_object(
      'request', (select status from clinic_reception.requests where id = rid),
      'settlement', (select status from clinic_reception.refund_settlements where id = sid),
      'custody', (select custody_status from clinic_reception.refund_settlements where id = sid),
      'cr2135', (select coalesce(sum(l.credit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.source = 'refund_settlement' and j.source_id = sid and l.account = '2135'),
      'dr2150', (select coalesce(sum(l.debit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.source = 'refund_settlement' and j.source_id = sid and l.account = '2150'),
      'credit_note', (select coalesce(sum(l.credit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.source in ('credit_note_credit', 'credit_note_ar') and j.source_id = rid and l.account in ('2150', '1122')),
      'fee_reversed', (select coalesce(sum(l.debit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.source = 'doctor_credit_note' and j.source_id = rid and l.account = '2120'),
      'debt_1194', (select coalesce(sum(l.debit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '1194'
                     where j.source_id in (sid, rid) or j.dimensions->>'request_id' = rid::text),
      'not_today', (select count(*) from clinic_reception.journal j where j.source_id in (sid, rid) and clinic_reception.cairo_day(j.created_at) <> clinic_reception.cairo_day(now()))) into z;
    -- expected: the money = the amount; the debt = only the part of the reversed fee he had already TAKEN (paid out), from the quote
    insert into rs_result values ('08 FM approves: credit note, pocket → custody 2135, settlement approved, booked today',
      z->>'request' = 'approved' and z->>'settlement' = 'approved' and z->>'custody' = 'owed' and (z->>'cr2135')::numeric = amtA and (z->>'dr2150')::numeric = amtA
      and (z->>'credit_note')::numeric = amtA and (z->>'not_today')::int = 0,
      'expected amount ' || amtA || ' · got ' || z::text);
    insert into rs_result values ('09 «تتحصّل من الطبيب»: fee reversed pro-rata; ONLY the paid-out part is the 1194 debt (tagged with the case + reason)',
      (z->>'fee_reversed')::numeric = (qa->>'fee_reversed')::numeric and dbt = (qa->>'debt')::numeric and (z->>'debt_1194')::numeric = dbt
      and (dbt = 0 or exists (select 1 from clinic_reception.journal j where j.source = 'doctor_receivable_refund' and j.source_id = sid and j.dimensions->>'invoice_id' = invA::text
                                and j.description like '%' || (select x3.reason from clinic_reception.refund_settlements x3 where x3.id = sid) || '%')),
      'fee ' || (qa->>'fee') || ' · paid out ' || (qa->>'paid_out') || ' · reversed expected ' || (qa->>'fee_reversed') || ' got ' || (z->>'fee_reversed')
      || ' · debt expected ' || (qa->>'debt') || ' (cancelled ' || (qa->>'fee_cancelled') || ') got ' || dbt || ' / 1194 ' || (z->>'debt_1194')
      || ' · ' || coalesce((select j.description from clinic_reception.journal j where j.source = 'doctor_receivable_refund' and j.source_id = sid), 'no 1194 row'));
  exception when others then insert into rs_result values ('08 FM approves: credit note, pocket → custody 2135, settlement approved', false, sqlerrm); end;

  -- 10 the closed shift of the original receipt is untouched
  insert into rs_result values ('10 the original (closed) shift is never edited', oshA is null or ((select to_jsonb(sh) from clinic_reception.shifts sh where sh.id = oshA) = oshA_row
      and not exists (select 1 from clinic_reception.journal j where j.created_at >= now() and j.dimensions->>'shift_id' = oshA::text)), coalesce(oshA_row->>'status', 'no shift'));

  -- 11 the doctor's debts: the refund line, then his next fee nets it (real offset row + a log row)
  begin
    x := public.clinic_reception_doctor_debts(ws, provA);
    select (z2->>'remaining')::numeric into dbt from jsonb_array_elements(x->'debts') z2 where z2->>'kind' = 'refund' and z2->>'invoice_id' = invA::text;
    insert into rs_result values ('11 «حساب الطبيب» shows «مديونية: استرداد RX-…»', (select count(*) from jsonb_array_elements(x->'debts') z2 where z2->>'invoice_id' = invA::text and z2->>'kind' = 'refund') = 1
      or (select debt_amount from clinic_reception.refund_settlements where id = sid) = 0, 'remaining ' || coalesce(dbt::text, '-') || ' of total ' || (x->>'remaining'));
    v_before := (x->>'remaining')::numeric;
    fee_id := gen_random_uuid();
    select i.id into fee_inv from clinic_reception.invoices i join clinic_reception.orders o on o.id = i.order_id where o.provider_id = provA and i.id <> invA order by i.created_at desc limit 1;
    perform clinic_reception.post(ws, 'doctor_fee', fee_id, 'تجربة: أتعاب جديدة', '5111', '2120', v_next, jsonb_build_object('provider_id', provA, 'invoice_id', fee_inv));
    y := public.clinic_reception_doctor_debts(ws, provA);
    insert into rs_result values ('12 the next fee nets the debt automatically (offset row + a «fee» log row; remaining = max(0, before − next fee))',
      (y->>'remaining')::numeric = greatest(0, v_before - v_next)
      and (v_before = 0 or (exists (select 1 from clinic_reception.journal j where j.source = 'doctor_receivable_offset' and j.source_id = fee_id)
                            and exists (select 1 from jsonb_array_elements(y->'debts') z2, jsonb_array_elements(z2->'deductions') dd where dd->>'kind' = 'fee' and dd->>'invoice_id' = fee_inv::text))),
      'next fee ' || v_next || ' · remaining ' || v_before || ' → ' || (y->>'remaining') || ' (expected ' || greatest(0, v_before - v_next) || ')'
      || ' · offset ' || coalesce((select sum(l.credit)::text from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '1194'
                                     where j.source = 'doctor_receivable_offset' and j.source_id = fee_id), '0'));
  exception when others then insert into rs_result values ('11/12 doctor debts + auto-netting', false, sqlerrm); end;

  -- 13 RX-189 (Dr. Dina, EMP-000046): the void after payout shows on the same kind of line
  begin
    z := clinic_finance.doctor_debts('EMP-000046');
    insert into rs_result values ('13 RX-189 shows as «إلغاء بعد الصرف» (one line)', (select count(*) from jsonb_array_elements(z->'debts') z2 where z2->>'reference' = 'RX-189') = 1,
      coalesce((select string_agg(z2->>'kind' || ' ' || (z2->>'amount') || ' left ' || (z2->>'remaining'), ' | ') from jsonb_array_elements(z->'debts') z2 where z2->>'reference' = 'RX-189'), 'not found')
      || ' · all: ' || coalesce((select string_agg(z2->>'reference' || '/' || (z2->>'kind'), ', ') from jsonb_array_elements(z->'debts') z2), '-'));
  exception when others then insert into rs_result values ('13 RX-189 shows as «إلغاء بعد الصرف» (one line)', false, sqlerrm); end;

  -- 14 «المركز يتحمّل» via InstaPay, filed by Mariam, approved by the FM: no fee reversal, money out of 1112
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin
    x := public.clinic_reception_refund_settlement(ws, 'file', jsonb_build_object('invoice_id', invB, 'amount', least(amtB, 10), 'paid_at', now() - interval '5 minutes', 'paid_by', mar,
      'channel', 'instapay', 'reference', v_ref, 'reason_kind', 'price', 'reason', 'تجربة: السعر أعلى من المتفق', 'fee_policy', 'center'), gen_random_uuid());
    sid2 := (x->>'id')::uuid;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
    perform public.clinic_reception_command(ws, 'request_review', jsonb_build_object('id', x->>'request_id', 'approve', true, 'note', 'تجربة اعتماد'), gen_random_uuid());
    insert into rs_result values ('14 «المركز يتحمّل»: no fee reversal; InstaPay out of 1112',
      not exists (select 1 from clinic_reception.journal j where j.source = 'doctor_credit_note' and j.source_id = (x->>'request_id')::uuid)
      and exists (select 1 from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.source = 'refund_settlement' and j.source_id = sid2 and l.account = '1112' and l.credit > 0),
      (select status from clinic_reception.refund_settlements where id = sid2));
  exception when others then insert into rs_result values ('14 «المركز يتحمّل»: no fee reversal; InstaPay out of 1112', false, sqlerrm); end;

  -- 15 custody: Mariam pays the reception back (bank, receipt no.); nobody repays himself
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin
    x := public.clinic_reception_refund_settlement(ws, 'repay', jsonb_build_object('id', sid, 'method', 'bank', 'reference', v_ref || '-R'), null);
    insert into rs_result values ('15 the accountant repays the pocket custody (Dr 2135 / Cr 1112) with a receipt no.', x->>'custody_status' = 'repaid' and x->>'repay_no' like 'RSC-%'
      and exists (select 1 from clinic_finance.entries fe join clinic_finance.lines fl on fl.entry_id = fe.id where fe.source = 'refund_custody_repay' and fe.source_id = sid and fl.account = '2135' and fl.debit = amtA),
      x->>'repay_no');
  exception when others then insert into rs_result values ('15 the accountant repays the pocket custody (Dr 2135 / Cr 1112) with a receipt no.', false, sqlerrm); end;
  begin
    select i.id, least(i.amount, (select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = i.id)) into invC, amtC
      from clinic_reception.invoices i
     where i.workspace_id = ws and i.kind = 'service' and i.id not in (invA, invB) and coalesce(i.payer_amount, 0) = 0 and clinic_reception.due(i.id) = 0 and i.amount >= 5
       and not exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id)
       and not exists (select 1 from clinic_reception.requests q where q.subject_id = i.id and q.status in ('pending', 'approved'))
       and exists (select 1 from clinic_reception.allocations al join clinic_reception.payments py on py.id = al.payment_id where al.invoice_id = i.id and py.package_id is null)
     order by i.created_at desc limit 1;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
    x := public.clinic_reception_refund_settlement(ws, 'file', jsonb_build_object('invoice_id', invC, 'amount', least(amtC, 5), 'paid_at', now() - interval '5 minutes', 'paid_by', mar,
      'channel', 'pocket', 'reason_kind', 'wait', 'reason', 'تجربة: انتظار طويل', 'fee_policy', 'center'), gen_random_uuid());
    sid3 := (x->>'id')::uuid;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
    perform public.clinic_reception_command(ws, 'request_review', jsonb_build_object('id', x->>'request_id', 'approve', true, 'note', 'تجربة اعتماد'), gen_random_uuid());
    perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
    begin
      perform public.clinic_reception_refund_settlement(ws, 'repay', jsonb_build_object('id', sid3, 'method', 'bank', 'reference', v_ref || '-S'), null);
      insert into rs_result values ('16 nobody repays his own custody', false, 'Mariam repaid herself');
    exception when others then insert into rs_result values ('16 nobody repays his own custody', sqlerrm like '%لنفسك%', sqlerrm); end;
  exception when others then insert into rs_result values ('16 nobody repays his own custody', false, sqlerrm); end;

  -- 17 the drawer path on a real open drawer (expected cash goes down on that shift) — when a live drawer with proven cash is open now
  select sh.* into drw from clinic_reception.shifts sh where sh.workspace_id = ws and sh.status = 'open' and sh.finance_shift_id is not null
     and clinic_finance.cash_limit(sh.finance_shift_id) >= 1 order by sh.opened_at desc limit 1;
  if drw.id is null then
    insert into rs_result values ('17 drawer refund on an open drawer', true, 'INFO: no open live drawer with cash right now — the drawer path is proven on PGlite (tests/refund-settlement-sql.cjs)');
  else
    begin
      perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
      x := public.clinic_reception_refund_settlement(ws, 'file', jsonb_build_object('invoice_id', invC, 'amount', 1, 'paid_at', now() - interval '2 minutes', 'paid_by', drw.cashier_id,
        'channel', 'shift', 'shift_id', drw.id, 'reason_kind', 'other', 'reason', 'تجربة: من الدرج', 'fee_policy', 'center'), gen_random_uuid());
      perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
      perform public.clinic_reception_command(ws, 'request_review', jsonb_build_object('id', x->>'request_id', 'approve', true, 'note', 'تجربة اعتماد'), gen_random_uuid());
      insert into rs_result values ('17 drawer refund on an open drawer', exists (select 1 from clinic_finance.entries fe join clinic_finance.lines fl on fl.entry_id = fe.id
        where fe.source = 'reception_refund_settlement' and fe.shift_id = drw.finance_shift_id and fl.credit = 1), drw.id::text);
    exception when others then insert into rs_result values ('17 drawer refund on an open drawer', false, sqlerrm); end;
  end if;

  insert into rs_result values ('18 nothing removed: the previous review_operation is kept (saved)',
    to_regprocedure('clinic_reception.review_operation_before_refund_settlement(uuid,jsonb,uuid)') is not null
    and to_regprocedure('clinic_reception.review_operation_before_age_gate(uuid,jsonb,uuid)') is not null, 'ok');
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from rs_result order by step;
do $$ begin if exists (select 1 from rs_result where not ok) then raise exception 'refund settlement live check failed'; end if; end $$;
rollback;
