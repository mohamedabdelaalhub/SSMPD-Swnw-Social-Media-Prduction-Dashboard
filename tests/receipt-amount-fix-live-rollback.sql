-- Live rollback test for 20261129230000_receipt_amount_fix.sql («غلط في الفلوس» / «تصحيح مبلغ إيصال», owner approved 2026-11-29).
-- Run the WHOLE file as postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK — no receipt, request or posting is kept.
-- Applies the migration inside the txn, then on the LIVE reception workspace with a rolled-back test patient and test invoices, on
-- Mazen's OWN «collection» drawer (his open shift if any; else his not-reviewed shifts are parked as reviewed inside the txn and a
-- fresh shift is opened on his collection register — all rolled back):
--   Mazen (reception, sub f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb) collects 600 cash → reads the context → REQUESTS «تصحيح مبلغ إيصال» 600→360
--   · Mazen approving his own → refused · another reception user → refused · a real financial_manager APPROVES
--   → receipt 360 (same number), visit owes 240, the drawer's expected cash −240, no refund posted, entries balanced
--   · 300→360 (+60 credit, drawer +60) · rejected request changes nothing
--   · the lower fix leaves the «استلام فقط» drawer (narrow cash_line_guard exception)
--   · «الخدمة بسعر غلط + رجّعتهم كاش»: on a «استلام فقط» drawer refused when filed; on a paying drawer filed, and a reception user
--     approving it is refused (the credit-note approval itself is the existing logic and needs a real order — not created here)
--   · «another reception user» = the first active reception user for whom clinic_finance.allowed('review') is false; their workspace
--     capabilities are printed (to answer whether the OLD kinds have the same gap)
--   · rollback body restores.
-- Reads of clinic_reception.* happen as postgres; the impersonated users call the public RPCs only. Output: (step, ok, detail). No patient names.
do $g$ begin
  if to_regprocedure('clinic_reception.review_operation_before_amount_fix(uuid,jsonb,uuid)') is not null then
    raise exception '20261129230000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
grant select, insert on _r to authenticated; grant usage on sequence _r_n_seq to authenticated;

-- ===== migration body (as in supabase/migrations/20261129230000_receipt_amount_fix.sql, without begin/commit) =====

do $$
declare d text; nd text;
begin
  if to_regprocedure('clinic_reception.review_operation_before_amount_fix(uuid,jsonb,uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل';
  end if;
  if to_regprocedure('clinic_reception.review_operation(uuid,jsonb,uuid)') is null then raise exception 'review_operation غير موجودة'; end if;
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_reception.requests'::regclass and conname = 'requests_kind_check';
  if d is null or position('''method_fix''::text' in d) = 0 then raise exception 'requests_kind_check غير متوقع: %', d; end if;
  if position('receipt_amount_fix' in d) = 0 then
    nd := replace(d, '''method_fix''::text', '''method_fix''::text, ''receipt_amount_fix''::text');
    execute 'alter table clinic_reception.requests drop constraint requests_kind_check';
    execute 'alter table clinic_reception.requests add constraint requests_kind_check ' || nd;
  end if;
end $$;

-- ---------- cash leaving a collection drawer ----------
-- clinic_finance.cash_line_guard refuses ANY cash credit on a non-main register while a main treasury exists (only whitelisted
-- sources pass). A lower «تصحيح مبلغ إيصال» takes back cash that was only recorded, never received, so it gets the same narrow
-- exception shape as drawer_payout / employee_debt: only these two reception sources, only when the reception journal row is
-- the receipt fix of a PENDING receipt_amount_fix request on that very shift, and only for that amount. Old body saved for rollback.
create table if not exists clinic_reception.receipt_fix_saved_defs(sig text primary key, def text not null);
revoke all on clinic_reception.receipt_fix_saved_defs from public, anon, authenticated;

create or replace function clinic_finance.receipt_fix_ok(p_journal uuid, p_shift uuid, p_amount numeric) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.journal j
                   join clinic_reception.journal_lines l on l.entry_id = j.id and l.credit > 0
                   join clinic_reception.shifts rs on rs.id = nullif(j.dimensions->>'shift_id', '')::uuid
                   join clinic_reception.requests q on q.id = nullif(j.dimensions->>'request_id', '')::uuid
                  where j.id = p_journal and j.source in ('receipt_amount_fix', 'receipt_amount_fix_ar')
                    and q.kind = 'receipt_amount_fix' and q.status = 'pending'
                    and rs.finance_shift_id = p_shift and (p_amount is null or l.credit = p_amount))
$$;
revoke all on function clinic_finance.receipt_fix_ok(uuid, uuid, numeric) from public, anon, authenticated;

do $$
declare d text; a constant text := $a$and e.source<>'treasury_transfer_out'$a$;
  b constant text := $b$and e.source<>'treasury_transfer_out' and not (e.source in ('reception_receipt_amount_fix','reception_receipt_amount_fix_ar') and clinic_finance.receipt_fix_ok(e.source_id,e.shift_id,new.credit))$b$;
begin
  if to_regprocedure('clinic_finance.cash_line_guard()') is null then raise exception 'cash_line_guard غير موجودة'; end if;
  d := pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في cash_line_guard اتغيّرت (md5 %)', md5(d); end if;
  insert into clinic_reception.receipt_fix_saved_defs values ('clinic_finance.cash_line_guard()', d) on conflict (sig) do update set def = excluded.def;
  execute replace(d, a, b);
end $$;

-- may this reception shift hand cash OUT? its reception register is not «استلام» AND its finance register may pay (main, or no main
-- treasury configured yet, or not a collection register) — the same rule cash_line_guard enforces.
create or replace function clinic_reception.shift_can_pay(p_shift uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select rr.direction <> 'receive'
      and (fr.id is null or fr.treasury_kind = 'main' or not exists (select 1 from clinic_finance.registers m where m.treasury_kind = 'main'))
    from clinic_reception.shifts rs join clinic_reception.registers rr on rr.id = rs.register_id
    left join clinic_finance.shifts fs on fs.id = rs.finance_shift_id left join clinic_finance.registers fr on fr.id = fs.register_id
    where rs.id = p_shift), false)
