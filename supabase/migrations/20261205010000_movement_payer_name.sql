-- «جهة التعاقد أو إنه سونو» (Dr. Dina via the owner, 2026-12-04): READ-ONLY addition, nothing written, no access rule changed.
--   clinic_finance.movement_people (20261204100000, used by public.clinic_finance_shift_movements → «حركات الخزن», its Excel and the
--   «الوارد والمنصرف» print / Excel) also returns 'payer_names' for a receipt / reception journal line: the contracting entity of its
--   invoices (insurance / company / union / club), the first source that has one:
--     1) the order quote snapshot (clinic_reception.order_quotes.snapshot ->> 'entity_name', set by «تأمين / تعاقد»),
--     2) the insurance claim of the invoice (clinic_reception.claims → entities.name),
--     3) the visit's booking payer (clinic_reception.appointments.payer_entity_name when payer_kind is 'contract' or 'union').
--   No entity → no key value (null): the screen / print / Excel then show «سونو» (the patient pays the centre directly).
--   Every other key unchanged; same callers, same scope. Old body saved for rollback.
-- Rollback: supabase/rollbacks/20261205010000_movement_payer_name.rollback.sql
-- Live dry-run (ROLLBACK): tests/movement-payer-name-live-rollback.sql
begin;

do $$ begin
  if to_regprocedure('clinic_finance.movement_people(uuid)') is null then raise exception 'طبّق اسم المريض / القسم / الطبيب (20261204100000) أولًا'; end if;
  if position('payer_names' in pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure)) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into clinic_finance.movement_people_saved_defs values ('movement_people_before_payer', pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure));

-- one movement source (reception payment id or reception journal id) → patient / doctors / departments / branch / contracting entity
create or replace function clinic_finance.movement_people(p_source uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with pay as (select rp.id, rp.patient_id from clinic_reception.payments rp where rp.id = p_source),
  jr as (select j.id, j.dimensions from clinic_reception.journal j where j.id = p_source and not exists (select 1 from pay)),
  inv as (
    select a.invoice_id id from pay join clinic_reception.allocations a on a.payment_id = pay.id
    union
    select nullif(jr.dimensions ->> 'invoice_id', '')::uuid from jr where nullif(jr.dimensions ->> 'invoice_id', '') is not null),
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
    'doctor_names', (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id),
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

notify pgrst, 'reload schema';
commit;
