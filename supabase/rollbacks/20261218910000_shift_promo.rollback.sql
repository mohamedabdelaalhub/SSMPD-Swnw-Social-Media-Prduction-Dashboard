-- Rollback of 20261218910000_shift_promo — removes exactly what it added and puts the shift checklist back as phase 1 left it:
-- the «الرسائل الدعائية» task (and any task a manager pointed at 'promo') turns manual again, shift_checklist_eval is the phase 1 one.
-- The promo tables hold only the sends log, the refused numbers (md5 only) and the message text; nothing else reads them.
begin;
update public.shift_checklist_tasks set mode = 'manual', source = null, updated_at = now() where source = 'promo';
update public.shift_checklist_tasks set open_target = null, updated_at = now() where open_target = 'promo';
drop function if exists public.shift_checklist_eval(text, date, uuid);
alter function public.shift_checklist_eval_p1(text, date, uuid) rename to shift_checklist_eval;
alter table public.shift_checklist_tasks drop constraint shift_checklist_tasks_source_check;
alter table public.shift_checklist_tasks add constraint shift_checklist_tasks_source_check check (source in ('cases','doctors_arrived',
  'confirm_today','confirm_tomorrow','archive','usage_yesterday','supplies_today','doctor_accounts','platforms','day_closed','social_replies'));
alter table public.shift_checklist_tasks drop constraint shift_checklist_tasks_open_target_check;
alter table public.shift_checklist_tasks add constraint shift_checklist_tasks_open_target_check check (open_target in ('journey','appointments',
  'patients','visits','operations','leads','comments','archive','accounting'));
drop function if exists public.promo_admin(text, jsonb);
drop function if exists public.promo_mark(uuid, text);
drop function if exists public.promo_today();
drop function if exists public.promo_counts(date);
drop function if exists public.promo_pool();
drop function if exists public.promo_phone(text);
drop table if exists public.promo_optouts;
drop table if exists public.promo_sends;
drop table if exists public.promo_settings;
commit;
