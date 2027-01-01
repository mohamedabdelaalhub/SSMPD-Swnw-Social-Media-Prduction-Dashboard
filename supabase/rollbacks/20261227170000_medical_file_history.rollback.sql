-- Rollback of 20261227170000_medical_file_history.sql: the triggers and the functions go; the screens go back to a plain delete. The history table is dropped only when it is empty.
begin;
set local lock_timeout = '5s';
do $$ declare r record; n bigint; begin
  for r in select tgrelid::regclass t, tgname from pg_trigger where tgname in ('zz_medical_history', 'zz_medical_history_removed') and not tgisinternal loop execute format('drop trigger %I on %s', r.tgname, r.t); end loop;
  drop function if exists public.medical_file_history(uuid, bigint);
  drop function if exists public.medical_record_void(text, uuid, text);
  drop function if exists public.medical_history_write();
  drop function if exists public.medical_history_value(jsonb);
  if to_regclass('public.medical_history') is not null then
    select count(*) into n from public.medical_history;
    if n = 0 then drop table public.medical_history; else raise notice 'medical_history kept: % rows', n; end if;
  end if;
end $$;
notify pgrst, 'reload schema';
commit;
