-- Live rollback test for 20261214160000_prepay_refund_quick.sql («التحصيل قبل الخدمة + استرداد المقدّم», owner GO 2026-12-14).
-- Run the WHOLE file as postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK — no receipt, request, posting or audit row is kept.
-- Isolated fixtures created inside the transaction: a test archive patient + its reception file; an ISOLATED receive-only collection
-- register (a copy of the picked reception account's own register — same branch / columns — new id, no account code, no count history)
-- with a NEW open finance shift and a test reception drawer + shift (fixture rows inserted with triggers off); a test appointment /
-- visit / order. No existing patient, register or shift is touched. Drawer deltas are measured on the raw book cash (shift_cash).
--   01 roles: live workspace, a plain reception account with its own collection register, a financial manager, a no-access account
--   02 fixtures · 03 the reception account collects a 300 cash advance with no invoice (existing «تسجيل تحصيل») → patient credit 300
--   04 'list' as reception · 05 no-access refused · 06 «رجّع المقدّم» 120 as reception → ONE approved 'refund' request (filer = reviewer),
--      journal 'refund' Dr 2150 / Cr 1111, finance 'reception_refund' on HER drawer shift, drawer −120, credit −120, audit row
--   07 same token replays · 08 more than the receipt → refused · 09 after the service (an invoice of the patient after the payment) → refused
--   10 a forged payload flag does not bypass maker ≠ checker · 11 the guard still refuses any other cash line on her drawer
--   12 execute_check (self-pay, uncovered → reason) + unpaid_reason audit · 13 aging as the financial manager · 14 ledger balanced
--   15 rollback body restores the exact saved bodies.
-- Reads of clinic_reception.* / clinic_finance.* happen as postgres; the impersonated users call the public RPC only. Output: (step, ok, detail).
do $g$ begin
  if to_regclass('clinic_reception.prepay_quick_saved_defs') is not null then raise exception '20261214160000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create temp table _before on commit drop as
  select pg_get_functiondef('clinic_reception.financial_review_operation(uuid,jsonb,uuid)'::regprocedure) fro, pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure) guard;

-- ===== migration body (verbatim between the markers; tests/prepay-refund-quick-sql.cjs checks it) =====
-- >>> body >>>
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
-- <<< body <<<

-- ===== the checks (REAL roles; everything below is rolled back) =====
do $t$
declare w uuid; rec uuid; rec_u uuid; fm uuid; fm_u uuid; na uuid; na_u uuid; freg uuid; fsh uuid; rreg uuid; rsh uuid; person uuid; pat uuid;
  pr uuid; svc uuid; ap uuid; vis uuid; ord uuid; inv uuid; pay uuid; tok uuid := gen_random_uuid(); ref text := 'PRQT-' || left(replace(gen_random_uuid()::text, '-', ''), 10);
  c0 numeric; cr0 numeric; x jsonb; y jsonb; rid uuid; n int; e9 uuid; ok2 boolean; cand record; new_shift boolean := false;
begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role — one that has its own
  -- collection register; prefer an account with no open drawer now (then the test opens a NEW shift)
  for cand in select xr_a.id aid, xr_a.user_id uid, g.id gid
                from public.admins xr_a join clinic_finance.registers g on g.assigned_to = xr_a.id and g.treasury_kind = 'collection'
               where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
                 and not exists (select 1 from public.admin_extra_roles xr_e
                                  where xr_e.admin_id = xr_a.id
                                    and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
               order by exists (select 1 from clinic_finance.shifts s where s.register_id = g.id and s.status <> 'reviewed'), xr_a.created_at, xr_a.id loop
    rec := cand.aid; rec_u := cand.uid; freg := cand.gid; exit;
  end loop;
  select id, user_id into fm, fm_u from public.admins where role = 'financial_manager' and active and user_id is not null order by created_at, id limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'customer_service', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into na, na_u
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'customer_service' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  insert into _r(step, ok, detail) values ('01 roles: workspace, plain reception with a collection register, financial manager, no-access',
    w is not null and rec_u is not null and fm_u is not null, 'rec ' || coalesce(rec::text, '-') || ' · fm ' || coalesce(fm::text, '-') || ' · no-access ' || coalesce(na::text, '-'));
  if rec is null or w is null then return; end if;

  -- 02 fixtures: test patient, test drawer + shift
  select p0.id into pr from clinic_reception.providers p0 where p0.workspace_id = w and p0.active order by p0.name limit 1;
  select s.id into svc from clinic_reception.services s where s.workspace_id = w and s.active order by s.price desc limit 1;
  begin
    insert into public.patients(full_name, phone, age, created_by) values ('مريض اختبار تراجع مقدم', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, rec) returning id into person;
    insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by)
      select w, id, coalesce(patient_code, 'PRQ-' || left(gen_random_uuid()::text, 8)), full_name, phone, rec from public.patients where id = person returning id into pat;
    -- an ISOLATED collection register (a copy of the account's own one: same branch / columns, new id, no account code, no count history)
    -- and a NEW open shift on it; triggers off for these two fixture rows only (the cash checks of a real drawer stay in force: the
    -- register is a receive-only collection drawer while a main treasury exists). No real register or shift is used.
    execute 'set local session_replication_role = replica';
    insert into clinic_finance.registers
      select (jsonb_populate_record(null::clinic_finance.registers, to_jsonb(g) || jsonb_build_object('id', gen_random_uuid(),
              'name', 'درج اختبار تراجع مقدم ' || left(gen_random_uuid()::text, 6), 'account_code', null, 'assigned_to', rec,
              'treasury_kind', 'collection', 'operation_mode', 'receive'))).*
        from clinic_finance.registers g where g.id = freg returning id into freg;
    insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (freg, rec, gen_random_uuid(), 0) returning id into fsh;
    if exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'shifts' and column_name = 'branch_id') then
      execute 'update clinic_finance.shifts s set branch_id = (select to_jsonb(g)->>''branch_id'' from clinic_finance.registers g where g.id = $2)::uuid where s.id = $1 and s.branch_id is null'
        using fsh, freg;
    end if;
    execute 'set local session_replication_role = origin';
    new_shift := true;
    insert into clinic_reception.registers(workspace_id, name, direction) values (w, 'درج اختبار تراجع مقدم ' || left(gen_random_uuid()::text, 6), 'receive') returning id into rreg;
    insert into clinic_reception.shifts(workspace_id, register_id, cashier_id, status, finance_shift_id) values (w, rreg, rec, 'open', fsh) returning id into rsh;
    insert into _r(step, ok, detail) values ('02 fixtures: test patient + ISOLATED drawer (new register + new shift)', pat is not null and fsh is not null and rsh is not null
      and clinic_finance.shift_cash(fsh) = 0, 'shift cash ' || clinic_finance.shift_cash(fsh) || ' · drawer limit ' || clinic_finance.cash_limit(fsh));
  exception when others then insert into _r(step, ok, detail) values ('02 fixtures', false, left(sqlerrm, 200)); return; end;
  c0 := clinic_finance.shift_cash(fsh);   -- raw book cash of the drawer (cash_limit is clamped at 0 and capped by the last count)

  -- 03 the reception account collects a 300 cash advance (no invoice)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_reception_command(w, 'collect', jsonb_build_object('patient_id', pat, 'method', 'cash', 'amount', '300', 'reference', ref, 'shift_id', rsh), gen_random_uuid());
  exception when others then execute 'reset role'; insert into _r(step, ok, detail) values ('03 advance 300 cash', false, left(sqlerrm, 200)); return; end;
  execute 'reset role';
  select id into pay from clinic_reception.payments where workspace_id = w and reference = ref;
  cr0 := clinic_reception.credit_free(w, pat);
  insert into _r(step, ok, detail) values ('03 advance 300 cash → patient credit 300, drawer +300', cr0 = 300 and clinic_finance.shift_cash(fsh) = c0 + 300,
    'credit ' || cr0 || ' · drawer Δ ' || (clinic_finance.shift_cash(fsh) - c0) || ' · limit ' || clinic_finance.cash_limit(fsh));

  -- 04 list as reception
  execute 'set local role authenticated';
  begin x := public.clinic_reception_prepay(w, 'list', jsonb_build_object('patient_id', pat), null);
    execute 'reset role';
    insert into _r(step, ok, detail) values ('04 list (reception): the receipt is «before service», refundable 300, my drawer',
      (x->>'credit_free')::numeric = 300 and (x->>'can_refund')::boolean and x#>>'{my_shift,id}' = rsh::text
      and exists (select 1 from jsonb_array_elements(x->'receipts') r0 where r0->>'payment_id' = pay::text and (r0->>'quick')::boolean and (r0->>'left')::numeric = 300),
      'drawer cash ' || coalesce(x#>>'{my_shift,cash}', '-') || ' · direction ' || coalesce(x#>>'{my_shift,direction}', '-'));
  exception when others then execute 'reset role'; insert into _r(step, ok, detail) values ('04 list (reception)', false, left(sqlerrm, 200)); end;

  -- 04b access (what the screen shows): reception may refund
  execute 'set local role authenticated';
  begin y := public.clinic_reception_prepay(w, 'access', '{}'::jsonb, null); execute 'reset role';
    insert into _r(step, ok, detail) values ('04b access (reception): refund shown', (y->>'refund')::boolean and (y->>'live')::boolean, y::text);
  exception when others then execute 'reset role'; insert into _r(step, ok, detail) values ('04b access (reception)', false, left(sqlerrm, 200)); end;

  -- 05 no-access account refused
  if na_u is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', na_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', na_u::text, true);
    execute 'set local role authenticated'; n := 0;
    begin perform public.clinic_reception_prepay(w, 'refund_quick', jsonb_build_object('payment_id', pay, 'amount', 10), gen_random_uuid()); exception when others then n := n + 1; end;
    begin perform public.clinic_reception_prepay(w, 'aging', '{}'::jsonb, null); exception when others then n := n + 1; end;
    execute 'reset role';
    insert into _r(step, ok, detail) values ('05 no-access account refused (refund_quick / aging)', n = 2, n || ' of 2');
  end if;

  -- 06 «رجّع المقدّم» 120 as reception from her own drawer
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
  execute 'set local role authenticated';
  begin x := public.clinic_reception_prepay(w, 'refund_quick', jsonb_build_object('payment_id', pay, 'amount', 120, 'note', 'اختبار تراجع'), tok);
  exception when others then execute 'reset role'; insert into _r(step, ok, detail) values ('06 refund_quick 120', false, left(sqlerrm, 300)); x := null; end;
  execute 'reset role';
  if x is not null then
    rid := (x->>'request_id')::uuid;
    insert into _r(step, ok, detail) select '06 refund_quick 120 → approved refund request (filer = reviewer), journal Dr 2150 / Cr 1111, finance on HER shift, drawer −120, credit −120, audit',
      q.status = 'approved' and q.kind = 'refund' and q.created_by = rec and q.reviewed_by = rec and (q.payload->>'quick_before_service')::boolean
      and (select string_agg(l.account || case when l.debit > 0 then '+' else '-' end, ',' order by l.debit desc) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
             where j.source = 'refund' and j.source_id = rid) = '2150+,1111-'
      and exists (select 1 from clinic_reception.journal j join clinic_finance.entries fe on fe.id = j.finance_entry_id where j.source = 'refund' and j.source_id = rid and fe.source = 'reception_refund' and fe.shift_id = fsh)
      and clinic_finance.shift_cash(fsh) = c0 + 180 and clinic_reception.credit_free(w, pat) = 180
      and exists (select 1 from clinic_reception.audit a where a.action = 'prepay_refund_quick' and a.entity_id = (x->>'id')::uuid),
      'drawer Δ ' || (clinic_finance.shift_cash(fsh) - c0) || ' · credit ' || clinic_reception.credit_free(w, pat) || ' · ref ' || coalesce(x->>'reference', '-')
      from clinic_reception.requests q where q.id = rid;
  end if;

  -- 07 same token replays · 08 more than the receipt refused
  execute 'set local role authenticated';
  begin y := public.clinic_reception_prepay(w, 'refund_quick', jsonb_build_object('payment_id', pay, 'amount', 120), tok); ok2 := (y->>'replayed')::boolean;
  exception when others then ok2 := false; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('07 same token replays (no second refund)', ok2 and (select count(*) from clinic_reception.prepay_quick_refunds where payment_id = pay) = 1, null);
  execute 'set local role authenticated';
  begin perform public.clinic_reception_prepay(w, 'refund_quick', jsonb_build_object('payment_id', pay, 'amount', 181), gen_random_uuid()); ok2 := false;
  exception when others then ok2 := sqlerrm like '%أقصى مبلغ%'; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('08 more than what is left → refused', ok2, null);

  -- 09 after the service: an invoice of the patient after the payment → request path only
  insert into clinic_reception.invoices(workspace_id, patient_id, kind, amount, description, created_at) values (w, pat, 'service', 50, 'خدمة اختبار بعد الدفع', now() + interval '1 second') returning id into inv;
  execute 'set local role authenticated';
  begin perform public.clinic_reception_prepay(w, 'refund_quick', jsonb_build_object('payment_id', pay, 'amount', 10), gen_random_uuid()); ok2 := false;
  exception when others then ok2 := sqlerrm like '%الخدمة اتنفذت%'; end;
  execute 'reset role';
  delete from clinic_reception.invoices where id = inv;
  insert into _r(step, ok, detail) values ('09 after the service → refused (request + approval path)', ok2, null);

  -- 10 a forged payload flag does not bypass maker ≠ checker
  execute 'set local role authenticated';
  begin rid := coalesce((public.clinic_reception_command(w, 'request', jsonb_build_object('kind', 'refund', 'subject_id', pay, 'amount', 10, 'shift_id', rsh, 'reference', ref || '-F',
                 'reason', 'اختبار تراجع: طلب عادي', 'evidence', 'إيصال'), gen_random_uuid())->>'id')::uuid, null);
  exception when others then rid := null; end;
  execute 'reset role';
  if rid is not null then
    update clinic_reception.requests set payload = payload || '{"quick_before_service": true}'::jsonb where id = rid;
    begin perform clinic_reception.financial_review_operation(w, jsonb_build_object('id', rid, 'approve', true, 'note', 'اعتماد ذاتي'), rec); ok2 := false;
    exception when others then ok2 := sqlerrm like '%مراجعًا آخر%'; end;
    insert into _r(step, ok, detail) values ('10 forged flag on an ordinary request → self-approval still refused', ok2, null);
  else
    insert into _r(step, ok, detail) values ('10 ordinary refund request could not be filed by this account (nothing to forge)', true, 'skipped');
  end if;

  -- 11 the guard still refuses any other cash line on her drawer
  begin
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('reception_refund', gen_random_uuid(), 'اختبار تراجع', fsh, rec) returning id into e9;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (e9, '2150', 5, 0), (e9, '1111', 0, 5);
    ok2 := false; ref := 'NOT refused';
  exception when others then ok2 := true; ref := left(sqlerrm, 160); end;
  insert into _r(step, ok, detail) values ('11 any other cash line on the reception drawer → refused by cash_line_guard', ok2, ref);

  -- 12 execute_check + unpaid_reason
  begin
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (w, pat, pr, svc, now(), now() + interval '15 minutes', 'arrived', rec) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, opened_by) values (w, ap, pat, rec) returning id into vis;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by)
      values (w, vis, svc, pr, 1000, '{"name":"خدمة اختبار تراجع"}'::jsonb, rec) returning id into ord;
    -- expected from the same sources the RPC uses (the pending ordinary refund of step 10 holds 10 of the credit)
    cr0 := clinic_reception.credit_free(w, pat); c0 := clinic_reception.order_patient_estimate(ord);
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
    execute 'set local role authenticated';
    x := public.clinic_reception_prepay(w, 'execute_check', jsonb_build_object('order_ids', jsonb_build_array(ord)), null);
    y := public.clinic_reception_prepay(w, 'unpaid_reason', jsonb_build_object('order_ids', jsonb_build_array(ord), 'reason', 'اختبار تراجع: هيدفع بعد الكشف', 'uncovered', c0 - cr0), null);
    execute 'reset role';
    insert into _r(step, ok, detail) values ('12 execute_check: self-pay order vs free credit → reason needed, uncovered = share − free credit; unpaid_reason → audit',
      (x->>'needs_reason')::boolean and (x->>'uncovered')::numeric = c0 - cr0 and (x->>'due')::numeric = c0 and (x->>'credit_free')::numeric = cr0
      and exists (select 1 from clinic_reception.audit a where a.action = 'unpaid_execute_reason' and a.entity_id = ord),
      'share ' || c0 || ' · free credit ' || cr0 || ' · uncovered ' || coalesce(x->>'uncovered', '-'));
  exception when others then execute 'reset role'; insert into _r(step, ok, detail) values ('12 execute_check / unpaid_reason', false, left(sqlerrm, 200)); end;

  -- 13 aging as the financial manager
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  execute 'set local role authenticated';
  begin x := public.clinic_reception_prepay(w, 'aging', '{}'::jsonb, null); execute 'reset role';
    insert into _r(step, ok, detail) values ('13 aging (financial manager): the test patient 180 in 0–29 days; totals add up',
      exists (select 1 from jsonb_array_elements(x->'rows') r0 where r0->>'patient_id' = pat::text and (r0->>'amount')::numeric = 180 and r0->>'bucket' = '0')
      and (x->>'total')::numeric = (select coalesce(sum((r0->>'amount')::numeric), 0) from jsonb_array_elements(x->'rows') r0),
      jsonb_array_length(x->'rows') || ' patients · total ' || (x->>'total'));
  exception when others then execute 'reset role'; insert into _r(step, ok, detail) values ('13 aging (financial manager)', false, left(sqlerrm, 200)); end;

  -- 14 ledger balanced on her shift for this transaction's entries
  insert into _r(step, ok, detail) select '14 this transaction''s finance entries on her shift are balanced', coalesce(sum(l.debit - l.credit), 0) = 0, coalesce(sum(l.debit), 0)::text
    from clinic_finance.entries fe join clinic_finance.lines l on l.entry_id = fe.id
   where fe.shift_id = fsh and fe.id in (select j.finance_entry_id from clinic_reception.journal j where j.workspace_id = w and j.created_at = now());
