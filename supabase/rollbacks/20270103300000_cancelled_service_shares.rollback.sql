-- Rollback of 20270103300000_cancelled_service_shares.sql: the old bodies come back exactly. Entries already posted stay.
begin;
-- >>> rollback >>>
do $$
declare z record;
begin
  if to_regclass('clinic_reception.order_shares_saved_defs') is null then raise exception 'هذا الملف غير مطبّق'; end if;
  for z in select * from clinic_reception.order_shares_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% تغيّرت بعد هذا الملف. تراجع عن الأحدث أولًا', z.sig; end if;
    execute z.def;
  end loop;
end $$;
drop function clinic_reception.order_shares_sync(uuid, uuid, text[]);
drop function clinic_reception.order_staff_debt_void(uuid, uuid);
drop function clinic_reception.order_shares(uuid);
drop table clinic_reception.order_shares_saved_defs;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
