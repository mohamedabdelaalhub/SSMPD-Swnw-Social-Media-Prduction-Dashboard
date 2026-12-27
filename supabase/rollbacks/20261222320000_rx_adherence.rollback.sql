-- Rollback of 20261222320000_rx_adherence: the screens stop showing the adherence box; no data is touched.
begin;
set local lock_timeout = '5s';
drop function if exists public.rx_adherence(uuid, uuid, uuid);
commit;
