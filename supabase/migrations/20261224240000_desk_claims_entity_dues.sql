-- Desk claims in the entity's dues (owner's order 10, 2026-12-24; phase 3 of docs/RCM-PHASE0-ARCHITECTURE.md).
-- A claim born at the desk (clinic_reception.claims, written at «نفّذ» or when an approval arrives after the service) becomes, by itself, ONE
-- row in clinic_finance.insurance_claims (desk_claim_id). It is a LINK: the money is already on 1121 since «نفّذ» (reception_payer_ar), so no
-- journal entry is written, no finance invoice is created and no revenue is recognised again.
--   * Collection and settlement of a linked claim: the finance path only (entity_claim_collect / entity_claim_adjust / the batches). What
--     happens there is copied back to clinic_reception.claims (paid, contractual, allowance, status), so the desk and the reports agree;
--     an approved contractual cut also lowers the doctor's desk fee, exactly as the desk request did.
--   * The desk's own claim requests (claim_payment, claim_contractual, claim_loss, claim_submit, claim_correction) are refused for a linked claim.
--   * entity_service_bill is refused for a visit whose services were performed at the desk (its revenue is already posted).
--   * A void at the desk cancels the finance claim; a claim that is inside a live batch, or has a request waiting, cannot be voided at the desk.
--   * Not linked: practice spaces, settled claims, a claim that already carries an allowance and one with a desk request waiting (they stay on
--     the desk path, one path still; the second is linked with the next claim after its request is decided).
-- Rollback: supabase/rollbacks/20261224240000_desk_claims_entity_dues.rollback.sql — live dry-run: tests/desk-claims-entity-dues-live-rollback.sql
begin;
set local lock_timeout = '5s';
-- >>> body >>>
do $$
declare f text;
begin
  if to_regclass('clinic_finance.desk_claims_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach f in array array['public.entity_claims_workspace(uuid,date,date,text)', 'public.entity_claim_document(text,uuid)', 'public.entity_service_bill(jsonb,uuid)',
      'public.entity_billing_context(uuid)', 'public.entity_claim_batch_command(text,jsonb,uuid)', 'public.entity_claim_collect(uuid,numeric,text,text,uuid,uuid)',
      'public.entity_claim_adjust(text,jsonb,uuid)', 'clinic_finance.claim_due(uuid)', 'clinic_finance.branch_scope_claims(jsonb,uuid[])',
      'public.insurance_claims_workspace(uuid)', 'clinic_reception.void_direct_ok(uuid,uuid)', 'clinic_reception.doctor_reduction(uuid,numeric,numeric)',
      'clinic_reception.account(text)', 'clinic_finance.in_branches(uuid,uuid[])'] loop
    if to_regprocedure(f) is null then raise exception 'ناقص: % — طبّق الملفات الأقدم الأول', f; end if;
  end loop;
  if clinic_reception.account('1123') <> '1121' then raise exception 'حصة الجهة في الاستقبال مش بتترحّل على 1121 — راجع الأول'; end if;
end $$;

create table clinic_finance.desk_claims_saved_defs (sig text primary key, def text not null, new_def text not null);
alter table clinic_finance.desk_claims_saved_defs enable row level security;
revoke all on clinic_finance.desk_claims_saved_defs from public, anon, authenticated;

alter table clinic_finance.insurance_claims add column desk_claim_id uuid references clinic_reception.claims(id);
create unique index insurance_claims_desk_claim on clinic_finance.insurance_claims(desk_claim_id) where desk_claim_id is not null;
alter table clinic_finance.insurance_claims alter column invoice_id drop not null;
alter table clinic_finance.insurance_claims add constraint insurance_claims_one_source check ((invoice_id is null) <> (desk_claim_id is null));
alter table clinic_finance.entity_claim_batch_lines alter column invoice_id drop not null;

