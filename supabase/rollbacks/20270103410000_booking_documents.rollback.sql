-- Rollback of 20270103410000_booking_documents: the reception command goes back to its own text, the functions and the three tables go. No booking or file is touched.
-- Links and exceptions people already saved would be lost, so it stops while there are any — to drop them anyway: set swnw.booking_documents_drop = 'yes' first.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regclass('clinic_reception.booking_documents') is null then raise exception 'الملف مش مطبق'; end if;
  if to_regclass('clinic_reception.booking_mix_settings') is not null then raise exception 'ارجع عن 20270103420000 الأول'; end if;
  if (exists (select 1 from clinic_reception.booking_documents) or exists (select 1 from clinic_reception.booking_document_exceptions))
     and coalesce(current_setting('swnw.booking_documents_drop', true), '') <> 'yes' then
    raise exception 'فيه ورق أو استثناءات متسجلة هتضيع — خد نسخة منها الأول'; end if;
end $$;
do $unpatch$
declare sig text := case when to_regprocedure('ro_inner.clinic_reception_command(uuid,text,jsonb,uuid)') is not null then 'ro_inner' else 'public' end || '.clinic_reception_command(uuid,text,jsonb,uuid)';
  d text := pg_get_functiondef(sig::regprocedure); i int;
  p text[] := array[$b$declare docs_warn text; ap record;$b$, $a$declare ap record;$a$,
    $b$  if p_action = 'arrive' then docs_warn := clinic_reception.booking_documents_gate(p_workspace, p_payload); end if;   -- booking_documents: null while its switch is off
$b$, '',
    $b$  if docs_warn is not null and jsonb_typeof(out) = 'object' then out := out || jsonb_build_object('documents_warning', docs_warn); end if;
$b$, ''];
begin
  for i in 1 .. 3 loop
    if (length(d) - length(replace(d, p[2 * i - 1], ''))) <> length(p[2 * i - 1]) then raise exception 'دالة الاستقبال اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول'; end if;
    d := replace(d, p[2 * i - 1], p[2 * i]);
  end loop;
  execute d;
end $unpatch$;
drop function public.clinic_reception_booking_documents_command(uuid, text, jsonb);
drop function public.clinic_reception_booking_documents_waiting(uuid);
drop function public.clinic_reception_booking_documents(uuid, uuid);
drop function clinic_reception.booking_documents_read(uuid, uuid);
drop function clinic_reception.booking_documents_shown(uuid);
drop function clinic_reception.booking_documents_gate(uuid, jsonb);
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
