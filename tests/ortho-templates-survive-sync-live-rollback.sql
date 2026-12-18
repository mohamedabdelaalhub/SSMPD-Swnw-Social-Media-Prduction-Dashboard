-- Live dry-run of 20261216580000_ortho_templates_survive_sync — ONE transaction ending in ROLLBACK (nothing kept).
-- 1) baseline: run the CURRENT sync_catalog on the live workspace and count the active templates (non-ORTHO / ORTHO);
-- 2) apply the body; 3) run the patched sync again: ORTHO-0000131..134 must be active and every other template exactly as in 1).
-- Output: one table + «999 all checks»; a failure prints its sub-condition first (≤ 150 chars).
begin;
set local statement_timeout = '180s';
create temp table os_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table os_base(id uuid primary key, active boolean) on commit drop;
do $pre$
declare ws uuid; e text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() order by created_at limit 1;
  begin perform clinic_reception.sync_catalog(ws); exception when others then e := left(sqlstate || ' ' || sqlerrm, 140); end;
  insert into os_base select id, active from clinic_reception.package_templates where workspace_id = ws and code not like 'ORTHO-%';
  insert into os_res(chk, ok, detail) values ('00 baseline sync (current function) on the live workspace', e is null,
    coalesce(e, 'ws ' || left(ws::text, 8) || ' · other templates active ' || (select count(*) from os_base where active)
      || ' · ORTHO active ' || (select count(*) from clinic_reception.package_templates where workspace_id = ws and code like 'ORTHO-%' and active)));
end $pre$;

-- >>> body >>>

do $$ declare d text; a constant text := 'update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and (r.pricing_package_id is null or not exists('; begin
  if to_regclass('clinic_reception.ortho_sync_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'package_templates' and column_name = 'orthodontic') then
    raise exception 'عمود orthodontic مش موجود'; end if;
  d := pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then
    raise exception 'سطر إيقاف القوالب في sync_catalog اتغيّر (md5 %)', md5(d); end if;
end $$;

create table clinic_reception.ortho_sync_saved_defs(name text primary key, def text not null);
alter table clinic_reception.ortho_sync_saved_defs enable row level security;
revoke all on clinic_reception.ortho_sync_saved_defs from public, anon, authenticated;
insert into clinic_reception.ortho_sync_saved_defs values ('sync_catalog', pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure));

do $$ declare d text := pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure); begin
  execute replace(d,
    'update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and (r.pricing_package_id is null or not exists(',
    'update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and not (r.pricing_package_id is null and coalesce(r.orthodontic,false)) and (r.pricing_package_id is null or not exists(');
end $$;

-- the latest version of each manual ortho template comes back (they were switched off by the sync, not by a person)
update clinic_reception.package_templates t set active = true
 where t.code like 'ORTHO-%' and t.pricing_package_id is null and t.orthodontic and not t.active
   and t.version = (select max(x.version) from clinic_reception.package_templates x where x.workspace_id = t.workspace_id and x.code = t.code)
   and not exists (select 1 from clinic_reception.package_templates y where y.workspace_id = t.workspace_id and y.code = t.code and y.active);
-- <<< body <<<

do $post$
declare ws uuid; e text; d text := pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure);
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() order by created_at limit 1;
  insert into os_res(chk, ok, detail) values ('01 retire line patched once', position('not (r.pricing_package_id is null and coalesce(r.orthodontic,false))' in d) > 0, 'md5 ' || md5(d));
  insert into os_res(chk, ok, detail) values ('02 after apply: ORTHO-0000131..134 active (latest version)',
    (select count(distinct code) from clinic_reception.package_templates where workspace_id = ws and active and code in ('ORTHO-0000131','ORTHO-0000132','ORTHO-0000133','ORTHO-0000134')) = 4,
    coalesce((select string_agg(code || ' v' || version || ' ' || active, ', ' order by code, version) from clinic_reception.package_templates where workspace_id = ws and code like 'ORTHO-%'), 'none'));
  begin perform clinic_reception.sync_catalog(ws); exception when others then e := left(sqlstate || ' ' || sqlerrm, 140); end;
  insert into os_res(chk, ok, detail) values ('03 patched sync runs', e is null, coalesce(e, 'ok'));
  insert into os_res(chk, ok, detail) values ('04 after the sync: the 4 ORTHO templates are still active',
    (select count(distinct code) from clinic_reception.package_templates where workspace_id = ws and active and code in ('ORTHO-0000131','ORTHO-0000132','ORTHO-0000133','ORTHO-0000134')) = 4,
    coalesce((select string_agg(code || ' ' || active, ', ' order by code) from clinic_reception.package_templates where workspace_id = ws and code like 'ORTHO-%' and version = (select max(version) from clinic_reception.package_templates x where x.workspace_id = ws and x.code = package_templates.code)), 'none'));
  insert into os_res(chk, ok, detail) values ('05 every other template exactly as after the baseline sync',
    not exists (select 1 from os_base b left join clinic_reception.package_templates t on t.id = b.id where t.active is distinct from b.active)
    and (select count(*) from clinic_reception.package_templates where workspace_id = ws and code not like 'ORTHO-%' and active) = (select count(*) from os_base where active),
    'changed ' || (select count(*) from os_base b left join clinic_reception.package_templates t on t.id = b.id where t.active is distinct from b.active)
    || ' · active now ' || (select count(*) from clinic_reception.package_templates where workspace_id = ws and code not like 'ORTHO-%' and active));
end $post$;

insert into os_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 6, count(*) filter (where ok) || '/' || count(*) from os_res;
select n, chk, ok, detail from os_res order by n;
rollback;
