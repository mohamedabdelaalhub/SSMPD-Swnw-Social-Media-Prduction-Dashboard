-- Rollback of 20261231610000_stock_out_once: the key function is dropped (release the old page first: the new windows call it). Movements stay.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.inventory_stock_out_once(text, jsonb, uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
