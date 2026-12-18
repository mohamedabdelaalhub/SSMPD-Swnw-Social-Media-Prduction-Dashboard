-- Rollback of 20261218180000_receive_counted.sql — the wrapper goes and the saved function is back under its public name / grants; the
-- amount CHECK is restored (refused while a mid-shift handover of 0 exists — decide those first); the two columns are dropped.
begin;
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from clinic_finance.peer_handovers where amount = 0 and not end_of_shift) then
    raise exception 'فيه تسليمات في نص الوردية اتستلمت بصفر — مينفعش ترجع القيد القديم'; end if;
end $$;
drop function public.clinic_finance_peer_handover(text, jsonb, uuid);
alter function clinic_finance.peer_handover_before_receipt(text, jsonb, uuid) set schema public;
alter function public.peer_handover_before_receipt(text, jsonb, uuid) rename to clinic_finance_peer_handover;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;
alter table clinic_finance.peer_handovers drop constraint peer_handovers_amount_check;
do $$ declare d text := (select def from clinic_finance.receive_counted_saved where name = 'peer_handovers_amount_check'); begin
  execute 'alter table clinic_finance.peer_handovers add constraint peer_handovers_amount_check ' || d; end $$;
alter table clinic_finance.peer_handovers drop column sent_amount, drop column receiver_note;
drop table clinic_finance.receive_counted_saved;
commit;
