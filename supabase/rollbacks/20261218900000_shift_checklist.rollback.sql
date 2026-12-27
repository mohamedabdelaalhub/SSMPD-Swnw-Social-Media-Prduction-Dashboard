-- Rollback of 20261218900000_shift_checklist — removes exactly what it added (4 public functions, 2 internal ones, 3 tables).
-- The tables hold only the checklist lists, the cutoff and the manual ticks; nothing else reads them.
begin;
drop function if exists public.shift_checklist_admin(text, jsonb);
drop function if exists public.shift_checklist_followup(date, date);
drop function if exists public.shift_checklist_tick(uuid, boolean, text);
drop function if exists public.shift_checklist_mine();
drop function if exists public.shift_checklist_state(uuid, date, text);
drop function if exists public.shift_checklist_eval(text, date, uuid);
drop table if exists public.shift_checklist_ticks;
drop table if exists public.shift_checklist_tasks;
drop table if exists public.shift_checklist_settings;
commit;
