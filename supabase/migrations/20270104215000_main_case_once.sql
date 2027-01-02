-- Main safe: a shortage (or surplus) that stays from one count to the next has one file, not a new one at every count.
-- Collection drawers already work this way (20261206300000): a case records only the difference its own shift made. The main safe was left out because it carries its cash.
-- Now the difference of a count is compared with ALL the files of the main safe that are still open in the same direction, whatever was counted in between: what they already hold opens
-- nothing, more than that opens a file for the excess only. −8, +2, −8 is one file of −8 and one of +2; 500 missing then 300 missing is one file of 500.
-- A difference whose file was closed is recorded again, as before. Files already open are not touched. No entry changes, and the count itself keeps its full difference on the shift.
-- What a count found and did not file again is written in clinic_finance.cash_case_carried, and the nightly cash_check() reads it: no false «a counted difference with no case».
-- Rollback: supabase/rollbacks/20270104215000_main_case_once.rollback.sql — live test: tests/check-fix-main-case-once-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
create table if not exists clinic_finance.cash_case_carried(   -- kept by the way back
  shift_id uuid primary key references clinic_finance.shifts(id),
  carried numeric(14,2) not null check (carried <> 0),
  noted_at timestamptz not null default now());
alter table clinic_finance.cash_case_carried enable row level security;
revoke all on clinic_finance.cash_case_carried from public, anon, authenticated;
-- the part of a main-safe difference that files still open already hold (0 = none), with its sign
create function clinic_finance.main_case_held(p_shift uuid, p_difference numeric) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select (select sign(p_difference) * least(abs(p_difference), coalesce(sum(z.amount_left), 0))
    from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'main'
    join clinic_finance.shifts x on x.register_id = s.register_id and x.id <> s.id
    join clinic_finance.cash_cases c on c.shift_id = x.id and sign(c.difference) = sign(p_difference)
    cross join lateral clinic_finance.case_state(c.id) z
   where s.id = p_shift and z.state <> 'done') $$;
revoke all on function clinic_finance.main_case_held(uuid, numeric) from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.cash_case_new_difference()', array['31536f85b35795635dc655b668d3b866'], array['120e8270f77e4a930c32f32cba00f093']),
    ('clinic_finance.cash_check()', array['2c6981f7da1788496c2e369192f0f5b3'], array['9fe84b900be86ce77b695f78c4c7f8e7'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.cash_case_new_difference()', $q$declare d numeric := clinic_finance.shift_own_difference(new.shift_id);$q$,
     $q$declare d numeric := clinic_finance.shift_own_difference(new.shift_id); held numeric;$q$),
    ('clinic_finance.cash_case_new_difference()', $q$  if d is null then return new; end if;              -- not a collection drawer / no count: unchanged$q$,
     $q$  if d is null then                                   -- not a collection drawer / no count
    held := clinic_finance.main_case_held(new.shift_id, new.difference);
    if held <> 0 then
      insert into clinic_finance.cash_case_carried(shift_id, carried) values (new.shift_id, held) on conflict (shift_id) do nothing;
      if held = new.difference then return null; end if;   -- the main safe: open files already hold all of it
      new.difference := new.difference - held;
    end if;
    return new;
  end if;$q$),
    ('clinic_finance.cash_check()', $q$select h.id, clinic_finance.shift_difference(h.id) diff,$q$,
     $q$select h.id, clinic_finance.shift_difference(h.id) - coalesce((select q.carried from clinic_finance.cash_case_carried q where q.shift_id = h.id), 0) diff,$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
