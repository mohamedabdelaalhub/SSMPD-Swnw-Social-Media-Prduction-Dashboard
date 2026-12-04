-- Rollback of 20261202220000_doctor_referral_source.sql: the five saved definitions come back, and every appointment this file relabelled
-- (audit 'masa_source_relabeled') that is still 'doctor_referral' goes back to 'referral' (logged 'masa_source_relabel_rolled_back').
-- Bookings staff saved with «تحويل من دكتور» keep that source (it is a plain text value; nothing reads it as invalid).
begin;
set local lock_timeout = '5s';
do $$ declare k text; d text; begin
  foreach k in array array['command_source_before_doctor_referral', 'masa_appointment_source_before_doctor_referral',
                           'source_fix_suggest_before_doctor_referral', 'source_fix_allowed_before_doctor_referral', 'source_fix_label_before_doctor_referral'] loop
    select def into d from clinic_reception.auto_time_saved_defs where name = k;
    if d is null then raise exception 'النسخة المحفوظة % مش موجودة', k; end if;
    execute d;
  end loop;
  delete from clinic_reception.auto_time_saved_defs where name like '%_before_doctor_referral';
end $$;
with x as (select distinct on (entity_id) entity_id, workspace_id, actor_id from clinic_reception.audit where action = 'masa_source_relabeled' order by entity_id, id desc),
upd as (update clinic_reception.appointments a set source = 'referral' from x where a.id = x.entity_id and a.source = 'doctor_referral' returning a.id, x.workspace_id, x.actor_id)
insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  select workspace_id, actor_id, 'masa_source_relabel_rolled_back', id, jsonb_build_object('from', 'doctor_referral', 'to', 'referral') from upd;
revoke all on function clinic_reception.masa_appointment_source(text) from public, anon, authenticated;
revoke all on function clinic_reception.source_fix_suggest(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.source_fix_allowed(text) from public, anon, authenticated;
revoke all on function clinic_reception.source_fix_label(text) from public, anon, authenticated;
commit;
