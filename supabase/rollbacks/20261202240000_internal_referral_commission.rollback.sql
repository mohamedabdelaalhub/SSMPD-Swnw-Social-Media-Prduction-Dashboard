-- Rollback of 20261202240000_internal_referral_commission.sql: the previous command comes back and the two functions are dropped.
-- Automatic fills on orders NOT executed yet are undone (a row this file created is deleted; a row it completed loses the referral);
-- executed orders keep what was posted (their referral_fee is real money — reverse it through the normal correction only on an owner
-- order). Audit rows stay.
begin;
set local lock_timeout = '5s';
drop function public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_auto_referral(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_auto_referral(uuid, text, jsonb, uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
delete from clinic_reception.order_ext e using clinic_reception.orders o
 where o.id = e.order_id and o.status = 'ordered' and coalesce((e.priced->>'referral_auto')::boolean, false) and e.priced->>'category' = 'internal_referral';
update clinic_reception.order_ext e set referring_doctor_key = null,
       priced = (e.priced - 'referral_auto') || jsonb_build_object('referral_rate', 0, 'referral_commission', 0)
  from clinic_reception.orders o
 where o.id = e.order_id and o.status = 'ordered' and coalesce((e.priced->>'referral_auto')::boolean, false);
do $$ declare d text; begin
  select def into d from clinic_reception.auto_time_saved_defs where name = 'service_operation_before_auto_referral';
  if d is null then raise exception 'النسخة المحفوظة من service_operation مش موجودة'; end if;
  -- keep a later patch of the same function (20261202230000 «مريض الدكتور نفسه») if it is there: only this file's call is put back
  execute replace(pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure),
                  'clinic_reception.referral_cut_final(o.id,net,included_cost)', 'clinic_reception.referral_cut(o.id)');
  execute replace(pg_get_functiondef('clinic_reception.referral_cut(uuid)'::regprocedure),
                  ' and not clinic_reception.referral_is_auto(o.id) then return 0;', ' then return 0;');
  execute replace(pg_get_functiondef('clinic_reception.referral_try(uuid)'::regprocedure),
                  $q$ and not clinic_reception.referral_is_auto(o.id) then return 'platform';$q$, $q$ then return 'platform';$q$);
  delete from clinic_reception.auto_time_saved_defs where name in ('service_operation_before_auto_referral', 'referral_cut_before_auto_referral', 'referral_try_before_auto_referral');
end $$;
drop function if exists clinic_reception.referral_cut_final(uuid, numeric, numeric);
drop function if exists clinic_reception.referral_is_auto(uuid);
drop function if exists clinic_reception.auto_referral(uuid);
drop function if exists clinic_reception.internal_referral_percent();
commit;
