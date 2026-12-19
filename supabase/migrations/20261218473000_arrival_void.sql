-- «مشي من غير كشف — رجّع فلوسه» (arrival void), server part. Owner decisions typed in the main chat 2026-12-18 (relayed by Main 10):
-- the cashier gives the money back herself, with no prior approval, inside the bounds below; more than 2 returns in a shift or more than
-- 1,000 EGP of returns in the shift needs approval first; the patient gets a «تم رد مبلغ» WhatsApp message; the day's returns are reviewed
-- in «للمراجعة النهاردة» (FM «راجعت») with a per-cashier view. Design: docs/finance-designs/2026-12-18-arrival-void.md. Screens: Reception 2.
--
-- Bounds (every one re-checked on the server, also at approval):
--   * the visit is open; no other void of it (done or waiting);
--   * nothing was received: no executed order, no invoice on the visit, no kept «تنفيذ» call (order_done, when that table exists),
--     no pending «فلوس قبل الخدمة» hold on it (return it from its own screen first), no other open visit of the same patient;
--   * the money = the patient's receipts since the visit opened; every one is CASH, collected by the caller on the caller's OWN open shift
--     (its finance shift still open and not ended), went entirely to patient credit (no invoice paid from it) and has no pending refund;
--   * amount = Σ receipts − approved refunds on them, computed here (never typed), at most the patient's free credit (credit_free);
--   * a reason: doctor_late / could_not_wait / changed_mind / other (other needs ≥ 3 characters).
-- Within the bounds: ONE reception journal row Dr 2150 / Cr 1111 (source 'arrival_void', dims payment_ids, visit, shift) on the caller's
-- shift → the drawer's expected cash goes down by the same amount; the cash check of clinic_reception.post applies. The receipts are
-- never touched or deleted. The visit is closed (orders not executed → cancelled, visit completed with a note, appointment → no_show),
-- a «تم رد مبلغ» message is QUEUED (clinic_reception.outbox kind 'money_returned', status approved; queued ≠ sent — delivery needs the
-- agent worker), and a reception audit row is written.
-- Threshold (caller's own returns in this shift, done or waiting): a 3rd return, or a total above 1,000 → the row is filed 'pending',
-- nothing posts and the visit stays open. FM / GM / super admin (never the cashier) approves through
-- public.clinic_finance_arrival_void_review('approve'): every bound is checked again (the cashier's same shift must still be open) and
-- the same posting + close happen; 'reject' needs a note. The existing «استرداد» request is NOT used for this, because its cash branch
-- needs a pay/both register and has no door through cash_line_guard for a reception drawer.
-- Review: public.clinic_review_inbox gets source 'arrival_void' (waiting approvals + returns not yet reviewed, with that cashier's count /
-- amount today); «راجعت» = clinic_finance_arrival_void_review('reviewed') by finance 'review' (not the cashier). 'cashiers' {days 1/7/30}
-- = per cashier: returns, amount, cash receipts, ratio (read only).
-- Patches (exact anchors, count-checked, old bodies saved in clinic_reception.arrival_void_saved for the rollback):
--   clinic_finance.cash_line_guard() — one door for source 'reception_arrival_void' (its own journal row, the void being posted, the
--     cashier's open shift, at most its amount), like refund_settlement;
--   public.clinic_reception_message_claim(integer) — kind 'money_returned' is claimable (no appointment-status condition);
--   clinic_reception.outbox outbox_kind_check — + 'money_returned'.
-- Wrap (saved, nothing removed): public.clinic_review_inbox → clinic_finance.review_inbox_before_arrival_void.
-- New: clinic_reception.arrival_voids, clinic_reception.arrival_void_state / arrival_void_apply / arrival_void_drawer_ok,
--   public.clinic_reception_arrival_void_check(ws, visit), public.clinic_reception_arrival_void(ws, visit, reason_code, reason_text, token),
--   public.clinic_finance_arrival_void_review(action, payload, token). Nothing existing is removed.
-- Rollback: supabase/rollbacks/20261218473000_arrival_void.rollback.sql — Live dry-run: tests/arrival-void-live-rollback.sql
begin;
-- >>> body (copied verbatim into tests/arrival-void-live-rollback.sql) >>>
set local lock_timeout = '5s';

do $$
declare d text; n int;
  a constant text := $a$and e.source<>'treasury_transfer_out'$a$;
  c constant text := $c$or (o.kind in ('result_ready','followup_booking_offer') and a.status='completed')$c$;
begin
  if to_regclass('clinic_reception.arrival_voids') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.access(uuid,text)') is null
     or to_regprocedure('clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null
     or to_regprocedure('clinic_reception.credit_free(uuid,uuid)') is null
     or to_regprocedure('clinic_finance.cash_limit(uuid)') is null or to_regprocedure('clinic_finance.cash_line_guard()') is null
     or to_regprocedure('clinic_finance.allowed(text)') is null or to_regprocedure('public.has_role(text)') is null
     or to_regprocedure('public.clinic_reception_message_claim(integer)') is null
     or to_regprocedure('public.clinic_review_inbox()') is null
     or to_regclass('clinic_reception.outbox') is null or to_regclass('clinic_reception.requests') is null then
    raise exception 'مكونات التحصيل / الخزينة / الرسائل / المراجعة الحالية مش موجودة'; end if;
  d := pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في cash_line_guard اتغيّرت (% مرة، md5 %)', n, md5(d); end if;
  d := pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure);
  n := (length(d) - length(replace(d, c, ''))) / length(c);
  if n <> 1 then raise exception 'نقطة الربط في clinic_reception_message_claim اتغيّرت (% مرة، md5 %)', n, md5(d); end if;
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_reception.outbox'::regclass and conname = 'outbox_kind_check';
  if d is null or (length(d) - length(replace(d, '::text])', ''))) / length('::text])') <> 1 or d like '%money_returned%' then
    raise exception 'قيد أنواع الرسائل (outbox_kind_check) اتغيّر: %', coalesce(d, 'مش موجود'); end if;
end $$;

create table clinic_reception.arrival_void_saved(name text primary key, def text not null);
revoke all on clinic_reception.arrival_void_saved from public, anon, authenticated;
insert into clinic_reception.arrival_void_saved values
  ('cash_line_guard', pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure)),
  ('message_claim', pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure)),
  ('outbox_kind_check', (select pg_get_constraintdef(oid) from pg_constraint
                          where conrelid = 'clinic_reception.outbox'::regclass and conname = 'outbox_kind_check'));

create table clinic_reception.arrival_voids(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  visit_id uuid not null references clinic_reception.visits(id),
  appointment_id uuid references clinic_reception.appointments(id),
  patient_id uuid not null references clinic_reception.patients(id),
  payment_ids uuid[] not null,
  amount numeric(14,2) not null check (amount > 0),
  shift_id uuid not null references clinic_reception.shifts(id),
  cashier_id uuid not null references public.admins(id),
  reason_code text not null check (reason_code in ('doctor_late', 'could_not_wait', 'changed_mind', 'other')),
  reason_text text check (reason_text is null or length(reason_text) <= 300),
  status text not null default 'pending' check (status in ('pending', 'posting', 'done', 'rejected')),
  token uuid not null,
  journal_id uuid,
  outbox_id uuid,
  created_at timestamptz not null default now(),
  decided_by uuid references public.admins(id), decided_at timestamptz, decide_note text,
  done_at timestamptz,
  reviewed_by uuid references public.admins(id), reviewed_at timestamptz, review_note text,
  unique (cashier_id, token));
create unique index arrival_voids_one_per_visit on clinic_reception.arrival_voids(visit_id) where status <> 'rejected';
create index arrival_voids_shift on clinic_reception.arrival_voids(shift_id, cashier_id);
create index arrival_voids_open on clinic_reception.arrival_voids(created_at) where status = 'pending' or reviewed_at is null;
alter table clinic_reception.arrival_voids enable row level security;
revoke all on clinic_reception.arrival_voids from public, anon, authenticated;

do $$
declare d text;
begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_reception.outbox'::regclass and conname = 'outbox_kind_check';
  execute 'alter table clinic_reception.outbox drop constraint outbox_kind_check';
  execute 'alter table clinic_reception.outbox add constraint outbox_kind_check '
          || replace(d, '::text])', '::text, ''money_returned''::text])');
end $$;

-- the ONLY door through cash_line_guard for this feature: the void's own journal row while it is being posted, on the cashier's open shift
create function clinic_reception.arrival_void_drawer_ok(p_journal uuid, p_fin_shift uuid, p_amount numeric) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.journal j
                   join clinic_reception.arrival_voids x on x.id = j.source_id and x.workspace_id = j.workspace_id
                   join clinic_reception.shifts rs on rs.id = x.shift_id
                  where j.id = p_journal and j.source = 'arrival_void' and x.status = 'posting'
                    and rs.finance_shift_id = p_fin_shift and rs.status = 'open'
                    and (p_amount is null or p_amount <= x.amount))
