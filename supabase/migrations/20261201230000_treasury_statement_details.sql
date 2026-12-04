-- كشف الخزينة / الأستاذ العام — تفاصيل الحركة (المالك 2026-12-01، بلاغ المدير المالي، التصور اتوافق عليه: «موافق، ابدأ التنفيذ»).
-- public.clinic_finance_account_statement keeps its name, arguments, grants and answer; the previous body is kept as
-- clinic_finance.account_statement_before_details (closed to authenticated). For money_scope() = 'all' only (owner, GM, FM, accountant,
-- super admin — the statement itself already needs clinic_finance.require_access('review')):
--   1) every row whose entry comes from a reception collection gets payment_method / patient_name / doctor_names / service_names
--      (entry → clinic_reception.journal → payment (or the allocation's payment) → invoice → order(s) → provider / service; several
--      doctors / services joined with «، »). Rows without a patient (expense, advance, transfer, handover) get nothing → «—».
--   2) a treasury statement (p_register) gets «noncash»: the collections of that register's shifts in the period whose method is not
--      cash (instapay / pos / bank / wallet) with patient / doctor / service / amount / reference, and a total per method. They post
--      to bank / wallet accounts, so they are not in the cash balance and are not added to it.
-- Any other caller (a reviewer without a finance role) gets the previous answer unchanged (no patient name).
-- Rollback: supabase/rollbacks/20261201230000_treasury_statement_details.rollback.sql
-- Live dry-run (rolled back): tests/treasury-statement-details-live-rollback.sql
begin;

do $$ begin
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق فصل الأرقام PR1 (20261201140000) أولًا'; end if;
  if to_regprocedure('clinic_finance.account_statement_before_details(text,date,date,boolean,uuid,integer,integer,bigint)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint)') is null then raise exception 'clinic_finance_account_statement مش موجودة'; end if;
end $$;

alter function public.clinic_finance_account_statement(text, date, date, boolean, uuid, integer, integer, bigint) rename to account_statement_before_details;
alter function public.account_statement_before_details(text, date, date, boolean, uuid, integer, integer, bigint) set schema clinic_finance;

-- doctors / services of one invoice: its own order, else every live order of its visit
create function clinic_finance.statement_invoice_people(p_invoice uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with o as (
    select od.provider_id, od.service_id from clinic_reception.invoices i join clinic_reception.orders od on od.id = i.order_id where i.id = p_invoice
    union
    select od.provider_id, od.service_id from clinic_reception.invoices i join clinic_reception.orders od on od.visit_id = i.visit_id
     where i.id = p_invoice and i.order_id is null and od.status <> 'cancelled')
  select jsonb_build_object(
    'doctor_names', (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id),
    'service_names', (select string_agg(distinct sv.name, '، ') from o join clinic_reception.services sv on sv.id = o.service_id))
$$;
revoke all on function clinic_finance.statement_invoice_people(uuid) from public, anon, authenticated;

-- one finance entry → payment method / patient / doctors / services (null when the entry is not a reception collection)
create function clinic_finance.statement_entry_details(p_entry uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with j as (
    select jr.* from clinic_finance.entries e join clinic_reception.journal jr on jr.id = e.source_id
     where e.id = p_entry and e.source like 'reception\_%'),
  pay as (
    select p.* from j join clinic_reception.payments p on p.id = j.source_id and j.source in ('invoice_payment', 'package_payment')
    union all
    select p.* from j join clinic_reception.allocations a on a.id = j.source_id and j.source = 'package_ar_payment'
      join clinic_reception.payments p on p.id = a.payment_id),
  inv as (select nullif(j.dimensions ->> 'invoice_id', '')::uuid id from j)
  select case when exists (select 1 from pay) or (select id from inv) is not null then
    jsonb_strip_nulls(jsonb_build_object(
      'payment_method', (select method from pay limit 1),
      'patient_name', coalesce((select rp.name from pay join clinic_reception.patients rp on rp.id = pay.patient_id limit 1),
                               (select rp.name from inv join clinic_reception.invoices i on i.id = inv.id join clinic_reception.patients rp on rp.id = i.patient_id)))
      || coalesce((select clinic_finance.statement_invoice_people(id) from inv where id is not null), '{}'::jsonb)) end
$$;
revoke all on function clinic_finance.statement_entry_details(uuid) from public, anon, authenticated;

create function public.clinic_finance_account_statement(p_code text, p_from date, p_to date, p_children boolean default true, p_register uuid default null,
  p_offset integer default 0, p_limit integer default 200, p_asof bigint default null)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb; nc jsonb;
begin
  r := clinic_finance.account_statement_before_details(p_code, p_from, p_to, p_children, p_register, p_offset, p_limit, p_asof);   -- access check first
  if public.money_scope() <> 'all' or jsonb_typeof(r) <> 'object' then return r; end if;
  r := jsonb_set(r, '{rows}', coalesce((select jsonb_agg(x || coalesce(clinic_finance.statement_entry_details(nullif(x ->> 'entry_id', '')::uuid), '{}'::jsonb) order by n)
                                         from jsonb_array_elements(coalesce(r -> 'rows', '[]'::jsonb)) with ordinality t(x, n)), '[]'::jsonb));
  if p_register is not null then
    with p as (
      select p.id, p.method, p.amount, p.reference, p.created_at, rp.name patient_name,
             (select string_agg(distinct d ->> 'doctor_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) doctor_names,
             (select string_agg(distinct d ->> 'service_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) service_names
        from clinic_reception.payments p
        join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
        join clinic_reception.shifts rs on rs.id = p.shift_id
        join clinic_finance.shifts fs on fs.id = rs.finance_shift_id
        join clinic_reception.patients rp on rp.id = p.patient_id
       where fs.register_id = p_register and p.method <> 'cash'
         and (p.created_at at time zone 'Africa/Cairo')::date between p_from and p_to)
    select jsonb_build_object(
      'rows', coalesce((select jsonb_agg(jsonb_build_object('created_at', p.created_at, 'payment_method', p.method, 'patient_name', p.patient_name,
                 'doctor_names', p.doctor_names, 'service_names', p.service_names, 'amount', p.amount, 'reference', p.reference) order by p.created_at, p.id)
               from (select * from p order by created_at, id limit 2000) p), '[]'::jsonb),
      'totals', coalesce((select jsonb_object_agg(method, total) from (select method, sum(amount) total from p group by method) t), '{}'::jsonb),
      'total', coalesce((select sum(amount) from p), 0),
      'count', (select count(*) from p))
      into nc;
    r := r || jsonb_build_object('noncash', nc);
  end if;
  return r;
end $$;

-- the new function gets the grants of the previous one; the kept body is closed
do $g$
declare g record;
begin
  execute 'revoke all on function public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint) from public, anon, authenticated';
  for g in select a.grantee, a.privilege_type from pg_proc pp, aclexplode(coalesce(pp.proacl, acldefault('f', pp.proowner))) a
            where pp.oid = 'clinic_finance.account_statement_before_details(text,date,date,boolean,uuid,integer,integer,bigint)'::regprocedure and a.grantee <> pp.proowner loop
    continue when g.grantee <> 0 and pg_get_userbyid(g.grantee) = 'anon';
    execute format('grant %s on function public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint) to %s', g.privilege_type,
                   case when g.grantee = 0 then 'authenticated' else quote_ident(pg_get_userbyid(g.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_finance.account_statement_before_details(text,date,date,boolean,uuid,integer,integer,bigint) from public, anon, authenticated';
end
$g$;

notify pgrst, 'reload schema';
commit;
