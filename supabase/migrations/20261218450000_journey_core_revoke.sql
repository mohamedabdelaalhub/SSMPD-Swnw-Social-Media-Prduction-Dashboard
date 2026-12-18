-- 20261218450000 close a direct-call bypass (found by the «مشرف النظام» inventory, main chat 10; confirmed live 2026-12-18:
-- has_function_privilege('authenticated', public.clinic_reception_journey_command_core(uuid,text,jsonb,uuid), 'execute') = true).
-- public.clinic_reception_journey_command is a chain of wrappers (role rules 20261120280000 → shift guard 20261123100000 →
-- supplies finish-ack 20261125200000) that ends in public.clinic_reception_journey_command_core. The core itself checks only
-- clinic_reception.access(ws, 'view' | 'execute' | 'manage'), so a signed-in user calling the core DIRECTLY skips the per-action role rules
-- (e.g. a nursing / sono_doctor / accountant account with 'view' could send «doctor_status» delay WhatsApp messages to patients, change
-- queue priority, mint check-in tokens, resolve help requests; reception could hold / resume / request a service) and skips the shift guard.
-- Fix: no client may execute the core; the wrappers are SECURITY DEFINER (owner) so the dashboard path is unchanged. No client code
-- or edge function calls the core (grep). Nothing removed.
-- Rollback: supabase/rollbacks/20261218450000_journey_core_revoke.rollback.sql — Live dry-run: tests/journey-core-revoke-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.clinic_reception_journey_command_core(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_reception_journey_command(uuid,text,jsonb,uuid)') is null then
    raise exception 'دوال رحلة المريض مش موجودة — راجع'; end if;
end $$;
revoke all on function public.clinic_reception_journey_command_core(uuid, text, jsonb, uuid) from public, anon, authenticated;
do $$ begin
  if has_function_privilege('authenticated', 'public.clinic_reception_journey_command_core(uuid,text,jsonb,uuid)', 'execute') then
    raise exception 'core still executable by authenticated'; end if;
  if not has_function_privilege('authenticated', 'public.clinic_reception_journey_command(uuid,text,jsonb,uuid)', 'execute') then
    raise exception 'the public wrapper lost its grant'; end if;
end $$;
notify pgrst, 'reload schema';
commit;
