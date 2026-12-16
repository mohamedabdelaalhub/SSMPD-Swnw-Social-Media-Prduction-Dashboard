-- Rollback: the same as HR pressing «إيقاف الربط» from today (public.hr_day_shift('flex_stop')) as the owner — the link ends
-- yesterday, his doctor shifts from today are recomputed away, and his weekly schedule applies again. ONE transaction.
begin;
set local lock_timeout = '5s';
do $r$
declare owner_uid uuid; res jsonb;
begin
  select a.user_id into owner_uid from public.admins a where a.id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and a.active;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', owner_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', owner_uid::text, true);
  res := public.hr_day_shift('flex_stop', jsonb_build_object('person_id', 'ac1dd517-3392-4e0d-b0c7-b998bf1a996f'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  raise notice 'flex_stop: %', res;
end $r$;
commit;
