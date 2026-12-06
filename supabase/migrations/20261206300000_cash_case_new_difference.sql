-- «فروق الخزينة» — a collection drawer's case records only the difference that shift made (main chat 7, 2026-12-06; applied with
-- the owner's word). Found on «خزينة مازن» (live 2026-12-06): every handover hands over the whole drawer, but a shortage that was never
-- settled stays in the register's book, so each later handover compared its count against the old shortage too and opened a NEW case
-- for the full running total (−6,084.5 / −7,964.5 / −8,474.5 three times …). Settling them («تسوية الفرق», full amount each) would book
-- the same money several times; opening_book is a snapshot taken when the shift opens, so overlapping shifts made the totals drift too.
-- Rule (collection drawers only — treasury_kind 'collection', not the main custody):
--   a collection drawer starts every shift physically empty (the previous handover took everything), so the shift's own difference is
--     its count − the cash it moved itself = end_counted − Σ(cash-account lines of entries on this shift posted BEFORE it ended)
--   (the handover transfer itself is posted at/after the end and is not counted). The case gets that difference; when it is 0 no case
--   is opened. Main custody and other drawers, and shifts with no recorded count, keep the amount the caller passed.
-- One BEFORE INSERT trigger on clinic_finance.cash_cases — all six callers insert (shift_id, difference) ON CONFLICT DO NOTHING without
-- RETURNING, so skipping the row (RETURN NULL) is safe. EXISTING CASES ARE NOT TOUCHED (rule 11; the owner decides them separately).
-- Nothing else changes: the shift list keeps showing the full difference with «رصيد اتنقل من ورديات قبل كده».
-- Rollback: supabase/rollbacks/20261206300000_cash_case_new_difference.rollback.sql
begin;
set local lock_timeout = '5s';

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

commit;
