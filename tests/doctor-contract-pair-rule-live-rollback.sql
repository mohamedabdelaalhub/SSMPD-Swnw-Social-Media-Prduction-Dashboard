-- LIVE dry-run of 20261223310000_doctor_contract_pair_rule (ends in ROLLBACK). It takes locks on orders and settings for a few seconds and tries two real
-- bookings, so run it when the reception is quiet. Checks the rule against the finishing function itself on real waiting services and real doctors.
-- Doctors' and services' names may show in the sample messages; no patients.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '30s';
create temp table pr_out(n int, chk text, ok boolean, detail text) on commit drop;
-- what finishing says today, before the change: up to 150 services, waiting ones first, then recent ones, each asked in an undone step
create temp table pr_old on commit drop as select o.id, o.workspace_id, o.provider_id, o.snapshot->>'code' code, null::boolean passes, null::text why from clinic_reception.orders o join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
  join clinic_reception.visits v on v.id = o.visit_id where o.created_at > now() - interval '60 days' and o.status <> 'cancelled' order by (o.status = 'ordered') desc, o.created_at desc limit 150;
do $do$ declare r record; begin for r in select * from pr_old loop
  begin perform clinic_reception.sync_doctor_contract(r.workspace_id, r.id, null); raise exception using errcode = 'P0099'; exception when sqlstate 'P0099' then update pr_old set passes = true where id = r.id; when others then update pr_old set passes = false, why = sqlerrm where id = r.id; end;
end loop; end $do$;
-- migration body, verbatim: supabase/migrations/20261223310000_doctor_contract_pair_rule.sql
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
insert into pr_out select 1, 'the rule says exactly what finishing said', bool_and(passes = (clinic_reception.pair_contract_problem(provider_id, code, clinic_reception.today()) is null)), count(*) || ' services, finishing refused ' || count(*) filter (where not passes) || ', different ' || count(*) filter (where passes <> (clinic_reception.pair_contract_problem(provider_id, code, clinic_reception.today()) is null)) from pr_old;
do $do$ declare r record; bad int := 0; n int := 0; msg text; begin for r in select * from pr_old loop
  begin perform clinic_reception.sync_doctor_contract(r.workspace_id, r.id, null); raise exception using errcode = 'P0099'; exception when sqlstate 'P0099' then if not r.passes then bad := bad + 1; end if; when others then if r.passes then bad := bad + 1; end if; if sqlerrm like '%غيّر الخدمة%' then n := n + 1; msg := coalesce(msg, sqlerrm); end if; end;
