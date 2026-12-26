-- Rollback of 20261224340000_payment_own_invoice: every function exactly as it was. The two link tables go with it (no money is in them).
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$
declare s record;
begin
  if to_regclass('clinic_reception.own_invoice_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  if (select count(*) from clinic_reception.own_invoice_saved_defs where new_md5 is not null) <> 10 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for s in select * from clinic_reception.own_invoice_saved_defs loop
    if md5(pg_get_functiondef(s.name::regprocedure)) <> s.new_md5 then raise exception '% اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', s.name; end if;
    execute s.def;
  end loop;
  drop trigger continuation_follow_service on clinic_reception.appointments;
  drop trigger allocations_credit_use on clinic_reception.allocations;
  drop trigger allocations_credit_unuse on clinic_reception.allocations;
  drop function clinic_reception.continuation_follow_service();
  drop function clinic_reception.continuation_same_service(uuid, uuid);
  drop function clinic_reception.credit_use_record();
  drop function clinic_reception.payment_tie(uuid, uuid, text);
  drop function clinic_reception.payment_refundable(uuid);
  drop function clinic_reception.visit_money(uuid);
  drop function clinic_reception.invoice_returned(uuid);
  drop function clinic_reception.payment_on_visit(uuid, uuid, boolean);
  drop function clinic_reception.credit_for_visit(uuid, uuid, uuid);
  drop function clinic_reception.credit_kept(uuid, uuid, uuid);
  drop function clinic_reception.visit_need(uuid);
  drop function clinic_reception.payment_left(uuid);
  drop table clinic_reception.credit_uses;
  drop table clinic_reception.payment_visits;
  drop table clinic_reception.own_invoice_saved_defs;
end $$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
