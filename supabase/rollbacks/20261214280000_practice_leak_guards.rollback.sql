-- Exact rollback of 20261214280000_practice_leak_guards: the patched functions get their saved bodies back, the inbox wrapper is removed,
-- the provider trigger and the helpers are dropped. Refused if the inbox was wrapped again after this file.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.practice_guard_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  if position('-- practice_leak_guards wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = 0 then
    raise exception 'فيه ملف تاني لفّ صندوق المراجعة بعد الملف ده — ارجعه الأول'; end if;
end $$;
drop function public.clinic_review_inbox();
alter function clinic_reception.review_inbox_before_live_only() set schema public;
alter function public.review_inbox_before_live_only() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $$ declare r record; begin
  for r in select def from clinic_reception.practice_guard_saved_defs loop execute r.def; end loop;
end $$;
drop trigger if exists trg_provider_trial_no_doctor_key on clinic_reception.providers;
drop function if exists clinic_reception.provider_trial_no_doctor_key();
drop function if exists clinic_reception.ws_is_live(uuid);
drop table clinic_reception.practice_guard_saved_defs;
notify pgrst, 'reload schema';
commit;
