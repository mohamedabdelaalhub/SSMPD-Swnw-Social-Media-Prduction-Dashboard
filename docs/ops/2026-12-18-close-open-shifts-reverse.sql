-- REVERSE of docs/ops/2026-12-18-close-open-shifts.sql: every closed shift (finance + reception mirror) back to its saved row. Writes no
-- ledger line (the close wrote none). Dry-run as shipped (ROLLBACK); real run = COMMIT.
begin;
set local lock_timeout = '10s';
do $$
declare x record; cols text;
begin
  if not exists (select 1 from clinic_finance.ops_close_shifts_20261218) then raise exception 'مفيش قفل محفوظ يترجع'; end if;
  for x in select * from clinic_finance.ops_close_shifts_20261218 order by id desc loop
    select string_agg(format('%I = r.%I', c.column_name, c.column_name), ', ') into cols
      from information_schema.columns c where c.table_schema = split_part(x.tbl, '.', 1) and c.table_name = split_part(x.tbl, '.', 2)
       and c.column_name <> 'id' and c.is_generated = 'NEVER' and c.column_name in (select jsonb_object_keys(x.before));
    execute format('update %s t set %s from jsonb_populate_record(null::%s, $1) r where t.id::text = $2', x.tbl, cols, x.tbl) using x.before, x.row_id;
  end loop;
  delete from clinic_finance.ops_close_shifts_20261218;   -- the backup table's own rows only, so the close can be run again
end $$;
select s.status, count(*) from clinic_finance.shifts s group by 1;
rollback;   -- DRY-RUN. Real run: COMMIT.
