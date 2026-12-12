-- Exact rollback of 20261211100000_desk_payout_handover_fix: puts back the saved body of clinic_finance.payout_branch_guard
-- (which brings back the handover error on desk payouts).
begin;
set local lock_timeout = '5s';
do $$
declare r record; n int := 0;
begin
  if to_regclass('clinic_finance.handover_fix_saved_defs') is null then raise exception 'الملف ده مش متطبّق (handover_fix_saved_defs مش موجود)'; end if;
  for r in select sig, def from clinic_finance.handover_fix_saved_defs loop execute r.def; n := n + 1; end loop;
  if n <> 1 then raise exception 'متوقع دالة واحدة محفوظة، لقيت %', n; end if;
end $$;
revoke all on function clinic_finance.payout_branch_guard() from public, anon, authenticated, service_role;
drop table clinic_finance.handover_fix_saved_defs;
commit;
