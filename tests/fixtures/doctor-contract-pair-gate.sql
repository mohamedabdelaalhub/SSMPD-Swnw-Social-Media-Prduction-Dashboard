-- The gate part of 20261223310000_doctor_contract_pair_rule.sql (PR #1743), word for word, so the doctor's list is tested with that rule on and off.
alter table clinic_reception.settings add column doctor_contract_rule text not null default 'off' check (doctor_contract_rule in ('off', 'refuse'));
create function clinic_reception.pair_contract_problem(p_provider uuid, p_code text, p_day date) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare k text; ws uuid; dep text; n int; good boolean;
begin
  select nullif(btrim(coalesce(p.doctor_key, '')), ''), p.workspace_id into k, ws from clinic_reception.providers p where p.id = p_provider;
  if k is null or nullif(btrim(coalesce(p_code, '')), '') is null or not exists (select 1 from clinic_reception.workspaces w where w.id = ws and w.mode = 'live') then return null; end if;
  select s.department into dep from clinic_reception.services s where s.workspace_id = ws and s.code = p_code order by s.active desc, s.version desc limit 1;
  select count(*), bool_and(c.basis = 'performed' and c.base_scope = 'service' and c.deduction in ('none', 'cost')) into n, good
    from clinic_finance.doctor_contract_for_service(k, p_code, null, dep, p_day) c;
  return case when n = 0 then 'none' when n > 1 then 'many' when not coalesce(good, false) then 'terms' end;
end $$;
alter function clinic_reception.provider_serves_code(uuid, text, text, date) rename to provider_serves_code_before_contract;
create function clinic_reception.pair_refused(p_provider uuid, p_code text, p_day date) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when (select doctor_contract_rule from clinic_reception.settings where id) = 'refuse' and clinic_reception.pair_contract_problem(p_provider, p_code, coalesce(p_day, clinic_reception.today())) is not null
    then clinic_reception.pair_contract_problem(p_provider, p_code, clinic_reception.today()) end
$$;
create function clinic_reception.provider_serves_code(p_provider uuid, p_department text, p_code text, p_day date default null) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_reception.provider_serves_code_before_contract(p_provider, p_department, p_code, p_day) and clinic_reception.pair_refused(p_provider, p_code, p_day) is null
$$;
