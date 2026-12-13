-- Exact rollback of 20261214120000_dental_open_pack. Restores «تنفيذ وتسجيل المستلزمات» from the saved body, then drops what the file added.
-- Movements already posted by executions stay as normal stock / cost history (they are ordinary 'included' movements).
begin;
set local lock_timeout = '5s';
do $$ declare d text; begin
  select def into d from clinic_reception.open_pack_saved_defs where sig = 'public.clinic_reception_performer(uuid,text,jsonb)';
  if d is null then raise exception 'saved body missing'; end if;
  execute d;
end $$;
drop function if exists public.clinic_reception_open_pack(uuid, text, jsonb);
drop function if exists clinic_reception.open_pack_apply(uuid, uuid, uuid, jsonb);
drop function if exists clinic_reception.open_pack_current(uuid, uuid, uuid);
drop function if exists clinic_reception.open_pack_info(uuid, uuid);
drop function if exists clinic_reception.open_pack_editor();
drop table if exists clinic_reception.open_pack_uses;
drop table if exists clinic_reception.open_packs;
drop table if exists clinic_reception.open_pack_items;
drop table if exists clinic_reception.open_pack_saved_defs;
notify pgrst, 'reload schema';
commit;
