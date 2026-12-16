-- Rollback of 20261211300000_day_movements_allocations.sql: the saved definition of clinic_finance.day_movements_before_money_scope
-- comes back (no 'allocations' per service). Read-only RPC — no data to undo.
begin;
do $$ begin
  if to_regclass('clinic_finance.day_movements_alloc_saved') is null then raise exception 'الملف ده مش متطبق'; end if;
  execute (select def from clinic_finance.day_movements_alloc_saved where name = 'day_movements_before_money_scope');
end $$;
drop table clinic_finance.day_movements_alloc_saved;
commit;
