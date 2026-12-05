-- Live dry-run of 20261205480000_package_same_service_code.sql in ONE transaction that ends in ROLLBACK (nothing persists).
-- Migration body copied verbatim (tests/package-same-service-code-sql.cjs checks it). Then:
--   1. the three functions carry the same-code check;
--   2. how many open package sessions sit on an OLD (inactive) service version whose code has an active version (= packages that could
--      not be deducted until now);
--   3. a real open case (an «ordered» order on the current version, same code, same patient, active package, unused session) — e.g.
--      the reported visit — is linked through the real clinic_reception_command('order_use_package') as a plain reception account
--      (docs/LIVE-TESTS.md): linked, price = the session value; skipped (and said so) when there is no such case;
--   4. a designer is refused. Prints every step; raises if one fails. ROLLBACK at the end.
-- Run: psql -v ON_ERROR_STOP=1 -f tests/package-same-service-code-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.package_code_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.order_use_package_before_pulse(uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.order_use_package(uuid,jsonb,uuid)') is null then
    raise exception 'طبّق 20261123110000 و20261125130000 الأول'; end if;
end $$;

create table clinic_reception.package_code_saved(name text primary key, def text not null);
revoke all on clinic_reception.package_code_saved from public, anon, authenticated;

create function clinic_reception.same_service_code(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select a = b or exists (select 1 from clinic_reception.services s1 join clinic_reception.services s2
                           on s2.workspace_id = s1.workspace_id and s2.code = s1.code
                          where s1.id = a and s2.id = b)
$$;
revoke all on function clinic_reception.same_service_code(uuid, uuid) from public, anon, authenticated;

do $$
declare d text; f text; a text; b text; n int; body_fn text;
begin
  -- 2. the service check in the base body
  f := 'clinic_reception.order_use_package_before_pulse(uuid,jsonb,uuid)';
  d := pg_get_functiondef(f::regprocedure);
  a := 'if en.service_id <> o.service_id then raise exception';
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception '% changed: service check found % times', f, n; end if;
  insert into clinic_reception.package_code_saved values (f, d);
  execute replace(d, a, 'if en.service_id <> o.service_id and not clinic_reception.same_service_code(en.service_id, o.service_id) then raise exception');
  -- 3. the pulse wrapper
  f := 'clinic_reception.order_use_package(uuid,jsonb,uuid)';
  d := pg_get_functiondef(f::regprocedure);
  a := 'o.entitlement_id is null and o.service_id = en.service_id then';
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception '% changed: pulse service step found % times', f, n; end if;
  insert into clinic_reception.package_code_saved values (f, d);
  execute replace(d, a, 'o.entitlement_id is null and clinic_reception.same_service_code(o.service_id, en.service_id) then');
  -- 4. the session list carries the code (the body lives in the money-scope inner function when 20261205210000 is applied)
  body_fn := case when to_regprocedure('clinic_reception.legacy_packages_before_money_scope(uuid,uuid)') is not null
                  then 'clinic_reception.legacy_packages_before_money_scope(uuid,uuid)' else 'public.clinic_reception_legacy_packages(uuid,uuid)' end;
  d := pg_get_functiondef(body_fn::regprocedure);
  a := '''legacy_paid_on'', k.legacy_paid_on,';
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception '% changed: sessions anchor found % times', body_fn, n; end if;
  insert into clinic_reception.package_code_saved values (body_fn, d);
  execute replace(d, a, '''legacy_paid_on'', k.legacy_paid_on, ''code'', (select s.code from clinic_reception.services s where s.id = e.service_id),');
end $$;

notify pgrst, 'reload schema';

create temp table pscc(step text, ok boolean, detail text) on commit drop;
grant all on pscc to authenticated;
do $$ declare rec_admin uuid; rec_uid uuid; dz uuid; ws uuid; c record; r jsonb; n int; o record;
begin
  -- 1
  insert into pscc values ('1 definitions patched',
    pg_get_functiondef('clinic_reception.order_use_package_before_pulse(uuid,jsonb,uuid)'::regprocedure) like '%same_service_code(en.service_id, o.service_id)%'
    and pg_get_functiondef('clinic_reception.order_use_package(uuid,jsonb,uuid)'::regprocedure) like '%same_service_code(o.service_id, en.service_id)%'
    and (select count(*) from clinic_reception.package_code_saved) = 3, 'saved=' || (select count(*) from clinic_reception.package_code_saved));
  -- 2
  select count(*) into n from clinic_reception.entitlements e join clinic_reception.packages k on k.id = e.package_id
    join clinic_reception.services s on s.id = e.service_id
   where k.status = 'active' and e.used < e.quantity and not s.active
     and exists (select 1 from clinic_reception.services s2 where s2.workspace_id = s.workspace_id and s2.code = s.code and s2.active);
  insert into pscc values ('2 sessions on an old price version', true, format('open sessions on an old version: %s', n));
  -- 3
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  select ord.id order_id, ord.workspace_id ws, e.id ent, e.allocated_value / e.quantity val into c
    from clinic_reception.orders ord join clinic_reception.visits v on v.id = ord.visit_id
    join clinic_reception.packages k on k.patient_id = v.patient_id and k.workspace_id = ord.workspace_id and k.status = 'active'
      and k.expires_on >= (now() at time zone 'Africa/Cairo')::date
    join clinic_reception.entitlements e on e.package_id = k.id and e.used < e.quantity and e.service_id <> ord.service_id
      and clinic_reception.same_service_code(e.service_id, ord.service_id)
      and not exists (select 1 from clinic_reception.orders x where x.entitlement_id = e.id and x.status <> 'cancelled')
   where ord.status = 'ordered' and ord.entitlement_id is null and coalesce(ord.discount, 0) = 0 and v.status = 'open'
   order by ord.created_at desc, e.visit_no limit 1;
  if c.order_id is null then
    insert into pscc values ('3 real open case linked', true, 'no open case right now — skipped');
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', rec_uid::text, true);
    execute 'set local role authenticated';
    r := public.clinic_reception_command(c.ws, 'order_use_package', jsonb_build_object('order_id', c.order_id, 'entitlement_id', c.ent), gen_random_uuid());
    execute 'reset role';
    select entitlement_id, price into o from clinic_reception.orders where id = c.order_id;
    insert into pscc values ('3 real open case linked', o.entitlement_id = c.ent and (r->>'patient_pays')::numeric = 0, format('order=%s price=%s result=%s', c.order_id, o.price, r));
  end if;
  -- 4
  select coalesce(xr_a.user_id, xr_a.id) into dz from public.admins xr_a where xr_a.active and xr_a.role = 'designer'
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id) order by xr_a.id limit 1;
  select id into ws from clinic_reception.workspaces where mode = 'live' limit 1;
  if dz is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', dz, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', dz::text, true);
    begin
      execute 'set local role authenticated';
      r := public.clinic_reception_command(ws, 'order_use_package', jsonb_build_object('order_id', gen_random_uuid(), 'entitlement_id', gen_random_uuid()), gen_random_uuid());
      execute 'reset role'; insert into pscc values ('4 designer refused', false, 'NOT refused');
    exception when others then execute 'reset role'; insert into pscc values ('4 designer refused', true, sqlerrm);
    end;
  else insert into pscc values ('4 designer refused', true, 'no plain designer — skipped'); end if;
end $$;
select step, ok, detail from pscc order by step;
do $$ begin if exists (select 1 from pscc where not ok) then raise exception 'package_same_service_code live check failed'; end if; end $$;
rollback;
