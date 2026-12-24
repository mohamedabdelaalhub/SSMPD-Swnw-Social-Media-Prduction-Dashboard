-- Exact rollback of 20261219230000_intermediate_always_target. Refused while a parked (to_shift NULL) or auto-accepted hand-over exists —
-- those rows only make sense with this file; decide them first.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
declare d text;
begin
  if to_regclass('clinic_finance.inter_target_saved') is null then raise exception 'الملف 20261219230000 مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.peer_handovers where to_shift is null or auto_accepted) then
    raise exception 'فيه تسليمات للخزينة الوسيطة مركونة أو مستلمة تلقائيًا؛ مينفعش ترجع قبل ما تتحل'; end if;
  select def into d from clinic_finance.inter_target_saved where name = 'peer_json'; execute d;
  select def into d from clinic_finance.inter_target_saved where name = 'intermediate_holder'; execute d;
end $$;
revoke all on function clinic_finance.peer_json(clinic_finance.peer_handovers) from public, anon, authenticated;
revoke all on function public.clinic_finance_intermediate_holder() from public, anon;
grant execute on function public.clinic_finance_intermediate_holder() to authenticated;
drop function public.clinic_finance_peer_handover(text, jsonb, uuid);
alter function clinic_finance.peer_handover_before_inter(text, jsonb, uuid) set schema public;
alter function public.peer_handover_before_inter(text, jsonb, uuid) rename to clinic_finance_peer_handover;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;
drop trigger zz_inter_attach_parked on clinic_finance.shifts;
drop function clinic_finance.inter_attach_parked();
drop function clinic_finance.inter_park(jsonb, uuid, uuid);
drop function clinic_finance.inter_auto_accept(uuid);
drop function clinic_finance.same_person(uuid, uuid);
drop function clinic_finance.inter_target();
drop index clinic_finance.peer_handovers_parked;
alter table clinic_finance.peer_handovers drop constraint peer_handovers_target_named, drop column auto_accepted, drop column to_register,
  alter column to_shift set not null;
drop table clinic_finance.same_person_links;
drop table clinic_finance.inter_target_saved;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
