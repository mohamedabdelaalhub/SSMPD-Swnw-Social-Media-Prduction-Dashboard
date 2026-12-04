-- Rollback of 20261201160000_finance_expenses_messages.sql («إضافة سحبة من رسالة»).
-- Refuses once a message was SAVED: its record is the owner's only documentation after the original is deleted (owner 2026-12-01),
-- so it is never dropped here. Raw rows from messages (ec_source_rows, source 'message') stay with the PR1 tables.
begin;
do $$ begin
  if to_regclass('clinic_finance.ec_message_captures') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.ec_message_captures where status = 'saved') then raise exception 'فيه رسايل اتسجلت — دي توثيق المالك، الرجوع محتاج قراره'; end if;
  if exists (select 1 from storage.objects where bucket_id = 'ec-message-originals') then raise exception 'فيه ملفات في أرشيف الرسايل — امسحها من السيرفر الأول'; end if;
end $$;
drop function public.clinic_finance_expenses_messages(text, jsonb);
drop function public.ec_message_original(uuid), public.ec_message_mark_deleted(uuid), public.ec_message_due_cleanup(int), public.ec_message_draft(jsonb);
drop table clinic_finance.ec_message_captures;
-- The private bucket «ec-message-originals» is NOT deleted here: this server refuses direct deletes on storage tables
-- (storage.protect_delete). It is left empty (the guard above refuses while it holds files). If it must go, delete it with the
-- Storage API (service role), e.g. the Supabase dashboard → Storage, or DELETE /storage/v1/bucket/ec-message-originals.
alter table clinic_finance.ec_settings drop column message_retention_days;
commit;
