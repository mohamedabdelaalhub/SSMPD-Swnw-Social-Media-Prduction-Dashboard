-- One rule for «this doctor may do this service» when he is paid by contract (staff request #22, 2026-12-23: a consult was booked, arrived and paid for a
-- doctor with no contract on it, and only «إنهاء الزيارة» refused). Finishing needs exactly ONE live contract for the pair; now the same check
-- can be asked at booking, arrival, adding, swapping and changing the doctor — before any money.
--   Applying this file refuses NOTHING new. The new refusals wait for the switch, because a missing contract must not stop the reception:
--     first complete the contracts from docs/ops/2026-12-24-doctor-contract-gaps.sql, then, with the owner's words:
--     update clinic_reception.settings set doctor_contract_rule = 'refuse' where id;   (back: 'off')
--   Changed at once: the message at finishing says what is wrong and to press «غيّر الخدمة», with the doctor's nearest right services.
-- A unit without a doctor (المعمل، التمريض) needs no contract, as before.
-- Rollback: supabase/rollbacks/20261223310000_doctor_contract_pair_rule.rollback.sql — live dry-run: tests/doctor-contract-pair-rule-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ declare t text; begin
  if to_regprocedure('clinic_reception.pair_contract_problem(uuid,text,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach t in array array['clinic_reception.sync_doctor_contract_before_units(uuid,uuid,uuid)', 'clinic_finance.doctor_contract_for_service(text,text,text,text,date)', 'clinic_reception.provider_serves_code(uuid,text,text,date)', 'clinic_reception.scope_refusal(uuid,text,text,text)', 'clinic_reception.consult_kind(text)'] loop
    if to_regprocedure(t) is null then raise exception 'ناقص %', t; end if;
  end loop;
end $$;
-- >>> body >>>
alter table clinic_reception.settings add column doctor_contract_rule text not null default 'off' check (doctor_contract_rule in ('off', 'refuse'));

-- THE rule: null = finishing this service with this doctor will pass; else why it will not. A unit without a doctor needs no contract.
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

-- up to 3 services this doctor can do and finish, nearest first: same kind (كشف / استشارة / متابعة), same department, nearest price
create function clinic_reception.pair_right_services(p_provider uuid, p_code text, p_day date) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare p record; o record; r record; names text[] := '{}';
begin
  select id, workspace_id, doctor_key into p from clinic_reception.providers where id = p_provider;
  select name, department, price into o from clinic_reception.services where workspace_id = p.workspace_id and code = p_code order by active desc, version desc limit 1;
  for r in select s.name, s.department, s.code from clinic_reception.services s
            where s.workspace_id = p.workspace_id and s.active and not coalesce(s.placeholder, false) and s.code <> p_code
              and exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p.doctor_key and c.status = 'active' and p_day between c.valid_from and c.valid_to
                            and c.service_scope in (s.code, 'قسم:' || btrim(coalesce(s.department, ''))))
            order by (clinic_reception.consult_kind(s.name) is not distinct from clinic_reception.consult_kind(o.name)) desc, (s.department is not distinct from o.department) desc, abs(s.price - o.price), s.name limit 40 loop
    if clinic_reception.pair_contract_problem(p_provider, r.code, p_day) is null and clinic_reception.provider_serves_code_before_contract(p_provider, r.department, r.code, p_day) then
      names := names || ('«' || r.name || '»'); exit when array_length(names, 1) = 3;
    end if;
  end loop;
  return array_to_string(names, '، ');
end $$;

-- what the employee reads, at booking and at finishing alike: what is wrong, and what to press
create function clinic_reception.pair_contract_message(p_provider uuid, p_code text, p_day date, p_problem text, p_in_visit boolean) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare doc text; svc text; rightones text;
begin
  select p.name, (select s.name from clinic_reception.services s where s.workspace_id = p.workspace_id and s.code = p_code order by s.active desc, s.version desc limit 1) into doc, svc from clinic_reception.providers p where p.id = p_provider;
  if p_problem = 'many' then return doc || ' عليه أكتر من عقد أتعاب ساري لخدمة «' || coalesce(svc, p_code) || '» (' || p_code || '). كلّم الحسابات توقف العقد الزيادة، وبعدها كمّل.'; end if;
  if p_problem = 'terms' then return 'شروط عقد أتعاب ' || doc || ' على خدمة «' || coalesce(svc, p_code) || '» (' || p_code || ') محتاجة تتعدّل: لازم الأتعاب تتحسب عند تنفيذ الخدمة. كلّم الحسابات.'; end if;
  rightones := clinic_reception.pair_right_services(p_provider, p_code, p_day);
  return doc || ' مالوش عقد أتعاب على خدمة «' || coalesce(svc, p_code) || '» (' || p_code || ')، والزيارة مش هتتقفل عليها. '
    || case when p_in_visit then 'دوس «غيّر الخدمة»' else 'اختار خدمة تانية' end || case when rightones <> '' then '. الأقرب من خدماته: ' || rightones else ' من خدماته' end
    || '. لو الخدمة دي صح، كلّم الحسابات تسجّل له عقد عليها.';
