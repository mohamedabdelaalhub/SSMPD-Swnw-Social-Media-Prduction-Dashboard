-- «نادي» more than once must not send the patient more than one WhatsApp (owner meeting with reception, 2026-12-13, item 3A).
-- Today: public.clinic_reception_journey_command('call') already allows repeated calls (queue status waiting / on_hold / called →
-- called; the board shows «إعادة النداء»), but every call queues a NEW outbox message: clinic_reception.queue_journey_message(…,
-- 'queue_called', body, ev::text, …) uses the new event id as the outbox version, so (appointment_id, kind, version) never conflicts
-- and the sender (and the smart follow-up agent, which leases the same outbox) sends it again.
-- Change: the call message's version is fixed per appointment ('call:<appointment id>'), so a repeated call hits the existing row
-- (on conflict → body / payload refreshed, nothing new to send; a message already delivered is not sent again). The screen / board /
-- queue status / journey events are unchanged — every call is still logged as its own «queue.called» event.
-- In-place text patch on the ONE function that holds the line (anchor exactly once across public / clinic_reception), old body saved.
-- Rollback: supabase/rollbacks/20261213910000_call_whatsapp_once.rollback.sql — live dry-run: tests/call-whatsapp-once-live-rollback.sql
begin;
set local lock_timeout = '5s';

create table clinic_reception.call_once_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.call_once_saved_defs enable row level security;
revoke all on clinic_reception.call_once_saved_defs from public, anon, authenticated;

do $$
declare r record; d text; n int; total int := 0;
  ca text := 'perform clinic_reception.queue_journey_message(p_workspace,a.id,''queue_called'',body,ev::text,me,jsonb_build_object(''event_id'',ev));';
  cb text := 'perform clinic_reception.queue_journey_message(p_workspace,a.id,''queue_called'',body,''call:''||a.id::text,me,jsonb_build_object(''event_id'',ev));';
begin
  for r in select p.oid from pg_proc p join pg_namespace s on s.oid = p.pronamespace
            where s.nspname in ('public', 'clinic_reception') and strpos(p.prosrc, ca) > 0 loop
    d := pg_get_functiondef(r.oid);
    n := (length(d) - length(replace(d, ca, ''))) / length(ca);
    total := total + n;
    insert into clinic_reception.call_once_saved_defs values (r.oid::regprocedure::text, d);
    execute replace(d, ca, cb);
  end loop;
  if total <> 1 then raise exception 'call message anchor found % times (expected 1)', total; end if;
end $$;

notify pgrst, 'reload schema';
commit;