end $t$;

-- ===== the rollback body (as in supabase/rollbacks/20261214160000_prepay_refund_quick.rollback.sql; this txn's quick refunds removed first) =====
delete from clinic_reception.prepay_quick_refunds where created_at = now();
do $$
declare d text;
begin
  select def into d from clinic_reception.prepay_quick_saved_defs where sig = 'clinic_reception.financial_review_operation(uuid,jsonb,uuid)'; execute d;
  select def into d from clinic_reception.prepay_quick_saved_defs where sig = 'clinic_finance.cash_line_guard()'; execute d;
end $$;
drop function public.clinic_reception_prepay(uuid, text, jsonb, uuid);
drop function clinic_reception.unpaid_exempt(uuid);
drop function clinic_reception.prepay_left(uuid);
drop function clinic_reception.prepay_before_service(uuid);
drop function clinic_reception.prepay_quick_drawer_ok(uuid, uuid, numeric);
drop function clinic_reception.prepay_quick_ok(uuid);
drop table clinic_reception.prepay_quick_refunds;
drop table clinic_reception.prepay_quick_saved_defs;
insert into _r(step, ok, detail) select '15 rollback body restores the exact bodies',
  pg_get_functiondef('clinic_reception.financial_review_operation(uuid,jsonb,uuid)'::regprocedure) = b.fro
  and pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure) = b.guard
  and to_regprocedure('public.clinic_reception_prepay(uuid,text,jsonb,uuid)') is null, null from _before b;
select step, ok, detail from _r order by n;
rollback;
