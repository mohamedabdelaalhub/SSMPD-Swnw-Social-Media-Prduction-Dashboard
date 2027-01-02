-- Takes 20270103700000 out. Only the calls and refusals recorded from this list go with it; no patient, booking, plan or follow-up was ever written by it.
begin;
-- >>> body >>>
set local lock_timeout = '5s';
drop function if exists public.clinic_reception_old_visits(uuid, text, jsonb);
drop function if exists clinic_reception.old_visit_rows(uuid, text, int);
drop function if exists clinic_reception.old_visit_day(uuid, text, date);
drop function if exists clinic_reception.old_visit_who(uuid, text, int);
drop table if exists clinic_reception.old_visit_events;
drop table if exists clinic_reception.old_visit_settings;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
