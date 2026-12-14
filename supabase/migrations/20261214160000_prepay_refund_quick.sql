-- «التحصيل قبل الخدمة + استرداد المقدّم» (owner GO 2026-12-14 «نفذ الباقي بالترتيب», relayed by Finance chat 4; owner refund rule:
-- «قبل ما الخدمة تتنفذ أو الزيارة تخلص المريض ياخد مقدمه براحته من غير سلسلة موافقات — بعد التنفيذ يفضل بطلب واعتماد»). راجعت قرارات المالك.
-- What already exists and is NOT changed: «💵 دفع مقدّم» = «تسجيل تحصيل» with no invoice → patient credit (Dr cash / Cr 2150 in the
-- collector's shift); the deferred trigger uses free credit (clinic_reception.credit_free) at «تنفيذ» (20261204090000); the advance is
-- unapplied patient credit, never revenue; it is never auto-refunded and never forfeited. Refunds AFTER the service: request kind 'refund'
-- + a second reviewer from finance (maker ≠ checker) — unchanged.
-- New:
--   1. «رجّع المقدّم» BEFORE the service (public.clinic_reception_prepay 'refund_quick', idempotent by token, reception «collect»):
--      allowed only for a CASH pure-advance receipt (a collection with no invoice, nothing allocated, no package; credit from a void /
--      credit note / package cancel never qualifies) of a patient still "before service": no order of his executed (also voided after
--      execution) after the receipt or the same day, no service invoice after it or the same day, no visit closed after it; amount ≤ what is left on the receipt
--      (credit_amount − approved / pending refunds on it) and ≤ clinic_reception.credit_free(patient). The money leaves the refunding
--      cashier's OWN open drawer, up to the cash that drawer holds (clinic_reception.cash_limit) — also from a receive-only drawer.
--      Posting = EXACTLY an approved refund: a clinic_reception.requests row kind 'refund' (payload.quick_before_service = true) is filed
--      and approved in the same transaction by the existing body clinic_reception.financial_review_operation (Dr 2150 / Cr cash, shift +
--      register dims → clinic_finance via clinic_reception.post), so reports / shift movements / the finance bridge see an ordinary refund.
--      Only for that request (txn-local clinic_reception.prepay_quick = its id + its prepay_quick_refunds row) two anchored patches let:
--        a. financial_review_operation: the filer approve his own request (maker ≠ checker stays for every other request);
--        b. financial_review_operation: the refund leave a receive-only reception drawer;
--        c. clinic_finance.cash_line_guard: the cash line on that drawer's own open shift, for that amount (the same narrow door as
--           «تسوية استرداد» 20261207850000).
--      Non-cash advance → «رجّعه بطلب استرداد عادي»; after the service / visit end → the request path (the screen explains it).
--   2. «سبب التنفيذ من غير تحصيل» (soft block, the server never blocks an execution): 'execute_check' tells the screen which waiting
--      services of a self-pay patient are not covered by collected credit (exempt: contract / insurance payer — order_quotes, booking
--      payer_kind 'contract' or payer_pending; package entitlements; the doctor's own case — own_patient with patient_owner_provider_id =
--      the order's doctor, or doctor_referral with an internal referrer = the order's doctor, as 20261210900000); 'unpaid_reason' stores
--      the typed reason (5+ characters) as clinic_reception.audit 'unpaid_execute_reason' per service.
--   'access' tells the screen what this person may do (aging / refund) so no button ends in a server refusal.
--   3. «أعمار رصيد المرضى» 'aging' (read only): patients with unapplied credit (2150) 0–29 / 30–59 / 60–89 / 90+ days by the oldest
--      receipt still unapplied (FIFO), last visit — for finance (accountant / financial manager), GM, super admin, reception «manage».
-- Patches keep the previous bodies in clinic_reception.prepay_quick_saved_defs for the exact rollback.
-- Rollback: supabase/rollbacks/20261214160000_prepay_refund_quick.rollback.sql — live dry-run: tests/prepay-refund-quick-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$
declare d text; n int;
  a1 constant text := $a$if not found or r.created_by=p_me or r.status<>'pending'$a$;
  a2 constant text := $a$if reg.direction='receive' or v_amount>clinic_reception.cash_limit(p_workspace,reg.id) then raise exception 'الخزينة لا تسمح بالصرف أو الكاش لا يكفي؛ لا يسمح برصيد سالب';end if;$a$;
  a3 constant text := $a$and not (e.source='reception_refund_settlement' and clinic_reception.refund_drawer_ok(e.source_id,e.shift_id,new.credit))$a$;
