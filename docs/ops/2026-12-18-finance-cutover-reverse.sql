-- REVERSE of docs/ops/2026-12-18-finance-cutover-close.sql (only after a COMMIT of it). No delete: every entry the close wrote gets a
-- reversing entry (debit ↔ credit, same shift, «عكس …»), then every row it changed is put back exactly as saved (before-image), in reverse
-- order (cash cases, shifts, then the inbox items). Dry-run as shipped (ROLLBACK); real run = COMMIT with the owner's words.
begin;
set local lock_timeout = '10s';
do $$ begin if not exists (select 1 from clinic_finance.ops_cutover_20261218) then raise exception 'مفيش إقفال محفوظ يترجع'; end if;
  if exists (select 1 from clinic_finance.ops_cutover_20261218 where step = 'reversed') then raise exception 'اترجع قبل كده'; end if; end $$;
do $$
declare x record; e uuid; o clinic_finance.entries%rowtype; cols text; actor uuid :=
  coalesce((select id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'), (select id from public.admins where role = 'super_admin' and active order by id limit 1));
begin
  -- 1) reverse the entries (newest first)
  for x in select * from clinic_finance.ops_cutover_20261218 where entry_id is not null order by id desc loop
    select * into o from clinic_finance.entries where id = x.entry_id;
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
    -- (source, source_id) is unique → a fresh source_id; the source flips so the drawer guards see the right direction
    values (case o.source when 'treasury_transfer_out' then 'treasury_binding' when 'treasury_binding' then 'treasury_transfer_out' else o.source end,
            gen_random_uuid(), 'عكس: ' || o.description, o.shift_id, actor) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit) select e, l.account, l.credit, l.debit from clinic_finance.lines l where l.entry_id = o.id;
  end loop;
  -- 2) put every changed row back (cash cases → shifts → inbox), newest change first
  for x in select * from clinic_finance.ops_cutover_20261218 where before is not null order by id desc loop
    select string_agg(format('%I = r.%I', c.column_name, c.column_name), ', ') into cols
      from information_schema.columns c where c.table_schema = split_part(x.tbl, '.', 1) and c.table_name = split_part(x.tbl, '.', 2)
       and c.column_name <> 'id' and c.is_generated = 'NEVER' and c.column_name in (select jsonb_object_keys(x.before));
    execute format('update %s t set %s from jsonb_populate_record(null::%s, $1) r where t.id::text = $2', x.tbl, cols, x.tbl) using x.before, x.row_id;
  end loop;
  insert into clinic_finance.ops_cutover_20261218(step, note) values ('reversed', 'عكس الإقفال التجريبي');
end $$;
select r.name, clinic_finance.treasury_balance(r.id) book_back from clinic_finance.registers r order by 1;
select round(sum(debit) - sum(credit), 2) trial_diff from clinic_finance.lines;
rollback;   -- DRY-RUN. Real run: COMMIT.
