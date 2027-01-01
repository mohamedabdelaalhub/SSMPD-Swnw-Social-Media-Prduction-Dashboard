-- «الوارد والمنصرف» / «حركات الخزن»: the doctor on a receipt taken as «رصيد مقدم للمريض» (staff request 259). DISPLAY ONLY.
-- Why it was empty: clinic_finance.movement_people finds the doctor through the invoice the receipt paid; an advance paid none when it was taken.
-- Now, only for a receipt with no invoice and no package:
--   1) used later on a visit (clinic_reception.credit_uses) → the doctor(s) of the services it paid;
--   2) not used yet, but the visit was written on it when it was taken (payment_visits, 'invoice' or 'screen') → the doctor(s) of that visit;
--      a visit with no service left → the doctor of its booking;
--   3) neither → stays «—». A link the server worked out from the patient or the amount ('one_visit', 'same_amount') is NOT shown.
-- The links must be in the receipt's own workspace, so one branch never shows a doctor of another.
-- Unchanged: amounts, entries, payer, patient, department, branch, who sees what, every row that already had a doctor. The function is checked by md5 before and after.
-- Rollback: supabase/rollbacks/20261230360000_movement_advance_doctor.rollback.sql — live dry-run (ROLLBACK): tests/movement-advance-doctor-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.movement_advance_doctor(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.statement_visit_people(uuid)') is null or to_regprocedure('clinic_finance.statement_orders_people(uuid[])') is null then
    raise exception 'يلزم تطبيق أسماء كشف الخزينة (20261228110000) أولًا'; end if;
  if to_regprocedure('clinic_finance.movement_people(uuid)') is null or md5(pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure)) <> '2716d829e291b767eda80e7541880293' then
    raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
insert into clinic_finance.movement_people_saved_defs values ('movement_people_before_advance', pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure));

-- a receipt kept as the patient's credit → the doctor(s) of what it is tied to by a record; tied to nothing = null, never a guess
create function clinic_finance.movement_advance_doctor(p_payment uuid) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare pay clinic_reception.payments%rowtype; ids uuid[]; vis uuid;
begin
  select * into pay from clinic_reception.payments where id = p_payment;
  if pay.id is null or pay.package_id is not null or exists (select 1 from clinic_reception.allocations a where a.payment_id = pay.id) then return null; end if;
  -- used later: the services of the invoices this very receipt paid (all services of the visit when the invoice is for the whole visit)
  select array_agg(distinct od.id) into ids from clinic_reception.credit_uses u join clinic_reception.allocations a on a.id = u.allocation_id
    join clinic_reception.invoices i on i.id = a.invoice_id and i.workspace_id = pay.workspace_id
    join clinic_reception.orders od on od.id = i.order_id or (i.order_id is null and od.visit_id = i.visit_id and od.status <> 'cancelled')
   where u.payment_id = pay.id;
  if ids is not null then return clinic_finance.statement_orders_people(ids) ->> 'doctor_names'; end if;
  -- not used yet: the visit written on the receipt when it was taken. 'one_visit' and 'same_amount' were worked out from the patient or the amount: left out
  select t.visit_id into vis from clinic_reception.payment_visits t join clinic_reception.visits v on v.id = t.visit_id and v.workspace_id = pay.workspace_id
   where t.payment_id = pay.id and t.how in ('invoice', 'screen');
  if vis is null then return null; end if;
  return clinic_finance.statement_visit_people(vis) ->> 'doctor_names';
end $$;
revoke all on function clinic_finance.movement_advance_doctor(uuid) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then revoke all on function clinic_finance.movement_advance_doctor(uuid) from service_role; end if; end $$;

-- the same function; only doctor_names asks the helper, and only when the receipt itself has no doctor
create or replace function clinic_finance.movement_people(p_source uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with pay as (select rp.id, rp.patient_id from clinic_reception.payments rp where rp.id = p_source),
  jr as (select j.id, j.dimensions from clinic_reception.journal j where j.id = p_source and not exists (select 1 from pay)),
  inv as (
    select a.invoice_id id from pay join clinic_reception.allocations a on a.payment_id = pay.id
    union
    select nullif(jr.dimensions ->> 'invoice_id', '')::uuid from jr where nullif(jr.dimensions ->> 'invoice_id', '') is not null),
  adv as materialized (select clinic_finance.movement_advance_doctor(pay.id) doc from pay),
  o as (
    select od.id oid, od.provider_id, od.service_id, od.snapshot ->> 'department' dep from inv join clinic_reception.invoices i on i.id = inv.id
      join clinic_reception.orders od on od.id = i.order_id
    union
    select od.id, od.provider_id, od.service_id, od.snapshot ->> 'department' from inv join clinic_reception.invoices i on i.id = inv.id
      join clinic_reception.orders od on od.visit_id = i.visit_id where i.order_id is null and od.status <> 'cancelled'
    union
    select null::uuid, nullif(jr.dimensions ->> 'provider_id', '')::uuid, null::uuid, nullif(jr.dimensions ->> 'department', '') from jr
     where not exists (select 1 from inv) and nullif(jr.dimensions ->> 'provider_id', '') is not null)
  select case when exists (select 1 from pay) or exists (select 1 from jr) then jsonb_build_object(
    'patient_name', coalesce((select pt.name from pay join clinic_reception.patients pt on pt.id = pay.patient_id),
                             (select pt.name from jr join clinic_reception.patients pt on pt.id = nullif(jr.dimensions ->> 'patient_id', '')::uuid)),
    'doctor_names', coalesce((select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id), (select adv.doc from adv)),
    'department_names', (select string_agg(distinct coalesce(nullif(o.dep, ''), sv.department, pr.department), '، ') from o
                          left join clinic_reception.services sv on sv.id = o.service_id left join clinic_reception.providers pr on pr.id = o.provider_id),
    'branch', (select string_agg(distinct pr.branch, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id),
    'payer_names', coalesce(
      (select string_agg(distinct nullif(btrim(q.snapshot ->> 'entity_name'), ''), '، ') from o join clinic_reception.order_quotes q on q.order_id = o.oid),
      (select string_agg(distinct nullif(btrim(e.name), ''), '، ') from inv join clinic_reception.claims c on c.invoice_id = inv.id
         join clinic_reception.entities e on e.id = c.entity_id),
      (select string_agg(distinct nullif(btrim(ap.payer_entity_name), ''), '، ') from inv join clinic_reception.invoices i on i.id = inv.id
         join clinic_reception.visits v on v.id = i.visit_id join clinic_reception.appointments ap on ap.id = v.appointment_id
        where ap.payer_kind in ('contract', 'union')))) end
$$;
revoke all on function clinic_finance.movement_people(uuid) from public, anon, authenticated;
do $$ begin
  if md5(pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure)) <> 'd8fcc8e4a9d885c2ccc18b64a98b66f5' then raise exception 'نص الدالة بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
