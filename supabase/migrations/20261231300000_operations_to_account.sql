-- A closed operation reaches the patient's open account (owner 2026-12-30). A draft: it joins two modules that are both OFF (20261231110000 the account, 20261231200000 the operations).
--   The account PULLS, as it does from its other sources: when patient accounts open the list or a file, case_file.sync() also reads hospital.operation_account() of the closed operations of the
--   stay, and each row that is ready goes through case_file.operation_line(). Closing an operation calls nothing here, so nothing here can stop it.
--   Once each: the row's own source is the reference. A row that waits comes at the first reading after it stops waiting.
--   No price is sent: the line says «بلا سعر» and does not count until patient accounts set its amount.
--   Groups: room, room_over, recovery = theatre · surgeon, assistant, anaesthetist, nurse, other = doctors · kit, extra, implant, rental = supplies.
--   Either module off, or a stay without an account = nothing. A test operation on an account that is not a test says «تجريبي» in its name.
-- One new function, and two functions of the account are replaced (sync, operation_line). No table changes and nothing of the operations service changes.
-- Rollback: supabase/rollbacks/20261231300000_operations_to_account.rollback.sql · PGlite: tests/operations-to-account-sql.cjs · Live dry-run: tests/operations-to-account-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('case_file.operation_line(uuid, text, text, text, numeric, numeric, timestamptz, uuid, text)') is null or to_regprocedure('hospital.operation_account(uuid, uuid)') is null then raise exception 'طبّق 20261231110000 و20261231200000 الأول'; end if;
  if to_regprocedure('case_file.from_operations(case_file.accounts)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- what the account should hold of the closed operations of its stay: the rows that wait for nothing. Nothing while the operations service is off in this branch.
-- Every kind has a group; one that a later file adds goes to «theatre», so it is seen and never lost. A quantity that is not a number of pieces says its unit in the name.
create function case_file.from_operations(a case_file.accounts) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select r.source, case when r.kind in ('surgeon', 'assistant', 'anaesthetist', 'nurse', 'other') then 'doctors' when r.kind in ('kit', 'extra', 'implant', 'rental') then 'supplies' else 'theatre' end,
      case r.kind when 'surgeon' then 'الجراح · ' when 'assistant' then 'مساعد الجراح · ' when 'anaesthetist' then 'طبيب التخدير · ' when 'nurse' then 'تمريض العمليات · ' when 'other' then 'فريق العمليات · ' when 'rental' then 'منظار مؤجَّر · ' else '' end
        || r.item || case when r.unit = 'دقيقة' then ' · بالدقيقة' else '' end || case when r.is_test and not a.is_test then ' · تجريبي' else '' end,
      '', r.qty, null::numeric, o.in_at, o.closed_by, 'coverage', null::integer
    from hospital.operations o join hospital.branches b on b.branch_id = o.branch_id and b.support_on join hospital.branch_services v on v.branch_id = o.branch_id and v.service = 'operations' and v.is_on
      cross join lateral hospital.operation_account(o.branch_id, o.id) with ordinality r(source, stay_id, kind, item, qty, unit, waits, ready, is_test, n)
   where o.branch_id = a.branch_id and o.stay_id = a.stay_id and o.closed_at is not null and r.ready order by o.in_at, o.id, r.n $$;

-- as in 20261231110000, and at its end the operations
create or replace function case_file.sync(p_account uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; s text; l record; op record;
begin
  select * into strict a from case_file.accounts where id = p_account for update;
  foreach s in array array['day', 'companion', 'kitchen', 'supplies', 'lab', 'radiology'] loop
    for l in select x.id from case_file.lines x where x.account_id = a.id and x.source = s and x.reverses is null and not x.reversed and not exists (select 1 from case_file.from_source(a, s) d where d.ref = x.ref) order by x.id loop
      perform case_file.withdraw(a, l.id, null, case s when 'day' then 'تغيّر حساب الأيام' when 'companion' then 'تغيّرت مدة المرافق أو حساب الأيام' else 'أُلغي من مصدره' end);
    end loop;
    insert into case_file.lines(branch_id, account_id, source, ref, grp, name, detail, qty, unit_price, amount, class_id, bearer, at, by_id)
      select a.branch_id, a.id, s, d.ref, d.grp, d.name, d.detail, d.qty, d.unit_price, round(d.qty * d.unit_price, 2), d.class_id, d.bearer, d.at, d.by_id from case_file.from_source(a, s) d order by d.at, d.ref
      on conflict (account_id, source, ref) where reverses is null and not reversed and ref is not null do nothing;
    -- a price that came later: only a line that has none, and that accounts did not price by a correction
    for l in update case_file.lines x set unit_price = d.unit_price, amount = round(x.qty * d.unit_price, 2), class_id = coalesce(x.class_id, d.class_id) from case_file.from_source(a, s) d
      where x.account_id = a.id and x.source = s and x.ref = d.ref and x.reverses is null and not x.reversed and x.amount is null and d.unit_price is not null
        and not exists (select 1 from case_file.lines k where k.corrects = x.id and k.state <> 'refused') returning x.name, x.amount loop
      perform case_file.log(a, null, 'priced', null, jsonb_build_object('name', l.name, 'amount', l.amount));
    end loop;
  end loop;
  -- the closed operations of the stay: each ready row once, through the one door
  for op in select x.* from case_file.from_operations(a) with ordinality x(ref, grp, name, detail, qty, unit_price, at, by_id, bearer, class_id, n)
      where not exists (select 1 from case_file.lines k where k.account_id = a.id and k.source = 'operation' and k.ref = x.ref and k.reverses is null and not k.reversed) order by x.n loop
    perform case_file.operation_line(a.stay_id, op.ref, op.name, op.grp, op.qty, null, op.at, op.by_id);
  end loop;
end $$;

-- as in 20261231110000, but it opens only the account of this stay: sync() calls it now, so it must not start another round
create or replace function case_file.operation_line(p_stay uuid, p_ref text, p_name text, p_group text, p_qty numeric, p_unit_price numeric, p_at timestamptz, p_by uuid, p_withdraw text default null) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; l case_file.lines; b uuid;
begin
  select y.branch_id into b from inpatient.stays y join case_file.branches s on s.branch_id = y.branch_id and s.case_on where y.id = p_stay;
  if not found then return null; end if;
  if coalesce(btrim(p_ref), '') = '' then raise exception 'مرجع العملية مطلوب'; end if;
  insert into case_file.accounts(branch_id, stay_id, patient_id, opened_at, is_test)
    select y.branch_id, y.id, y.patient_id, y.started_at, y.is_test or s.setup_mode from inpatient.stays y join case_file.branches s on s.branch_id = y.branch_id
     where y.id = p_stay and (y.ended_at is null or y.ended_at >= s.on_since) on conflict (stay_id) do nothing;
  select * into a from case_file.accounts where stay_id = p_stay for update; if not found then return null; end if;
  select * into l from case_file.lines where account_id = a.id and source = 'operation' and ref = p_ref and reverses is null and not reversed;
  if p_withdraw is not null then if l.id is not null then perform case_file.withdraw(a, l.id, p_by, p_withdraw); end if; return l.id; end if;
  if l.id is not null then return l.id; end if;
  perform hospital.pick(p_group, array['theatre', 'supplies', 'drugs', 'doctors', 'medical'], 'مجموعة البند غير معروفة');
  if p_qty is null or p_qty <= 0 or p_unit_price < 0 then raise exception 'العدد أو السعر غير صحيح'; end if;
  insert into case_file.lines(branch_id, account_id, source, ref, grp, name, qty, unit_price, amount, bearer, at, by_id) values (a.branch_id, a.id, 'operation', p_ref, p_group, p_name, p_qty, p_unit_price, round(p_qty * p_unit_price, 2), 'coverage', p_at, p_by) returning * into l;
  return l.id;
end $$;

revoke all on function case_file.from_operations(case_file.accounts) from public, anon, authenticated;
revoke all on function case_file.sync(uuid) from public, anon, authenticated;
revoke all on function case_file.operation_line(uuid, text, text, text, numeric, numeric, timestamptz, uuid, text) from public, anon, authenticated;
-- grant-decision: case_file.from_operations
-- grant-decision: case_file.sync
-- grant-decision: case_file.operation_line
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