$$;
revoke all on function clinic_reception.shift_can_pay(uuid) from public, anon, authenticated;

-- ---------- request time: validate, take the amounts from the receipt itself ----------
create or replace function clinic_reception.receipt_amount_fix_check() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare p clinic_reception.payments%rowtype; sh clinic_reception.shifts%rowtype; v_to numeric; diff numeric; alloc numeric; credit_left numeric;
begin
  select * into p from clinic_reception.payments where id = new.subject_id and workspace_id = new.workspace_id;
  if not found then raise exception 'اختار الإيصال اللي مبلغه اتكتب غلط'; end if;
  if coalesce(new.payload->>'amount_to', '') !~ '^[0-9]+(\.[0-9]{1,2})?$' then raise exception 'اكتب المبلغ اللي المريض دفعه فعلاً'; end if;
  v_to := (new.payload->>'amount_to')::numeric;
  if v_to <= 0 then raise exception 'لو المريض ما دفعش خالص، استخدم «الزيارة اتسجلت غلط» أو كلّم الحسابات'; end if;
  if v_to = p.amount then raise exception 'المبلغ الصح هو نفس المكتوب في الإيصال'; end if;
  if p.package_id is not null then raise exception 'إيصال الباكج بيتصحح من الحسابات'; end if;
  if p.method in ('cash', 'pos') then
    select * into sh from clinic_reception.shifts where id = p.shift_id;
    if not found or sh.status <> 'open' then raise exception 'الوردية بتاعة الإيصال ده اتقفلت؛ اشرح الفرق في مراجعة الوردية بدل التصحيح'; end if;
  end if;
  if exists(select 1 from clinic_reception.requests where workspace_id = new.workspace_id and kind = 'refund' and subject_id = p.id and status in ('pending', 'approved')) then
    raise exception 'الإيصال عليه طلب استرداد؛ كلّم الحسابات';
  end if;
  if exists(select 1 from clinic_reception.requests where workspace_id = new.workspace_id and kind in ('receipt_amount_fix', 'method_fix') and subject_id = p.id and status = 'pending') then
    raise exception 'فيه طلب تصحيح لنفس الإيصال مستني المراجعة';
  end if;
  diff := p.amount - v_to;
  if diff > 0 then
    select coalesce(sum(amount), 0) into alloc from clinic_reception.allocations where payment_id = p.id and source = 'payment';
    credit_left := least(p.credit_amount, greatest(-clinic_reception.balance(new.workspace_id, '2150', 'patient_id', p.patient_id::text), 0));
    if diff > alloc + credit_left then raise exception 'الفرق أكبر من اللي ينفع يرجع من الإيصال ده (رصيد المريض اتصرف)؛ كلّم الحسابات'; end if;
  end if;
  new.amount := abs(diff);
  new.payload := new.payload || jsonb_build_object('amount_from', p.amount, 'amount_to', v_to, 'direction', case when diff > 0 then 'down' else 'up' end,
    'receipt_no', p.receipt_no, 'method', p.method, 'patient_id', p.patient_id);
  return new;
end $$;
drop trigger if exists trg_receipt_amount_fix_check on clinic_reception.requests;
create trigger trg_receipt_amount_fix_check before insert on clinic_reception.requests for each row when (new.kind = 'receipt_amount_fix')
  execute function clinic_reception.receipt_amount_fix_check();
revoke all on function clinic_reception.receipt_amount_fix_check() from public, anon, authenticated;

-- «الخدمة بسعر غلط + رجّعتهم كاش»: the refund details are checked when the request is filed, so the cashier hears it at once.
create or replace function clinic_reception.credit_note_refund_check() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare rn jsonb := new.payload->'refund_now'; sh clinic_reception.shifts%rowtype; reg clinic_reception.registers%rowtype; amt numeric;
begin
  if rn is null or jsonb_typeof(rn) <> 'object' then return new; end if;
  if coalesce(rn->>'amount', '') !~ '^[0-9]+(\.[0-9]{1,2})?$' then raise exception 'اكتب المبلغ اللي رجّعته للمريض'; end if;
  amt := (rn->>'amount')::numeric;
  if amt <= 0 or amt > new.amount then raise exception 'المبلغ اللي رجّعته أكبر من فرق السعر'; end if;
  select * into sh from clinic_reception.shifts where id = nullif(rn->>'shift_id', '')::uuid and workspace_id = new.workspace_id and status = 'open' and cashier_id = new.created_by;
  if not found then raise exception 'افتح ورديتك الأول — الفلوس اللي رجعت طلعت من درجك'; end if;
  if not clinic_reception.shift_can_pay(sh.id) then raise exception 'الدرج ده للاستلام بس ومينفعش يصرف؛ اختار «يفضلوا رصيد ليه»'; end if;
  return new;
