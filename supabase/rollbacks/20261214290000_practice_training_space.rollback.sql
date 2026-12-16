-- Exact rollback of 20261214290000_practice_training_space while NO training space exists yet (the state right after apply): the access
-- wrapper, the RPC, the nightly job, the helpers and the columns go and the one-trial-per-owner constraint comes back. Once training
-- spaces exist (opened from P2), their rows would have to be deleted to restore the old constraint — refused with a clear message.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.access_before_training(uuid,text)') is null then raise exception 'الملف مش متطبق'; end if;
  if position('-- practice_training_space wrapper' in pg_get_functiondef('clinic_reception.access(uuid,text)'::regprocedure)) = 0 then
    raise exception 'فيه ملف تاني لفّ access بعد الملف ده — ارجعه الأول'; end if;
  if exists (select 1 from clinic_reception.workspaces where training) then
    raise exception 'فيه مساحات تدريب اتفتحت — الرجوع محتاج قرار (تتمسح ولا تتنقل) — كلّم الشات الرئيسي'; end if;
end $$;
do $$ begin if exists (select 1 from pg_namespace where nspname = 'cron') then
  perform cron.unschedule(jobid) from cron.job where jobname = 'ssmpd-training-nightly'; end if; end $$;
drop function public.clinic_reception_training(text);
drop function clinic_reception.training_nightly();
drop function clinic_reception.access(uuid, text);
alter function clinic_reception.access_before_training(uuid, text) rename to access;
revoke all on function clinic_reception.access(uuid, text) from public, anon, authenticated;
drop function clinic_reception.training_reset(uuid, uuid);
drop function clinic_reception.training_current(uuid);
drop index if exists clinic_reception.workspaces_training_current;
drop index clinic_reception.workspaces_owner_mode_personal;
alter table clinic_reception.workspaces add constraint workspaces_owner_id_mode_key unique (owner_id, mode);
alter table clinic_reception.workspaces drop column training_archived_at, drop column training;
notify pgrst, 'reload schema';
commit;
