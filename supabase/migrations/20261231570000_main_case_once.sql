-- Main safe: a shortage (or surplus) that stays from one count to the next has one file, not a new one at every count.
-- Collection drawers already work this way (20261206300000): a case records only the difference its own shift made. The main safe was left out because it carries its cash.
-- Now a count of the main safe that finds the same difference as the count before it, while that difference still has an open file, opens nothing; a bigger one opens a file for the
-- excess only. A difference whose file was closed, a smaller one or one in the other direction is recorded as before. Files already open are not touched. No entry changes.
-- Rollback: supabase/rollbacks/20261231570000_main_case_once.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
-- the part of a main-safe difference that the count before it already found and that still has an open file (0 = none)
create function clinic_finance.main_case_carried(p_shift uuid, p_difference numeric) returns numeric
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s clinic_finance.shifts%rowtype; car numeric; open_ numeric; old_ numeric;
begin
  select x.* into s from clinic_finance.shifts x join clinic_finance.registers r on r.id = x.register_id where x.id = p_shift and r.treasury_kind = 'main';
  if not found then return 0; end if;
  select x.counted - s.opening_book into car from clinic_finance.shifts x where x.register_id = s.register_id and (x.opened_at, x.id) < (s.opened_at, s.id)
     and x.status <> 'open' and x.counted is not null order by x.opened_at desc, x.id desc limit 1;
  if car is null or car = 0 or sign(car) <> sign(p_difference) then return 0; end if;
  select coalesce(sum(z.amount_left), 0) into open_ from clinic_finance.cash_cases c join clinic_finance.shifts x on x.id = c.shift_id cross join lateral clinic_finance.case_state(c.id) z
   where x.register_id = s.register_id and x.id <> s.id and sign(c.difference) = sign(p_difference) and z.state <> 'done';
  old_ := least(abs(car), open_);
  return case when abs(p_difference) < old_ then 0 else sign(p_difference) * old_ end;
end $$;
revoke all on function clinic_finance.main_case_carried(uuid, numeric) from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.cash_case_new_difference()', $q$declare d numeric := clinic_finance.shift_own_difference(new.shift_id);$q$,
     $q$declare d numeric := clinic_finance.shift_own_difference(new.shift_id); old_ numeric;$q$),
    ('clinic_finance.cash_case_new_difference()', $q$  if d is null then return new; end if;              -- not a collection drawer / no count: unchanged$q$,
     $q$  if d is null then                                   -- not a collection drawer / no count
    old_ := clinic_finance.main_case_carried(new.shift_id, new.difference);
    if old_ = new.difference then return null; end if;   -- the main safe: the count before it found the same, and its file is still open
    new.difference := new.difference - old_;
    return new;
  end if;$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