end $$;
drop trigger if exists trg_credit_note_refund_check on clinic_reception.requests;
create trigger trg_credit_note_refund_check before insert on clinic_reception.requests for each row when (new.kind = 'credit_note')
  execute function clinic_reception.credit_note_refund_check();
revoke all on function clinic_reception.credit_note_refund_check() from public, anon, authenticated;

-- ---------- review: wrap the existing chain ----------
alter function clinic_reception.review_operation(uuid,jsonb,uuid) rename to review_operation_before_amount_fix;
revoke all on function clinic_reception.review_operation_before_amount_fix(uuid,jsonb,uuid) from public, anon, authenticated;

create or replace function clinic_reception.review_operation(p_workspace uuid, p_payload jsonb, p_me uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare r clinic_reception.requests%rowtype; p clinic_reception.payments%rowtype; sh clinic_reception.shifts%rowtype; reg clinic_reception.registers%rowtype;
  a record; approve boolean; v_to numeric; diff numeric; rest numeric; take numeric; from_credit numeric; account text; dims jsonb; out jsonb;
  rn jsonb; amt numeric; credit numeric; refund_id uuid; v_patient uuid;
begin
  select * into r from clinic_reception.requests where id = (p_payload->>'id')::uuid and workspace_id = p_workspace for update;
  if not found or r.kind not in ('receipt_amount_fix', 'credit_note') then return clinic_reception.review_operation_before_amount_fix(p_workspace, p_payload, p_me); end if;

  -- money decisions of these kinds are the finance reviewer's only (financial manager with accounting update, GM, super admin) — a
  -- workspace 'review' capability alone is NOT enough (the live dry-run showed another reception user passing access(ws,'review')).
  if (r.kind = 'receipt_amount_fix' or (r.kind = 'credit_note' and jsonb_typeof(r.payload->'refund_now') = 'object')) and not clinic_finance.allowed('review') then
    raise exception 'القرار ده للمدير المالي أو الإدارة بس' using errcode = '42501';
  end if;
  if r.kind = 'credit_note' then
    -- existing credit-note logic first; then, if the cashier already handed the difference back, record that refund in the same decision
    out := clinic_reception.review_operation_before_amount_fix(p_workspace, p_payload, p_me);
    rn := r.payload->'refund_now';
    if coalesce((p_payload->>'approve')::boolean, false) and rn is not null and jsonb_typeof(rn) = 'object' then
      amt := (rn->>'amount')::numeric;
      select patient_id into v_patient from clinic_reception.invoices where id = r.subject_id;
      select * into sh from clinic_reception.shifts where id = nullif(rn->>'shift_id', '')::uuid and workspace_id = p_workspace and status = 'open' and cashier_id = r.created_by;
      if not found then raise exception 'وردية الموظف اللي رجّع الفلوس اتقفلت؛ ارفض الطلب واطلب «إشعار دائن» وسجّل الفرق في مراجعة الوردية'; end if;
      if not clinic_reception.shift_can_pay(sh.id) then raise exception 'الدرج ده للاستلام بس ومينفعش يصرف'; end if;
      credit := greatest(-clinic_reception.balance(p_workspace, '2150', 'patient_id', v_patient::text), 0);
      if amt <= 0 or amt > credit then raise exception 'المبلغ اللي رجع أكبر من رصيد المريض بعد الإشعار'; end if;
      insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, status, created_by, reviewed_by, review_note)
        values (p_workspace, 'refund', null, amt,
                jsonb_build_object('shift_id', sh.id, 'reference', coalesce(nullif(trim(rn->>'reference'), ''), 'كاش من الدرج'), 'from_request', r.id, 'invoice_id', r.subject_id, 'patient_id', v_patient),
                'رجوع فرق السعر للمريض كاش — ' || r.reason, r.evidence, 'approved', r.created_by, p_me, p_payload->>'note')
        returning id into refund_id;
      perform clinic_reception.post(p_workspace, 'refund', refund_id, 'رجوع فرق سعر الخدمة للمريض كاش', '2150', '1111', amt,
        jsonb_build_object('patient_id', v_patient, 'invoice_id', r.subject_id, 'request_id', refund_id, 'credit_note_id', r.id, 'shift_id', sh.id, 'method', 'cash'));
      out := coalesce(out, '{}'::jsonb) || jsonb_build_object('refund_id', refund_id, 'refunded', amt);
    end if;
    return out;
  end if;

  -- receipt_amount_fix
  approve := (p_payload->>'approve')::boolean;
  if r.created_by = p_me or r.status <> 'pending' or approve is null or length(trim(coalesce(p_payload->>'note', ''))) < 3 then
    raise exception 'الطلب يحتاج مراجعًا آخر غير اللي قدّمه، وسبب القرار';
  end if;
  if not approve then
    update clinic_reception.requests set status = 'rejected', reviewed_by = p_me, review_note = p_payload->>'note' where id = r.id;
    return jsonb_build_object('id', r.id, 'status', 'rejected');
  end if;
  select * into p from clinic_reception.payments where id = r.subject_id and workspace_id = p_workspace for update;
  if not found or p.amount <> (r.payload->>'amount_from')::numeric or p.package_id is not null then raise exception 'الإيصال اتغيّر بعد الطلب؛ اطلب تصحيح جديد'; end if;
  if exists(select 1 from clinic_reception.requests where workspace_id = p_workspace and kind = 'refund' and subject_id = p.id and status in ('pending', 'approved')) then
    raise exception 'الإيصال عليه طلب استرداد؛ مينفعش يتصحح مبلغه';
  end if;
  if p.method in ('cash', 'pos') then
    select * into sh from clinic_reception.shifts where id = p.shift_id;
    if not found or sh.status <> 'open' then raise exception 'الوردية بتاعة الإيصال ده اتقفلت؛ اشرح الفرق في مراجعة الوردية بدل التصحيح'; end if;
  end if;
  v_to := (r.payload->>'amount_to')::numeric; diff := p.amount - v_to; account := clinic_reception.method_account(p.method);
  dims := jsonb_build_object('patient_id', p.patient_id, 'payment_id', p.id, 'request_id', r.id, 'shift_id', case when p.method in ('cash', 'pos') then p.shift_id end,
    'amount_from', p.amount, 'amount_to', v_to, 'receipt_no', p.receipt_no, 'method', p.method);
  if diff > 0 then
    -- 1) this receipt's unused patient credit first
    from_credit := least(diff, p.credit_amount, greatest(-clinic_reception.balance(p_workspace, '2150', 'patient_id', p.patient_id::text), 0));
    if from_credit > 0 then
      perform clinic_reception.post(p_workspace, 'receipt_amount_fix', r.id, 'تصحيح مبلغ إيصال — من رصيد المريض', '2150', account, from_credit, dims);
      update clinic_reception.payments set credit_amount = credit_amount - from_credit where id = p.id;
    end if;
    -- 2) then undo its allocations, newest first: that part is owed again on the visit
    rest := diff - coalesce(from_credit, 0);
    for a in select * from clinic_reception.allocations where payment_id = p.id and source = 'payment' order by created_at desc, id desc for update loop
      exit when rest <= 0;
      take := least(rest, a.amount);
      if take = a.amount then delete from clinic_reception.allocations where id = a.id; else update clinic_reception.allocations set amount = amount - take where id = a.id; end if;
      perform clinic_reception.post(p_workspace, 'receipt_amount_fix_ar', a.id, 'تصحيح مبلغ إيصال — المبلغ يرجع مطلوب على المريض', '1122', account, take, dims || jsonb_build_object('invoice_id', a.invoice_id));
      rest := rest - take;
    end loop;
    if rest > 0 then raise exception 'الفرق أكبر من اللي ينفع يرجع من الإيصال ده؛ كلّم الحسابات'; end if;
  else
    perform clinic_reception.post(p_workspace, 'receipt_amount_fix', r.id, 'تصحيح مبلغ إيصال — المريض دفع أكتر من المكتوب (رصيد للمريض)', account, '2150', -diff, dims);
    update clinic_reception.payments set credit_amount = credit_amount - diff where id = p.id;
  end if;
  update clinic_reception.payments set amount = v_to where id = p.id;
  update clinic_reception.requests set status = 'approved', reviewed_by = p_me, review_note = p_payload->>'note' where id = r.id;
  return jsonb_build_object('id', r.id, 'status', 'approved', 'amount_from', (r.payload->>'amount_from')::numeric, 'amount_to', v_to);
