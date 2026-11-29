-- «غلط في الفلوس» inside «إجراءات سريعة» ← «في غلط في زيارة أو حساب مريض» (owner approved the mockup
-- docs/ui-references/mockups/fix-visit-money-options.html @ afcfcba7, 2026-11-29: «موافق على الإجراءات السريعة وغلط الفلوس»).
-- The case: a receipt says 600 but the patient really paid 360 (or the other way round). Before this, the cashier had to file a
-- «استرداد» (money never left) and collect again; the reports then showed a refund that never happened.
--
--  1) New correction kind 'receipt_amount_fix' («تصحيح مبلغ إيصال»), maker-checker like method_fix:
--     * reception (anyone with 'collect') REQUESTS it with the receipt and the amount really paid;
--     * a reviewer APPROVES or REJECTS: clinic_finance.allowed('review') only (financial manager with accounting update / GM /
--       super admin), never the requester — a workspace 'review' capability is not enough for this kind (nor for refund_now);
--     * nothing changes before approval. On approval, ONE posting set, source 'receipt_amount_fix*':
--         lower  : the difference leaves the drawer/account the receipt went to and goes back to what the patient owes —
--                  first from this receipt's unused patient credit (Dr 2150), then by undoing its allocations on the invoices
--                  (Dr 1122, newest first) so the visit shows the rest as still due. Cr the receipt's money account
--                  (cash 1111 on the receipt's shift → the shift's expected cash drops by the difference).
--         higher : Dr the money account, Cr 2150 — the extra becomes the patient's credit (use it with «استخدام رصيد سابق»).
--       The receipt keeps its number; its amount becomes the right one. Reported as «تصحيح مبلغ إيصال», not a refund.
--     * refused when: the receipt is a package payment, has a refund (pending/approved) or another pending fix, its cash/card
--       shift is closed (explain it in the shift review, like method_fix), or the difference is more than the receipt can give back.
--  2) 'credit_note' («الخدمة بسعر غلط») may carry payload.refund_now {amount, shift_id, reference}: when approved, the credit
--     goes to the patient (existing logic) and the cash the cashier already gave back is recorded in the SAME decision as an
--     approved 'refund' from the requester's open drawer (same checks as the existing refund: open shift of the requester,
--     drawer allowed to pay, cash available, never above the patient's credit).
--  3) public.clinic_reception_receipt_fix_context(workspace, appointment): read-only — the visit's receipts, services and the
--     patient's credit, for the screen. Needs the 'collect' right in the workspace.
--  4) clinic_finance.cash_line_guard: narrow exception for the receipt-fix lines only (clinic_finance.receipt_fix_ok), so a lower
--     fix works on a «استلام فقط» collection drawer; clinic_reception.shift_can_pay() = the same rule, used for «رجّعتهم كاش».
-- Rename-wrap of clinic_reception.review_operation (saved as review_operation_before_amount_fix); everything else unchanged.
-- Rollback: supabase/rollbacks/20261129230000_receipt_amount_fix.rollback.sql
begin;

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

notify pgrst, 'reload schema';
commit;
