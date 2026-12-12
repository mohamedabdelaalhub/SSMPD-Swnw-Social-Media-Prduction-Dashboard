-- «تعديل الزيارة» (owner 2026-12-12 «نفّذ», sample «التعديل من مكانه»; task «الزيارة اتسجلت غلط» x3 on visit 498 + الأشعة).
-- The reception opens a FINISHED visit, changes only the doctor who did a service (e.g. the X-ray was saved on the wrong doctor), writes
-- the reason, and ONE approval request reaches the financial reviewer with «قبل / بعد». Nothing changes before the approval.
-- Before this, the only way was «الزيارة اتسجلت غلط» = one «إلغاء خدمة» request per service (visit 498 → 3 requests, all services cancelled).
--   * new request kind 'visit_edit' (clinic_reception.requests), a money kind: only the financial manager / management decides it
--     (clinic_reception.money_request_kind + clinic_finance.allowed('review')), maker ≠ checker, a decision note.
--   * public.clinic_reception_visit_edit_request(workspace, appointment, changes [{order_id, provider_id}], reason, token) — 'collect'
--     right (the same as «الزيارة اتسجلت غلط»). Executed services of a closed visit only; the new doctor must be able to do the service
--     (one approved finance contract for it, or a unit with no fee). No amounts in the request (the reception does not see doctor fees).
--   * public.clinic_reception_visit_edit_preview(workspace, request) — reviewer only: «قبل / بعد» per service with the fee move.
--   * on approval, per service (clinic_reception.review_operation wrapped; previous body kept as review_operation_before_visit_edit):
--       moved  = what the OLD doctor earned on that invoice (2120, payouts / offsets excluded) — same rule as fee_reroute (20261205360000)
--       paid   = the part of it already in a doctor payout (pending / approved) → Dr 1194 / Cr 5111 (a debt on the old doctor)
--       moved − paid → Dr 2120 / Cr 5111 (old doctor);   new fee → Dr 5111 / Cr 2120 (new doctor)
--       new fee = moved × new rate ÷ old rate (same material rule), or, when the old doctor earned nothing (a unit, 0%), the execution
--       formula on the service's own value (net − platform share − referral share). A different material-cost rule is refused (accounts).
--       The new doctor's reception agreement is made exactly as «تنفيذ» makes it (clinic_reception.sync_doctor_contract).
--       orders.provider_id / agreement_id / doctor_fee follow; one clinic_reception.visit_edit_lines row + audit per service.
--     The service, its price, the invoice and the patient's payments are NOT touched.
--   * the decision notice to the employee says «تعديل زيارة» (clinic_reception.request_decision_notify, two words patched).
-- Rollback: supabase/rollbacks/20261212300000_reception_visit_edit.rollback.sql (posted entries stay as normal journal entries).
-- Live dry run: tests/reception-visit-edit-live-rollback.sql
begin;

do $$ begin
  if to_regprocedure('clinic_reception.review_operation_before_visit_edit(uuid,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.review_operation(uuid,jsonb,uuid)') is null then raise exception 'review_operation غير موجودة'; end if;
  if to_regprocedure('clinic_reception.money_request_kind(text)') is null then raise exception 'طبّق 20261129240000 الأول'; end if;
  if to_regprocedure('clinic_reception.sync_doctor_contract(uuid,uuid,uuid)') is null then raise exception 'sync_doctor_contract غير موجودة'; end if;
  if to_regprocedure('clinic_reception.fee_rate(uuid,uuid,numeric)') is null then raise exception 'fee_rate غير موجودة'; end if;
  if to_regprocedure('clinic_reception.platform_cut(uuid,numeric)') is null or to_regprocedure('clinic_reception.referral_cut(uuid)') is null then
    raise exception 'platform_cut / referral_cut غير موجودين'; end if;
  if to_regprocedure('clinic_finance.doctor_contract_for_service(text,text,text,text,date)') is null then raise exception 'doctor_contract_for_service غير موجودة'; end if;
end $$;

