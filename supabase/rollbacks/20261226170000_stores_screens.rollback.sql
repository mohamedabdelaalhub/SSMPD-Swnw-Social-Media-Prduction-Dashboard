-- Exact rollback of 20261226170000_stores_screens. The stores that were added stay (they are stores like the others). Refused while notes are written:
-- they would be lost.
begin;
set local lock_timeout = '5s';

-- >>> rollback >>>
do $$ begin
  if to_regprocedure('public.inventory_stores(text, jsonb)') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from public.inventory_locations where notes <> '') then raise exception 'فيه ملاحظات مكتوبة على مخازن، والرجوع هيمسحها'; end if;
end $$;
drop function public.inventory_stores(text, jsonb);
drop function clinic_finance.store_busy(uuid);
alter table public.inventory_locations drop column notes;
-- <<< rollback <<<

notify pgrst, 'reload schema';
commit;
