-- «اسم المريض / القسم / الطبيب» (owner 2026-12-04): READ-ONLY additions, nothing written, no access rule changed.
--   1) public.clinic_finance_shift_movements rows («حركات الخزن» + its Excel «الحركات» + the «الوارد والمنصرف» print) get
--      'patient_name', 'doctor_names', 'department_names', 'branch' for rows that come from a reception payment (its invoices → orders
--      → provider / service department) or from a reception journal line (refund / payout: its patient, invoice or provider).
--      Rows that are not about a patient (expenses, handover, finance-desk lines) get nothing → blank columns.
--      Same callers, same scope (a cashier still sees only their own shifts), every existing key unchanged.
--      In-place anchor patch (exactly once) on the 'wallet_kind' key added by 20261125030000; old body saved for rollback.
--   2) clinic_finance.statement_invoice_people (20261201230000, used by «كشف الخزينة» for the finance roles only) also returns
--      'department_names' → the statement rows get «القسم». doctor_names / service_names unchanged. Old body saved for rollback.
-- Rollback: supabase/rollbacks/20261204100000_movement_people_department.rollback.sql
-- Live dry-run (ROLLBACK): tests/movement-people-department-live-rollback.sql
begin;

do $$ begin
  if to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') is null then raise exception 'حركات الخزن غير موجودة'; end if;
  if to_regprocedure('clinic_finance.statement_invoice_people(uuid)') is null then raise exception 'طبّق تفاصيل كشف الخزينة (20261201230000) أولًا'; end if;
  if to_regprocedure('clinic_finance.movement_people(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.movement_people_saved_defs(name text primary key, def text not null);
revoke all on clinic_finance.movement_people_saved_defs from public, anon, authenticated;

-- one movement source (reception payment id or reception journal id) → patient / doctors / departments / branch
create function clinic_finance.movement_people(p_source uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with pay as (select rp.id, rp.patient_id from clinic_reception.payments rp where rp.id = p_source),
  jr as (select j.id, j.dimensions from clinic_reception.journal j where j.id = p_source and not exists (select 1 from pay)),
  inv as (
    select a.invoice_id id from pay join clinic_reception.allocations a on a.payment_id = pay.id
    union
    select nullif(jr.dimensions ->> 'invoice_id', '')::uuid from jr where nullif(jr.dimensions ->> 'invoice_id', '') is not null),
  o as (
    select od.provider_id, od.service_id, od.snapshot ->> 'department' dep from inv join clinic_reception.invoices i on i.id = inv.id
      join clinic_reception.orders od on od.id = i.order_id
    union
    select od.provider_id, od.service_id, od.snapshot ->> 'department' from inv join clinic_reception.invoices i on i.id = inv.id
      join clinic_reception.orders od on od.visit_id = i.visit_id where i.order_id is null and od.status <> 'cancelled'
    union
    select nullif(jr.dimensions ->> 'provider_id', '')::uuid, null::uuid, nullif(jr.dimensions ->> 'department', '') from jr
     where not exists (select 1 from inv) and nullif(jr.dimensions ->> 'provider_id', '') is not null)
  select case when exists (select 1 from pay) or exists (select 1 from jr) then jsonb_build_object(
    'patient_name', coalesce((select pt.name from pay join clinic_reception.patients pt on pt.id = pay.patient_id),
                             (select pt.name from jr join clinic_reception.patients pt on pt.id = nullif(jr.dimensions ->> 'patient_id', '')::uuid)),
    'doctor_names', (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id),
    'department_names', (select string_agg(distinct coalesce(nullif(o.dep, ''), sv.department, pr.department), '، ') from o
                          left join clinic_reception.services sv on sv.id = o.service_id left join clinic_reception.providers pr on pr.id = o.provider_id),
    'branch', (select string_agg(distinct pr.branch, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id)) end
$$;
revoke all on function clinic_finance.movement_people(uuid) from public, anon, authenticated;

-- 1) movements: + patient / doctors / departments / branch (anchor = the wallet_kind key, the last key of every row)
do $$ declare d text; n int;
  a constant text := $a$'wallet_kind',(select rp.wallet_kind from clinic_reception.payments rp where rp.id = a.source_id))$a$;
  b constant text := $b$'wallet_kind',(select rp.wallet_kind from clinic_reception.payments rp where rp.id = a.source_id)) || coalesce(clinic_finance.movement_people(a.source_id), '{}'::jsonb)$b$;
begin
  d := pg_get_functiondef('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)'::regprocedure);
  if position('movement_people' in d) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في حركات الخزن موجودة % مرة (md5 %)', n, md5(d); end if;
  insert into clinic_finance.movement_people_saved_defs values ('shift_movements', d);
  execute replace(d, a, b);
end $$;

-- 2) statement: + department_names (same orders as doctor_names / service_names)
do $$ begin
  insert into clinic_finance.movement_people_saved_defs values ('statement_invoice_people', pg_get_functiondef('clinic_finance.statement_invoice_people(uuid)'::regprocedure));
end $$;
create or replace function clinic_finance.statement_invoice_people(p_invoice uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with o as (
    select od.provider_id, od.service_id, od.snapshot ->> 'department' dep from clinic_reception.invoices i join clinic_reception.orders od on od.id = i.order_id where i.id = p_invoice
    union
    select od.provider_id, od.service_id, od.snapshot ->> 'department' from clinic_reception.invoices i join clinic_reception.orders od on od.visit_id = i.visit_id
     where i.id = p_invoice and i.order_id is null and od.status <> 'cancelled')
  select jsonb_build_object(
    'doctor_names', (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id),
    'service_names', (select string_agg(distinct sv.name, '، ') from o join clinic_reception.services sv on sv.id = o.service_id),
    'department_names', (select string_agg(distinct coalesce(nullif(o.dep, ''), sv.department, pr.department), '، ') from o
                          left join clinic_reception.services sv on sv.id = o.service_id left join clinic_reception.providers pr on pr.id = o.provider_id))
$$;
revoke all on function clinic_finance.statement_invoice_people(uuid) from public, anon, authenticated;

notify pgrst, 'reload schema';
commit;