end $$;
revoke all on function clinic_reception.review_operation(uuid,jsonb,uuid) from public, anon, authenticated;

-- ---------- read: what the «غلط في الفلوس» screen needs for one visit ----------
create or replace function public.clinic_reception_receipt_fix_context(p_workspace uuid, p_appointment uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare me uuid; v clinic_reception.visits%rowtype; ap clinic_reception.appointments%rowtype; day date;
begin
  me := clinic_reception.access(p_workspace, 'collect');
  select * into ap from clinic_reception.appointments where id = p_appointment and workspace_id = p_workspace;
  if not found then raise exception 'الحجز مش موجود'; end if;
  select * into v from clinic_reception.visits where appointment_id = ap.id;
  day := (coalesce(v.opened_at, ap.starts_at) at time zone 'Africa/Cairo')::date;
  return jsonb_build_object(
    'appointment_id', ap.id, 'visit_id', v.id, 'patient_id', ap.patient_id,
    'credit', greatest(-clinic_reception.balance(p_workspace, '2150', 'patient_id', ap.patient_id::text), 0),
    'my_shift_id', (select s.id from clinic_reception.shifts s where s.workspace_id = p_workspace and s.cashier_id = me and s.status = 'open' order by s.opened_at desc limit 1),
    'my_shift_can_pay', coalesce((select clinic_reception.shift_can_pay(s.id) from clinic_reception.shifts s where s.workspace_id = p_workspace and s.cashier_id = me and s.status = 'open' order by s.opened_at desc limit 1), false),
    'invoices', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'description', i.description, 'amount', i.amount, 'payer_amount', i.payer_amount,
        'credited', i.credit_amount, 'due', clinic_reception.due(i.id), 'paid', coalesce((select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = i.id), 0),
        'pending', exists(select 1 from clinic_reception.requests q where q.workspace_id = p_workspace and q.subject_id = i.id and q.kind in ('credit_note', 'service_void') and q.status = 'pending'))
        order by i.created_at, i.id)
      from clinic_reception.invoices i where i.workspace_id = p_workspace and i.visit_id = v.id and i.kind = 'service'), '[]'::jsonb),
    'receipts', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'receipt_no', p.receipt_no, 'method', p.method, 'amount', p.amount, 'credit_amount', p.credit_amount,
        'created_at', p.created_at, 'package', p.package_id is not null,
        'shift_open', (p.method not in ('cash', 'pos')) or exists(select 1 from clinic_reception.shifts s where s.id = p.shift_id and s.status = 'open'),
        'refunded', coalesce((select sum(q.amount) from clinic_reception.requests q where q.workspace_id = p_workspace and q.kind = 'refund' and q.subject_id = p.id and q.status = 'approved'), 0),
        'pending', (select q.kind from clinic_reception.requests q where q.workspace_id = p_workspace and q.subject_id = p.id and q.kind in ('receipt_amount_fix', 'method_fix', 'refund') and q.status = 'pending' limit 1),
        'on_visit', coalesce((select sum(al.amount) from clinic_reception.allocations al join clinic_reception.invoices i on i.id = al.invoice_id where al.payment_id = p.id and i.visit_id = v.id), 0))
        order by p.created_at, p.id)
      from clinic_reception.payments p
      where p.workspace_id = p_workspace and p.patient_id = ap.patient_id
        and (exists(select 1 from clinic_reception.allocations al join clinic_reception.invoices i on i.id = al.invoice_id where al.payment_id = p.id and i.visit_id = v.id)
             or (p.created_at at time zone 'Africa/Cairo')::date = day)), '[]'::jsonb));