end loop; insert into pr_out values (2, 'finishing refuses the same services after the change', bad = 0, 'different ' || bad || ', with the new message ' || n), (3, 'INFO a message at finishing', true, coalesce(msg, 'no service of the sample is refused')); end $do$;
do $do$
declare ws uuid := (select id from clinic_reception.workspaces where mode = 'live'); d date := clinic_reception.today(); x record; g record; pat uuid; a record; off_ text; on_ text; t0 timestamptz; diff int; n int;
begin
  -- a doctor with a contract, a consult booking allows him today and finishing would refuse; and one that is fine
  select p.id pid, s.id sid, s.code, s.department into x from clinic_reception.providers p join clinic_reception.services s on s.workspace_id = ws and s.active and not coalesce(s.placeholder, false) and clinic_reception.is_basic_service(s.department, s.name)
   where p.workspace_id = ws and p.active and exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p.doctor_key and c.status = 'active' and d between c.valid_from and c.valid_to)
     and clinic_reception.pair_contract_problem(p.id, s.code, d) = 'none' and clinic_reception.pair_right_services(p.id, s.code, d) <> '' limit 1;
  select p.id pid, s.id sid, s.code, s.department into g from clinic_reception.providers p join clinic_reception.services s on s.workspace_id = ws and s.active and s.department = p.department
   where p.workspace_id = ws and p.active and nullif(btrim(coalesce(p.doctor_key, '')), '') is not null and clinic_reception.pair_contract_problem(p.id, s.code, d) is null limit 1;
  select count(*) into n from pr_old; select count(*) into diff from pr_old q where clinic_reception.provider_serves_code(q.provider_id, null, q.code, d) is distinct from clinic_reception.provider_serves_code_before_contract(q.provider_id, null, q.code, d);
  insert into pr_out values (4, 'switch off: the booking gate answers as before', diff = 0, n || ' pairs, different ' || diff);
  if x.pid is null then insert into pr_out values (5, 'INFO no doctor has such a gap on a consult today', true, null); else
    select a1.id, a1.user_id into a from public.admins a1 join clinic_reception.members m on m.admin_id = a1.id and m.workspace_id = ws and 'book' = any(m.capabilities) where a1.active and a1.role = 'reception' and a1.user_id is not null
      and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a1.id and e.role in ('super_admin', 'general_manager', 'financial_manager', 'head_nursing', 'accountant', 'owner')) order by a1.id limit 1;
    select q.id into pat from clinic_reception.patients q where q.workspace_id = ws and q.patient_id is not null and not exists (select 1 from clinic_reception.appointments z where z.patient_id = q.id and z.starts_at > now() - interval '2 days') order by q.id limit 1;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', a.user_id, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', a.user_id::text, true);
    begin perform public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pat, 'provider_id', x.pid, 'service_id', x.sid, 'source', 'walk_in', 'same_day_ok', true), gen_random_uuid()); off_ := 'booked'; raise exception using errcode = 'P0099'; exception when sqlstate 'P0099' then null; when others then off_ := sqlerrm; end;
    update clinic_reception.settings set doctor_contract_rule = 'refuse' where id;
    begin perform public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pat, 'provider_id', x.pid, 'service_id', x.sid, 'source', 'walk_in', 'same_day_ok', true), gen_random_uuid()); on_ := 'booked'; raise exception using errcode = 'P0099'; exception when sqlstate 'P0099' then null; when others then on_ := sqlerrm; end;
    insert into pr_out values (5, 'switch on: reception''s booking of the gap is refused with the plain message', on_ like '%مالوش عقد أتعاب على خدمة%', on_), (6, 'INFO the same booking with the switch off', true, off_),
      (7, 'switch on: the gate refuses the gap and keeps a good pair', not clinic_reception.provider_serves_code(x.pid, x.department, x.code, d) and (g.pid is null or clinic_reception.provider_serves_code(g.pid, g.department, g.code, d) = clinic_reception.provider_serves_code_before_contract(g.pid, g.department, g.code, d)), null),
      (8, 'switch on: a unit without a doctor is as before', not exists (select 1 from clinic_reception.providers u where u.workspace_id = ws and u.active and nullif(btrim(coalesce(u.doctor_key, '')), '') is null and clinic_reception.pair_refused(u.id, x.code, d) is not null), null);
  end if;
end $do$;
-- the automatic pick for Masa bookings, with the switch ON: never outside the doctor's departments
update clinic_reception.settings set doctor_contract_rule = 'refuse' where id;
-- >>> BEGIN masa-auto-service-check (same text in tests/masa-auto-service-live-check.sql; CI: tests/masa-auto-service-guard.cjs) <<<
-- Re-runs the auto picker on the REAL Masa bookings of the last 7 days and compares the department of the picked service with
-- the doctor's own departments (home / provider_departments / scope row). Expected: 0 outside. Reads only.
create function pg_temp.masa_chk_member(p_provider uuid, p_department text, p_code text) returns boolean language sql stable as $f$
  select exists (select 1 from clinic_reception.providers p where p.id = p_provider and p.department = p_department)
      or exists (select 1 from clinic_reception.provider_departments d where d.provider_id = p_provider and d.department = p_department)
      or exists (select 1 from clinic_reception.provider_service_scopes sc where sc.provider_id = p_provider and sc.service_code = p_code)
