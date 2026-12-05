-- Live dry-run for 20261205310000_contract_name_from_hr.sql + the one-time scripts/sql/contract-names-hr-2026-12-04.sql. ONE transaction ending
-- in ROLLBACK, run as postgres; the RPC calls run as the REAL owner account (admin bd5a528f…) in an authenticated window. Nothing is kept.
-- Expected VERDICT: PASS (9/9).
begin;
select set_config('nm_live.in_txn', 'yes', true);
create temp table nm_res(n serial, step text, ok boolean, detail text);
grant select, insert on nm_res to authenticated; grant usage on sequence nm_res_n_seq to authenticated;
do $p$ begin if current_setting('nm_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if; end $p$;

-- >>> migration body >>>


do $$ begin
  if to_regclass('clinic_finance.doctor_contracts') is null or to_regclass('clinic_people.people') is null then raise exception 'doctor_contracts / people مش موجودين'; end if;
  if to_regprocedure('clinic_finance.hr_contract_name(text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_finance.hr_contract_name(p_code text) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select nullif(btrim(p.full_name), '') from clinic_people.people p where p.code = btrim(p_code) limit 1
$$;
revoke all on function clinic_finance.hr_contract_name(text) from public, anon, authenticated;

create function clinic_finance.contract_name_from_hr() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  new.doctor_name := coalesce(clinic_finance.hr_contract_name(new.doctor_key), new.doctor_name);
  return new;
end $$;
revoke all on function clinic_finance.contract_name_from_hr() from public, anon, authenticated;

create trigger doctor_contracts_name_from_hr before insert on clinic_finance.doctor_contracts
  for each row execute function clinic_finance.contract_name_from_hr();

-- <<< migration body <<<

do $t$
declare owner_u uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92');
  sc text := (select service_scope from clinic_finance.doctor_contracts where doctor_key = 'EMP-000036' order by created_at desc limit 1);
  tk uuid := gen_random_uuid(); tk2 uuid := gen_random_uuid(); v uuid; v2 uuid; v3 uuid; c clinic_finance.doctor_contracts%rowtype; e text;
  pl jsonb;
begin
  pl := jsonb_build_object('doctor_key', 'EMP-000036', 'doctor_name', 'اسم مكتوب غلط', 'scope', sc, 'from', '2099-01-01', 'to', '2099-12-31', 'rate', 20,
    'basis', 'performed', 'base_scope', 'service', 'deduction', 'none', 'refund_policy', 'proportional_revenue', 'reference', 'تجربة توحيد الأسماء');
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', owner_u::text, true);
  execute 'set local role authenticated';
  begin v := public.clinic_finance_doctor_command('contract', pl, tk); v2 := public.clinic_finance_doctor_command('contract', pl, tk);
  exception when others then e := sqlstate || ' ' || left(sqlerrm, 100); end;
  execute 'reset role';
  select * into c from clinic_finance.doctor_contracts where id = v;
  insert into nm_res(step, ok, detail) values ('new contract takes the HR name', e is null and c.doctor_name = (select full_name from clinic_people.people where code = 'EMP-000036'), coalesce(e, c.doctor_name));
  insert into nm_res(step, ok, detail) values ('payload untouched (typed name kept)', c.payload->>'doctor_name' = 'اسم مكتوب غلط', coalesce(c.payload->>'doctor_name', 'null'));
  insert into nm_res(step, ok, detail) values ('same token replay returns the same contract', v2 = v, coalesce(v2::text, 'null'));
  -- a key that is not in HR keeps the typed name
  execute 'set local role authenticated'; e := null;
  begin v3 := public.clinic_finance_doctor_command('contract', pl || jsonb_build_object('doctor_key', 'ZZ-NOHR-TEST', 'doctor_name', 'د. خارجي تجربة'), tk2);
  exception when others then e := sqlstate || ' ' || left(sqlerrm, 100); end;
  execute 'reset role';
  insert into nm_res(step, ok, detail) values ('key not in HR keeps the typed name', e is null and (select doctor_name from clinic_finance.doctor_contracts where id = v3) = 'د. خارجي تجربة', coalesce(e, ''));
  delete from clinic_finance.doctor_contracts where id in (v, v3);
end $t$;

-- >>> one-time script body (without its own begin / rollback) >>>

create temp table nm_keys(code text primary key, hr text not null) on commit drop;
insert into nm_keys values
  ('EMP-000006', 'خلود علاء الدين شلتوت'), ('EMP-000023', 'د.شادي حسام'), ('EMP-000031', 'د.أحمد سمير'),
  ('EMP-000035', 'د.شيماء خليفة'), ('EMP-000036', 'د.داليا سعيد'), ('EMP-000038', 'د.عمر خالد');
do $$ declare bad text; begin
  select string_agg(k.code, ', ') into bad from nm_keys k left join clinic_people.people p on p.code = k.code where p.full_name is distinct from k.hr;
  if bad is not null then raise exception 'اسم الموارد البشرية اتغير لـ: % — راجع قبل التشغيل', bad; end if;
end $$;

select 'BEFORE' phase, c.doctor_key, c.doctor_name, c.payload->>'doctor_name' payload_name, count(*) n
  from clinic_finance.doctor_contracts c join nm_keys k on k.code = c.doctor_key
 where c.doctor_name is distinct from k.hr or (c.payload ? 'doctor_name' and c.payload->>'doctor_name' is distinct from k.hr)
 group by 2, 3, 4 order by 2, 3;

with ch as (
  update clinic_finance.doctor_contracts c
     set doctor_name = k.hr,
         payload = case when c.payload ? 'doctor_name' then jsonb_set(c.payload, '{doctor_name}', to_jsonb(k.hr)) else c.payload end
    from nm_keys k
   where k.code = c.doctor_key
     and (c.doctor_name is distinct from k.hr or (c.payload ? 'doctor_name' and c.payload->>'doctor_name' is distinct from k.hr))
  returning c.doctor_key, c.id)
insert into clinic_finance.audit(actor, action, entity_id, detail)
select 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', 'doctor_contract_name_unify', min(ch.id::text)::uuid,
       jsonb_build_object('doctor_key', ch.doctor_key, 'hr_name', (select hr from nm_keys where code = ch.doctor_key), 'rows', count(*),
                          'reason', 'قرار المالك 2026-12-04: نوحد الأسماء على اسم الموارد البشرية')
  from ch group by ch.doctor_key;

select 'AFTER' phase, c.doctor_key, c.doctor_name, count(*) n, count(*) filter (where c.payload ? 'doctor_name' and c.payload->>'doctor_name' <> c.doctor_name) payload_mismatch
  from clinic_finance.doctor_contracts c where c.doctor_key in (select code from nm_keys) or c.doctor_key in ('EMP-000044', 'EMP-000048')
 group by 2, 3 order by 2, 3;
select 'AUDIT' phase, detail from clinic_finance.audit where action = 'doctor_contract_name_unify' and created_at >= now() - interval '1 minute' order by id;
-- <<< one-time script body <<<

do $c$ begin
  insert into nm_res(step, ok, detail) select 'script: 6 keys now one HR name each', count(*) = 0, coalesce(string_agg(distinct c.doctor_key, ', '), '')
    from clinic_finance.doctor_contracts c join clinic_people.people p on p.code = c.doctor_key
   where c.doctor_key in ('EMP-000006','EMP-000023','EMP-000031','EMP-000035','EMP-000036','EMP-000038')
     and (c.doctor_name <> p.full_name or (c.payload ? 'doctor_name' and c.payload->>'doctor_name' <> p.full_name));
  insert into nm_res(step, ok, detail) select 'script: EMP-000044 / 000048 left as they were (2 spellings each)',
    (select count(distinct doctor_name) from clinic_finance.doctor_contracts where doctor_key = 'EMP-000044') = 2
    and (select count(distinct doctor_name) from clinic_finance.doctor_contracts where doctor_key = 'EMP-000048') = 2, '';
  insert into nm_res(step, ok, detail) select 'script: one audit row per key (6)', count(*) = 6, count(*)::text
    from clinic_finance.audit where action = 'doctor_contract_name_unify' and created_at >= now() - interval '5 minutes';
end $c$;

-- >>> rollback body >>>

drop trigger if exists doctor_contracts_name_from_hr on clinic_finance.doctor_contracts;
drop function if exists clinic_finance.contract_name_from_hr();
drop function if exists clinic_finance.hr_contract_name(text);
-- <<< rollback body <<<
do $r$ begin
  insert into nm_res(step, ok, detail) values ('rollback body: trigger + functions gone', not exists (select 1 from pg_trigger where tgname = 'doctor_contracts_name_from_hr')
    and to_regprocedure('clinic_finance.hr_contract_name(text)') is null and to_regprocedure('clinic_finance.contract_name_from_hr()') is null, '');
  insert into nm_res(step, ok, detail) values ('other contract triggers still there (4)', (select count(*) from pg_trigger where tgrelid = 'clinic_finance.doctor_contracts'::regclass and not tgisinternal) = 4, '');
end $r$;

select n, step, ok, detail from nm_res order by n;
select case when bool_and(ok) and count(*) = 9 then 'VERDICT: PASS' else 'VERDICT: FAIL' end || ' (' || count(*) filter (where ok) || '/' || count(*) || ')' verdict from nm_res;
rollback;
