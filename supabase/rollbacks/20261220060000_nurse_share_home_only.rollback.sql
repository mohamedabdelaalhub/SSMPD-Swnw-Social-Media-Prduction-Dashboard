-- Rollback of 20261220060000_nurse_share_home_only. Restores home_unit_nurse_pick exactly (saved body), puts the previous orange-button inbox back, drops the payout guard, the reversal
-- RPC + its queue, the nightly check (and its pg_cron job) and the helpers. Refused once a reversal was approved: the posted reversal entries
-- stay in the books, so undo them through a new approved correction instead.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.nurse_share_fix') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_reception.nurse_share_fix where status = 'approved') then
    raise exception 'فيه عكس نسب تمريض اتعتمد واتقيد — الرجوع ممنوع'; end if;
end $$;
-- >>> rollback >>>
do $$ begin
  if to_regprocedure('cron.unschedule(text)') is not null then
    begin perform cron.unschedule('nurse-share-incentre-check'); exception when others then null; end;
  end if;
end $$;
do $$ begin
  execute (select def from clinic_reception.nurse_share_saved_defs where sig = 'clinic_reception.home_unit_nurse_pick(uuid)');
end $$;
drop function public.clinic_review_inbox();
drop function clinic_finance.nurse_share_block();
alter function clinic_finance.review_inbox_before_nurse_share() set schema public;
alter function public.review_inbox_before_nurse_share() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop trigger desk_payout_rx_nurse_guard on clinic_finance.desk_payout_rx;
drop function clinic_finance.desk_payout_rx_nurse_guard();
drop function public.clinic_finance_nurse_share_fix(text, jsonb);
drop function clinic_finance.nurse_share_check_run();
drop table clinic_finance.nurse_share_checks;
drop table clinic_reception.nurse_share_fix;
drop function clinic_reception.nurse_share_incentre_held(uuid, text);
drop function clinic_reception.nurse_share_lines();
drop function clinic_reception.visit_is_home(uuid);
drop table clinic_reception.nurse_share_saved_defs;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
