-- «خصم الباكج القديم» (owner 2026-12-05, via main chat 7: «صلّح خصم الباكدج القديم»). منى (P-2026-002147): a package sold on
-- «جلسة علاج طبيعي» at 400 could not be deducted on a session added today at 500: services are VERSIONED (a price change makes a
-- new active row with the same code and name), the package keeps the version it was sold on, «+ إضافة خدمة» offers only the
-- current one, and order_use_package refused «الجلسة دي لخدمة تانية» (en.service_id <> o.service_id).
-- Now the same service across price versions = the same service CODE in the same workspace:
-- 1. clinic_reception.same_service_code(a, b): true when both service rows share workspace and code.
-- 2. clinic_reception.order_use_package_before_pulse: the service check accepts the same code (anchored in-place patch, 1 match).
--    Everything after it is unchanged: the order takes the package session's value as its price (patient pays 0), the session is
--    used once, patient / package / expiry / discount / insurance checks stay.
-- 3. clinic_reception.order_use_package (pulse wrapper): the «open pulse service takes the remaining pulses» step accepts the same code.
-- 4. The patient's session list (clinic_reception_legacy_packages, inner body): each session also carries its service 'code', so the
--    «اخصم جلسة» window pairs by code.
-- No new table, no data change. Rollback: supabase/rollbacks/20261205470000_package_same_service_code.rollback.sql (restores the saved
-- definitions). Live dry-run (rolled back): tests/package-same-service-code-live-rollback.sql

begin;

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

commit;
