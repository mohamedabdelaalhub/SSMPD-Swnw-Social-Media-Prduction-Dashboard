-- Rollback of 20261224220000_collect_shares: public.clinic_reception_arrival is the kept body again. Services already added with a letter stay as they are.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.arrival_before_collect_share(uuid,text,jsonb)') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if (select prosrc from pg_proc where oid = to_regprocedure('public.clinic_reception_arrival(uuid,text,jsonb)')) not like '%collect_shares wrapper%' then
    raise exception 'فيه ملف أحدث فوق ده — ارجع عنه الأول'; end if;
end $$;
-- >>> rollback >>>
drop function public.clinic_reception_order_add_letter(uuid, jsonb, jsonb, uuid);
drop function public.clinic_reception_arrival(uuid, text, jsonb);
alter function clinic_reception.arrival_before_collect_share(uuid, text, jsonb) rename to clinic_reception_arrival;
alter function clinic_reception.clinic_reception_arrival(uuid, text, jsonb) set schema public;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;
drop function clinic_reception.order_share(uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