begin
  if to_regprocedure('clinic_reception.credit_free(uuid,uuid)') is null or to_regprocedure('clinic_reception.order_patient_estimate(uuid)') is null
     or to_regprocedure('clinic_reception.financial_review_operation(uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.cash_limit(uuid,uuid)') is null or to_regprocedure('clinic_reception.access(uuid,text)') is null
     or to_regprocedure('clinic_reception.balance(uuid,text,text,text)') is null
     or to_regprocedure('clinic_finance.cash_line_guard()') is null or to_regprocedure('clinic_reception.refund_drawer_ok(uuid,uuid,numeric)') is null then
    raise exception 'طبّق الدفع قبل الخدمة (20261204090000) والتحصيل عند الوصول (20261205100000) وتسوية الاسترداد (20261207850000) الأول'; end if;
  if to_regclass('clinic_reception.prepay_quick_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  d := pg_get_functiondef('clinic_reception.financial_review_operation(uuid,jsonb,uuid)'::regprocedure);
  n := (length(d) - length(replace(d, a1, ''))) / length(a1);
  if n <> 1 then raise exception 'financial_review_operation anchor 1 found % times (expected 1, md5 %)', n, md5(d); end if;
  n := (length(d) - length(replace(d, a2, ''))) / length(a2);
  if n <> 1 then raise exception 'financial_review_operation anchor 2 found % times (expected 1, md5 %)', n, md5(d); end if;
  d := pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure);
  n := (length(d) - length(replace(d, a3, ''))) / length(a3);
  if n <> 1 then raise exception 'cash_line_guard anchor found % times (expected 1, md5 %)', n, md5(d); end if;
end $$;

create table clinic_reception.prepay_quick_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.prepay_quick_saved_defs enable row level security;
revoke all on clinic_reception.prepay_quick_saved_defs from public, anon, authenticated;
insert into clinic_reception.prepay_quick_saved_defs values
  ('clinic_reception.financial_review_operation(uuid,jsonb,uuid)', pg_get_functiondef('clinic_reception.financial_review_operation(uuid,jsonb,uuid)'::regprocedure)),
  ('clinic_finance.cash_line_guard()', pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure));

-- one row per quick refund (the request it rides, the receipt, the drawer)
create table clinic_reception.prepay_quick_refunds(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  token uuid not null,
  request_id uuid not null unique references clinic_reception.requests(id),
  payment_id uuid not null references clinic_reception.payments(id),
  patient_id uuid not null references clinic_reception.patients(id),
  amount numeric(14,2) not null check (amount > 0),
  shift_id uuid not null references clinic_reception.shifts(id),
  note text check (note is null or length(note) <= 300),
  journal_id uuid,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  unique (workspace_id, created_by, token));
create index prepay_quick_refunds_patient on clinic_reception.prepay_quick_refunds(patient_id);
alter table clinic_reception.prepay_quick_refunds enable row level security;
revoke all on clinic_reception.prepay_quick_refunds from public, anon, authenticated;

-- true only inside clinic_reception_prepay 'refund_quick' for ITS request
create function clinic_reception.prepay_quick_ok(p_request uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select p_request is not null and coalesce(current_setting('clinic_reception.prepay_quick', true), '') = p_request::text
     and exists (select 1 from clinic_reception.prepay_quick_refunds x where x.request_id = p_request)
$$;
revoke all on function clinic_reception.prepay_quick_ok(uuid) from public, anon, authenticated;

-- the ONLY door through cash_line_guard for this feature: the quick refund's own journal row, its drawer's own open shift, its amount
create function clinic_reception.prepay_quick_drawer_ok(p_journal uuid, p_fin_shift uuid, p_amount numeric) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.journal j
                   join clinic_reception.prepay_quick_refunds x on x.request_id = j.source_id
                   join clinic_reception.shifts rs on rs.id = x.shift_id
                  where j.id = p_journal and j.source = 'refund' and rs.finance_shift_id = p_fin_shift and rs.status = 'open'
                    and clinic_reception.prepay_quick_ok(x.request_id) and (p_amount is null or p_amount = x.amount))
