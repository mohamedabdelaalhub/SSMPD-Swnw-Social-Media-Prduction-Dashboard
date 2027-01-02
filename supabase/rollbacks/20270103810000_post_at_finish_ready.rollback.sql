-- Rollback of 20270103810000_post_at_finish_ready.sql: the ten bodies come back exactly as they were.
begin;
-- >>> rollback >>>
do $$ declare z record; begin
  if to_regclass('clinic_reception.post_at_finish_saved_defs') is null then raise exception 'هذا الملف غير مطبّق'; end if;
  if clinic_reception.post_at_finish_on() then raise exception 'اقفل «التسجيل عند إنهاء الزيارة» أولًا'; end if;
  if exists (select 1 from clinic_reception.order_done where replayed_at is null) then raise exception 'توجد خدمات نُفّذت وتنتظر «إنهاء الزيارة». أنهِ زياراتها أولًا'; end if;
  for z in select * from clinic_reception.post_at_finish_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% تغيّرت بعد هذا الملف. تراجع عن الأحدث أولًا', z.sig; end if;
    execute z.def;
  end loop;
end $$;
drop function clinic_reception.order_done_add(uuid, uuid, jsonb);
drop function clinic_reception.doctor_not_finished(text, uuid);
drop function clinic_reception.order_kept_materials(uuid);
drop function clinic_reception.order_kept(uuid);
alter table clinic_reception.order_done drop column device_id, drop column meter_after;
drop table clinic_reception.post_at_finish_saved_defs;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
