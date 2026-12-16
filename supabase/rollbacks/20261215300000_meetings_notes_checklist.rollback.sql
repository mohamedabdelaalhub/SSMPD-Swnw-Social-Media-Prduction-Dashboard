-- Rollback of 20261215300000_meetings_notes_checklist.sql («الاجتماعات»: ملخص جيميناي → تشيك ليست + مهام). DROPS the meetings, their
-- checklists, the remembered names and the Google link (export them first if needed). The task projects and tasks sent from meetings
-- stay in «المهام»: they were made by the existing task_create_project / task_create.
begin;
drop trigger if exists meetings_task_status on public.tasks;
drop function if exists public.meeting_list();
drop function if exists public.meeting_import(jsonb);
drop function if exists public.meeting_detail(uuid);
drop function if exists public.meeting_assign(uuid, uuid);
drop function if exists public.meeting_check(uuid, boolean);
drop function if exists public.meeting_item_remove(uuid);
drop function if exists public.meeting_send_tasks(uuid, timestamptz);
drop function if exists public.meeting_remove(uuid);
drop function if exists public.meeting_done_unseen();
drop function if exists public.meeting_seen(uuid);
drop function if exists public.meeting_google_status();
drop function if exists public.meeting_google_unlink();
drop function if exists public.meeting_google_begin(uuid);
drop function if exists public.meeting_google_finish(uuid, text, text);
drop function if exists public.meeting_google_token();
delete from vault.secrets where name = 'swnw_meetings_google';
drop schema if exists meetings cascade;
notify pgrst, 'reload schema';
commit;
