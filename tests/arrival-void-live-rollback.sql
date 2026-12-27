-- LIVE dry-run of 20261218473000_arrival_void.sql («مشي من غير كشف — رجّع فلوسه»). Everything is rolled back; nothing is sent.
-- Fixture: the newest OPEN reception shift of a real cashier whose finance shift is open and not ended; three throwaway patients /
-- appointments / visits (no real patient data) on a real doctor + service of that workspace, each with one waiting order; the cashier
-- collects through the REAL clinic_reception_command('collect') (cash, on her own shift), then returns it through the new RPC.
-- Checks: posting pair + drawer back to where it was, credit 0, visit / order / appointment closed, «تم رد مبلغ» queued, second void
-- refused, another reception user refused, the 3rd return waits for approval (nothing posted), the inbox shows it, the FM approves it,
-- «راجعت», the cashier cannot review her own, the guard refuses a stray drawer credit, and the rollback body puts every function back.
-- Output: step / ok / detail rows only (no names, no phones).
do $g$ begin
  if to_regclass('clinic_reception.arrival_voids') is not null then raise exception 'already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create temp table _md5(name text primary key, h text) on commit drop;
insert into _md5 values
  ('guard', md5(pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure))),
  ('claim', md5(pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure))),
  ('inbox', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure))),
  ('kinds', md5((select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'clinic_reception.outbox'::regclass and conname = 'outbox_kind_check')));

-- >>> body >>>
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

