-- Rollback of 20261207740000_doctor_account_workday: drops the work-day wrapper, puts the previous body back under its public name
-- with the grants the wrapper carried, and drops the read-only helpers. Read-only feature: no data to restore.
begin;
do $$ begin
  if to_regprocedure('clinic_finance.doctor_payout_before_workday(text,jsonb,uuid)') is null then raise exception 'الملف 20261207740000 مش متطبّق'; end if;
end $$;
create temp table rb_acl on commit drop as
select a.grantee, a.privilege_type from pg_proc pp, aclexplode(coalesce(pp.proacl, acldefault('f', pp.proowner))) a
 where pp.oid = 'public.clinic_reception_doctor_payout(text,jsonb,uuid)'::regprocedure and a.grantee <> pp.proowner;
drop function public.clinic_reception_doctor_payout(text, jsonb, uuid);
alter function clinic_finance.doctor_payout_before_workday(text, jsonb, uuid) set schema public;
alter function public.doctor_payout_before_workday(text, jsonb, uuid) rename to clinic_reception_doctor_payout;
do $g$ declare r record; begin
  execute 'revoke all on function public.clinic_reception_doctor_payout(text,jsonb,uuid) from public, anon, authenticated';
  for r in select * from rb_acl loop
    execute format('grant %s on function public.clinic_reception_doctor_payout(text,jsonb,uuid) to %s', r.privilege_type,
                   case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
  end loop;
end $g$;
drop function clinic_finance.workday_payout_json(jsonb);
drop function clinic_finance.workday_cases(jsonb);
drop function clinic_finance.workday_payout(uuid);
drop function clinic_finance.workday_case(uuid);
drop function clinic_finance.workday_info(timestamptz, uuid, uuid);
drop function clinic_finance.workday_rx_shift(uuid, timestamptz, uuid);
notify pgrst, 'reload schema';
commit;
