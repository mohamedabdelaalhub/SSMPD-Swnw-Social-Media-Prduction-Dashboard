-- The doctor's fee waiver (standing term or one-time) counts from the first case of a new or renewed contract.
-- Before: the share the patient is relieved of was read from clinic_reception.doctor_agreements, a copy of the finance contract that is written only when the FIRST service
--   under it is executed. So on the first case of a new contract, or of a contract renewed that day, the standing waiver took nothing off the patient while the doctor
--   still got 0 at execution, and a one-time waiver was refused («مفيش أتعاب للدكتور على الخدمة دي»). The second case was right.
-- Now: the two share functions ask clinic_reception.line_relief_agreement: the contract the execution itself will take (one approved contract, the same checks as
--   clinic_reception.sync_doctor_contract), and only when there is none, the copy as before.
-- Unchanged: the share's own arithmetic, who may waive, who pays, the cases already recorded. Read only: no copy is written here.
-- New helper + clinic_reception.line_relief_share and line_relief_term_share patched on exact anchors.
-- Rollback: supabase/rollbacks/20261231710000_waiver_first_case.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.line_relief_agreement(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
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

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^clinic_reception\.line_relief_share$',
       $a$select * into ag from clinic_reception.doctor_agreements x
   where x.workspace_id = o.workspace_id and x.provider_id = o.provider_id and x.service_code = o.snapshot->>'code' and x.status = 'active'
     and (now() at time zone 'Africa/Cairo')::date between x.valid_from and x.valid_to
   order by x.valid_from desc limit 1;
  if not found then return$a$,
       $b$ag := clinic_reception.line_relief_agreement(o.id);
  if ag.provider_id is null then return$b$),
      (2, '^clinic_reception\.line_relief_term_share$',
       $a$select * into ag from clinic_reception.doctor_agreements x
   where x.workspace_id = o.workspace_id and x.provider_id = o.provider_id and x.service_code = o.snapshot->>'code' and x.status = 'active'
     and v_today between x.valid_from and x.valid_to and x.finance_contract_id is not null
   order by x.valid_from desc limit 1;
  if not found then return null;$a$,
       $b$ag := clinic_reception.line_relief_agreement(o.id);
  if ag.finance_contract_id is null then return null;$b$)) v(k, f, a, b) order by k loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 or (position(r.b in r.a) = 0 and position(r.b in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
