-- Rollback of 20261214990000_sia_genie_bird.sql («سيا» الجني والعصفورة). DROPS the genie log, the bird's messages and the
-- «الغلطة دي على مين» column (export them first if needed). The tasks, comments and content changes made through the genie stay:
-- they were made by the existing task / content functions with the employee's own account.
begin;
drop function if exists public.sia_me(boolean);
drop function if exists public.sia_genie_log(text, uuid, text);
drop function if exists public.sia_genie_answer(uuid, text, text);
drop function if exists public.sia_bird_report();
drop function if exists public.sia_bird_send(uuid, text, text);
drop function if exists public.sia_bird_seen(uuid, text);
drop function if exists public.sia_owner_overview();
drop function if exists public.sia_mistake_owner(text, jsonb);
drop schema if exists sia cascade;
drop index if exists clinic_reception.error_reports_made_by;
alter table clinic_reception.error_reports drop column if exists made_by;
notify pgrst, 'reload schema';
commit;
