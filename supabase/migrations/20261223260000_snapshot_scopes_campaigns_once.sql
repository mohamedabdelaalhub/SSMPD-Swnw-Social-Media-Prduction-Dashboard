-- Speed of the reception snapshot, same data (live profile 2026-12-23 after 20261223240000: 3.49 s; the doctors' scope rule ≈ 0.74 s, 323 calls of
-- its 7 layers; the campaign rule ≈ 0.23 s, 4,211 calls). Nothing is removed and no rule changes:
--   1. provider_service_scopes: the contract part of the rule (exactly one active matching contract) is read once for all doctors. A scope row that
--      the first checks (20261214970000) and the contract do not settle can still be allowed only by a placeholder service, the ER nursing
--      provider, or a code with no service row: those run the full rule as before; for any other row the full rule answers no.
--   2. campaigns: a service outside the campaign's departments is always refused («department»), so the per-service rule runs only on the
--      services of those departments.
-- Anchored patches (each anchor once), old bodies saved. create or replace keeps the grants.
-- Rollback: supabase/rollbacks/20261223260000_snapshot_scopes_campaigns_once.rollback.sql — live dry-run: tests/snapshot-scopes-campaigns-live-rollback.sql
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
do $$ begin if to_regclass('clinic_reception.snapshot_once_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
-- >>> body >>>
create table clinic_reception.snapshot_once_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.snapshot_once_saved_defs enable row level security;
revoke all on clinic_reception.snapshot_once_saved_defs from public, anon, authenticated;
do $do$
declare r record; d text; n int; i int;
begin
  for r in select * from (values
    ('clinic_reception.snapshot_before_closures(uuid,date,date)', array[
$o1$     or clinic_reception.has_provider_service_scope(scope.provider_id,scope.service_code,p_from)
$o1$, $n1$     or (p.active and nullif(btrim(coalesce(scope.service_code,'')),'') is not null and exists(select 1 from one_contract oc where oc.provider_id=scope.provider_id and oc.service_code=scope.service_code))
     or ((sv.department is null or p.department='التمريض' or exists(select 1 from clinic_reception.services ph where ph.workspace_id=p.workspace_id and ph.placeholder and ph.code=scope.service_code))
         and clinic_reception.has_provider_service_scope(scope.provider_id,scope.service_code,p_from))
$n1$,
$o2$ return result||jsonb_build_object('provider_service_scopes',coalesce((
  select jsonb_object_agg(provider_id,codes)
$o2$, $n2$ return result||jsonb_build_object('provider_service_scopes',coalesce((
  with one_contract as materialized (
   -- the contract part of the scope rule (has_provider_service_scope_contract), once for all doctors: exactly one active matching contract
   select k.provider_id,k.service_code from clinic_reception.provider_service_scopes k
   join clinic_reception.providers p on p.id=k.provider_id and p.active and p.workspace_id=p_workspace
   join clinic_finance.doctor_contracts c on c.doctor_key=p.doctor_key and c.service_scope=k.service_code
   where c.status='active' and p_from between c.valid_from and c.valid_to and c.basis='performed' and c.base_scope='service' and c.deduction in ('none','cost')
   group by k.provider_id,k.service_code having count(*)=1)
  select jsonb_object_agg(provider_id,codes)
$n2$]),
    ('clinic_reception.desk_campaigns_for(uuid,date)', array[
$c1$s.workspace_id = p_workspace and s.active
                                 and clinic_reception.desk_campaign_service_out(c.code, s.id) is null$c1$, $m1$s.workspace_id = p_workspace and s.active and btrim(coalesce(s.department, '')) = any(c.department_names)
                                 and clinic_reception.desk_campaign_service_out(c.code, s.id) is null$m1$,
$c2$s.workspace_id = p_workspace and s.active and c.may_replace_offer and clinic_reception.service_is_offer(s.id)$c2$, $m2$s.workspace_id = p_workspace and s.active and btrim(coalesce(s.department, '')) = any(c.department_names) and c.may_replace_offer and clinic_reception.service_is_offer(s.id)$m2$])) x(fn, pairs)
  loop
    if to_regprocedure(r.fn) is null then raise exception 'مش موجودة: %', r.fn; end if;
    d := pg_get_functiondef(r.fn::regprocedure);
    insert into clinic_reception.snapshot_once_saved_defs(name, def) values (r.fn, d);
    for i in 1 .. array_length(r.pairs, 1) / 2 loop
      n := (length(d) - length(replace(d, r.pairs[2 * i - 1], ''))) / length(r.pairs[2 * i - 1]);
      if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, r.fn, n; end if;
      d := replace(d, r.pairs[2 * i - 1], r.pairs[2 * i]);
    end loop;
    execute d;
    update clinic_reception.snapshot_once_saved_defs set new_md5 = (select md5(prosrc) from pg_proc where oid = r.fn::regprocedure) where name = r.fn;
  end loop;
end $do$;
-- <<< body <<<
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
commit;
