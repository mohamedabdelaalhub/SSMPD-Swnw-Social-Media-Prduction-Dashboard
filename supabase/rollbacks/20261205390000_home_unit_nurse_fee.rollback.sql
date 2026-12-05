-- Rollback for 20261205390000_home_unit_nurse_fee.sql: no more automatic share for home bookings executed on the unit; new nurses' home rows
-- start today again. Money already posted stays (journal 'home_unit_nurse_*' rows are the record) — snapshot clinic_reception.home_unit_nurse
-- first if it must be kept: it is dropped here.
begin;
drop trigger home_unit_nurse_on_order on clinic_reception.orders;
drop trigger home_unit_nurse_follow_credit on clinic_reception.invoices;
drop trigger home_unit_nurse_follow_contractual on clinic_reception.claims;
drop function clinic_reception.home_unit_nurse_on_order(); drop function clinic_reception.home_unit_nurse_follow_cut();
drop function clinic_reception.home_unit_nurse_try(uuid); drop function clinic_reception.home_unit_nurse_pick(uuid);
drop function clinic_reception.home_unit_nurse_sync(uuid); drop function clinic_reception.home_unit_nurse_held(uuid, uuid); drop function clinic_reception.is_nurse_admin(uuid);
drop table clinic_reception.home_unit_nurse_issues; drop table clinic_reception.home_unit_nurse;
CREATE OR REPLACE FUNCTION clinic_finance.ensure_nurse_contracts(p_person uuid, p_maker uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare p clinic_people.people%rowtype; t record; maker uuid; today date := (now() at time zone 'Africa/Cairo')::date; n integer := 0;
  filed text[] := '{}'; pl jsonb;
begin
  if not clinic_finance.is_nurse_person(p_person) then return 0; end if;
  perform pg_advisory_xact_lock(hashtext('nurse_contracts_auto:' || p_person::text));   -- two saves at once file a scope once
  select * into p from clinic_people.people where id = p_person;
  maker := coalesce(p_maker, public.my_admin_id(), p.created_by,
    (select a.id from public.admins a where a.active and a.role = 'super_admin' order by a.created_at limit 1));
  if maker is null then return 0; end if;
  for t in select * from clinic_finance.nurse_contract_template where active and valid_to >= today order by scope loop
    continue when exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p.code and c.service_scope = t.scope
                           and (c.status in ('active', 'pending') and c.valid_to >= today or c.status = 'rejected' or c.ended_at is not null));
    pl := jsonb_build_object('doctor_key', p.code, 'doctor_name', p.full_name, 'scope', t.scope, 'from', today, 'to', t.valid_to,
      'fee_kind', t.fee_kind, 'rate', t.rate, 'basis', t.basis, 'base_scope', t.base_scope, 'deduction', t.deduction,
      'refund_policy', t.refund_policy, 'reference', t.reference,
      'note', 'تلقائي لممرض/ة جديد — قرار المالك 2026-12-04 «واي ممرض جديد يتعمل له نفس التفاصيل دي اوتوماتيك»');
    insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction,
      refund_policy, reference, payload, created_by, token, status, fee_kind)
    values (p.code, p.full_name, t.scope, today, t.valid_to, t.rate, t.basis, t.base_scope, t.deduction, t.refund_policy, t.reference,
      pl, maker, gen_random_uuid(), 'pending', t.fee_kind);
    n := n + 1; filed := filed || t.scope;
  end loop;
  if n > 0 then
    insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (maker, 'nurse_contracts_auto', p.id, jsonb_build_object('person', p.code, 'scopes', to_jsonb(filed), 'count', n));
  end if;
  return n;
end $function$;
do $$ begin
  if (select md5(prosrc) from pg_proc where oid = 'clinic_finance.ensure_nurse_contracts(uuid,uuid)'::regprocedure) <> '37881b73460e75f768c576f3faa48598' then
    raise exception 'الاسترجاع مش مطابق'; end if;
end $$;
commit;
