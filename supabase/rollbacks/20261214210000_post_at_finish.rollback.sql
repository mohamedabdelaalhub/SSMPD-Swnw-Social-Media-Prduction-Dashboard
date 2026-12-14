-- Exact rollback of 20261214210000_post_at_finish. Refused while a kept «تنفيذ» still waits for «إنهاء» (turn the switch off and
-- finish those visits first). Posted history stays (it is normal execute postings).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.command_before_post_at_finish(uuid,text,jsonb,uuid)') is null then raise exception 'الملف مش متطبق'; end if;
  if position('-- post_at_finish wrapper' in pg_get_functiondef('public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure)) = 0
     or position('-- post_at_finish wrapper' in pg_get_functiondef('public.clinic_reception_snapshot(uuid,date,date)'::regprocedure)) = 0 then
    raise exception 'فيه ملف تاني لفّ الأمر بعد الملف ده — ارجعه الأول'; end if;
  if exists (select 1 from clinic_reception.order_done d join clinic_reception.orders o on o.id = d.order_id where d.replayed_at is null and o.status = 'ordered') then
    raise exception 'فيه خدمات اتسجّل تنفيذها ولسه ما اتقفلتش — اقفل الزيارات دي الأول'; end if;
end $$;
drop function public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_post_at_finish(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_post_at_finish(uuid, text, jsonb, uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
drop function public.clinic_reception_snapshot(uuid, date, date);
alter function clinic_reception.snapshot_before_post_at_finish(uuid, date, date) set schema public;
alter function public.snapshot_before_post_at_finish(uuid, date, date) rename to clinic_reception_snapshot;
revoke all on function public.clinic_reception_snapshot(uuid, date, date) from public, anon;
grant execute on function public.clinic_reception_snapshot(uuid, date, date) to authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then grant execute on function public.clinic_reception_snapshot(uuid, date, date) to service_role; end if; end $$;
drop trigger if exists trg_order_done_follow on clinic_reception.orders;
drop function if exists clinic_reception.order_done_follow();
drop table if exists clinic_reception.order_done;
drop function if exists clinic_reception.post_at_finish_on();
notify pgrst, 'reload schema';
commit;