end $$;
revoke all on function public.clinic_reception_receipt_fix_context(uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_receipt_fix_context(uuid, uuid) to authenticated;

-- ---------- «حركة الوردية»: the receipt row already shows the corrected amount, so the correction lines are not money OUT ----------
-- In-place anchor patch (exactly once), old body saved for rollback. Same treatment as method_fix.
do $$
declare d text; n int; a constant text := $a$where j.source not in ('method_fix'))$a$;
  b constant text := $b$where j.source not in ('method_fix') and j.source not like 'receipt\_amount\_fix%')$b$;
begin
  if to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') is null then raise exception 'حركات الخزن غير موجودة'; end if;
  d := pg_get_functiondef('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في حركات الخزن موجودة % مرة (md5 %)', n, md5(d); end if;
  insert into clinic_reception.receipt_fix_saved_defs values ('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', d) on conflict (sig) do update set def = excluded.def;
  execute replace(d, a, b);
end $$;


-- ===== test =====
do $t$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; fm_sub uuid; rec2_sub uuid; me uuid; fm uuid; w uuid; pr uuid; svc uuid; person uuid; pat uuid;
  ap uuid; v uuid; canpay boolean; cand record; rec2 uuid; i1 uuid; i2 uuid; i3 uuid; i4 uuid; freg uuid; fsh uuid; rreg uuid; rsh uuid; p record; q uuid; r jsonb; c0 numeric; c1 numeric; cr0 numeric; n int; ref text;
begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into me from public.admins where user_id = mazen;
  select id, user_id into fm, fm_sub from public.admins where role = 'financial_manager' and active and user_id is not null order by created_at limit 1;
  -- another reception user who is NOT a finance reviewer (checked as that user: clinic_finance.allowed('review') = false)
  for cand in select a.user_id, a.id from public.admins a where a.role = 'reception' and a.active and a.user_id is not null and a.id <> me order by a.created_at loop
    perform set_config('request.jwt.claims', json_build_object('sub', cand.user_id, 'role', 'authenticated')::text, true);
    if not clinic_finance.allowed('review') then rec2_sub := cand.user_id; rec2 := cand.id; exit; end if;
  end loop;
  perform set_config('request.jwt.claims', null, true);
  insert into _r(step, ok, detail) values ('live workspace + Mazen + a financial_manager + another reception user', w is not null and me is not null and fm is not null and rec2_sub is not null, null);
  insert into _r(step, ok, detail) select 'the other reception user: workspace capabilities (for the old-kinds question)', true,
    coalesce((select array_to_string(m.capabilities, ',') from clinic_reception.members m where m.workspace_id = w and m.admin_id = rec2), 'not a member')
    || ' / owner=' || coalesce((select (owner_id = rec2)::text from clinic_reception.workspaces where id = w), '?');
  select p0.id into pr from clinic_reception.providers p0 where p0.workspace_id = w and p0.active order by p0.name limit 1;
  select s.id into svc from clinic_reception.services s where s.workspace_id = w and s.active order by s.price limit 1;
  -- rolled-back test patient (archive file linked)
  insert into public.patients(full_name, phone, age, created_by) values ('مريض اختبار تراجع تصحيح', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, me) returning id into person;
  insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by)
    select w, id, coalesce(patient_code, 'RAF-' || left(gen_random_uuid()::text, 8)), full_name, phone, me from public.patients where id = person returning id into pat;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (w, pat, pr, svc, now(), now() + interval '15 minutes', 'arrived', me) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, opened_by) values (w, ap, pat, me) returning id into v;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (w, pat, v, 'service', 600, 'كشف اختبار تراجع') returning id into i1;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (w, pat, v, 'service', 300, 'خدمة اختبار تراجع') returning id into i2;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (w, pat, v, 'service', 200, 'خدمة اختبار تراجع 2') returning id into i3;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (w, pat, v, 'service', 600, 'خدمة اختبار تراجع 3') returning id into i4;
  -- Mazen's drawer: his own «collection» register (shift_assignment_guard needs the assigned register). Reuse his open shift if he has
  -- one; else park his not-yet-reviewed shifts as 'reviewed' INSIDE this rolled-back txn and open a fresh test shift on that register.
  select id into freg from clinic_finance.registers where treasury_kind = 'collection' and assigned_to = me order by created_at limit 1;
  insert into _r(step, ok, detail) values ('Mazen has a collection register', freg is not null, null);
  if freg is null then return; end if;
  select s.id into fsh from clinic_finance.shifts s where s.cashier_id = me and s.status = 'open' and s.ended_at is null and not s.is_main order by s.opened_at desc limit 1;
  select rs.id into rsh from clinic_reception.shifts rs where rs.workspace_id = w and rs.cashier_id = me and rs.status = 'open' and rs.finance_shift_id = fsh limit 1;
  if fsh is null or rsh is null then
    begin
      update clinic_reception.shifts set status = 'reviewed' where workspace_id = w and cashier_id = me and status <> 'reviewed';
      update clinic_finance.shifts set status = 'reviewed' where cashier_id = me and status <> 'reviewed' and not is_main;
      update clinic_finance.shifts set status = 'reviewed' where register_id = freg and status <> 'reviewed' and not is_main;
      insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (freg, me, gen_random_uuid(), 0) returning id into fsh;
      insert into clinic_reception.registers(workspace_id, name, direction) values (w, 'درج اختبار تراجع ' || left(gen_random_uuid()::text, 6), 'both') returning id into rreg;
      insert into clinic_reception.shifts(workspace_id, register_id, cashier_id, status, finance_shift_id) values (w, rreg, me, 'open', fsh) returning id into rsh;
      insert into _r(step, ok, detail) values ('fresh test shift on Mazen''s collection register', true, null);
    exception when others then insert into _r(step, ok, detail) values ('fresh test shift on Mazen''s collection register', false, left(sqlerrm, 200)); return; end;
  else
    insert into _r(step, ok, detail) values ('reusing Mazen''s open shift (rolled back)', true, null);
  end if;
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  c0 := clinic_finance.shift_cash(fsh);
  insert into _r(step, ok, detail) values ('drawer cash before the test', true, c0::text);

  -- ===== Mazen: collect 600 cash, read the context, request 600→360 =====
  execute 'set local role authenticated';
  ref := 'RAF-' || left(gen_random_uuid()::text, 8);
  begin perform public.clinic_reception_command(w, 'collect', jsonb_build_object('patient_id', pat, 'method', 'cash', 'amount', '600', 'reference', ref, 'shift_id', rsh, 'invoice_id', i1), gen_random_uuid());
    insert into _r(step, ok, detail) values ('Mazen collects 600 cash', true, null);
  exception when others then insert into _r(step, ok, detail) values ('Mazen collects 600 cash', false, left(sqlerrm, 200)); end;
  begin r := public.clinic_reception_receipt_fix_context(w, ap);
    insert into _r(step, ok, detail) values ('Mazen: context lists the receipt (600, shift open) + his open shift', jsonb_array_length(r->'receipts') = 1 and (r->'receipts'->0->>'amount')::numeric = 600 and (r->'receipts'->0->>'shift_open')::boolean and r->>'my_shift_id' = rsh::text, left(r::text, 200));
  exception when others then insert into _r(step, ok, detail) values ('Mazen: context', false, left(sqlerrm, 200)); end;
  execute 'reset role';
  select * into p from clinic_reception.payments where workspace_id = w and reference = ref;
  execute 'set local role authenticated';
  begin r := public.clinic_reception_command(w, 'request', jsonb_build_object('kind', 'receipt_amount_fix', 'subject_id', p.id, 'amount', '0', 'amount_to', '360', 'reason', 'تصحيح مبلغ إيصال: المريض دفع 360', 'evidence', coalesce(p.receipt_no, ref), 'remaining', 'due'), gen_random_uuid());
    q := coalesce((r->>'id')::uuid, (r#>>'{}')::uuid);
    insert into _r(step, ok, detail) values ('Mazen requests «تصحيح مبلغ إيصال» 600→360', q is not null, null);
  exception when others then insert into _r(step, ok, detail) values ('Mazen requests «تصحيح مبلغ إيصال»', false, left(sqlerrm, 200)); end;
  begin perform public.clinic_reception_command(w, 'request_review', jsonb_build_object('id', q, 'approve', true, 'note', 'تمام'), gen_random_uuid());
    insert into _r(step, ok, detail) values ('Mazen approving his own → refused', false, 'NOT refused');
  exception when others then insert into _r(step, ok, detail) values ('Mazen approving his own → refused', true, left(sqlerrm, 160)); end;
  execute 'reset role';
  insert into _r(step, ok, detail) select 'nothing changed before approval', p2.amount = 600 and clinic_reception.due(i1) = 0 and clinic_finance.shift_cash(fsh) = c0 + 600, p2.amount || ' / ' || (clinic_finance.shift_cash(fsh) - c0)
    from clinic_reception.payments p2 where p2.id = p.id;

  -- ===== another reception user → refused =====
  perform set_config('request.jwt.claims', json_build_object('sub', rec2_sub, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
  begin perform public.clinic_reception_command(w, 'request_review', jsonb_build_object('id', q, 'approve', true, 'note', 'تمام'), gen_random_uuid());
    insert into _r(step, ok, detail) values ('another reception user approving → refused', false, 'NOT refused');
  exception when others then insert into _r(step, ok, detail) values ('another reception user approving → refused', true, left(sqlerrm, 160)); end;
  execute 'reset role';

  -- ===== the financial manager approves =====
  perform set_config('request.jwt.claims', json_build_object('sub', fm_sub, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
  begin perform public.clinic_reception_command(w, 'request_review', jsonb_build_object('id', q, 'approve', true, 'note', 'راجعت الدرج'), gen_random_uuid());
    insert into _r(step, ok, detail) values ('financial_manager approves', true, null);
  exception when others then insert into _r(step, ok, detail) values ('financial_manager approves', false, left(sqlerrm, 200)); end;
  execute 'reset role';
  insert into _r(step, ok, detail) select 'receipt = 360 (same number), visit owes 240, drawer −240',
      p2.amount = 360 and p2.receipt_no is not distinct from p.receipt_no and clinic_reception.due(i1) = 240 and clinic_finance.shift_cash(fsh) = c0 + 360,
      p2.amount || ' / due ' || clinic_reception.due(i1) || ' / cash Δ ' || (clinic_finance.shift_cash(fsh) - c0) from clinic_reception.payments p2 where p2.id = p.id;
  insert into _r(step, ok, detail) values ('reported as «تصحيح مبلغ إيصال», no refund posted',
      exists(select 1 from clinic_reception.journal where workspace_id = w and source like 'receipt_amount_fix%' and dimensions->>'payment_id' = p.id::text)
      and not exists(select 1 from clinic_reception.journal where workspace_id = w and source = 'refund' and dimensions->>'payment_id' = p.id::text), null);
  select count(*) into n from (select l.entry_id from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.workspace_id = w and j.dimensions->>'payment_id' = p.id::text group by l.entry_id having sum(l.debit - l.credit) <> 0) x;
  insert into _r(step, ok, detail) values ('entries balanced', n = 0, n::text);

  -- ===== 300 written, 360 paid → +60 =====
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
  ref := 'RAF-' || left(gen_random_uuid()::text, 8);
  begin perform public.clinic_reception_command(w, 'collect', jsonb_build_object('patient_id', pat, 'method', 'cash', 'amount', '300', 'reference', ref, 'shift_id', rsh, 'invoice_id', i2), gen_random_uuid());
  exception when others then insert into _r(step, ok, detail) values ('Mazen collects 300', false, left(sqlerrm, 200)); end;
  execute 'reset role'; select * into p from clinic_reception.payments where workspace_id = w and reference = ref; c1 := clinic_finance.shift_cash(fsh);
  execute 'set local role authenticated';
  begin r := public.clinic_reception_command(w, 'request', jsonb_build_object('kind', 'receipt_amount_fix', 'subject_id', p.id, 'amount', '0', 'amount_to', '360', 'reason', 'المريض دفع 360', 'evidence', coalesce(p.receipt_no, ref)), gen_random_uuid());
    q := coalesce((r->>'id')::uuid, (r#>>'{}')::uuid);
  exception when others then insert into _r(step, ok, detail) values ('request 300→360', false, left(sqlerrm, 200)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', fm_sub, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
  begin perform public.clinic_reception_command(w, 'request_review', jsonb_build_object('id', q, 'approve', true, 'note', 'المريض دفع أكتر'), gen_random_uuid());
  exception when others then insert into _r(step, ok, detail) values ('FM approves 300→360', false, left(sqlerrm, 200)); end;
  execute 'reset role';
  insert into _r(step, ok, detail) select '300→360: receipt 360, credit 60, drawer +60', p2.amount = 360 and p2.credit_amount = 60 and clinic_finance.shift_cash(fsh) = c1 + 60,
      p2.amount || ' / ' || p2.credit_amount || ' / ' || (clinic_finance.shift_cash(fsh) - c1) from clinic_reception.payments p2 where p2.id = p.id;

  -- ===== rejected → nothing changes =====
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
  ref := 'RAF-' || left(gen_random_uuid()::text, 8);
  begin perform public.clinic_reception_command(w, 'collect', jsonb_build_object('patient_id', pat, 'method', 'cash', 'amount', '200', 'reference', ref, 'shift_id', rsh, 'invoice_id', i3), gen_random_uuid());
  exception when others then insert into _r(step, ok, detail) values ('Mazen collects 200', false, left(sqlerrm, 200)); end;
  execute 'reset role'; select * into p from clinic_reception.payments where workspace_id = w and reference = ref; c1 := clinic_finance.shift_cash(fsh);
  execute 'set local role authenticated';
  begin r := public.clinic_reception_command(w, 'request', jsonb_build_object('kind', 'receipt_amount_fix', 'subject_id', p.id, 'amount', '0', 'amount_to', '150', 'reason', 'اختبار رفض', 'evidence', coalesce(p.receipt_no, ref)), gen_random_uuid());
    q := coalesce((r->>'id')::uuid, (r#>>'{}')::uuid);
  exception when others then insert into _r(step, ok, detail) values ('request 200→150', false, left(sqlerrm, 200)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', fm_sub, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
  begin perform public.clinic_reception_command(w, 'request_review', jsonb_build_object('id', q, 'approve', false, 'note', 'الدرج مطابق'), gen_random_uuid());
  exception when others then insert into _r(step, ok, detail) values ('FM rejects', false, left(sqlerrm, 200)); end;
  execute 'reset role';
  insert into _r(step, ok, detail) select 'rejected → receipt 200, drawer same', p2.amount = 200 and clinic_finance.shift_cash(fsh) = c1, null from clinic_reception.payments p2 where p2.id = p.id;

  -- ===== «الخدمة بسعر غلط + رجّعتهم كاش»: credit_note 240 + refund_now 240 =====
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
  ref := 'RAF-' || left(gen_random_uuid()::text, 8);
  begin perform public.clinic_reception_command(w, 'collect', jsonb_build_object('patient_id', pat, 'method', 'cash', 'amount', '600', 'reference', ref, 'shift_id', rsh, 'invoice_id', i4, 'confirm_duplicate', true), gen_random_uuid());
  exception when others then insert into _r(step, ok, detail) values ('Mazen collects 600 (2)', false, left(sqlerrm, 200)); end;
  execute 'reset role'; c1 := clinic_finance.shift_cash(fsh); cr0 := greatest(-clinic_reception.balance(w, '2150', 'patient_id', pat::text), 0);
  canpay := clinic_reception.shift_can_pay(rsh);   -- as postgres (the helper is internal; the app reaches it only through SECURITY DEFINER functions)
  insert into _r(step, ok, detail) values ('drawer can pay? (shift_can_pay)', true, canpay::text);
  execute 'set local role authenticated';
  if not canpay then
    begin perform public.clinic_reception_command(w, 'request', jsonb_build_object('kind', 'credit_note', 'subject_id', i4, 'amount', '240', 'reason', 'السعر الصح 360', 'evidence', 'تعاقد اختبار',
          'refund_now', jsonb_build_object('amount', '240', 'shift_id', rsh, 'reference', 'كاش من الدرج')), gen_random_uuid());
      insert into _r(step, ok, detail) values ('«رجّعتهم كاش» on a «استلام فقط» drawer → refused when filed', false, 'NOT refused');
    exception when others then insert into _r(step, ok, detail) values ('«رجّعتهم كاش» on a «استلام فقط» drawer → refused when filed', sqlerrm like '%للاستلام بس%', left(sqlerrm, 160)); end;
    execute 'reset role';
  else
    begin r := public.clinic_reception_command(w, 'request', jsonb_build_object('kind', 'credit_note', 'subject_id', i4, 'amount', '240', 'reason', 'السعر الصح 360', 'evidence', 'تعاقد اختبار',
          'refund_now', jsonb_build_object('amount', '240', 'shift_id', rsh, 'reference', 'كاش من الدرج')), gen_random_uuid());
      q := coalesce((r->>'id')::uuid, (r#>>'{}')::uuid);
      insert into _r(step, ok, detail) values ('credit_note + refund_now filed (paying drawer)', q is not null, null);
    exception when others then insert into _r(step, ok, detail) values ('credit_note + refund_now filed', false, left(sqlerrm, 200)); end;
    execute 'reset role';
    perform set_config('request.jwt.claims', json_build_object('sub', rec2_sub, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
    begin perform public.clinic_reception_command(w, 'request_review', jsonb_build_object('id', q, 'approve', true, 'note', 'تمام'), gen_random_uuid());
      insert into _r(step, ok, detail) values ('reception user approving refund_now → refused', false, 'NOT refused');
    exception when others then insert into _r(step, ok, detail) values ('reception user approving refund_now → refused', true, left(sqlerrm, 160)); end;
    execute 'reset role';
  end if;
  -- (the credit-note approval itself is the existing, unchanged logic — it needs a real completed order, which this dry-run does not create)
end $t$;
-- the rollback body below removes the kind from the check: drop this txn's test requests of that kind first (all rolled back anyway)
delete from clinic_reception.requests where kind = 'receipt_amount_fix' and created_at = now();

-- ===== the rollback body (as in supabase/rollbacks/20261129230000_receipt_amount_fix.rollback.sql) =====
drop function if exists public.clinic_reception_receipt_fix_context(uuid, uuid);
drop function clinic_reception.review_operation(uuid, jsonb, uuid);
alter function clinic_reception.review_operation_before_amount_fix(uuid, jsonb, uuid) rename to review_operation;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;
drop trigger if exists trg_receipt_amount_fix_check on clinic_reception.requests;
drop function if exists clinic_reception.receipt_amount_fix_check();
drop trigger if exists trg_credit_note_refund_check on clinic_reception.requests;
drop function if exists clinic_reception.credit_note_refund_check();
do $$ declare d text; begin
  select def into d from clinic_reception.receipt_fix_saved_defs where sig = 'public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)';
  if d is not null then execute d; end if;
  select def into d from clinic_reception.receipt_fix_saved_defs where sig = 'clinic_finance.cash_line_guard()';
  if d is not null then execute d; end if;
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_reception.requests'::regclass and conname = 'requests_kind_check';
  if position('receipt_amount_fix' in d) > 0 then
    execute 'alter table clinic_reception.requests drop constraint requests_kind_check';
    execute 'alter table clinic_reception.requests add constraint requests_kind_check ' || replace(d, ', ''receipt_amount_fix''::text', '');
  end if;
end $$;
drop table if exists clinic_reception.receipt_fix_saved_defs;
drop function if exists clinic_finance.receipt_fix_ok(uuid, uuid, numeric);
drop function if exists clinic_reception.shift_can_pay(uuid);
insert into _r(step, ok, detail) values ('rollback body restores', to_regprocedure('clinic_reception.review_operation_before_amount_fix(uuid,jsonb,uuid)') is null
  and to_regprocedure('clinic_reception.review_operation(uuid,jsonb,uuid)') is not null and to_regprocedure('public.clinic_reception_receipt_fix_context(uuid,uuid)') is null, null);
select step, ok, detail from _r order by n;
rollback;
