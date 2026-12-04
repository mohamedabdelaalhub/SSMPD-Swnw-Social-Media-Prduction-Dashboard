-- Rollback of 20261202210000_booking_source_required.sql: puts the previous clinic_reception_command and clinic_review_inbox back and
-- drops the source-fix RPC. Approved fixes stay applied (appointments.source keeps the corrected value; every change is in
-- clinic_reception.audit 'source_fix_approved' with from / to — undo them from there only on an owner order). The requests table is
-- kept as data (renamed source_fixes_rolled_back) so nothing that was requested or decided is lost.
begin;
set local lock_timeout = '5s';
drop function if exists public.clinic_reception_source_fix(uuid, text, jsonb);
drop function if exists clinic_reception.source_fix_suggest(uuid);
drop function if exists clinic_reception.source_fix_label(text);
drop function if exists clinic_reception.source_fix_allowed(text);
alter table clinic_reception.source_fixes rename to source_fixes_rolled_back;

drop function public.clinic_review_inbox();
alter function clinic_reception.review_inbox_before_source_fix() set schema public;
alter function public.review_inbox_before_source_fix() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

drop function public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_source_required(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_source_required(uuid, text, jsonb, uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
commit;
