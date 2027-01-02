-- Exact way back of 20270104215000_main_case_once.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.cash_check()', array['9fe84b900be86ce77b695f78c4c7f8e7'], array['2c6981f7da1788496c2e369192f0f5b3']),
    ('clinic_finance.cash_case_new_difference()', array['120e8270f77e4a930c32f32cba00f093'], array['31536f85b35795635dc655b668d3b866'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.cash_check()', $q$select h.id, clinic_finance.shift_difference(h.id) - coalesce((select q.carried from clinic_finance.cash_case_carried q where q.shift_id = h.id), 0) diff,$q$,
     $q$select h.id, clinic_finance.shift_difference(h.id) diff,$q$),
    ('clinic_finance.cash_case_new_difference()', $q$  if d is null then                                   -- not a collection drawer / no count
    held := clinic_finance.main_case_held(new.shift_id, new.difference);
    if held <> 0 then
      insert into clinic_finance.cash_case_carried(shift_id, carried) values (new.shift_id, held) on conflict (shift_id) do nothing;
      if held = new.difference then return null; end if;   -- the main safe: open files already hold all of it
      new.difference := new.difference - held;
    end if;
    return new;
  end if;$q$,
     $q$  if d is null then return new; end if;              -- not a collection drawer / no count: unchanged$q$),
    ('clinic_finance.cash_case_new_difference()', $q$declare d numeric := clinic_finance.shift_own_difference(new.shift_id); held numeric;$q$,
     $q$declare d numeric := clinic_finance.shift_own_difference(new.shift_id);$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.main_case_held(uuid, numeric);
-- clinic_finance.cash_case_carried stays, closed to everybody: it says why a count has no file
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
