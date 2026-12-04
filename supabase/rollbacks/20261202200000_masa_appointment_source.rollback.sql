-- Rollback of 20261202200000_masa_appointment_source.sql:
--   * drops the two triggers and the new functions;
--   * every appointment whose source this file set (clinic_reception.audit 'masa_source_applied') and that still has that source goes
--     back to 'unknown' (a source staff changed afterwards is kept); the audit rows stay and a 'masa_source_rolled_back' row is added;
--   * clinidu → clinido on masa_bookings, the saved masa_source_kind and masa_import wrapper come back.
begin;
set local lock_timeout = '5s';
drop trigger if exists masa_source_to_appointment on clinic_reception.external_bookings;
drop trigger if exists masa_source_to_appointment on clinic_reception.masa_bookings;
drop function if exists clinic_reception.masa_source_ext_trg();
drop function if exists clinic_reception.masa_source_masa_trg();
drop function if exists clinic_reception.masa_apply_source(uuid, boolean);
drop function if exists clinic_reception.masa_appointment_source(text);

with back as (
  select distinct on (x.entity_id) x.entity_id, x.workspace_id, x.actor_id, x.detail->>'to' src
    from clinic_reception.audit x where x.action = 'masa_source_applied' order by x.entity_id, x.id desc),
upd as (
  update clinic_reception.appointments a set source = 'unknown' from back b where a.id = b.entity_id and a.source = b.src
  returning a.id, a.workspace_id, b.actor_id, b.src)
insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  select workspace_id, actor_id, 'masa_source_rolled_back', id, jsonb_build_object('from', src, 'to', 'unknown') from upd;

do $$ declare c text; d text; begin
  for c in select conname from pg_constraint where conrelid = 'clinic_reception.masa_bookings'::regclass and contype = 'c'
      and pg_get_constraintdef(oid) like '%source_kind%' loop
    execute format('alter table clinic_reception.masa_bookings drop constraint %I', c);
  end loop;
  update clinic_reception.masa_bookings set source_kind = 'clinido' where source_kind = 'clinidu';
  alter table clinic_reception.masa_bookings add constraint masa_bookings_source_kind_check check (source_kind in
    ('facebook','doctor_referral','phone','vezeeta','whatsapp','clinic','clinido','akshef','website','social'));
  select def into d from clinic_reception.auto_time_saved_defs where name = 'masa_source_kind_before_appt_source';
  if d is null then raise exception 'النسخة المحفوظة من masa_source_kind مش موجودة'; end if;
  execute d;
  select def into d from clinic_reception.auto_time_saved_defs where name = 'fallback_api_before_appt_source';
  if d is null then raise exception 'النسخة المحفوظة من masa_import مش موجودة'; end if;
  execute d;
  delete from clinic_reception.auto_time_saved_defs where name in ('masa_source_kind_before_appt_source', 'fallback_api_before_appt_source');
end $$;
revoke all on function clinic_reception.masa_source_kind(int) from public, anon;
revoke all on function public.clinic_reception_fallback_api(text, jsonb) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then
  grant execute on function public.clinic_reception_fallback_api(text, jsonb) to service_role; end if; end $$;
commit;
