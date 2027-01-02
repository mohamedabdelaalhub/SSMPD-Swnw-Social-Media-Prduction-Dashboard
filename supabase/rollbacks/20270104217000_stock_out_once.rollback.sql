-- Exact way back of 20270104217000_stock_out_once.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.inventory_stock_out_once(text, jsonb, uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