$$;
revoke all on function clinic_reception.arrival_void_drawer_ok(uuid, uuid, numeric) from public, anon, authenticated;

do $$ begin
  execute replace(pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure),
    $a$and e.source<>'treasury_transfer_out'$a$,
    $b$and e.source<>'treasury_transfer_out' and not (e.source='reception_arrival_void' and clinic_reception.arrival_void_drawer_ok(e.source_id,e.shift_id,new.credit))$b$);
  execute replace(pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure),
    $c$or (o.kind in ('result_ready','followup_booking_offer') and a.status='completed')$c$,
    $d$or (o.kind in ('result_ready','followup_booking_offer') and a.status='completed')
       or (o.kind='money_returned' and o.created_at>now()-interval '2 days')$d$);
end $$;

-- every bound, read only. p_cashier = who gives the money back (the caller, or the cashier of a waiting return at approval).
-- p_skip = a waiting return of this visit that is being approved (it does not count as «already» / in the threshold).
create function clinic_reception.arrival_void_state(p_workspace uuid, p_visit uuid, p_cashier uuid, p_skip uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v clinic_reception.visits%rowtype; w clinic_reception.workspaces%rowtype; rs clinic_reception.shifts%rowtype; x record;
  ids uuid[] := array[]::uuid[]; amt numeric := 0; got numeric; free numeric; cnt int; tot numeric; ex boolean; lim numeric;
  fail constant text := '{"ok": false}';
begin
  select * into w from clinic_reception.workspaces where id = p_workspace;
  select * into v from clinic_reception.visits where id = p_visit and workspace_id = p_workspace;
  if not found or v.status <> 'open' then
    return fail::jsonb || jsonb_build_object('hint', 'not_open', 'message', 'الزيارة غير مفتوحة'); end if;
  select * into x from clinic_reception.arrival_voids
   where visit_id = v.id and status <> 'rejected' and id is distinct from p_skip limit 1;
  if found then
    return fail::jsonb || jsonb_build_object('hint', 'already', 'status', x.status, 'id', x.id,
      'message', case when x.status = 'pending' then 'تم طلب رد المبلغ ويحتاج موافقة' else 'تم رد المبلغ لهذه الزيارة من قبل' end); end if;
  if exists (select 1 from clinic_reception.orders o where o.visit_id = v.id and o.status = 'completed')
     or exists (select 1 from clinic_reception.invoices i where i.visit_id = v.id) then
    return fail::jsonb || jsonb_build_object('hint', 'service_started', 'message', 'تم تنفيذ خدمة في الزيارة — استخدم طلب «استرداد»'); end if;
  if to_regclass('clinic_reception.order_done') is not null then
    execute 'select exists (select 1 from clinic_reception.order_done d where d.visit_id = $1)' into ex using v.id;
    if ex then return fail::jsonb || jsonb_build_object('hint', 'service_started', 'message', 'تم تنفيذ خدمة في الزيارة — استخدم طلب «استرداد»'); end if;
  end if;
  if to_regclass('clinic_reception.pre_service_holds') is not null then
    execute 'select exists (select 1 from clinic_reception.pre_service_holds h where h.visit_id = $1 and h.status = ''pending'')' into ex using v.id;
    if ex then return fail::jsonb || jsonb_build_object('hint', 'hold_pending', 'message', 'رجّع مبلغ «فلوس قبل الخدمة» من شاشته أولًا'); end if;
  end if;
  if exists (select 1 from clinic_reception.visits o where o.workspace_id = p_workspace and o.patient_id = v.patient_id
                and o.status = 'open' and o.id <> v.id) then
    return fail::jsonb || jsonb_build_object('hint', 'other_visit', 'message', 'للمريض زيارة مفتوحة أخرى — استخدم طلب «استرداد»'); end if;
  select * into rs from clinic_reception.shifts
   where workspace_id = p_workspace and cashier_id = p_cashier and status = 'open' order by opened_at desc limit 1;
  if not found or (w.mode = 'live' and not exists (select 1 from clinic_finance.shifts f where f.id = rs.finance_shift_id
                                                    and f.status = 'open' and f.ended_at is null)) then
    return fail::jsonb || jsonb_build_object('hint', 'no_shift', 'message', 'لا توجد وردية مفتوحة لك'); end if;
  for x in select p.* from clinic_reception.payments p
            where p.workspace_id = p_workspace and p.patient_id = v.patient_id and p.created_at >= v.opened_at
            order by p.created_at, p.id loop
    if x.method <> 'cash' then
      return fail::jsonb || jsonb_build_object('hint', 'not_cash', 'message', 'فيه مبلغ اتحصّل بغير الكاش — استخدم طلب «استرداد»'); end if;
    if x.created_by <> p_cashier or x.shift_id is distinct from rs.id then
      return fail::jsonb || jsonb_build_object('hint', 'other_shift', 'message', 'المبلغ اتحصّل في وردية أخرى — استخدم طلب «استرداد»'); end if;
    if x.credit_amount < x.amount then
      return fail::jsonb || jsonb_build_object('hint', 'paid_invoice', 'message', 'جزء من الإيصال سدّد فاتورة — استخدم طلب «استرداد»'); end if;
    if exists (select 1 from clinic_reception.requests r where r.workspace_id = p_workspace and r.kind = 'refund'
                  and r.subject_id = x.id and r.status = 'pending') then
      return fail::jsonb || jsonb_build_object('hint', 'refund_pending', 'message', 'فيه طلب استرداد مستني على نفس الإيصال'); end if;
    got := x.amount - coalesce((select sum(r.amount) from clinic_reception.requests r where r.workspace_id = p_workspace
                                  and r.kind = 'refund' and r.subject_id = x.id and r.status = 'approved'), 0);
    if got > 0 then ids := ids || x.id; amt := amt + got; end if;
  end loop;
  if amt <= 0 then
    return fail::jsonb || jsonb_build_object('hint', 'nothing_paid', 'message', 'لا يوجد مبلغ محصّل على الزيارة'); end if;
  free := clinic_reception.credit_free(p_workspace, v.patient_id);
  if amt > free then
    return fail::jsonb || jsonb_build_object('hint', 'credit_used', 'message', 'رصيد المريض اتستخدم — استخدم طلب «استرداد»', 'amount', amt, 'free', free); end if;
  select count(*), coalesce(sum(amount), 0) into cnt, tot from clinic_reception.arrival_voids
   where shift_id = rs.id and cashier_id = p_cashier and status in ('pending', 'posting', 'done') and id is distinct from p_skip;
  if w.mode = 'live' then
    lim := clinic_finance.cash_limit(rs.finance_shift_id);
    if amt > lim and p_skip is null and not (cnt >= 2 or tot + amt > 1000) then
      return fail::jsonb || jsonb_build_object('hint', 'no_cash', 'message', 'الكاش في الدرج لا يكفي', 'amount', amt); end if;
  end if;
  return jsonb_build_object('ok', true, 'visit_id', v.id, 'appointment_id', v.appointment_id, 'patient_id', v.patient_id,
    'amount', amt, 'payment_ids', to_jsonb(ids), 'shift_id', rs.id, 'count_in_shift', cnt, 'total_in_shift', tot,
    'needs_approval', (cnt >= 2 or tot + amt > 1000));
end $$;
revoke all on function clinic_reception.arrival_void_state(uuid, uuid, uuid, uuid) from public, anon, authenticated;

-- posting + close for a row that passed the bounds (its status is 'pending' or new); p_actor = who pressed
create function clinic_reception.arrival_void_apply(p_id uuid, p_actor uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x clinic_reception.arrival_voids%rowtype; j uuid; ob uuid; n_cancel int; why text;
begin
  select * into x from clinic_reception.arrival_voids where id = p_id for update;
  update clinic_reception.arrival_voids set status = 'posting' where id = x.id;
  j := clinic_reception.post(x.workspace_id, 'arrival_void', x.id, 'رد فلوس — مشي من غير كشف', '2150', '1111', x.amount,
         jsonb_build_object('patient_id', x.patient_id, 'payment_ids', to_jsonb(x.payment_ids), 'payment_id', x.payment_ids[1],
                            'visit_id', x.visit_id, 'shift_id', x.shift_id, 'arrival_void', x.id, 'method', 'cash'));
  why := 'مشي من غير كشف — ' || case x.reason_code when 'doctor_late' then 'الدكتور اتأخر' when 'could_not_wait' then 'مقدرش يستنى'
           when 'changed_mind' then 'غيّر رأيه' else 'سبب آخر' end || coalesce(' — ' || nullif(btrim(x.reason_text), ''), '');
  update clinic_reception.orders set status = 'cancelled' where visit_id = x.visit_id and status = 'ordered';
  get diagnostics n_cancel = row_count;
  update clinic_reception.visits set status = 'completed', closed_at = now(),
         close_note = left(why || ' — رُدّ ' || x.amount::text || ' ج.م' || coalesce(' — ملاحظة سابقة: ' || nullif(close_note, ''), ''), 1000)
   where id = x.visit_id;
  update clinic_reception.appointments set status = 'no_show' where id = x.appointment_id and status in ('booked', 'arrived');
  begin
    insert into clinic_reception.outbox(workspace_id, appointment_id, kind, version, body, status, created_by, approved_by, payload)
    values (x.workspace_id, x.appointment_id, 'money_returned', 'av:' || x.id::text,
            'تم رد مبلغ ' || trim(to_char(x.amount, 'FM999999990.##')) || ' ج.م لحضرتك — مركز عيادات سونو التخصصية',
            'approved', p_actor, p_actor, jsonb_build_object('arrival_void', x.id, 'amount', x.amount))
    returning id into ob;
  exception when others then ob := null;   -- a message never blocks giving the money back
  end;
  update clinic_reception.arrival_voids set status = 'done', journal_id = j, outbox_id = ob, done_at = now() where id = x.id;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  values (x.workspace_id, p_actor, 'arrival_void', x.visit_id,
          jsonb_build_object('arrival_void', x.id, 'amount', x.amount, 'payments', to_jsonb(x.payment_ids), 'shift_id', x.shift_id,
                             'cashier_id', x.cashier_id, 'reason', x.reason_code, 'orders_cancelled', n_cancel, 'journal_id', j,
                             'message_queued', ob is not null));
  return jsonb_build_object('status', 'done', 'id', x.id, 'amount', x.amount, 'visit_id', x.visit_id, 'journal_id', j,
                            'message_queued', ob is not null, 'orders_cancelled', n_cancel);
end $$;
revoke all on function clinic_reception.arrival_void_apply(uuid, uuid) from public, anon, authenticated;

-- the screen asks first, so a button that would be refused is never shown (rule 9)
create function public.clinic_reception_arrival_void_check(p_workspace uuid, p_visit uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'collect');
begin
  return clinic_reception.arrival_void_state(p_workspace, p_visit, me);
end $$;
revoke all on function public.clinic_reception_arrival_void_check(uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_arrival_void_check(uuid, uuid) to authenticated;

create function public.clinic_reception_arrival_void(p_workspace uuid, p_visit uuid, p_reason_code text, p_reason_text text, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'collect'); x clinic_reception.arrival_voids%rowtype; s jsonb;
  why text := nullif(btrim(coalesce(p_reason_text, '')), ''); v clinic_reception.visits%rowtype;
begin
  if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
  select * into x from clinic_reception.arrival_voids where cashier_id = me and token = p_token;
  if found then
    if x.visit_id <> p_visit then raise exception 'مفتاح مستخدم لعملية أخرى'; end if;
    return jsonb_build_object('status', case x.status when 'pending' then 'needs_approval' else x.status end, 'id', x.id,
                              'amount', x.amount, 'visit_id', x.visit_id, 'replayed', true,
                              'message_queued', x.outbox_id is not null);
  end if;
  if p_reason_code is null or p_reason_code not in ('doctor_late', 'could_not_wait', 'changed_mind', 'other') then
    raise exception 'اختار سبب رد المبلغ' using hint = 'reason'; end if;
  if p_reason_code = 'other' and length(coalesce(why, '')) < 3 then raise exception 'اكتب السبب' using hint = 'reason'; end if;
  if length(coalesce(why, '')) > 300 then raise exception 'السبب طويل' using hint = 'reason'; end if;
  select * into v from clinic_reception.visits where id = p_visit and workspace_id = p_workspace for update;
  -- one cashier at a time per shift, so two returns pressed together cannot both pass the threshold
  perform 1 from clinic_reception.shifts where workspace_id = p_workspace and cashier_id = me and status = 'open' for update;
  s := clinic_reception.arrival_void_state(p_workspace, p_visit, me);
  if not (s->>'ok')::boolean then raise exception '%', s->>'message' using hint = s->>'hint'; end if;
  insert into clinic_reception.arrival_voids(workspace_id, visit_id, appointment_id, patient_id, payment_ids, amount, shift_id, cashier_id,
                                             reason_code, reason_text, status, token)
  values (p_workspace, p_visit, (s->>'appointment_id')::uuid, (s->>'patient_id')::uuid,
          array(select jsonb_array_elements_text(s->'payment_ids')::uuid), (s->>'amount')::numeric, (s->>'shift_id')::uuid, me,
          p_reason_code, why, 'pending', p_token)
  returning * into x;
  if (s->>'needs_approval')::boolean then
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, me, 'arrival_void_requested', p_visit,
            jsonb_build_object('arrival_void', x.id, 'amount', x.amount, 'count_in_shift', s->'count_in_shift', 'total_in_shift', s->'total_in_shift'));
    return jsonb_build_object('status', 'needs_approval', 'id', x.id, 'amount', x.amount, 'visit_id', p_visit,
                              'count_in_shift', s->'count_in_shift', 'total_in_shift', s->'total_in_shift');
  end if;
  return clinic_reception.arrival_void_apply(x.id, me);
end $$;
revoke all on function public.clinic_reception_arrival_void(uuid, uuid, text, text, uuid) from public, anon;
grant execute on function public.clinic_reception_arrival_void(uuid, uuid, text, text, uuid) to authenticated;

-- finance side: approve / reject a waiting return, «راجعت» a done one, the per-cashier read
create function public.clinic_finance_arrival_void_review(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); x clinic_reception.arrival_voids%rowtype; s jsonb; note text := nullif(btrim(coalesce(p_payload->>'note', '')), '');
  mgr boolean; days int; r jsonb; since timestamptz;
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  mgr := public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin');
  if not (mgr or coalesce(clinic_finance.allowed('review'), false)) then raise exception 'المراجعة للحسابات فقط' using errcode = '42501'; end if;
  if p_action = 'cashiers' then
    days := coalesce(nullif(p_payload->>'days', '')::int, 1);
    if days not in (1, 7, 30) then raise exception 'المدة 1 أو 7 أو 30 يوم'; end if;
    since := (((now() at time zone 'Africa/Cairo')::date - (days - 1))::timestamp) at time zone 'Africa/Cairo';
    select coalesce(jsonb_agg(t order by (t->>'amount')::numeric desc), '[]'::jsonb) into r from (
      select jsonb_build_object('cashier_id', c.cashier_id, 'name', (select a.name from public.admins a where a.id = c.cashier_id),
               'returns', c.n, 'amount', c.amt, 'waiting', c.waiting,
               'cash_receipts', (select count(*) from clinic_reception.payments p where p.created_by = c.cashier_id and p.method = 'cash'
                                   and p.created_at >= since),
               'ratio', round(c.n::numeric / nullif((select count(*) from clinic_reception.payments p where p.created_by = c.cashier_id
                          and p.method = 'cash' and p.created_at >= since), 0), 3)) t
        from (select cashier_id, count(*) filter (where status = 'done') n, coalesce(sum(amount) filter (where status = 'done'), 0) amt,
                     count(*) filter (where status = 'pending') waiting
                from clinic_reception.arrival_voids
               where created_at >= since and status <> 'rejected'
               group by cashier_id) c) q;
    return jsonb_build_object('days', days, 'cashiers', r);
  end if;
  if p_action not in ('approve', 'reject', 'reviewed') then raise exception 'إجراء غير معروف'; end if;
  select * into x from clinic_reception.arrival_voids where id = nullif(p_payload->>'id', '')::uuid for update;
  if not found then raise exception 'العملية غير موجودة'; end if;
  if x.cashier_id = me then raise exception 'لا يراجع الموظف عمليته' using errcode = '42501'; end if;
  if p_action = 'reviewed' then
    if x.status <> 'done' then raise exception 'العملية لم تتم بعد'; end if;
    if x.reviewed_at is not null then return jsonb_build_object('status', 'reviewed', 'id', x.id, 'replayed', true); end if;
    update clinic_reception.arrival_voids set reviewed_by = me, reviewed_at = now(), review_note = left(note, 300) where id = x.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (x.workspace_id, me, 'arrival_void_reviewed', x.visit_id, jsonb_build_object('arrival_void', x.id, 'note', note));
    return jsonb_build_object('status', 'reviewed', 'id', x.id);
  end if;
  if not mgr then raise exception 'الموافقة للمدير المالي أو المدير العام' using errcode = '42501'; end if;
  if x.status <> 'pending' then
    if (p_action = 'approve' and x.status = 'done') or (p_action = 'reject' and x.status = 'rejected') then
      return jsonb_build_object('status', x.status, 'id', x.id, 'replayed', true); end if;
    raise exception 'العملية اتقررت من قبل';
  end if;
  if p_action = 'reject' then
    if length(coalesce(note, '')) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    update clinic_reception.arrival_voids set status = 'rejected', decided_by = me, decided_at = now(), decide_note = left(note, 300) where id = x.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (x.workspace_id, me, 'arrival_void_rejected', x.visit_id, jsonb_build_object('arrival_void', x.id, 'note', note));
    return jsonb_build_object('status', 'rejected', 'id', x.id);
  end if;
  perform 1 from clinic_reception.visits where id = x.visit_id for update;
  s := clinic_reception.arrival_void_state(x.workspace_id, x.visit_id, x.cashier_id, x.id);
  if not (s->>'ok')::boolean then raise exception '%', s->>'message' using hint = s->>'hint'; end if;
  if (s->>'shift_id')::uuid <> x.shift_id then
    raise exception 'وردية الموظف اللي طلب الرد اتقفلت — ارفض الطلب' using hint = 'other_shift'; end if;
  if (s->>'amount')::numeric <> x.amount then raise exception 'المبلغ اتغيّر من وقت الطلب — ارفض الطلب' using hint = 'amount_changed'; end if;
  update clinic_reception.arrival_voids set decided_by = me, decided_at = now(), decide_note = left(note, 300), reviewed_by = me,
         reviewed_at = now() where id = x.id;
  return clinic_reception.arrival_void_apply(x.id, me) || jsonb_build_object('approved', true);
end $$;
revoke all on function public.clinic_finance_arrival_void_review(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_arrival_void_review(text, jsonb, uuid) to authenticated;

-- «للمراجعة النهاردة»: waiting approvals + returns not yet reviewed (wrapper by rename; read only)
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_arrival_void;
revoke all on function clinic_finance.review_inbox_before_arrival_void() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- arrival_void wrapper
declare r jsonb := clinic_finance.review_inbox_before_arrival_void(); me uuid := public.my_admin_id(); mgr boolean; rev boolean;
  x jsonb; n int; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  mgr := public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin');
  rev := mgr or coalesce(clinic_finance.allowed('review'), false);
  if not rev then return r; end if;
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'arrival_void', 'kind', 'arrival_void', 'id', av.id, 'status', av.status,
             'amount', av.amount, 'reason_code', av.reason_code, 'reason', av.reason_text, 'at', av.created_at,
             'visit_id', av.visit_id, 'shift_id', av.shift_id, 'cashier_id', av.cashier_id,
             'by', (select a.name from public.admins a where a.id = av.cashier_id),
             'doctor_saw', false, 'late', (av.created_at at time zone 'Africa/Cairo')::date < today,
             'cashier_today', (select jsonb_build_object('count', count(*), 'amount', coalesce(sum(t.amount), 0))
                                 from clinic_reception.arrival_voids t where t.cashier_id = av.cashier_id and t.status = 'done'
                                  and (t.created_at at time zone 'Africa/Cairo')::date = today),
             'mine', av.cashier_id = me or (av.status = 'pending' and not mgr),
             'actions', case when av.status = 'pending' then '["approve","reject"]'::jsonb else '["reviewed"]'::jsonb end,
             'approve_blocked', case when av.status = 'pending' and not exists (select 1 from clinic_reception.shifts rs
                                       where rs.id = av.shift_id and rs.status = 'open')
                                     then 'وردية الموظف اتقفلت — ارفض الطلب' end,
             'note_required', av.status = 'pending', 'rpc', 'clinic_finance_arrival_void_review',
             'action', case when av.status = 'pending' then 'approve' else 'reviewed' end) order by av.created_at), '[]'::jsonb)
      into x
      from clinic_reception.arrival_voids av
     where av.status = 'pending' or (av.status = 'done' and av.reviewed_at is null);
    if jsonb_array_length(x) = 0 then return r; end if;
    select count(*) into n from jsonb_array_elements(x) e where not coalesce((e->>'mine')::boolean, false);
    r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || x);
    r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
    r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  exception when others then null;
  end;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- system-supervisor write wall (#1605): the new tables get the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
