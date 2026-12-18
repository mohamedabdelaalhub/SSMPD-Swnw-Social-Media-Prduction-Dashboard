-- REVERSE of docs/ops/2026-12-18-phantom-shift-openings.sql (only after a COMMIT of it). No delete: each entry it wrote gets a reversing
-- entry; every row it changed goes back to its saved value, newest change first: the cleanup steps 6–8, then the cash-case fixes of
-- step 4, then the phantom-opening steps 1–3. Dry-run as shipped (ROLLBACK); real run = COMMIT with the owner's words.
begin;
set local lock_timeout = '10s';
do $$ begin
  if to_regclass('clinic_finance.ops_phantom_opening_20261218') is null then raise exception 'السكريبت ما اتنفذش — مفيش حاجة ترجع'; end if;
  if exists (select 1 from clinic_finance.audit where action = 'ops_phantom_cleanup_reversed') then raise exception 'اترجع قبل كده'; end if;
end $$;
do $$
declare x record; oe clinic_finance.entries%rowtype; e uuid; cols text; actor uuid :=
  coalesce((select id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'), (select id from public.admins where role = 'super_admin' and active order by id limit 1));
begin
  -- 1) reverse every entry (steps 5, 7, 8)
  for x in select entry_id from clinic_finance.ops_cleanup_20261218 where entry_id is not null
           union all select entry_id from clinic_finance.ops_register_zero_20261218 where to_regclass('clinic_finance.ops_register_zero_20261218') is not null and entry_id is not null loop
    select * into oe from clinic_finance.entries where id = x.entry_id;
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
    values (case oe.source when 'treasury_transfer_out' then 'treasury_binding' when 'treasury_binding' then 'treasury_transfer_out' else oe.source end,
            gen_random_uuid(), 'عكس: ' || oe.description, oe.shift_id, actor) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit) select e, l.account, l.credit, l.debit from clinic_finance.lines l where l.entry_id = oe.id;
  end loop;
  -- 2) rows of steps 6–7 back (cash cases, stored differences, employee debts), newest first
  for x in select * from clinic_finance.ops_cleanup_20261218 where before is not null order by id desc loop
    select string_agg(format('%I = r.%I', c.column_name, c.column_name), ', ') into cols
      from information_schema.columns c where c.table_schema = split_part(x.tbl, '.', 1) and c.table_name = split_part(x.tbl, '.', 2)
       and c.column_name <> 'id' and c.is_generated = 'NEVER' and c.column_name in (select jsonb_object_keys(x.before));
    execute format('update %s t set %s from jsonb_populate_record(null::%s, $1) r where t.id::text = $2', x.tbl, cols, x.tbl) using x.before, x.row_id;
  end loop;
  -- 3) cash-case fixes of step 4
  for x in select * from clinic_finance.cash_case_fixes where reason like 'ops 2026-12-18%' and kind in ('duplicate', 'amount') order by fixed_at desc loop
    select string_agg(format('%I = r.%I', c.column_name, c.column_name), ', ') into cols
      from information_schema.columns c where c.table_schema = 'clinic_finance' and c.table_name = 'cash_cases'
       and c.column_name <> 'id' and c.is_generated = 'NEVER' and c.column_name in (select jsonb_object_keys(x.before));
    execute format('update clinic_finance.cash_cases t set %s from jsonb_populate_record(null::clinic_finance.cash_cases, $1) r where t.id = $2', cols) using x.before, x.case_id;
  end loop;
  -- 4) steps 1–3: openings, stored expected, the reception mirror, Zeina's handover
  update clinic_finance.shifts s set opening_book = o.old_opening, end_expected = o.old_end_expected, ended_at = o.old_ended_at, end_counted = o.old_end_counted
    from clinic_finance.ops_phantom_opening_20261218 o where o.shift_id = s.id;
  update clinic_reception.shifts rs set expected = (o.old_reception->>'expected')::numeric, difference = (o.old_reception->>'difference')::numeric
    from clinic_finance.ops_phantom_opening_20261218 o where o.old_reception is not null and rs.id = (o.old_reception->>'id')::uuid;
  update clinic_finance.peer_handovers h set status = o.old_handover->>'status', decided_at = (o.old_handover->>'decided_at')::timestamptz,
         decision_note = o.old_handover->>'decision_note'
    from clinic_finance.ops_phantom_opening_20261218 o where o.old_handover is not null and h.id = (o.old_handover->>'id')::uuid;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (actor, 'ops_phantom_cleanup_reversed', null, '{}'::jsonb);
end $$;
select r.name, clinic_finance.treasury_balance(r.id) book_back from clinic_finance.registers r where r.treasury_kind = 'collection' order by 1;
rollback;   -- DRY-RUN. Real run: COMMIT.