end $$;
revoke all on function clinic_reception.pair_contract_problem(uuid, text, date) from public, anon, authenticated;
revoke all on function clinic_reception.pair_right_services(uuid, text, date) from public, anon, authenticated;
revoke all on function clinic_reception.pair_contract_message(uuid, text, date, text, boolean) from public, anon, authenticated;

-- 1. finishing: the same check, asked first, with the plain message (always on: it refuses exactly what it refused before)
create table clinic_reception.pair_rule_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.pair_rule_saved_defs enable row level security;
revoke all on clinic_reception.pair_rule_saved_defs from public, anon, authenticated;
do $do$
declare fn constant regprocedure := 'clinic_reception.sync_doctor_contract_before_units(uuid,uuid,uuid)'::regprocedure; d text := pg_get_functiondef(fn); i int; n int;
  a constant text[] := array[$a$select s.department into dep from clinic_reception.services s where s.workspace_id=p_workspace and s.code=o.snapshot->>'code' limit 1;$a$];
  b constant text[] := array[$b$select s.department into dep from clinic_reception.services s where s.workspace_id=p_workspace and s.code=o.snapshot->>'code' order by s.active desc,s.version desc limit 1;
 if clinic_reception.pair_contract_problem(p.id,o.snapshot->>'code',clinic_reception.today()) is not null then
  raise exception '%',clinic_reception.pair_contract_message(p.id,o.snapshot->>'code',clinic_reception.today(),clinic_reception.pair_contract_problem(p.id,o.snapshot->>'code',clinic_reception.today()),true);end if;$b$];
begin
  n := (length(d) - length(replace(d, a[1], ''))) / length(a[1]);
  if n <> 1 then raise exception 'سطر القسم في sync_doctor_contract لقيته % مرة', n; end if;
  insert into clinic_reception.pair_rule_saved_defs(name, def) values (fn::text, d);
  execute replace(d, a[1], b[1]);
  update clinic_reception.pair_rule_saved_defs set new_md5 = (select md5(prosrc) from pg_proc where oid = fn) where name = fn::text;
end $do$;

-- 2. «does this doctor do this service» — the one gate of booking, walk-in, reschedule, add, swap, doctor change and the automatic pick — asks it too, once
--    the switch is on. A booking for a coming day passes if the contract covers that day or today (a renewal not typed yet never stops a booking).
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
alter function clinic_reception.scope_refusal(uuid, text, text, text) rename to scope_refusal_before_contract;
create function clinic_reception.scope_refusal(p_provider uuid, p_department text, p_code text, p_default text) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare why text := clinic_reception.pair_refused(p_provider, p_code, null);
begin
  if why is not null and clinic_reception.provider_serves_code_before_contract(p_provider, p_department, p_code, null) then
    return clinic_reception.pair_contract_message(p_provider, p_code, clinic_reception.today(), why, false); end if;
  return clinic_reception.scope_refusal_before_contract(p_provider, p_department, p_code, p_default);
end $$;
revoke all on function clinic_reception.pair_refused(uuid, text, date) from public, anon, authenticated;
revoke all on function clinic_reception.provider_serves_code(uuid, text, text, date) from public, anon, authenticated;
revoke all on function clinic_reception.provider_serves_code_before_contract(uuid, text, text, date) from public, anon, authenticated;
revoke all on function clinic_reception.scope_refusal(uuid, text, text, text) from public, anon, authenticated;
revoke all on function clinic_reception.scope_refusal_before_contract(uuid, text, text, text) from public, anon, authenticated;

-- 3. the last door before money: arrival of an older booking (it has no doctor check of its own), and any other way a service lands on a visit
create function clinic_reception.pair_order_gate() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare why text;
begin
  if new.status <> 'ordered' then return new; end if;
  why := clinic_reception.pair_refused(new.provider_id, new.snapshot->>'code', null);
  if why is not null then raise exception '%', clinic_reception.pair_contract_message(new.provider_id, new.snapshot->>'code', clinic_reception.today(), why, tg_op = 'UPDATE'); end if;
  return new;
end $$;
revoke all on function clinic_reception.pair_order_gate() from public, anon, authenticated;
create trigger pair_order_gate_ins before insert on clinic_reception.orders for each row execute function clinic_reception.pair_order_gate();
create trigger pair_order_gate_upd before update of provider_id, service_id on clinic_reception.orders for each row
  when (old.provider_id is distinct from new.provider_id or old.service_id is distinct from new.service_id) execute function clinic_reception.pair_order_gate();
-- <<< body <<<
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
commit;