do $t$
declare ws uuid; rs clinic_reception.shifts%rowtype; c_uid uuid; c_id uuid; o_uid uuid; o_id uuid; fm_uid uuid; fm_id uuid;
  prov uuid; svc uuid; price numeric; snap jsonb; pts uuid[] := array[]::uuid[]; aps uuid[] := array[]::uuid[]; vis uuid[] := array[]::uuid[];
  i int; p uuid; a uuid; v uuid; cash0 numeric; cash1 numeric; cash2 numeric; r1 jsonb; r2 jsonb; r3 jsonb; chk jsonb; chk_o jsonb; ib jsonb;
  ap jsonb; rv jsonb; e1 text; e2 text; e3 text; e4 text; e5 text; col_err text; n int; jl text; fe_shift uuid; v_st text; o_st text; a_st text;
  ob_st text; free numeric; pend uuid; done1 uuid; done2 uuid; av_rows int; av_pending int; fake_e uuid;
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  select s.* into rs from clinic_reception.shifts s join public.admins ad on ad.id = s.cashier_id and ad.active and ad.user_id is not null
    join clinic_finance.shifts f on f.id = s.finance_shift_id and f.status = 'open' and f.ended_at is null
   where s.workspace_id = ws and s.status = 'open' order by s.opened_at desc limit 1;
  if rs.id is null then insert into _r(step, ok, detail) values ('00 fixture', true, 'SKIPPED: no open cashier shift with an open finance shift'); return; end if;
  select user_id, id into c_uid, c_id from public.admins where id = rs.cashier_id;
  select ad.user_id, ad.id into o_uid, o_id from public.admins ad where ad.active and ad.role = 'reception' and ad.user_id is not null and ad.id <> c_id
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = ad.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by ad.id limit 1;
  select ad.user_id, ad.id into fm_uid, fm_id from public.admins ad where ad.active and ad.user_id is not null and ad.id <> c_id
     and ad.role in ('financial_manager', 'super_admin') order by (ad.role = 'financial_manager') desc, ad.id limit 1;
  select pr.id, sv.id, sv.price, to_jsonb(sv) into prov, svc, price, snap
    from clinic_reception.services sv join clinic_reception.providers pr on pr.workspace_id = sv.workspace_id and pr.department = sv.department and pr.active
   where sv.workspace_id = ws and sv.active and sv.price > 0 order by sv.id, pr.id limit 1;
  insert into _r(step, ok, detail) values ('00 fixture', prov is not null and fm_id is not null,
    'cashier shift ' || rs.id || ' · other reception ' || coalesce(o_id::text, '-') || ' · approver ' || coalesce(fm_id::text, '-'));
  if prov is null or fm_id is null then return; end if;
  for i in 1..3 loop
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
    values (ws, 'AVT-' || substr(md5(random()::text), 1, 8), 'مريض اختبار رد فلوس ' || i, '0109' || lpad((floor(random() * 10000000))::int::text, 7, '0'), c_id)
    returning id into p;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, status, created_by)
    values (ws, p, prov, svc, now() - interval '30 minutes', now() - interval '10 minutes', 'unknown', 'arrived', c_id) returning id into a;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (ws, a, p, 'open', c_id) returning id into v;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by)
    values (ws, v, svc, prov, price, snap, c_id);
    pts := pts || p; aps := aps || a; vis := vis || v;
  end loop;
  cash0 := clinic_finance.cash_limit(rs.finance_shift_id);

  -- ===== as the cashier: collect 300 / 100 / 100 cash on her shift, check, return the first
  perform set_config('request.jwt.claims', jsonb_build_object('sub', c_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', c_uid::text, true);
  execute 'set local role authenticated';
  begin
    for i in 1..3 loop
      perform public.clinic_reception_command(ws, 'collect', jsonb_build_object('patient_id', pts[i], 'method', 'cash',
                'amount', case when i = 1 then '300' else '100' end, 'reference', 'AVT-' || i, 'shift_id', rs.id), gen_random_uuid());
    end loop;
  exception when others then col_err := sqlerrm;
  end;
  execute 'reset role';
  cash1 := clinic_finance.cash_limit(rs.finance_shift_id);
  if col_err is null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', c_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', c_uid::text, true);
    execute 'set local role authenticated';
    chk := public.clinic_reception_arrival_void_check(ws, vis[1]);
    begin r1 := public.clinic_reception_arrival_void(ws, vis[1], 'doctor_late', null, gen_random_uuid()); exception when others then e1 := sqlerrm; end;
    begin perform public.clinic_reception_arrival_void(ws, vis[1], 'doctor_late', null, gen_random_uuid()); exception when others then e2 := sqlerrm; end;
    begin r2 := public.clinic_reception_arrival_void(ws, vis[2], 'could_not_wait', null, gen_random_uuid()); exception when others then e3 := sqlerrm; end;
    begin r3 := public.clinic_reception_arrival_void(ws, vis[3], 'changed_mind', null, gen_random_uuid()); exception when others then e4 := sqlerrm; end;
    execute 'reset role';
  end if;
  insert into _r(step, ok, detail) values ('01 collect as the cashier (real command)', col_err is null, coalesce(col_err, '300 + 100 + 100 cash'));
  if col_err is not null then return; end if;
  insert into _r(step, ok, detail) values ('02 check: allowed, 300, no approval', (chk->>'ok')::boolean and (chk->>'amount')::numeric = 300,
    'ok=' || (chk->>'ok') || ' amount=' || coalesce(chk->>'amount', '-') || ' needs_approval=' || coalesce(chk->>'needs_approval', '-') || ' hint=' || coalesce(chk->>'hint', '-')
    || ' count_in_shift=' || coalesce(chk->>'count_in_shift', '-'));
  insert into _r(step, ok, detail) values ('03 return #1 done', r1->>'status' = 'done' and (r1->>'amount')::numeric = 300,
    coalesce(e1, r1::text));
  select count(*)::text || ' lines, 2150 Dr ' || coalesce(sum(l.debit) filter (where l.account = '2150'), 0)::numeric(14,2)
           || ', 1111 Cr ' || coalesce(sum(l.credit) filter (where l.account = '1111'), 0)::numeric(14,2), max(j.dimensions->>'shift_id')
    into jl, pend from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
   where j.source = 'arrival_void' and j.source_id = (r1->>'id')::uuid;
  select e.shift_id into fe_shift from clinic_finance.entries e where e.source = 'reception_arrival_void' and e.source_id = (r1->>'journal_id')::uuid;
  insert into _r(step, ok, detail) values ('04 journal Dr 2150 / Cr 1111 on her shift, finance entry on her finance shift',
    jl = '2 lines, 2150 Dr 300.00, 1111 Cr 300.00' and pend = rs.id and fe_shift = rs.finance_shift_id, coalesce(jl, '-') || ' fin=' || coalesce(fe_shift::text, '-'));
  free := clinic_reception.credit_free(ws, pts[1]);
  select v2.status, (select string_agg(o.status, ',') from clinic_reception.orders o where o.visit_id = v2.id), ap2.status
    into v_st, o_st, a_st from clinic_reception.visits v2 join clinic_reception.appointments ap2 on ap2.id = v2.appointment_id where v2.id = vis[1];
  insert into _r(step, ok, detail) values ('05 credit 0, visit completed, order cancelled, appointment no_show',
    free = 0 and v_st = 'completed' and o_st = 'cancelled' and a_st = 'no_show', 'credit=' || free || ' visit=' || v_st || ' orders=' || o_st || ' appt=' || a_st);
  select status into ob_st from clinic_reception.outbox where kind = 'money_returned' and appointment_id = aps[1];
  insert into _r(step, ok, detail) values ('06 «تم رد مبلغ» queued (approved, not sent)', ob_st = 'approved' and (r1->>'message_queued')::boolean, coalesce(ob_st, 'no row'));
  insert into _r(step, ok, detail) values ('07 second return of the same visit refused', e2 is not null, coalesce(e2, 'NOT refused'));
  insert into _r(step, ok, detail) values ('08 return #2 done (2nd in shift)', r2->>'status' = 'done', coalesce(e3, r2::text));
  insert into _r(step, ok, detail) values ('09 return #3 waits for approval, nothing posted', r3->>'status' = 'needs_approval'
    and not exists (select 1 from clinic_reception.journal where source = 'arrival_void' and source_id = (r3->>'id')::uuid)
    and (select status from clinic_reception.visits where id = vis[3]) = 'open', coalesce(e4, r3::text));
  cash2 := clinic_finance.cash_limit(rs.finance_shift_id);
  insert into _r(step, ok, detail) values ('10 drawer: +500 collected −400 returned', cash1 - cash0 = 500 and cash1 - cash2 = 400,
    'before=' || cash0 || ' after collect=' || cash1 || ' after returns=' || cash2);

  -- ===== another reception user
  if o_uid is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', o_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', o_uid::text, true);
    execute 'set local role authenticated';
    begin chk_o := public.clinic_reception_arrival_void_check(ws, vis[3]); exception when others then e5 := sqlerrm; end;
    execute 'reset role';
    insert into _r(step, ok, detail) values ('11 another reception user cannot return it', e5 is not null or not (chk_o->>'ok')::boolean,
      coalesce(e5, 'hint=' || coalesce(chk_o->>'hint', '-')));
  end if;

  -- ===== the approver: inbox, approve #3, «راجعت» #1; the cashier cannot review her own
  e1 := null; e2 := null;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fm_uid::text, true);
  execute 'set local role authenticated';
  ib := public.clinic_review_inbox();
  begin ap := public.clinic_finance_arrival_void_review('approve', jsonb_build_object('id', r3->>'id', 'note', 'dry-run'), gen_random_uuid());
  exception when others then e1 := sqlerrm; end;
  begin rv := public.clinic_finance_arrival_void_review('reviewed', jsonb_build_object('id', r1->>'id'), gen_random_uuid());
  exception when others then e2 := sqlerrm; end;
  execute 'reset role';
  select count(*), count(*) filter (where e->>'status' = 'pending') into av_rows, av_pending
    from jsonb_array_elements(coalesce(ib->'requests', '[]'::jsonb)) e where e->>'source' = 'arrival_void';
  insert into _r(step, ok, detail) values ('12 inbox shows the 2 done + 1 waiting', av_rows >= 3 and av_pending >= 1,
    'visible=' || coalesce(ib->>'visible', '-') || ' rows=' || av_rows || ' waiting=' || av_pending);
  insert into _r(step, ok, detail) values ('13 approver approves #3 → posted + closed', ap->>'status' = 'done'
    and (select status from clinic_reception.visits where id = vis[3]) = 'completed', coalesce(e1, ap::text));
  insert into _r(step, ok, detail) values ('14 «راجعت» #1', rv->>'status' = 'reviewed', coalesce(e2, rv::text));
  e3 := null;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', c_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', c_uid::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_arrival_void_review('reviewed', jsonb_build_object('id', r2->>'id'), gen_random_uuid());
  exception when others then e3 := sqlerrm; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('15 the cashier cannot review her own', e3 is not null, coalesce(e3, 'NOT refused'));
  insert into _r(step, ok, detail) values ('16 drawer back to before the 3 collections', clinic_finance.cash_limit(rs.finance_shift_id) = cash0,
    'now=' || clinic_finance.cash_limit(rs.finance_shift_id) || ' before=' || cash0);

  -- ===== the guard: a stray drawer credit under this source
  e4 := null;
  begin
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
    values ('reception_arrival_void', (r1->>'journal_id')::uuid, 'dry-run stray', rs.finance_shift_id, fm_id) returning id into fake_e;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (fake_e, '2150', 1, 0), (fake_e, '1111', 0, 1);
  exception when others then e4 := sqlerrm; end;
  insert into _r(step, ok, detail) values ('17 guard refuses a stray drawer credit', e4 is not null, coalesce(e4, 'NOT refused'));
