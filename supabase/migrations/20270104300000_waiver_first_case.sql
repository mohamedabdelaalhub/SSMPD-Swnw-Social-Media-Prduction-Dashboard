-- The doctor's fee waiver (standing term or one-time) counts from the first case of a new or renewed contract.
-- Before: the share the patient is relieved of was read from clinic_reception.doctor_agreements, a copy of the finance contract that is written only when the FIRST service
--   under it is executed. So on the first case of a new contract, or of a contract renewed that day, the standing waiver took nothing off the patient while the doctor
--   still got 0 at execution, and a one-time waiver was refused («مفيش أتعاب للدكتور على الخدمة دي»). The second case was right.
-- Now: the two share functions ask clinic_reception.line_relief_agreement: the contract the execution itself will take (one approved contract, the same checks as
--   clinic_reception.sync_doctor_contract), and only when there is none, the copy as before.
-- Unchanged: the share's own arithmetic, who may waive, who pays, the cases already recorded. Read only: no copy is written here.
-- A standing waiver stays tied to the contract it was given on, as today: after a renewal it is asked for again (open question for the financial manager).
-- Rollback: supabase/rollbacks/20270104300000_waiver_first_case.rollback.sql — live test: tests/desk-fix-waiver-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.pair_contract_problem(uuid,text,date)') is null then raise exception 'فحص عقد الدكتور للخدمة غير موجود على السيرفر'; end if;
end $$;
-- the agreement the execution of this line will use (as a row of the copy, not saved)
create function clinic_reception.line_relief_agreement(p_order uuid) returns clinic_reception.doctor_agreements
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; ag clinic_reception.doctor_agreements%rowtype; c clinic_finance.doctor_contracts%rowtype; k text; dep text;
  day date := clinic_reception.today(); code text;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found then return null; end if;
  code := o.snapshot->>'code';
  select nullif(btrim(coalesce(p.doctor_key, '')), '') into k from clinic_reception.providers p where p.workspace_id = o.workspace_id and p.id = o.provider_id;
  if k is not null and exists (select 1 from clinic_reception.workspaces w where w.id = o.workspace_id and w.mode = 'live')
     and clinic_reception.pair_contract_problem(o.provider_id, code, day) is null then
    select s.department into dep from clinic_reception.services s where s.workspace_id = o.workspace_id and s.code = o.snapshot->>'code' order by s.active desc, s.version desc limit 1;
    select * into c from clinic_finance.doctor_contract_for_service(k, code, null, dep, day) limit 1;
    if c.id is not null then
      ag.workspace_id := o.workspace_id; ag.provider_id := o.provider_id; ag.service_code := code; ag.status := 'active'; ag.finance_contract_id := c.id;
      ag.rate := c.rate; ag.deduct_material_cost := (c.deduction = 'cost'); ag.valid_from := c.valid_from; ag.valid_to := c.valid_to; ag.reference := c.reference;
      return ag;
    end if;
  end if;
  select * into ag from clinic_reception.doctor_agreements x
   where x.workspace_id = o.workspace_id and x.provider_id = o.provider_id and x.service_code = code and x.status = 'active'
     and (now() at time zone 'Africa/Cairo')::date between x.valid_from and x.valid_to
   order by x.valid_from desc limit 1;
  return ag;
end $$;
revoke all on function clinic_reception.line_relief_agreement(uuid) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then revoke all on function clinic_reception.line_relief_agreement(uuid) from service_role; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.line_relief_share(uuid,numeric)', array['fd88f97348951d1d1f13253a92cfa920'], array['cd0bb6be57579fdce13b6424e84f48ba']),
    ('clinic_reception.line_relief_term_share(uuid)', array['7cc766741e7959b86673aafd77121c0a'], array['569129dd9f4f230c33f9a9273c30a95e'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.line_relief_share(uuid,numeric)', $q$select * into ag from clinic_reception.doctor_agreements x
   where x.workspace_id = o.workspace_id and x.provider_id = o.provider_id and x.service_code = o.snapshot->>'code' and x.status = 'active'
     and (now() at time zone 'Africa/Cairo')::date between x.valid_from and x.valid_to
   order by x.valid_from desc limit 1;
  if not found then return$q$,
     $q$ag := clinic_reception.line_relief_agreement(o.id);
  if ag.provider_id is null then return$q$),
    ('clinic_reception.line_relief_term_share(uuid)', $q$select * into ag from clinic_reception.doctor_agreements x
   where x.workspace_id = o.workspace_id and x.provider_id = o.provider_id and x.service_code = o.snapshot->>'code' and x.status = 'active'
     and v_today between x.valid_from and x.valid_to and x.finance_contract_id is not null
   order by x.valid_from desc limit 1;
  if not found then return null;$q$,
     $q$ag := clinic_reception.line_relief_agreement(o.id);
  if ag.finance_contract_id is null then return null;$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
