-- Rollback of 20261202130000_pharmacy_purchase.sql («اشترينا من برا»): undoes the two guard patches (reverse replace at the same
-- anchor, so later patches to post() / cash_line_guard() are kept), drops the two RPCs and clinic_finance.pharmacy_drawer_ok.
-- Recorded purchases stay in the ledger / stock (entries, supplier_events, lots, movements); the purchase table is KEPT (renamed)
-- so the history is never lost. inventory_items.pending_review, account 2135 and the supplier «صيدليات خارجية» stay.
begin;
do $$
declare d text;
  pa constant text := $a$p_credit='1111' and p_source<>'deposit' and not (p_source='pharmacy_purchase' and clinic_finance.pharmacy_drawer_ok(p_source_id,p_shift,p_amount))$a$;
  ga constant text := $b$and e.source<>'treasury_transfer_out' and not (e.source='pharmacy_purchase' and clinic_finance.pharmacy_drawer_ok(e.source_id,e.shift_id,new.credit))$b$;
begin
  d := pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure);
  if (length(d) - length(replace(d, pa, ''))) / length(pa) <> 1 then raise exception 'post() patch not found once (md5 %)', md5(d); end if;
  execute replace(d, pa, $x$p_credit='1111' and p_source<>'deposit'$x$);
  d := pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure);
  if (length(d) - length(replace(d, ga, ''))) / length(ga) <> 1 then raise exception 'cash_line_guard patch not found once (md5 %)', md5(d); end if;
  execute replace(d, ga, $x$and e.source<>'treasury_transfer_out'$x$);
end $$;
drop function public.clinic_reception_pharmacy_review(uuid, text, jsonb);
drop function public.clinic_reception_pharmacy_buy(uuid, jsonb, uuid);
drop function clinic_finance.pharmacy_drawer_ok(uuid, uuid, numeric);
alter table clinic_reception.pharmacy_purchases rename to pharmacy_purchases_rolled_back;
alter table clinic_reception.pharmacy_settings rename to pharmacy_settings_rolled_back;
alter table clinic_reception.pharmacy_saved_defs rename to pharmacy_saved_defs_rolled_back;
commit;
