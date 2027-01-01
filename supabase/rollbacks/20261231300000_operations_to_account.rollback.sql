-- Rollback of 20261231300000_operations_to_account: the account stops reading the operations, and its two functions are again as in 20261231110000. Lines that arrived stay: nothing is deleted from an account.
-- Run it before the rollbacks of 20261231200000 and 20261231110000.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
create or replace function case_file.sync(p_account uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; s text; l record;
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
end $$;
create or replace function case_file.operation_line(p_stay uuid, p_ref text, p_name text, p_group text, p_qty numeric, p_unit_price numeric, p_at timestamptz, p_by uuid, p_withdraw text default null) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; l case_file.lines; b uuid;
begin
  select y.branch_id into b from inpatient.stays y join case_file.branches s on s.branch_id = y.branch_id and s.case_on where y.id = p_stay;
  if not found then return null; end if;
  if coalesce(btrim(p_ref), '') = '' then raise exception 'مرجع العملية مطلوب'; end if;
  perform case_file.sync_branch(b);
  select * into a from case_file.accounts where stay_id = p_stay for update; if not found then return null; end if;
  select * into l from case_file.lines where account_id = a.id and source = 'operation' and ref = p_ref and reverses is null and not reversed;
  if p_withdraw is not null then if l.id is not null then perform case_file.withdraw(a, l.id, p_by, p_withdraw); end if; return l.id; end if;
  if l.id is not null then return l.id; end if;
  perform hospital.pick(p_group, array['theatre', 'supplies', 'drugs', 'doctors', 'medical'], 'مجموعة البند غير معروفة');
  if p_qty is null or p_qty <= 0 or p_unit_price < 0 then raise exception 'العدد أو السعر غير صحيح'; end if;
  insert into case_file.lines(branch_id, account_id, source, ref, grp, name, qty, unit_price, amount, bearer, at, by_id) values (a.branch_id, a.id, 'operation', p_ref, p_group, p_name, p_qty, p_unit_price, round(p_qty * p_unit_price, 2), 'coverage', p_at, p_by) returning * into l;
  return l.id;
end $$;
drop function case_file.from_operations(case_file.accounts);
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
