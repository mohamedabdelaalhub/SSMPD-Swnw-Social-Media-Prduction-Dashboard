-- Rollback of 20261224200000_booking_documents: the functions and the three tables go; no existing function, table or file was changed by it.
-- Links and exceptions people already saved would be lost, so it stops while there are any — to drop them anyway: set swnw.booking_documents_drop = 'yes' first.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regclass('clinic_reception.booking_documents') is null then raise exception 'الملف مش مطبق'; end if;
  if (exists (select 1 from clinic_reception.booking_documents) or exists (select 1 from clinic_reception.booking_document_exceptions))
     and coalesce(current_setting('swnw.booking_documents_drop', true), '') <> 'yes' then
    raise exception 'فيه ورق أو استثناءات متسجلة هتضيع — خد نسخة منها الأول'; end if;
end $$;
drop function public.clinic_reception_booking_documents_command(uuid, text, jsonb);
drop function public.clinic_reception_booking_documents_waiting(uuid);
drop function public.clinic_reception_booking_documents(uuid, uuid);
drop function clinic_reception.booking_documents_read(uuid, uuid);
drop function clinic_reception.booking_documents_arrival(uuid);
drop function clinic_reception.booking_documents_state(uuid);
drop function clinic_reception.booking_documents_writer(uuid);
drop function clinic_reception.booking_document_entity(uuid);
drop function clinic_reception.booking_document_labels(text[]);
drop function clinic_reception.booking_document_label(text);
drop table clinic_reception.booking_document_settings;
drop table clinic_reception.booking_document_exceptions;
drop table clinic_reception.booking_documents;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