end $t$;

-- clean the fixture's returns + messages so the rollback body can run, then check every function is back
delete from clinic_reception.outbox where kind = 'money_returned';
delete from clinic_reception.arrival_voids;

-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.arrival_voids') is null or to_regclass('clinic_reception.arrival_void_saved') is null
     or to_regprocedure('clinic_finance.review_inbox_before_arrival_void()') is null then
    raise exception 'ملف رد فلوس الوصول (20261218473000) مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.arrival_voids) then
    raise exception 'فيه عمليات رد فلوس متسجلة — مينفعش الرجوع'; end if;
  if exists (select 1 from clinic_reception.outbox where kind = 'money_returned') then
    raise exception 'فيه رسائل «تم رد مبلغ» متسجلة — مينفعش الرجوع'; end if;
end $$;

drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_arrival_void() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

do $$ begin
  execute (select def from clinic_reception.arrival_void_saved where name = 'cash_line_guard');
  execute (select def from clinic_reception.arrival_void_saved where name = 'message_claim');
  execute 'alter table clinic_reception.outbox drop constraint outbox_kind_check';
  execute 'alter table clinic_reception.outbox add constraint outbox_kind_check '
          || (select def from clinic_reception.arrival_void_saved where name = 'outbox_kind_check');
end $$;

