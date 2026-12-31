-- Rollback of 20261231570000_main_case_once: the changed lines go back letter for letter. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.cash_case_new_difference()', $q$  if d is null then                                   -- not a collection drawer / no count
    old_ := clinic_finance.main_case_carried(new.shift_id, new.difference);
    if old_ = new.difference then return null; end if;   -- the main safe: the count before it found the same, and its file is still open
    new.difference := new.difference - old_;
    return new;
  end if;$q$,
     $q$  if d is null then return new; end if;              -- not a collection drawer / no count: unchanged$q$),
    ('clinic_finance.cash_case_new_difference()', $q$declare d numeric := clinic_finance.shift_own_difference(new.shift_id); old_ numeric;$q$,
     $q$declare d numeric := clinic_finance.shift_own_difference(new.shift_id);$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.main_case_carried(uuid, numeric);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
