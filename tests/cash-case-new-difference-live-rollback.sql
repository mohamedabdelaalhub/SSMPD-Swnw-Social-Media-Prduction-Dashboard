-- Live dry-run for 20261206300000_cash_case_new_difference.sql (self-contained: the migration body verbatim, then the checks). ENDS IN ROLLBACK.
-- Uses real shifts read on 2026-12-06 (no new money, no settlements):
--   «خزينة مازن» 3e3ef416 (12-03): stored −8,474.50 (running total) → its own difference is −2,390.00
--   «خزينة منار» 68294e88 (12-04): stored −2,640.00 (same old shortage again) → its own difference is 0 → no case
--   a shift that is not on a collection drawer keeps the amount passed
-- Each step deletes the existing case INSIDE the transaction and re-inserts it the way the handover functions do.
begin;
set local lock_timeout = '5s';
-- ===== migration 20261206300000 body (verbatim, without begin/commit) =====
do $$ begin
  if to_regprocedure('clinic_finance.cash_case_new_difference()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.cash_cases') is null or to_regprocedure('clinic_finance.is_cash_account(text)') is null then
    raise exception 'مكونات فروق الخزينة غير موجودة'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'registers' and column_name = 'treasury_kind')
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'shifts' and column_name = 'end_counted') then
    raise exception 'أعمدة الخزن/الورديات المتوقعة مش موجودة'; end if;
end $$;

-- the difference a collection shift made by itself (null = not a collection drawer / no count recorded → caller's amount stays)
create function clinic_finance.shift_own_difference(p_shift uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select round(s.end_counted - coalesce((select sum(l.debit - l.credit) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
                                          where e.shift_id = s.id and clinic_finance.is_cash_account(l.account)
                                            and e.created_at < coalesce(s.ended_at, s.closed_at)), 0), 2)
    from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
   where s.id = p_shift and r.treasury_kind = 'collection' and not coalesce(s.is_main, false)
     and s.end_counted is not null and coalesce(s.ended_at, s.closed_at) is not null;
$$;
revoke all on function clinic_finance.shift_own_difference(uuid) from public, anon, authenticated;

create function clinic_finance.cash_case_new_difference() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare d numeric := clinic_finance.shift_own_difference(new.shift_id);
begin
  if d is null then return new; end if;              -- not a collection drawer / no count: unchanged
  if d = 0 then return null; end if;                  -- the shift itself matched: the old difference already has its own case
  if d <> new.difference then new.difference := d; end if;
  return new;
end $$;
revoke all on function clinic_finance.cash_case_new_difference() from public, anon, authenticated;

create trigger cash_case_new_difference before insert on clinic_finance.cash_cases
  for each row execute function clinic_finance.cash_case_new_difference();
-- ===== end of migration body =====
do $$
declare v numeric; n int := 0; s uuid;
begin
  -- 1. Mazen 12-03: running total → own difference
  delete from clinic_finance.cash_cases where shift_id = '3e3ef416-aa40-4b8d-beb8-3aada75869e7';
  insert into clinic_finance.cash_cases(shift_id, difference) values ('3e3ef416-aa40-4b8d-beb8-3aada75869e7', -8474.50) on conflict (shift_id) do nothing;
  select difference into v from clinic_finance.cash_cases where shift_id = '3e3ef416-aa40-4b8d-beb8-3aada75869e7';
  if v is distinct from -2390.00 then raise exception 'FAIL 1: expected -2390.00, got %', v; end if; n := n + 1;
  raise notice 'PASS 1: Mazen 12-03 case = % (was -8474.50)', v;

  -- 2. Manar 12-04: the shift itself matched → no case
  select id into s from clinic_finance.shifts where id::text like '68294e88%';
  if s is null then raise exception 'FAIL 2: shift 68294e88 not found'; end if;
  delete from clinic_finance.cash_cases where shift_id = s;
  insert into clinic_finance.cash_cases(shift_id, difference) values (s, -2640.00) on conflict (shift_id) do nothing;
  if exists (select 1 from clinic_finance.cash_cases where shift_id = s) then raise exception 'FAIL 2: a case was opened for a matched shift'; end if; n := n + 1;
  raise notice 'PASS 2: Manar 12-04 — no case (was -2640.00)';

  -- 3. helper agrees on every Mazen shift: Σ own differences = −(book of the handed-over shifts) (−8,174.50 on 2026-12-06)
  select sum(clinic_finance.shift_own_difference(x.id)) into v from clinic_finance.shifts x
   where x.register_id = '3b39cfc5-8e71-43cd-9b22-87c1cdbbc4ea' and x.end_counted is not null;
  if v is distinct from -(select sum(l.debit - l.credit) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id
                          join clinic_finance.shifts x on x.id = e.shift_id
                         where x.register_id = '3b39cfc5-8e71-43cd-9b22-87c1cdbbc4ea' and x.end_counted is not null
                           and clinic_finance.is_cash_account(l.account)) then
    raise exception 'FAIL 3: Σ own differences % ≠ −book', v; end if; n := n + 1;
  raise notice 'PASS 3: Σ own differences on «خزينة مازن» = % = −book', v;

  -- 4. not a collection drawer → amount unchanged
  select x.id into s from clinic_finance.shifts x join clinic_finance.registers r on r.id = x.register_id
   where (r.treasury_kind is distinct from 'collection' or coalesce(x.is_main, false))
     and not exists (select 1 from clinic_finance.cash_cases c where c.shift_id = x.id) limit 1;
  if s is null then raise notice 'SKIP 4: no non-collection shift without a case';
  else
    insert into clinic_finance.cash_cases(shift_id, difference) values (s, 123.45) on conflict (shift_id) do nothing;
    select difference into v from clinic_finance.cash_cases where shift_id = s;
    if v is distinct from 123.45 then raise exception 'FAIL 4: expected 123.45, got %', v; end if; n := n + 1;
    raise notice 'PASS 4: non-collection shift keeps 123.45';
  end if;

  -- 5. other cases untouched by the migration (the old Mazen 12-04 case still holds its stored amount)
  select difference into v from clinic_finance.cash_cases where shift_id = 'edd3ddac-5b2f-40ae-91e1-3211e3adb1a4';
  if v is distinct from -8474.50 then raise exception 'FAIL 5: existing case changed (%)', v; end if; n := n + 1;
  raise notice 'PASS 5: existing cases untouched';
  raise notice 'ALL PASS (% checks)', n;
end $$;
rollback;