drop function public.clinic_finance_arrival_void_review(text, jsonb, uuid);
drop function public.clinic_reception_arrival_void(uuid, uuid, text, text, uuid);
drop function public.clinic_reception_arrival_void_check(uuid, uuid);
drop function clinic_reception.arrival_void_apply(uuid, uuid);
drop function clinic_reception.arrival_void_state(uuid, uuid, uuid, uuid);
drop function clinic_reception.arrival_void_drawer_ok(uuid, uuid, numeric);
drop table clinic_reception.arrival_voids;
drop table clinic_reception.arrival_void_saved;
-- <<< rollback <<<

insert into _r(step, ok, detail)
select '18 rollback: ' || m.name || ' back', m.h = case m.name
    when 'guard' then md5(pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure))
    when 'claim' then md5(pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure))
    when 'inbox' then md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure))
    else md5((select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'clinic_reception.outbox'::regclass and conname = 'outbox_kind_check')) end,
  m.h from _md5 m;
insert into _r(step, ok, detail) values ('19 rollback: tables + RPCs gone',
  to_regclass('clinic_reception.arrival_voids') is null and to_regprocedure('public.clinic_reception_arrival_void(uuid,uuid,text,text,uuid)') is null, '');

select step, ok, detail from _r order by n;
rollback;