-- ---------------------------------------------------------------- the kind
do $$ declare d text; nd text; begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_reception.requests'::regclass and conname = 'requests_kind_check';
  if d is null or position('''service_void''::text' in d) = 0 then raise exception 'requests_kind_check غير متوقع: %', d; end if;
  if position('visit_edit' in d) = 0 then
    nd := replace(d, '''service_void''::text', '''service_void''::text, ''visit_edit''::text');
    execute 'alter table clinic_reception.requests drop constraint requests_kind_check';
    execute 'alter table clinic_reception.requests add constraint requests_kind_check ' || nd;
  end if;
end $$;

create or replace function clinic_reception.money_request_kind(p_kind text) returns boolean language sql immutable set search_path = pg_catalog as $$
  select p_kind in ('refund', 'service_void', 'method_fix', 'credit_note', 'package_cancel', 'receipt_amount_fix',
                    'doctor_payout', 'supplier_payout', 'expense', 'fund',
                    'claim_correction', 'claim_submit', 'claim_contractual', 'claim_loss', 'claim_payment', 'visit_edit')
$$;
revoke all on function clinic_reception.money_request_kind(text) from public, anon, authenticated;

-- ---------------------------------------------------------------- what an approval did, per service
create table if not exists clinic_reception.visit_edit_lines(  -- kept by the rollback once used
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references clinic_reception.requests(id),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  order_id uuid not null references clinic_reception.orders(id),
  invoice_id uuid,
  from_provider uuid not null references clinic_reception.providers(id),
  to_provider uuid not null references clinic_reception.providers(id),
  from_rate numeric, to_rate numeric,
  moved numeric not null default 0, paid_part numeric not null default 0, new_fee numeric not null default 0,
  actor_id uuid, created_at timestamptz not null default now(),
  unique (request_id, order_id));
alter table clinic_reception.visit_edit_lines enable row level security;
revoke all on clinic_reception.visit_edit_lines from public, anon, authenticated;

-- ---------------------------------------------------------------- the quote (one service, one new doctor) — no change is kept
create function clinic_reception.visit_edit_quote(p_order uuid, p_provider uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; pa clinic_reception.providers%rowtype; pb clinic_reception.providers%rowtype; inv uuid; dep text;
  ag clinic_reception.doctor_agreements%rowtype; c clinic_finance.doctor_contracts%rowtype; n int;
  rate_old numeric := 0; rate_new numeric := 0; deduct_old boolean := false; deduct_new boolean := false;
  moved numeric := 0; paid numeric := 0; fee_b numeric := 0; net numeric; extra numeric;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found then return jsonb_build_object('error', 'الخدمة غير موجودة'); end if;
  select * into pa from clinic_reception.providers where id = o.provider_id;
  select * into pb from clinic_reception.providers where id = p_provider and workspace_id = o.workspace_id;
  if pb.id is null or not coalesce(pb.active, true) then return jsonb_build_object('error', 'اختار الدكتور من القايمة'); end if;
  if pb.id = pa.id then return jsonb_build_object('error', 'نفس الدكتور — مفيش تغيير'); end if;
  if o.status <> 'completed' then return jsonb_build_object('error', 'الخدمة دي لسه ما اتنفذتش أو اتلغت'); end if;
  if nullif(to_jsonb(o)->>'performed_by', '') is not null then
    return jsonb_build_object('error', 'الخدمة دي منفذها ممرض/ة — غيّره من «المنفّذ» في الزيارة'); end if;
  select i.id into inv from clinic_reception.invoices i where i.order_id = o.id order by i.created_at limit 1;
  if inv is null then return jsonb_build_object('error', 'الخدمة مالهاش فاتورة'); end if;
  if exists (select 1 from clinic_reception.requests q where q.workspace_id = o.workspace_id and q.subject_id = inv and q.status = 'pending'
              and q.kind in ('service_void', 'credit_note')) then
    return jsonb_build_object('error', 'على الخدمة دي طلب تاني مستني الموافقة'); end if;
  select s.department into dep from clinic_reception.services s where s.workspace_id = o.workspace_id and s.code = o.snapshot->>'code' limit 1;
  -- the OLD doctor: the rate the execution used
  select * into ag from clinic_reception.doctor_agreements where id = o.agreement_id;
  if found then rate_old := coalesce(clinic_reception.fee_rate(o.id, ag.finance_contract_id, ag.rate), 0); deduct_old := coalesce(ag.deduct_material_cost, false); end if;
  -- the NEW doctor: the contract «تنفيذ» would take (a unit with no doctor_key = no fee)
  if nullif(btrim(coalesce(pb.doctor_key, '')), '') is not null then
    select count(*) into n from clinic_finance.doctor_contract_for_service(pb.doctor_key, o.snapshot->>'code', null, dep, clinic_reception.today());
    if n <> 1 then return jsonb_build_object('error', 'د. ' || pb.name || ' مالوش عقد واحد معتمد على الخدمة دي في الحسابات'); end if;
    select * into c from clinic_finance.doctor_contract_for_service(pb.doctor_key, o.snapshot->>'code', null, dep, clinic_reception.today()) limit 1;
    if c.basis <> 'performed' or c.base_scope <> 'service' or c.deduction not in ('none', 'cost') then
      return jsonb_build_object('error', 'عقد د. ' || pb.name || ' مش بيستحق عند تنفيذ الخدمة — الحسابات تراجعه'); end if;
    deduct_new := c.deduction = 'cost';
    -- fee_rate reads the order's doctor («مريض الدكتور نفسه»): ask it with the new doctor on the order, then undo
    begin
      update clinic_reception.orders set provider_id = pb.id where id = o.id;
      rate_new := coalesce(clinic_reception.fee_rate(o.id, c.id, c.rate), 0);
      raise exception using errcode = 'VE001';
    exception when sqlstate 'VE001' then null;
    end;
  end if;
  -- what the old doctor earned on this invoice, and the part already in a payout
  select coalesce(sum(l.credit - l.debit), 0) into moved from clinic_reception.journal j
    join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
   where j.workspace_id = o.workspace_id and j.dimensions->>'provider_id' = pa.id::text and j.dimensions->>'invoice_id' = inv::text
     and j.source not in ('doctor_payout', 'doctor_receivable_offset');
  moved := greatest(moved, 0);
  if nullif(btrim(coalesce(pa.doctor_key, '')), '') is not null and moved > 0 then
    select least(moved, coalesce(sum(x.fee), 0)) into paid from clinic_finance.desk_payout_rx x join clinic_finance.doctor_payouts p on p.id = x.payout_id
     where x.rx_invoice_id = inv and x.doctor_key = pa.doctor_key and p.status in ('pending', 'approved');
  end if;
  paid := coalesce(paid, 0);
  if rate_new = 0 then fee_b := 0;
  elsif rate_old > 0 and deduct_old = deduct_new then fee_b := round(moved * rate_new / rate_old, 2);
  elsif moved = 0 and rate_old = 0 and not deduct_new then
    if exists (select 1 from clinic_reception.requests q where q.workspace_id = o.workspace_id and q.subject_id = inv and q.status = 'approved' and q.kind = 'credit_note') then
      return jsonb_build_object('error', 'على الفاتورة دي مرتجع — الحسابات تعدّل الأتعاب من «في غلطة»'); end if;
    select coalesce(sum(l.debit), 0) into extra from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '1122'
     where j.workspace_id = o.workspace_id and j.source = 'extra_material' and j.source_id = o.id;
    net := coalesce(o.net_revenue, 0) - extra;
    fee_b := round(greatest(0, net - clinic_reception.platform_cut(o.id, net) - clinic_reception.referral_cut(o.id)) * rate_new / 100, 2);
  else
    return jsonb_build_object('error', 'عقد د. ' || pb.name || ' بيحسب تكلفة المستلزمات بطريقة مختلفة عن القديم — الحسابات تعدّل الأتعاب من «في غلطة»');
  end if;
  return jsonb_build_object('order_id', o.id, 'invoice_id', inv, 'service', o.snapshot->>'name',
    'from_provider', pa.id, 'from_name', pa.name, 'to_provider', pb.id, 'to_name', pb.name,
    'from_rate', rate_old, 'to_rate', rate_new, 'moved', moved, 'paid', paid, 'new_fee', fee_b);
end $$;
revoke all on function clinic_reception.visit_edit_quote(uuid, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- the request (reception)
create function public.clinic_reception_visit_edit_request(p_workspace uuid, p_appointment uuid, p_changes jsonb, p_reason text, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; a clinic_reception.appointments%rowtype; v clinic_reception.visits%rowtype; ch jsonb; oid_ uuid; pid uuid; qt jsonb; lines jsonb := '[]'::jsonb;
  seen uuid[] := array[]::uuid[]; why text := btrim(coalesce(p_reason, '')); r uuid; svc text;
begin
  me := clinic_reception.access(p_workspace, 'collect');
  if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
  if length(why) < 5 then raise exception 'اكتب السبب (مثلاً: اللي عمل الأشعة د. فلان مش د. فلان)'; end if;
  select * into a from clinic_reception.appointments where id = p_appointment and workspace_id = p_workspace for update;
  if not found then raise exception 'الحجز غير موجود'; end if;
  select * into v from clinic_reception.visits where appointment_id = a.id for update;
  if not found then raise exception 'الحجز ده ما اتفتحلوش زيارة'; end if;
  select q.id into r from clinic_reception.requests q where q.workspace_id = p_workspace and q.kind = 'visit_edit' and q.payload->>'token' = p_token::text;
  if r is not null then return jsonb_build_object('id', r, 'visit_id', v.id, 'replayed', true); end if;
  if exists (select 1 from clinic_reception.requests q where q.workspace_id = p_workspace and q.kind = 'visit_edit' and q.status = 'pending' and q.payload->>'visit_id' = v.id::text) then
    raise exception 'فيه طلب تعديل للزيارة دي مستني الموافقة — استنى القرار الأول'; end if;
  if exists (select 1 from clinic_reception.requests q where q.workspace_id = p_workspace and q.kind = 'service_void' and q.status = 'pending' and q.payload->>'visit_id' = v.id::text) then
    raise exception 'فيه طلب «الزيارة اتسجلت غلط» مستني الموافقة على الزيارة دي — اطلب من المدير المالي يرفضه الأول'; end if;
  if exists (select 1 from clinic_reception.source_fixes f where f.visit_id = v.id and f.status = 'pending') then
    raise exception 'فيه تصحيح مصدر مستني الموافقة على الزيارة دي — استنى القرار الأول'; end if;
  if exists (select 1 from clinic_reception.orders o where o.visit_id = v.id and o.status = 'ordered') then
    raise exception 'فيه خدمة في الزيارة لسه ما اتنفذتش — خلّص الزيارة الأول'; end if;
  if jsonb_typeof(p_changes) is distinct from 'array' or jsonb_array_length(p_changes) = 0 then raise exception 'غيّر دكتور خدمة واحدة على الأقل'; end if;
  if jsonb_array_length(p_changes) > 20 then raise exception 'خدمات كتير في طلب واحد'; end if;
  for ch in select * from jsonb_array_elements(p_changes) loop
    begin oid_ := (ch->>'order_id')::uuid; pid := (ch->>'provider_id')::uuid;
    exception when others then raise exception 'اختار الخدمة والدكتور من القايمة'; end;
    if oid_ is null or pid is null then raise exception 'اختار الخدمة والدكتور من القايمة'; end if;
    if oid_ = any(seen) then raise exception 'الخدمة متكررة في الطلب'; end if;
    seen := seen || oid_;
    select o.snapshot->>'name' into svc from clinic_reception.orders o where o.id = oid_ and o.visit_id = v.id and o.workspace_id = p_workspace;
    if not found then raise exception 'الخدمة دي مش في الزيارة دي'; end if;
    qt := clinic_reception.visit_edit_quote(oid_, pid);
    if qt ? 'error' then raise exception '«%»: %', coalesce(svc, 'الخدمة'), qt->>'error'; end if;
    -- names only: the request row is visible to the employee, doctor fees are not
    lines := lines || jsonb_build_array(jsonb_build_object('order_id', oid_, 'service', qt->>'service',
      'from_provider', qt->>'from_provider', 'from_name', qt->>'from_name', 'to_provider', qt->>'to_provider', 'to_name', qt->>'to_name'));
  end loop;
  insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
  values (p_workspace, 'visit_edit', v.id, 0,
          jsonb_build_object('kind', 'visit_edit', 'visit_id', v.id, 'appointment_id', a.id, 'changes', lines, 'token', p_token),
          why, 'تعديل الزيارة — تغيير الدكتور اللي عمل الخدمة', me) returning id into r;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  values (p_workspace, me, 'visit_edit_requested', v.id, jsonb_build_object('request', r, 'appointment_id', a.id, 'changes', lines, 'reason', why));
  return jsonb_build_object('id', r, 'visit_id', v.id, 'replayed', false);
end $$;
revoke all on function public.clinic_reception_visit_edit_request(uuid, uuid, jsonb, text, uuid) from public, anon;
grant execute on function public.clinic_reception_visit_edit_request(uuid, uuid, jsonb, text, uuid) to authenticated;

-- ---------------------------------------------------------------- «قبل / بعد» for the reviewer
create function public.clinic_reception_visit_edit_preview(p_workspace uuid, p_request uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare q clinic_reception.requests%rowtype; ch jsonb; out jsonb := '[]'::jsonb; qt jsonb;
begin
  if not clinic_finance.allowed('review') then raise exception 'التفاصيل دي للمدير المالي أو الإدارة بس' using errcode = '42501'; end if;
  select * into q from clinic_reception.requests where id = p_request and workspace_id = p_workspace;
  if not found or q.kind <> 'visit_edit' then raise exception 'الطلب غير موجود'; end if;
  if q.status = 'approved' then
    select coalesce(jsonb_agg(jsonb_build_object('order_id', l.order_id, 'service', o.snapshot->>'name', 'from_name', pa.name, 'to_name', pb.name,
             'moved', l.moved, 'paid', l.paid_part, 'new_fee', l.new_fee) order by l.created_at), '[]'::jsonb) into out
      from clinic_reception.visit_edit_lines l join clinic_reception.orders o on o.id = l.order_id
      join clinic_reception.providers pa on pa.id = l.from_provider join clinic_reception.providers pb on pb.id = l.to_provider
     where l.request_id = q.id;
  else
    for ch in select * from jsonb_array_elements(coalesce(q.payload->'changes', '[]'::jsonb)) loop
      if q.status = 'pending' then qt := clinic_reception.visit_edit_quote((ch->>'order_id')::uuid, (ch->>'to_provider')::uuid); else qt := '{}'::jsonb; end if;
      out := out || jsonb_build_array(ch || coalesce(qt, '{}'::jsonb) || jsonb_build_object('service', ch->>'service', 'from_name', ch->>'from_name', 'to_name', ch->>'to_name'));
    end loop;
  end if;
  return jsonb_build_object('id', q.id, 'status', q.status, 'reason', q.reason, 'lines', out);
end $$;
revoke all on function public.clinic_reception_visit_edit_preview(uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_visit_edit_preview(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------- the decision
alter function clinic_reception.review_operation(uuid, jsonb, uuid) rename to review_operation_before_visit_edit;
revoke all on function clinic_reception.review_operation_before_visit_edit(uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.review_operation(p_workspace uuid, p_payload jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare q clinic_reception.requests%rowtype; ok boolean; note text; ch jsonb; qt jsonb; o clinic_reception.orders%rowtype; ag clinic_reception.doctor_agreements%rowtype;
  lid uuid; dims jsonb; unpaid numeric; done jsonb := '[]'::jsonb; nb uuid;
begin
  select * into q from clinic_reception.requests where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace for update;
  if not found or q.kind <> 'visit_edit' then return clinic_reception.review_operation_before_visit_edit(p_workspace, p_payload, p_me); end if;
  if not clinic_finance.allowed('review') then raise exception 'القرار ده للمدير المالي أو الإدارة بس' using errcode = '42501'; end if;
  ok := (p_payload->>'approve')::boolean; note := btrim(coalesce(p_payload->>'note', ''));
  if q.created_by = p_me or q.status <> 'pending' or ok is null or length(note) < 3 then
    raise exception 'الطلب يحتاج مراجعًا آخر غير اللي قدّمه، وسبب القرار'; end if;
  if not ok then
    update clinic_reception.requests set status = 'rejected', reviewed_by = p_me, review_note = note where id = q.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, p_me, 'visit_edit_rejected', (q.payload->>'visit_id')::uuid, jsonb_build_object('request', q.id, 'note', note));
    return jsonb_build_object('id', q.id, 'status', 'rejected');
  end if;
  for ch in select * from jsonb_array_elements(coalesce(q.payload->'changes', '[]'::jsonb)) loop
    nb := (ch->>'to_provider')::uuid;
    select * into o from clinic_reception.orders where id = (ch->>'order_id')::uuid and workspace_id = p_workspace for update;
    if not found or o.provider_id::text is distinct from ch->>'from_provider' then
      raise exception '«%» اتغيّر دكتورها بعد الطلب — ارفض الطلب وخلّي الاستقبال يبعت تعديل جديد', ch->>'service'; end if;
    qt := clinic_reception.visit_edit_quote(o.id, nb);
    if qt ? 'error' then raise exception '«%»: %', ch->>'service', qt->>'error'; end if;
    -- the new doctor's reception agreement, exactly as «تنفيذ» makes it
    perform clinic_reception.sync_doctor_contract(p_workspace, o.id, nb);
    select * into ag from clinic_reception.doctor_agreements g where g.workspace_id = p_workspace and g.provider_id = nb and g.service_code = o.snapshot->>'code'
       and g.status = 'active' and clinic_reception.today() between g.valid_from and g.valid_to order by g.valid_from desc limit 1;
    if not found then raise exception '«%»: الدكتور الجديد مالوش اتفاق نشط على الخدمة دي', ch->>'service'; end if;
    lid := gen_random_uuid();
    select j.dimensions into dims from clinic_reception.journal j where j.workspace_id = p_workspace and j.source = 'doctor_fee' and j.source_id = o.id;
    dims := (coalesce(dims, jsonb_build_object('order_id', o.id, 'visit_id', o.visit_id, 'department', o.snapshot->>'department')) - 'provider_id')
            || jsonb_build_object('invoice_id', qt->>'invoice_id', 'order_id', o.id, 'visit_edit_id', lid);
    unpaid := (qt->>'moved')::numeric - (qt->>'paid')::numeric;
    if unpaid > 0 then perform clinic_reception.post(p_workspace, 'visit_edit_fee_out', lid, 'تعديل زيارة: أتعاب الخدمة اتشالت من الدكتور اللي كانت متسجلة عليه',
      '2120', '5111', unpaid, dims || jsonb_build_object('provider_id', o.provider_id)); end if;
    if (qt->>'paid')::numeric > 0 then perform clinic_reception.post(p_workspace, 'visit_edit_fee_paid', lid, 'تعديل زيارة: أتعاب اتصرفت قبل التعديل — مبلغ على الدكتور',
      '1194', '5111', (qt->>'paid')::numeric, dims || jsonb_build_object('provider_id', o.provider_id)); end if;
    if (qt->>'new_fee')::numeric > 0 then perform clinic_reception.post(p_workspace, 'visit_edit_fee_in', lid, 'تعديل زيارة: أتعاب الخدمة للدكتور اللي عملها',
      '5111', '2120', (qt->>'new_fee')::numeric, dims || jsonb_build_object('provider_id', nb)); end if;
    update clinic_reception.orders set provider_id = nb, agreement_id = ag.id, doctor_fee = (qt->>'new_fee')::numeric where id = o.id;
    insert into clinic_reception.visit_edit_lines(id, request_id, workspace_id, order_id, invoice_id, from_provider, to_provider, from_rate, to_rate, moved, paid_part, new_fee, actor_id)
    values (lid, q.id, p_workspace, o.id, (qt->>'invoice_id')::uuid, o.provider_id, nb, (qt->>'from_rate')::numeric, (qt->>'to_rate')::numeric,
            (qt->>'moved')::numeric, (qt->>'paid')::numeric, (qt->>'new_fee')::numeric, p_me);
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, p_me, 'visit_edit_line', o.id, jsonb_build_object('request', q.id, 'from', o.provider_id, 'to', nb, 'moved', qt->'moved', 'paid_part', qt->'paid', 'new_fee', qt->'new_fee'));
    done := done || jsonb_build_array(qt);
  end loop;
  update clinic_reception.requests set status = 'approved', reviewed_by = p_me, review_note = note where id = q.id;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  values (p_workspace, p_me, 'visit_edit_approved', (q.payload->>'visit_id')::uuid, jsonb_build_object('request', q.id, 'note', note));
  return jsonb_build_object('id', q.id, 'status', 'approved', 'lines', done);
end $$;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- the decision notice: «تعديل زيارة», no «0.00 ج»
do $$ declare d text; n1 int; n2 int;
  a1 constant text := $a$when x = 'service_void' then 'إلغاء خدمة اتدخلت بالغلط'$a$;
  a2 constant text := $a$x not in ('service_void')$a$;
begin
  if to_regprocedure('clinic_reception.request_decision_notify()') is null then return; end if;
  d := pg_get_functiondef('clinic_reception.request_decision_notify()'::regprocedure);
  n1 := (length(d) - length(replace(d, a1, ''))) / length(a1); n2 := (length(d) - length(replace(d, a2, ''))) / length(a2);
  if n1 <> 1 or n2 <> 1 then raise notice 'request_decision_notify: label not patched (% / %)', n1, n2; return; end if;
  d := replace(d, a1, $b$when x = 'visit_edit' then 'تعديل زيارة' when x = 'service_void' then 'إلغاء خدمة اتدخلت بالغلط'$b$);
  d := replace(d, a2, $b$x not in ('service_void', 'visit_edit')$b$);
  execute d;
end $$;

notify pgrst, 'reload schema';
commit;