create function clinic_finance.desk_claim_branch(p_desk uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select w.branch_id from clinic_reception.claims c join clinic_reception.workspaces w on w.id = c.workspace_id where c.id = p_desk $$;
revoke all on function clinic_finance.desk_claim_branch(uuid) from public, anon, authenticated;

-- the visit (public.patient_visits) has a service performed at the desk
create function clinic_reception.visit_performed_at_desk(p_visit uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.visits v join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live'
                   join clinic_reception.orders o on o.visit_id = v.id and o.status = 'completed' where v.archive_visit_id = p_visit) $$;
revoke all on function clinic_reception.visit_performed_at_desk(uuid) from public, anon, authenticated;

-- the claim's document, in the same shape as entity_service_invoices.snapshot (list, batch statement, Excel and print read that shape)
create function clinic_finance.desk_claim_doc(p_desk uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.claims%rowtype; i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype; ent record; pt record; sv record; pr record;
  k uuid; t clinic_finance.entity_billing_terms%rowtype; member text; mat numeric; net numeric; gross numeric; total numeric; lines jsonb; pays jsonb; cov numeric;
begin
  select * into c from clinic_reception.claims where id = p_desk; if not found then return null; end if;
  select * into i from clinic_reception.invoices where id = c.invoice_id;
  select * into o from clinic_reception.orders where id = i.order_id;
  select e.contracting_entity_id eid, coalesce(x.name, e.name) ename into ent from clinic_reception.entities e
    left join public.contracting_entities x on x.id = e.contracting_entity_id where e.id = c.entity_id;
  select p.name, p.file_no, p.patient_id into pt from clinic_reception.patients p where p.id = i.patient_id;
  select s.name, s.department, s.price, s.pricing_service_id into sv from clinic_reception.services s where s.id = o.service_id;
  select p.name, p.department into pr from clinic_reception.providers p where p.id = o.provider_id;
  k := clinic_finance.try_uuid(case when coalesce((c.snapshot->>'after_service')::boolean, false) then c.snapshot->>'contract_id' else c.snapshot->>'external_contract_id' end);
  select x.id into k from public.contracting_entity_contracts x where x.id = k;
  select * into t from clinic_finance.entity_billing_terms where contract_id = k;
  select l.member_reference into member from public.contract_patient_links l where l.contract_id = k and l.patient_id = pt.patient_id limit 1;
  select coalesce(sum(-m.quantity * m.sale_price), 0) into mat from clinic_reception.movements m where m.workspace_id = i.workspace_id and m.source_id = o.id and m.kind = 'sale';
  if coalesce((c.snapshot->>'after_service')::boolean, false) then
    net := round((c.snapshot->>'price')::numeric * coalesce((c.snapshot->>'quantity')::numeric, 1), 2); mat := 0; gross := greatest(i.amount, net);
  else
    mat := round(mat, 2); net := i.amount - mat;
    gross := case when o.entitlement_id is null then greatest(net, round(coalesce((o.snapshot->>'price')::numeric, sv.price, 0) * o.quantity, 2)) else net end;
  end if;
  total := net + mat; cov := (c.snapshot->>'coverage')::numeric;
  lines := jsonb_build_array(jsonb_build_object('kind', 'service', 'name', coalesce(o.snapshot->>'name', sv.name, i.description), 'category', sv.department,
    'quantity', o.quantity, 'unit', 'خدمة', 'gross', gross, 'discount', gross - net, 'net', net, 'copay_type', 'percentage', 'copay_value', 100 - cov,
    'patient', net - c.amount, 'entity', c.amount));
  if mat > 0 then lines := lines || jsonb_build_array(jsonb_build_object('kind', 'supply', 'name', 'مستلزمات إضافية', 'quantity', 1, 'unit', 'مجموعة',
    'gross', mat, 'discount', 0, 'net', mat, 'patient', mat, 'entity', 0)); end if;
  select coalesce(jsonb_agg(jsonb_build_object('receipt_no', x.r, 'method', x.m, 'reference', x.f, 'amount', x.a) order by x.at), '[]'::jsonb) into pays from (
    select to_jsonb(p)->>'receipt_no' r, p.method m, p.reference f, sum(a.amount) a, min(a.created_at) at
      from clinic_reception.allocations a join clinic_reception.payments p on p.id = a.payment_id where a.invoice_id = i.id and a.source = 'payment' group by p.id) x;
  return jsonb_build_object('desk_claim', true, 'desk_claim_id', c.id, 'invoice_id', i.id, 'reference', 'RX-' || i.invoice_no, 'patient_id', pt.patient_id,
    'patient_name', pt.name, 'medical_record_no', pt.file_no, 'member_reference', coalesce(nullif(btrim(coalesce(member, '')), ''), nullif(c.snapshot->>'coupon', '')),
    'doctor_name', pr.name, 'specialty', pr.department, 'service_id', sv.pricing_service_id, 'service_name', coalesce(o.snapshot->>'name', sv.name, i.description),
    'service_category', sv.department, 'entity_service_name', c.snapshot->>'entity_service_name', 'entity_service_code', c.snapshot->>'entity_service_code',
    'service_date', (i.created_at at time zone 'Africa/Cairo')::date, 'contract_id', k, 'entity_id', ent.eid, 'entity_name', ent.ename,
    'authorization_ref', c.authorization_ref, 'invoice_note', t.invoice_note, 'requirements', t.requirements, 'settlement_days', coalesce(t.settlement_days, 30),
    'account_code', clinic_reception.account('1123'), 'currency', 'EGP', 'lines', lines, 'total', total, 'patient_total', total - c.amount, 'entity_total', c.amount,
    'service_net', net, 'payments', pays);
end $$;
revoke all on function clinic_finance.desk_claim_doc(uuid) from public, anon, authenticated;

-- one desk claim → one finance claim. No entry. Idempotent. null = nothing to link.
create function clinic_finance.desk_claim_link(p_desk uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.claims%rowtype; i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype; q jsonb; open numeric; who uuid; ref text; svc uuid; v uuid;
begin
  select x.* into c from clinic_reception.claims x join clinic_reception.workspaces w on w.id = x.workspace_id and w.mode = 'live' where x.id = p_desk;
  if not found then return null; end if;
  select id into v from clinic_finance.insurance_claims where desk_claim_id = c.id; if found then return v; end if;
  open := c.amount - c.paid - c.contractual;
  if open <= 0 or c.allowance <> 0 then return null; end if;
  -- a desk request on it is waiting: it stays on the desk path until that is decided (then the next claim links it)
  if exists (select 1 from clinic_reception.requests r where r.subject_id = c.id and r.kind like 'claim\_%' and r.status = 'pending') then return null; end if;
  select * into i from clinic_reception.invoices where id = c.invoice_id; select * into o from clinic_reception.orders where id = i.order_id;
  who := coalesce(public.my_admin_id(), o.executed_by, o.created_by); q := clinic_finance.desk_claim_doc(c.id);
  ref := q->>'reference'; if exists (select 1 from clinic_finance.insurance_claims where reference = ref) then ref := ref || '-' || left(c.id::text, 8); end if;
  select s.id into svc from public.pricing_services s where s.id = clinic_finance.try_uuid(q->>'service_id');
  insert into clinic_finance.insurance_claims(desk_claim_id, reference, insurer, amount, created_by, token, created_at, contract_id, service_id, center_price,
      contracted_price, contractual_discount, patient_copay, receivable_account_code)
    values (c.id, ref, q->>'entity_name', open, who, c.id, i.created_at, clinic_finance.try_uuid(q->>'contract_id'), svc, (q->'lines'->0->>'gross')::numeric,
      (q->>'total')::numeric, (q->'lines'->0->>'discount')::numeric, (q->>'patient_total')::numeric, q->>'account_code') returning id into v;
  update clinic_reception.claims set snapshot = snapshot || jsonb_build_object('finance_claim_id', v) where id = c.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (who, 'desk_claim_linked', v, jsonb_build_object('desk_claim_id', c.id, 'amount', open));
  return v;
end $$;
revoke all on function clinic_finance.desk_claim_link(uuid) from public, anon, authenticated;

-- every open desk claim that has no finance claim yet; one that fails never stops the others, nor «نفّذ» (it is tried again with the next claim)
create function clinic_finance.desk_claims_sync() returns integer
language plpgsql security definer set search_path = pg_catalog, public as $$
declare z record; n integer := 0;
begin
  for z in select c.id, coalesce(public.my_admin_id(), o.executed_by, o.created_by) who from clinic_reception.claims c join clinic_reception.workspaces w on w.id = c.workspace_id and w.mode = 'live'
             join clinic_reception.invoices i on i.id = c.invoice_id join clinic_reception.orders o on o.id = i.order_id
            where c.status <> 'settled' and c.allowance = 0 and not exists (select 1 from clinic_finance.insurance_claims k where k.desk_claim_id = c.id) order by i.created_at, c.id loop
    begin
      if clinic_finance.desk_claim_link(z.id) is not null then n := n + 1; end if;
    exception when others then
      insert into clinic_finance.audit(actor, action, entity_id, detail) select z.who, 'desk_claim_link_failed', z.id, jsonb_build_object('error', left(sqlerrm, 500))
       where not exists (select 1 from clinic_finance.audit a where a.action = 'desk_claim_link_failed' and a.entity_id = z.id);
    end;
  end loop;
  return n;
end $$;
revoke all on function clinic_finance.desk_claims_sync() from public, anon, authenticated;

create function clinic_finance.desk_claim_follow() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'INSERT' then perform clinic_finance.desk_claims_sync(); return null; end if;
  -- voided at the desk: its own entries already took 1121 back
  if coalesce((new.snapshot->>'voided')::boolean, false) and not coalesce((old.snapshot->>'voided')::boolean, false) then
    update clinic_finance.insurance_claims set status = 'cancelled', updated_at = now() where desk_claim_id = new.id and status <> 'cancelled';
  end if;
  return null;
end $$;
revoke all on function clinic_finance.desk_claim_follow() from public, anon, authenticated;
create trigger zz_desk_claim_link after insert on clinic_reception.claims for each row execute function clinic_finance.desk_claim_follow();
create trigger zz_desk_claim_void after update of snapshot on clinic_reception.claims for each row execute function clinic_finance.desk_claim_follow();

-- may the desk still take it back? not while finance holds it in a live batch or a request on it waits
create function clinic_finance.desk_claim_free(p_desk uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select not exists (select 1 from clinic_finance.insurance_claims k where k.desk_claim_id = p_desk
    and (exists (select 1 from clinic_finance.entity_claim_batch_lines l where l.claim_id = k.id and not l.released)
      or exists (select 1 from clinic_finance.insurance_actions a where a.claim_id = k.id and a.status = 'pending'))) $$;
revoke all on function clinic_finance.desk_claim_free(uuid) from public, anon, authenticated;

-- finance → desk: the amounts the desk screens and the reports read
create function clinic_finance.desk_claim_money(p_claim uuid, p_paid numeric, p_cut numeric, p_status text) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare d uuid; al numeric;
begin
  select desk_claim_id into d from clinic_finance.insurance_claims where id = p_claim; if d is null then return; end if;
  al := greatest(0, least(clinic_finance.claim_allowance(p_claim), clinic_finance.claim_due(p_claim)));
  update clinic_reception.claims set paid = paid + p_paid, contractual = contractual + p_cut, allowance = al,
         status = case when amount = paid + p_paid + contractual + p_cut then 'settled' else coalesce(p_status, status) end where id = d;
end $$;
revoke all on function clinic_finance.desk_claim_money(uuid, numeric, numeric, text) from public, anon, authenticated;

create function clinic_finance.desk_claim_receipt() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform clinic_finance.desk_claim_money(new.claim_id, case when tg_op = 'INSERT' then new.amount else 0 end, 0, null);
  return null;
end $$;
revoke all on function clinic_finance.desk_claim_receipt() from public, anon, authenticated;
create trigger zz_desk_claim_receipt after insert or update of released_allowance on clinic_finance.insurance_claim_receipts for each row execute function clinic_finance.desk_claim_receipt();

create function clinic_finance.desk_claim_action() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.claims%rowtype; i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype; fee numeric := 0; rq uuid;
begin
  if new.status <> 'approved' or old.status = 'approved' then return null; end if;
  select x.* into c from clinic_finance.insurance_claims k join clinic_reception.claims x on x.id = k.desk_claim_id where k.id = new.claim_id for update of x;
  if not found then return null; end if;
  if new.kind in ('contractual', 'credit_loss') then
    select * into i from clinic_reception.invoices where id = c.invoice_id; select * into o from clinic_reception.orders where id = i.order_id;
    if new.kind = 'contractual' then fee := coalesce(clinic_reception.doctor_reduction(i.id, coalesce(o.doctor_fee, 0), new.amount), 0); end if;
    -- the approved request is the desk's own record of the cut: «المرفوضات والتسويات» and the next fee reduction read it
    insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, status, created_by, reviewed_by, review_note)
      values (c.workspace_id, case new.kind when 'contractual' then 'claim_contractual' else 'claim_loss' end, c.id, new.amount,
        jsonb_build_object('finance_action_id', new.id), new.reason, new.reference, 'approved', new.created_by, new.reviewed_by, new.review_note) returning id into rq;
  end if;
  perform clinic_finance.desk_claim_money(new.claim_id, case new.kind when 'payment' then new.amount else 0 end, case new.kind when 'contractual' then new.amount else 0 end,
    case new.kind when 'correction' then 'correction' when 'resubmit' then 'submitted' end);
  if fee > 0 then
    perform clinic_reception.post(c.workspace_id, 'doctor_contractual', rq, 'تسوية أتعاب مرتبطة بتخفيض الإيراد', '2120', '5111', fee,
      jsonb_build_object('patient_id', i.patient_id, 'entity_id', c.entity_id, 'invoice_id', i.id, 'claim_id', c.id, 'request_id', rq, 'provider_id', o.provider_id));
  end if;
  return null;
end $$;
revoke all on function clinic_finance.desk_claim_action() from public, anon, authenticated;
create trigger zz_desk_claim_action after update of status on clinic_finance.insurance_actions for each row execute function clinic_finance.desk_claim_action();

create function clinic_finance.desk_claim_batch() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare st text := case new.status when 'submitted' then 'submitted' when 'returned' then 'correction' when 'cancelled' then 'ready' end;
begin
  if st is null or new.status = old.status then return null; end if;
  update clinic_reception.claims c set status = st from clinic_finance.entity_claim_batch_lines l join clinic_finance.insurance_claims k on k.id = l.claim_id
   where l.batch_id = new.id and k.desk_claim_id = c.id and c.status <> 'settled';
  return null;
end $$;
revoke all on function clinic_finance.desk_claim_batch() from public, anon, authenticated;
create trigger zz_desk_claim_batch after update of status on clinic_finance.entity_claim_batches for each row execute function clinic_finance.desk_claim_batch();

-- one path: the desk's own claim requests stop at a linked claim (new ones, and approving one that was waiting; refusing it still works)
create function clinic_reception.claim_request_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from clinic_finance.insurance_claims k where k.desk_claim_id = new.subject_id) then
    raise exception 'المطالبة دي بقت في الحسابات — التحصيل والتسوية من «فواتير ومطالبات الجهات»' using hint = 'claim_in_finance';
  end if;
  return new;
end $$;
revoke all on function clinic_reception.claim_request_guard() from public, anon, authenticated;
create trigger trg_claim_request_new before insert on clinic_reception.requests for each row
  when (new.kind in ('claim_correction', 'claim_submit', 'claim_contractual', 'claim_loss', 'claim_payment') and new.status = 'pending') execute function clinic_reception.claim_request_guard();
create trigger trg_claim_request_approve before update of status on clinic_reception.requests for each row
  when (new.kind in ('claim_correction', 'claim_submit', 'claim_contractual', 'claim_loss', 'claim_payment') and old.status = 'pending' and new.status = 'approved')
  execute function clinic_reception.claim_request_guard();

-- in-place patches of the bodies as they are today: each anchor must be there the exact number of times, or nothing is applied
do $patch$
declare g record; d text; old text; k text[]; n int; snap text; track text; follow text;
begin
  select p.oid::regprocedure::text into strict snap from pg_proc p where p.pronamespace = 'clinic_finance'::regnamespace
     and position('from clinic_finance.insurance_claims c join clinic_finance.invoices i on i.id=c.invoice_id where (reviewer or c.created_by=me)' in p.prosrc) > 0;
  -- a desk claim belongs to the whole accounts team, not to whoever pressed «نفّذ»: the accountant sees it, follows it up and opens its paper
  select p.oid::regprocedure::text into strict track from pg_proc p where p.pronamespace in ('clinic_finance'::regnamespace, 'public'::regnamespace) and p.prokind = 'f'
     and position('where (reviewer or c.created_by=me) and clinic_finance.claim_due(c.id)>0' in p.prosrc) > 0;
  select p.oid::regprocedure::text into strict follow from pg_proc p where p.pronamespace in ('clinic_finance'::regnamespace, 'public'::regnamespace) and p.prokind = 'f'
     and position($a$from clinic_finance.insurance_claims where id=(p_payload->>'claim_id')::uuid and (created_by=me or clinic_finance.allowed('review'))$a$ in p.prosrc) > 0;
  for g in select * from (values
    ('clinic_finance.claim_due(uuid)', array[
      array['select c.amount-', $b$select case when c.status='cancelled' then 0 else c.amount-$b$],
      array[' from clinic_finance.insurance_claims c where c.id=p_id', ' end from clinic_finance.insurance_claims c where c.id=p_id']]),
    (snap, array[
      array['from clinic_finance.insurance_claims c join clinic_finance.invoices i on i.id=c.invoice_id where (reviewer or c.created_by=me)',
            'from clinic_finance.insurance_claims c left join clinic_finance.invoices i on i.id=c.invoice_id where (reviewer or c.created_by=me or c.desk_claim_id is not null)'],
      array[$a$'invoice_reference',i.reference$a$, $b$'invoice_reference',coalesce(i.reference,c.reference)$b$]]),
    (track, array[
      array['where (reviewer or c.created_by=me) and clinic_finance.claim_due(c.id)>0', 'where (reviewer or c.created_by=me or c.desk_claim_id is not null) and clinic_finance.claim_due(c.id)>0']]),
    (follow, array[
      array[$a$where id=(p_payload->>'claim_id')::uuid and (created_by=me or clinic_finance.allowed('review'))$a$, $b$where id=(p_payload->>'claim_id')::uuid and (created_by=me or clinic_finance.allowed('review') or desk_claim_id is not null)$b$]]),
    ('clinic_finance.branch_scope_claims(jsonb,uuid[])', array[
      array[$a$from clinic_finance.insurance_claims c join clinic_finance.invoices i on i.id = c.invoice_id$a$, $b$from clinic_finance.insurance_claims c left join clinic_finance.invoices i on i.id = c.invoice_id$b$],
      array['coalesce(i.branch_id, public.default_branch_id())', 'coalesce(i.branch_id, clinic_finance.desk_claim_branch(c.desk_claim_id), public.default_branch_id())']]),
    ('public.insurance_claims_workspace(uuid)', array[
      array['clinic_finance.branch_visible((select i.branch_id from clinic_finance.invoices i where i.id=c.invoice_id))',
            'clinic_finance.branch_visible(coalesce((select i.branch_id from clinic_finance.invoices i where i.id=c.invoice_id),clinic_finance.desk_claim_branch(c.desk_claim_id)))']]),
    ('public.entity_claim_batch_command(text,jsonb,uuid)', array[
      array[$a$   if doc is null then raise exception 'الفاتورة خارج الجهة$a$, $b$   if c.desk_claim_id is not null then doc:=clinic_finance.desk_claim_doc(c.desk_claim_id);
    if (doc->>'entity_id')::uuid is distinct from b.entity_id or (doc->>'service_date')::date not between b.period_from and b.period_to then doc:=null;end if;end if;
   if doc is null then raise exception 'الفاتورة خارج الجهة$b$],
      array['   if (select count(*) from clinic_finance.insurance_claims where invoice_id=c.invoice_id', '   if c.desk_claim_id is null and (select count(*) from clinic_finance.insurance_claims where invoice_id=c.invoice_id'],
      array['from clinic_finance.entity_claim_batch_lines l join clinic_finance.invoices i on i.id=l.invoice_id join', 'from clinic_finance.entity_claim_batch_lines l left join clinic_finance.invoices i on i.id=l.invoice_id join'],
      array['and (i.voided or ic.status=', 'and (coalesce(i.voided,false) or ic.status=']]),
    ('public.entity_claim_document(text,uuid)', array[
      array[$a$ elsif p_kind='batch' then$a$, $b$  if doc is null then select clinic_finance.desk_claim_doc(k.desk_claim_id)||jsonb_build_object('claim_id',k.id) into doc from clinic_finance.insurance_claims k join clinic_reception.claims c on c.id=k.desk_claim_id where c.invoice_id=p_id and clinic_finance.allowed('view') and clinic_finance.branch_visible(clinic_finance.desk_claim_branch(c.id));end if;
 elsif p_kind='batch' then$b$]]),
    ('public.entity_billing_context(uuid)', array[
      array[$a$then raise exception 'الزيارة غير مرتبطة بجهة';end if;$a$, $b$then raise exception 'الزيارة غير مرتبطة بجهة';end if;
 if clinic_reception.visit_performed_at_desk(p_visit) then raise exception 'خدمات الزيارة دي اتنفذت واتحاسبت في الاستقبال — لو عليها حصة جهة هتلاقيها في «الفواتير»، ومفيش داعي لفاتورة تانية';end if;$b$]]),
    ('public.entity_service_bill(jsonb,uuid)', array[
      array[$a$ perform 1 from public.patient_visits where id=v_visit for update;$a$, $b$ perform 1 from public.patient_visits where id=v_visit for update;
 if clinic_reception.visit_performed_at_desk(v_visit) then raise exception 'خدمات الزيارة دي اتنفذت واتحاسبت في الاستقبال — لو عليها حصة جهة هتلاقيها في «الفواتير»، ومفيش داعي لفاتورة تانية';end if;$b$]]),
    ('clinic_reception.void_direct_ok(uuid,uuid)', array[
      array[$a$and not coalesce(c.snapshot ? 'after_service', false) end;$a$, $b$and not coalesce(c.snapshot ? 'after_service', false) and clinic_finance.desk_claim_free(c.id) end;$b$]]),
    -- «فاتورة تأمين» (older screen, same double revenue): the function lives on the server only, so it is patched where it exists
    ('public.insurance_bill_visit(uuid,uuid,text,text,text,uuid,uuid)', array[
      array['select * into v from public.patient_visits where id=p_visit for update;', $b$select * into v from public.patient_visits where id=p_visit for update;
 if clinic_reception.visit_performed_at_desk(p_visit) then raise exception 'خدمات الزيارة دي اتنفذت واتحاسبت في الاستقبال — لو عليها حصة جهة هتلاقيها في «الفواتير»، ومفيش داعي لفاتورة تانية';end if;$b$]])
    ) t(sig, edits) where to_regprocedure(sig) is not null loop
    d := pg_get_functiondef(g.sig::regprocedure); old := d;
    foreach k slice 1 in array g.edits loop
      n := (length(d) - length(replace(d, k[1], ''))) / length(k[1]);
      if n <> 1 then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل 1): %', g.sig, n, left(k[1], 80); end if;
      d := replace(d, k[1], k[2]);
    end loop;
    execute d;
    insert into clinic_finance.desk_claims_saved_defs values (g.sig, old, pg_get_functiondef(g.sig::regprocedure));
  end loop;
end $patch$;

-- the entity's list: the finance invoices as they are + the desk claims, same row shape, same screen
alter function public.entity_claims_workspace(uuid, date, date, text) set schema clinic_finance;
alter function clinic_finance.entity_claims_workspace(uuid, date, date, text) rename to entity_claims_workspace_before_desk;
revoke all on function clinic_finance.entity_claims_workspace_before_desk(uuid, date, date, text) from public, anon, authenticated;
create function public.entity_claims_workspace(p_entity uuid default null, p_from date default current_date - 31, p_to date default current_date, p_term text default '') returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- desk claims wrapper (20261224240000)
declare v jsonb := clinic_finance.entity_claims_workspace_before_desk(p_entity, p_from, p_to, p_term); vis uuid[]; x jsonb; b jsonb; n int; pat numeric; rem numeric;
begin
  if not coalesce((v->>'can_view')::boolean, false) then return v; end if;
  vis := clinic_finance.visible_branches();
  with d as (
    select k.id, k.status = 'cancelled' voided, clinic_finance.claim_due(k.id) due, clinic_finance.desk_claim_doc(c.id) doc,
           (select l.batch_id from clinic_finance.entity_claim_batch_lines l where l.claim_id = k.id and not l.released) batch
      from clinic_finance.insurance_claims k join clinic_reception.claims c on c.id = k.desk_claim_id join clinic_reception.invoices i on i.id = c.invoice_id
      join clinic_reception.entities e on e.id = c.entity_id join clinic_reception.workspaces w on w.id = c.workspace_id
     where clinic_finance.in_branches(w.branch_id, vis) and (p_entity is null or e.contracting_entity_id = p_entity)
       and (i.created_at at time zone 'Africa/Cairo')::date between p_from and p_to),
  f as (select * from d where coalesce(p_term, '') = '' or concat(doc->>'patient_name', ' ', doc->>'reference', ' ', doc->>'medical_record_no') ilike '%' || p_term || '%')
  select count(*), coalesce(sum((doc->>'patient_total')::numeric) filter (where not voided), 0), coalesce(sum(due), 0),
         jsonb_agg(jsonb_build_object('invoice_id', doc->'invoice_id', 'reference', doc->'reference', 'service_date', doc->'service_date', 'snapshot', doc,
           'claim_id', case when not voided then id end, 'remaining', due, 'batch_id', batch, 'voided', voided))
    into n, pat, rem, x from f;
  if n > 0 then
    v := v || jsonb_build_object('totals', jsonb_build_object('count', (v->'totals'->>'count')::int + n, 'patient', (v->'totals'->>'patient')::numeric + pat,
        'remaining', (v->'totals'->>'remaining')::numeric + rem),
      'invoices', (select jsonb_agg(z.e order by z.e->>'service_date' desc, z.e->>'reference')
                     from (select e from jsonb_array_elements((v->'invoices') || x) e order by e->>'service_date' desc, e->>'reference' limit 5001) z));
  end if;
  -- a desk claim has no finance invoice: count it by its claim
  select jsonb_agg(e || jsonb_build_object('invoice_count', (select count(distinct coalesce(l.invoice_id, l.claim_id)) from clinic_finance.entity_claim_batch_lines l
           where l.batch_id = (e->>'id')::uuid)) order by o) into b from jsonb_array_elements(v->'batches') with ordinality t(e, o);
  return case when b is null then v else v || jsonb_build_object('batches', b) end;
end $$;
revoke all on function public.entity_claims_workspace(uuid, date, date, text) from public, anon, authenticated;
grant execute on function public.entity_claims_workspace(uuid, date, date, text) to authenticated;

-- the claims that are already there: linked once, and proven not to have moved a single account
do $$
declare e0 bigint; b0 numeric; n int; left_over int;
begin
  select count(*) into e0 from clinic_finance.entries; select coalesce(sum(debit - credit), 0) into b0 from clinic_finance.lines where account = '1121';
  n := clinic_finance.desk_claims_sync();
  if (select count(*) from clinic_finance.entries) <> e0 or (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1121') <> b0 then
    raise exception 'الربط غيّر القيود — مفيش حاجة اتطبقت'; end if;
  select count(*) into left_over from clinic_reception.claims c join clinic_reception.workspaces w on w.id = c.workspace_id and w.mode = 'live'
   where c.status <> 'settled' and not exists (select 1 from clinic_finance.insurance_claims k where k.desk_claim_id = c.id);
  raise notice 'desk claims linked: %, open and not linked: %', n, left_over;
end $$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