$$;
revoke all on function clinic_reception.prepay_quick_drawer_ok(uuid, uuid, numeric) from public, anon, authenticated;

do $$ begin
  execute replace(replace(pg_get_functiondef('clinic_reception.financial_review_operation(uuid,jsonb,uuid)'::regprocedure),
    $a$if not found or r.created_by=p_me or r.status<>'pending'$a$,
    $b$if not found or (r.created_by=p_me and not clinic_reception.prepay_quick_ok(r.id)) or r.status<>'pending'$b$),
    $a$if reg.direction='receive' or v_amount>clinic_reception.cash_limit(p_workspace,reg.id) then raise exception 'الخزينة لا تسمح بالصرف أو الكاش لا يكفي؛ لا يسمح برصيد سالب';end if;$a$,
    $b$if (reg.direction='receive' and not clinic_reception.prepay_quick_ok(r.id)) or v_amount>clinic_reception.cash_limit(p_workspace,reg.id) then raise exception 'الخزينة لا تسمح بالصرف أو الكاش لا يكفي؛ لا يسمح برصيد سالب';end if;$b$);
  execute replace(pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure),
    $a$and not (e.source='reception_refund_settlement' and clinic_reception.refund_drawer_ok(e.source_id,e.shift_id,new.credit))$a$,
    $b$and not (e.source='reception_refund_settlement' and clinic_reception.refund_drawer_ok(e.source_id,e.shift_id,new.credit)) and not (e.source='reception_refund' and clinic_reception.prepay_quick_drawer_ok(e.source_id,e.shift_id,new.credit))$b$);
end $$;
revoke all on function clinic_reception.financial_review_operation(uuid, jsonb, uuid) from public, anon, authenticated;
revoke all on function clinic_finance.cash_line_guard() from public, anon, authenticated;