$f$;
create temp table masa_chk as
  with pairs as (select e.provider_id, e.needed_service, count(*) n from clinic_reception.external_bookings e
                  where e.source = 'masa' and e.created_at >= now() - interval '7 days' and e.provider_id is not null group by 1, 2)
  select x.provider_id, x.needed_service, x.n, s.department svc_dept, s.code, s.name svc_name, s.is_home, s.placeholder
    from (select pr.provider_id, pr.needed_service, pr.n, clinic_reception.auto_time_service(p.workspace_id, pr.provider_id, pr.needed_service) svc
            from pairs pr join clinic_reception.providers p on p.id = pr.provider_id) x
    left join clinic_reception.services s on s.id = x.svc;
create temp table masa_chk_result(n serial, step text, expected text, actual text, ok boolean);
insert into masa_chk_result(step, expected, actual, ok)
select 'masa check: Masa bookings of the last 7 days re-picked (once per doctor + Masa text)', '> 0 (info)',
       coalesce(sum(n), 0) || ' bookings / ' || count(*) || ' pairs (' || coalesce(sum(n) filter (where code is null), 0) || ' → wait for staff)', true from masa_chk;
insert into masa_chk_result(step, expected, actual, ok)
select 'masa check: picked service outside the doctor''s departments', '0', coalesce(sum(n), 0)::text, coalesce(sum(n), 0) = 0
  from masa_chk where code is not null and not pg_temp.masa_chk_member(provider_id, svc_dept, code);
insert into masa_chk_result(step, expected, actual, ok)
select 'masa check: picked a home / placeholder / non-consult service for a consult text', '0', coalesce(sum(n), 0)::text, coalesce(sum(n), 0) = 0
  from masa_chk c
 where c.code is not null and clinic_reception.consult_kind(c.needed_service) is not null
   and (c.is_home or coalesce(c.placeholder, false) or not clinic_reception.consult_pickable(c.svc_name));
-- >>> END masa-auto-service-check <<<
insert into pr_out select 9, step, ok, actual from masa_chk_result;
-- the same Masa texts picked again with the switch OFF, in the same run: how many wait for staff without the rule, and exactly which pairs the switch changes
update clinic_reception.settings set doctor_contract_rule = 'off' where id;
create temp table masa_off on commit drop as
  select c.provider_id, c.needed_service, c.n, c.code on_code, c.svc_name on_name, s.code off_code, s.name off_name, s.price off_price, (select v.price from clinic_reception.services v where v.workspace_id = p.workspace_id and v.code = c.code and v.active) on_price, p.name doctor
    from masa_chk c join clinic_reception.providers p on p.id = c.provider_id left join clinic_reception.services s on s.id = clinic_reception.auto_time_service(p.workspace_id, c.provider_id, c.needed_service);
insert into pr_out select 10, 'INFO Masa last 7 days: waiting for staff, switch off → on', true, coalesce(sum(n) filter (where off_code is null), 0) || ' → ' || coalesce(sum(n) filter (where on_code is null), 0) || ' of ' || sum(n) || ' bookings; changed by the switch: ' || coalesce(sum(n) filter (where off_code is distinct from on_code), 0) || ' bookings / ' || count(*) filter (where off_code is distinct from on_code) || ' pairs' from masa_off;
insert into pr_out select 11, 'INFO the switch stops the automatic pick', true, doctor || ' · ' || off_code || ' «' || off_name || '» · ' || sum(n) || ' bookings · ' || coalesce((select clinic_reception.pair_contract_problem(m.provider_id, m.off_code, clinic_reception.today())), 'contract ok') from masa_off m where off_code is not null and on_code is null group by provider_id, doctor, off_code, off_name;
insert into pr_out select 12, 'INFO the switch makes the automatic pick choose ANOTHER service', true, doctor || ' · ' || coalesce(off_code || ' ' || off_price, 'none') || ' → ' || on_code || ' ' || on_price || ' · ' || sum(n) || ' bookings' from masa_off where on_code is not null and off_code is distinct from on_code group by doctor, off_code, off_price, on_code, on_price;
select n, chk, ok, detail from pr_out order by n, detail;
rollback;
