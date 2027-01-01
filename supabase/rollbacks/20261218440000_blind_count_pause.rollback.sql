-- Rollback of 20261218440000_blind_count_pause.sql — exact: every previous body gets its public name and grants back, blind_mask its
-- old body, and the setting its saved value (row, enabled, updated_by, updated_at). Audit rows written by clinic_finance_blind_count
-- meanwhile stay as real history. Apply BEFORE rolling back anything this file wrapped (reverse order).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.blind_count_pause_saved') is null then raise exception 'الملف ده مش متطبّق'; end if;
end $$;

drop function public.clinic_finance_intermediate(text, jsonb, uuid);
alter function clinic_finance.intermediate_before_switch(text, jsonb, uuid) set schema public;
alter function public.intermediate_before_switch(text, jsonb, uuid) rename to clinic_finance_intermediate;
revoke all on function public.clinic_finance_intermediate(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_intermediate(text, jsonb, uuid) to authenticated;

drop function public.clinic_reception_shift_handovers(uuid[]);
alter function clinic_finance.shift_handovers_before_switch(uuid[]) set schema public;
alter function public.shift_handovers_before_switch(uuid[]) rename to clinic_reception_shift_handovers;
revoke all on function public.clinic_reception_shift_handovers(uuid[]) from public, anon;
grant execute on function public.clinic_reception_shift_handovers(uuid[]) to authenticated;

drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_switch() set schema public;
alter function public.review_inbox_before_switch() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

drop function public.clinic_finance_main_count_status();
alter function clinic_finance.main_count_status_before_switch() set schema public;
alter function public.main_count_status_before_switch() rename to clinic_finance_main_count_status;
revoke all on function public.clinic_finance_main_count_status() from public, anon;
grant execute on function public.clinic_finance_main_count_status() to authenticated;

drop function public.clinic_finance_main_custody(text, jsonb, uuid);
alter function clinic_finance.main_custody_before_switch(text, jsonb, uuid) set schema public;
alter function public.main_custody_before_switch(text, jsonb, uuid) rename to clinic_finance_main_custody;
revoke all on function public.clinic_finance_main_custody(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_main_custody(text, jsonb, uuid) to authenticated;

drop function public.clinic_finance_treasury_command(text, jsonb, uuid);
alter function clinic_finance.treasury_command_before_switch(text, jsonb, uuid) set schema public;
alter function public.treasury_command_before_switch(text, jsonb, uuid) rename to clinic_finance_treasury_command;
revoke all on function public.clinic_finance_treasury_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_treasury_command(text, jsonb, uuid) to authenticated;

drop function public.clinic_finance_peer_handover(text, jsonb, uuid);
alter function clinic_finance.peer_handover_before_switch(text, jsonb, uuid) set schema public;
alter function public.peer_handover_before_switch(text, jsonb, uuid) rename to clinic_finance_peer_handover;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;

drop function clinic_finance.blind_mask(jsonb);
alter function clinic_finance.blind_mask_before_switch(jsonb) rename to blind_mask;
revoke all on function clinic_finance.blind_mask(jsonb) from public, anon, authenticated;

drop function clinic_finance.blind_on();
drop function clinic_finance.blind_paused_caps();

-- the setting as it was
delete from clinic_finance.blind_count_settings where id and not (select had_row from clinic_finance.blind_count_pause_saved where id);
update clinic_finance.blind_count_settings s set enabled = b.enabled, updated_by = b.updated_by, updated_at = b.updated_at
  from clinic_finance.blind_count_pause_saved b where s.id and b.id and b.had_row;
drop table clinic_finance.blind_count_pause_saved;
commit;
