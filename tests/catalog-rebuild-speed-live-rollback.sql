-- Live dry-run of 20261223060000_catalog_rebuild_speed — ONE transaction ending in ROLLBACK, as postgres. It forces a full rebuild twice (old code, then
-- new code), each undone at once, and compares time and result. It holds the live reception workspace row for the whole run (about 30-60 s):
-- run it when nobody is at the desk. Prints counts and times only.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '180s';
create temp table cs_r(k text, ms int, h text);
create temp table cs_f as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m from pg_proc p join pg_namespace s on s.oid = p.pronamespace
  where s.nspname = 'clinic_reception' and position('update clinic_reception.services set active=false where workspace_id=p_workspace and (pricing_service_id=x.id or code=x.booking_code);' in p.prosrc) > 0;
do $p$ declare w uuid; t0 timestamptz; ms int := 0; h text; begin
  begin
    for w in select id from clinic_reception.workspaces where mode = 'live' loop
      update clinic_reception.services set source_fingerprint = 'probe' where workspace_id = w and active and pricing_service_id is not null;
      t0 := clock_timestamp(); perform clinic_reception.sync_catalog(w); ms := greatest(ms, (extract(epoch from clock_timestamp() - t0) * 1000)::int);
    end loop;
    h := (select md5(string_agg(concat_ws('|', workspace_id, code, version, name, price, active, is_home, nursing, bom), ',' order by workspace_id, code, version)) from clinic_reception.services)
      || (select md5(coalesce(string_agg(concat_ws('|', workspace_id, code, version, price, active), ',' order by workspace_id, code, version), '')) from clinic_reception.package_templates);
    raise exception 'undo';
  exception when raise_exception then if sqlerrm <> 'undo' then raise; end if; end;
  insert into cs_r values ('before', ms, h);
end $p$;
do $$ declare n int; begin
  if to_regclass('clinic_reception.catalog_speed_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'clinic_reception' and position('update clinic_reception.services set active=false where workspace_id=p_workspace and (pricing_service_id=x.id or code=x.booking_code);' in p.prosrc) > 0;
  if n <> 1 then raise exception 'سطر إيقاف النسخة القديمة في مزامنة الكتالوج موجود في % دالة (المتوقع 1)', n; end if;
end $$;
-- >>> body >>>
create table clinic_reception.catalog_speed_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.catalog_speed_saved_defs enable row level security;
revoke all on clinic_reception.catalog_speed_saved_defs from public, anon, authenticated;
create index reception_service_code_version on clinic_reception.services(workspace_id, code, version desc);
do $$ declare fn oid; d text; a constant text := 'update clinic_reception.services set active=false where workspace_id=p_workspace and (pricing_service_id=x.id or code=x.booking_code);';
  b constant text := 'update clinic_reception.services set active=false where workspace_id=p_workspace and active and (pricing_service_id=x.id or code=x.booking_code);'; begin
  select p.oid into fn from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'clinic_reception' and position(a in p.prosrc) > 0;
  d := pg_get_functiondef(fn);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'السطر مكرر جوه الدالة'; end if;
  insert into clinic_reception.catalog_speed_saved_defs values (fn::regprocedure::text, d);
  execute replace(d, a, b);
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $p$ declare w uuid; t0 timestamptz; ms int := 0; h text; begin
  begin
    for w in select id from clinic_reception.workspaces where mode = 'live' loop
      update clinic_reception.services set source_fingerprint = 'probe' where workspace_id = w and active and pricing_service_id is not null;
      t0 := clock_timestamp(); perform clinic_reception.sync_catalog(w); ms := greatest(ms, (extract(epoch from clock_timestamp() - t0) * 1000)::int);
    end loop;
    h := (select md5(string_agg(concat_ws('|', workspace_id, code, version, name, price, active, is_home, nursing, bom), ',' order by workspace_id, code, version)) from clinic_reception.services)
      || (select md5(coalesce(string_agg(concat_ws('|', workspace_id, code, version, price, active), ',' order by workspace_id, code, version), '')) from clinic_reception.package_templates);
    raise exception 'undo';
  exception when raise_exception then if sqlerrm <> 'undo' then raise; end if; end;
  insert into cs_r values ('after', ms, h);
end $p$;
create temp table cs_o(chk text, ok boolean, detail text);
insert into cs_o select '01 full rebuild now under 8 s', a.ms < 8000, b.ms || ' ms → ' || a.ms || ' ms · services rows ' || (select count(*) from clinic_reception.services) || ', active '
    || (select count(*) from clinic_reception.services where active) || ' · active packages ' || (select count(*) from clinic_reception.package_templates where active) from cs_r b, cs_r a where b.k = 'before' and a.k = 'after';
insert into cs_o select '02 same catalogue as the old code builds', b.h = a.h, null from cs_r b, cs_r a where b.k = 'before' and a.k = 'after';
-- >>> rollback >>>
do $$ declare d text; begin
  for d in select def from clinic_reception.catalog_speed_saved_defs loop execute d; end loop;
end $$;
drop index clinic_reception.reception_service_code_version;
drop table clinic_reception.catalog_speed_saved_defs;
-- <<< rollback <<<
insert into cs_o select '03 rollback restores the body', bool_and(md5(pg_get_functiondef(sig::regprocedure)) = m), count(*) || ' function' from cs_f;
select * from cs_o order by chk;
rollback;