-- is this receipt a pure advance that is still "before the service"? Robust to a reopened visit (closed_at cleared) and to a payment taken
-- AFTER an execution: (1) a collection with no invoice — nothing of it allocated to an invoice, no package, all of it credit; credit made
-- by a service_void / credit_note / package_cancel is never a receipt, so it is never quick-refundable; (2) no service order of the patient
-- executed (completed_at set — also one voided after completion) after the payment OR on the same Cairo day, and no service invoice of his
-- created after it or the same day; (3) no visit of his closed after it (extra; never relied on alone).
create function clinic_reception.prepay_before_service(p_payment uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select p.package_id is null and p.credit_amount > 0 and p.credit_amount = p.amount
     and not exists (select 1 from clinic_reception.allocations al where al.payment_id = p.id)
     and not exists (select 1 from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
                      where o.workspace_id = p.workspace_id and v.patient_id = p.patient_id and o.completed_at is not null
                        and (o.completed_at > p.created_at
                             or (o.completed_at at time zone 'Africa/Cairo')::date = (p.created_at at time zone 'Africa/Cairo')::date))
     and not exists (select 1 from clinic_reception.invoices i where i.workspace_id = p.workspace_id and i.patient_id = p.patient_id
                       and i.kind = 'service' and (i.created_at > p.created_at
                             or (i.created_at at time zone 'Africa/Cairo')::date = (p.created_at at time zone 'Africa/Cairo')::date))
     and not exists (select 1 from clinic_reception.visits v where v.workspace_id = p.workspace_id and v.patient_id = p.patient_id
                       and v.status = 'completed' and v.closed_at > p.created_at)
    from clinic_reception.payments p where p.id = p_payment
$$;
revoke all on function clinic_reception.prepay_before_service(uuid) from public, anon, authenticated;

-- what is left on one advance receipt (its credit part minus approved / pending refunds on it)
create function clinic_reception.prepay_left(p_payment uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, round(p.credit_amount - coalesce((select sum(r.amount) from clinic_reception.requests r
                     where r.workspace_id = p.workspace_id and r.kind = 'refund' and r.subject_id = p.id and r.status in ('pending', 'approved')), 0), 2))
    from clinic_reception.payments p where p.id = p_payment
$$;
revoke all on function clinic_reception.prepay_left(uuid) from public, anon, authenticated;

-- why one waiting service needs no reason (null = self-pay, needs money)
create function clinic_reception.unpaid_exempt(p_order uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select case
    when to_jsonb(o)->>'entitlement_id' is not null then 'package'
    when exists (select 1 from clinic_reception.order_quotes q where q.order_id = o.id) or to_jsonb(a)->>'payer_kind' = 'contract'
         or coalesce(to_jsonb(a)->>'payer_pending', 'false') = 'true' then 'payer'
    when (to_jsonb(a)->>'source' = 'own_patient' and to_jsonb(a)->>'patient_owner_provider_id' = o.provider_id::text)
         or (to_jsonb(a)->>'source' = 'doctor_referral' and to_jsonb(a)->>'referrer_kind' = 'internal' and to_jsonb(a)->>'referrer_provider_id' = o.provider_id::text) then 'own_case'
    else null end
    from clinic_reception.orders o
    join clinic_reception.visits v on v.id = o.visit_id
    left join clinic_reception.appointments a on a.id = v.appointment_id
   where o.id = p_order
$$;
revoke all on function clinic_reception.unpaid_exempt(uuid) from public, anon, authenticated;

create function public.clinic_reception_prepay(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb, p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); p jsonb := coalesce(p_payload, '{}'::jsonb); today date := (now() at time zone 'Africa/Cairo')::date;
  v_pat clinic_reception.patients%rowtype; v_pay clinic_reception.payments%rowtype; v_sh clinic_reception.shifts%rowtype;
  v_reg clinic_reception.registers%rowtype; x clinic_reception.prepay_quick_refunds%rowtype;
  v_can boolean := false; v_amt numeric; v_left numeric; v_free numeric; v_cash numeric; v_rid uuid; v_ref text; v_note text;
  v_ids uuid[]; v_reason text; v_st text; v_out jsonb; v_live boolean; v_fin boolean; v_n int;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if p_workspace is null or not exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace) then raise exception 'مساحة الاستقبال مش موجودة'; end if;
  select w.mode = 'live' into v_live from clinic_reception.workspaces w where w.id = p_workspace;

  if p_action = 'access' then   -- what this person may do here (the screen hides what the server would refuse)
    perform clinic_reception.access(p_workspace, 'view');
    v_fin := public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager') or public.has_role('accountant');
    if not v_fin then begin perform clinic_reception.access(p_workspace, 'manage'); v_fin := true; exception when others then v_fin := false; end; end if;
    begin perform clinic_reception.access(p_workspace, 'collect'); v_can := true; exception when others then v_can := false; end;
    return jsonb_build_object('live', coalesce(v_live, false), 'aging', v_fin, 'refund', v_can);

  elsif p_action = 'list' then
    perform clinic_reception.access(p_workspace, 'view');
    select * into v_pat from clinic_reception.patients where id = nullif(p->>'patient_id', '')::uuid and workspace_id = p_workspace;
    if not found then raise exception 'المريض مش موجود'; end if;
    begin perform clinic_reception.access(p_workspace, 'collect'); v_can := true; exception when others then v_can := false; end;
    select * into v_sh from clinic_reception.shifts where workspace_id = p_workspace and cashier_id = me and status = 'open' order by opened_at desc, id desc limit 1;
    if found then select * into v_reg from clinic_reception.registers where id = v_sh.register_id; v_cash := clinic_reception.cash_limit(p_workspace, v_sh.register_id); end if;
    return jsonb_build_object('patient_id', v_pat.id, 'patient_name', v_pat.name, 'file_no', v_pat.file_no,
      'credit', greatest(0, round(-clinic_reception.balance(p_workspace, '2150', 'patient_id', v_pat.id::text), 2)),
      'credit_free', clinic_reception.credit_free(p_workspace, v_pat.id), 'can_refund', v_can,
      'my_shift', case when v_sh.id is null then null else jsonb_build_object('id', v_sh.id, 'register', v_reg.name, 'direction', v_reg.direction, 'cash', v_cash) end,
      'receipts', coalesce((select jsonb_agg(jsonb_build_object('payment_id', y.id, 'receipt_no', to_jsonb(y)->>'receipt_no', 'created_at', y.created_at,
                  'method', y.method, 'amount', y.amount, 'credit_amount', y.credit_amount, 'left', clinic_reception.prepay_left(y.id),
                  'before_service', clinic_reception.prepay_before_service(y.id),
                  'quick', y.method = 'cash' and clinic_reception.prepay_before_service(y.id) and clinic_reception.prepay_left(y.id) > 0,
                  'pending_refund', coalesce((select sum(r.amount) from clinic_reception.requests r where r.workspace_id = p_workspace and r.kind = 'refund'
                                               and r.subject_id = y.id and r.status = 'pending'), 0)) order by y.created_at desc)
                  from clinic_reception.payments y where y.workspace_id = p_workspace and y.patient_id = v_pat.id and y.package_id is null and y.credit_amount > 0
                    and clinic_reception.prepay_left(y.id) > 0), '[]'::jsonb));

  elsif p_action = 'refund_quick' then
    perform clinic_reception.access(p_workspace, 'collect');
    if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
    select * into x from clinic_reception.prepay_quick_refunds q where q.workspace_id = p_workspace and q.created_by = me and q.token = p_token;
    if found then return jsonb_build_object('id', x.id, 'request_id', x.request_id, 'amount', x.amount, 'replayed', true); end if;
    select * into v_pay from clinic_reception.payments where id = nullif(p->>'payment_id', '')::uuid and workspace_id = p_workspace for update;
    if not found or v_pay.package_id is not null or v_pay.credit_amount <= 0 then raise exception 'اختار إيصال المقدّم'; end if;
    perform 1 from clinic_reception.patients where id = v_pay.patient_id for update;
    if v_pay.method <> 'cash' then
      raise exception 'المقدّم ده اتدفع % — رجّعه بطلب استرداد عادي (بنفس الوسيلة) من «طلب مالي»', case v_pay.method when 'pos' then 'فيزا' when 'instapay' then 'إنستا باي' when 'wallet' then 'محفظة' else 'تحويل بنكي' end
        using hint = 'use_request'; end if;
    if not clinic_reception.prepay_before_service(v_pay.id) then
      raise exception 'الخدمة اتنفذت أو الزيارة خلصت بعد الدفع (أو في نفس اليوم)، أو الإيصال مش دفعة مقدّمة — الاسترداد دلوقتي بطلب ومراجعة من الحسابات' using hint = 'after_service'; end if;
    begin v_amt := nullif(p->>'amount', '')::numeric; exception when others then v_amt := null; end;
    if v_amt is null or v_amt <= 0 or v_amt <> round(v_amt, 2) then raise exception 'اكتب المبلغ اللي هيرجع'; end if;
    v_left := clinic_reception.prepay_left(v_pay.id); v_free := clinic_reception.credit_free(p_workspace, v_pay.patient_id);
    if v_amt > least(v_left, v_free) then raise exception 'أقصى مبلغ ينفع يرجع من الإيصال ده % ج', least(v_left, v_free); end if;
    select * into v_sh from clinic_reception.shifts where workspace_id = p_workspace and cashier_id = me and status = 'open' order by opened_at desc, id desc limit 1 for update;
    if not found then raise exception 'افتح ورديتك الأول — الفلوس بترجع من درجك' using hint = 'no_shift'; end if;
    v_cash := clinic_reception.cash_limit(p_workspace, v_sh.register_id);
    if v_amt > coalesce(v_cash, 0) then raise exception 'الكاش اللي في درجك (% ج) أقل من المبلغ', coalesce(v_cash, 0) using hint = 'drawer_cash'; end if;
    v_note := left(nullif(btrim(coalesce(p->>'note', '')), ''), 300);
    v_ref := 'PRQ-' || upper(right(replace(p_token::text, '-', ''), 12));
    insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
      values (p_workspace, 'refund', v_pay.id, v_amt,
              jsonb_build_object('shift_id', v_sh.id, 'reference', v_ref, 'quick_before_service', true, 'note', v_note),
              'رجوع مقدّم قبل الخدمة (من غير موافقات — قرار المالك 2026-12-14)' || coalesce(' — ' || v_note, ''), v_ref, me)
      returning id into v_rid;
    insert into clinic_reception.prepay_quick_refunds(workspace_id, token, request_id, payment_id, patient_id, amount, shift_id, note, created_by)
      values (p_workspace, p_token, v_rid, v_pay.id, v_pay.patient_id, v_amt, v_sh.id, v_note, me) returning * into x;
    perform set_config('clinic_reception.prepay_quick', v_rid::text, true);
    v_out := clinic_reception.financial_review_operation(p_workspace,
               jsonb_build_object('id', v_rid, 'approve', true, 'note', 'رجوع مقدّم قبل الخدمة — بيتسجّل تلقائي'), me);
    perform set_config('clinic_reception.prepay_quick', '', true);
    select q.status into v_st from clinic_reception.requests q where q.id = v_rid;
    if v_st is distinct from 'approved' then raise exception 'الاسترداد ما اتسجّلش — جرّب تاني'; end if;
    update clinic_reception.prepay_quick_refunds set journal_id = (select j.id from clinic_reception.journal j where j.workspace_id = p_workspace and j.source = 'refund' and j.source_id = v_rid)
     where id = x.id returning * into x;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'prepay_refund_quick', x.id, jsonb_build_object('request_id', v_rid, 'payment_id', v_pay.id, 'patient_id', v_pay.patient_id,
              'amount', v_amt, 'shift_id', v_sh.id, 'note', v_note));
    return jsonb_build_object('id', x.id, 'request_id', v_rid, 'amount', v_amt, 'reference', v_ref, 'journal_id', x.journal_id,
      'credit_free', clinic_reception.credit_free(p_workspace, v_pay.patient_id), 'cash_left', clinic_reception.cash_limit(p_workspace, v_sh.register_id));

  elsif p_action = 'execute_check' then
    perform clinic_reception.access(p_workspace, 'view');
    begin select array_agg(distinct e::uuid) into v_ids from jsonb_array_elements_text(coalesce(p->'order_ids', '[]'::jsonb)) e; exception when others then v_ids := null; end;
    if v_ids is null then return jsonb_build_object('needs_reason', false, 'orders', '[]'::jsonb); end if;
    return (with o as (
        select o.id, o.status, v.patient_id, coalesce(o.snapshot->>'name', '') sname, clinic_reception.unpaid_exempt(o.id) exempt,
               clinic_reception.order_patient_estimate(o.id) share
          from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
         where o.workspace_id = p_workspace and o.id = any(v_ids[1:100]) and o.status = 'ordered'),
      pt as (select o.patient_id, sum(o.share) filter (where o.exempt is null) due, clinic_reception.credit_free(p_workspace, o.patient_id) free from o group by o.patient_id)
      select jsonb_build_object('live', coalesce(v_live, false),
        'needs_reason', coalesce(v_live, false) and exists (select 1 from pt where coalesce(pt.due, 0) > pt.free + 0.004),
        'due', coalesce((select sum(coalesce(due, 0)) from pt), 0), 'credit_free', coalesce((select sum(free) from pt), 0),
        'uncovered', coalesce((select sum(greatest(0, coalesce(due, 0) - free)) from pt), 0),
        'orders', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.sname, 'share', o.share, 'exempt', o.exempt) order by o.sname) from o), '[]'::jsonb)));

  elsif p_action = 'unpaid_reason' then
    perform clinic_reception.access(p_workspace, 'view');
    v_reason := btrim(coalesce(p->>'reason', ''));
    if length(v_reason) < 5 then raise exception 'اكتب السبب (5 حروف على الأقل)' using hint = 'reason_required'; end if;
    begin select array_agg(distinct e::uuid) into v_ids from jsonb_array_elements_text(coalesce(p->'order_ids', '[]'::jsonb)) e; exception when others then v_ids := null; end;
    if v_ids is null then raise exception 'مفيش خدمة'; end if;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      select p_workspace, me, 'unpaid_execute_reason', o.id,
             jsonb_build_object('unpaid_execute_reason', left(v_reason, 300), 'order_status', o.status, 'uncovered', nullif(p->>'uncovered', ''),
                                'patient_id', v.patient_id, 'context', left(coalesce(p->>'context', ''), 40))
        from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
       where o.workspace_id = p_workspace and o.id = any(v_ids[1:100]);
    get diagnostics v_n = row_count;
    if v_n = 0 then raise exception 'الخدمة مش موجودة'; end if;
    return jsonb_build_object('ok', true, 'rows', v_n);

  elsif p_action = 'aging' then
    perform clinic_reception.access(p_workspace, 'view');
    v_fin := public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager') or public.has_role('accountant');
    if not v_fin then
      begin perform clinic_reception.access(p_workspace, 'manage'); exception when others then
        raise exception 'التقرير ده للحسابات والإدارة ومسؤول الاستقبال بس' using errcode = '42501'; end;
    end if;
    return (with ln as (
        select j.dimensions->>'patient_id' pid, j.created_at t_at, l.debit, l.credit
          from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
         where j.workspace_id = p_workspace and l.account = '2150' and nullif(j.dimensions->>'patient_id', '') is not null),
      bal as (select pid, round(sum(credit - debit), 2) b from ln group by pid having round(sum(credit - debit), 2) > 0),
      cr as (select ln.pid, ln.t_at, ln.credit amt, sum(ln.credit) over (partition by ln.pid order by ln.t_at desc, ln.credit rows unbounded preceding) cum
               from ln join bal on bal.pid = ln.pid where ln.credit > 0),
      oa as (select cr.pid, min(cr.t_at) t_at from cr join bal on bal.pid = cr.pid where cr.cum - cr.amt < bal.b group by cr.pid),
      r as (select bal.pid, bal.b, oa.t_at oldest, today - (oa.t_at at time zone 'Africa/Cairo')::date age, pt.name, pt.file_no, pt.phone,
                   (select max(v.opened_at) from clinic_reception.visits v where v.patient_id = pt.id) last_visit,
                   clinic_reception.credit_free(p_workspace, pt.id) free
              from bal join oa on oa.pid = bal.pid join clinic_reception.patients pt on pt.id::text = bal.pid and pt.workspace_id = p_workspace),
      rb as (select r.*, case when r.age >= 90 then '90' when r.age >= 60 then '60' when r.age >= 30 then '30' else '0' end bucket from r)
      select jsonb_build_object('today', today,
        'rows', coalesce((select jsonb_agg(jsonb_build_object('patient_id', rb.pid, 'patient_name', rb.name, 'file_no', rb.file_no, 'phone', rb.phone,
                   'amount', rb.b, 'free', rb.free, 'oldest_at', rb.oldest, 'age_days', rb.age, 'bucket', rb.bucket, 'last_visit_at', rb.last_visit)
                   order by rb.age desc, rb.b desc) from rb), '[]'::jsonb),
        'buckets', jsonb_build_object(
          '0', jsonb_build_object('count', (select count(*) from rb where bucket = '0'), 'amount', coalesce((select sum(b) from rb where bucket = '0'), 0)),
          '30', jsonb_build_object('count', (select count(*) from rb where bucket = '30'), 'amount', coalesce((select sum(b) from rb where bucket = '30'), 0)),
          '60', jsonb_build_object('count', (select count(*) from rb where bucket = '60'), 'amount', coalesce((select sum(b) from rb where bucket = '60'), 0)),
          '90', jsonb_build_object('count', (select count(*) from rb where bucket = '90'), 'amount', coalesce((select sum(b) from rb where bucket = '90'), 0))),
        'total', coalesce((select sum(b) from rb), 0)));
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_prepay(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_prepay(uuid, text, jsonb, uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
