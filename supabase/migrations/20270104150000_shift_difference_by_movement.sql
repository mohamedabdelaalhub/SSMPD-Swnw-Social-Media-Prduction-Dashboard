-- The difference of a shift («فرق الوردية») counts the movements that were in the drawer's book when the count was saved, by their order, not by their time.
-- Before: clinic_finance.shift_own_difference took the entries with created_at < ended_at. Both are the START time of their transaction, so
--   * the platform money that leaves the drawer in the same call as the count («end_shift») has exactly the same time and was not taken out:
--     10 short was recorded on the cashier as 110 short, and 100 over got no case at all;
--   * a collection saved while the count was waiting for it has a later time than the count, and was left out the same way.
-- Now: the moment a shift ends, the number of its last movement is kept on it (shifts.end_event_no), and the difference takes the entries up to that number.
--   The hand-in posts its own movement after the end, so it stays outside, as before.
-- Unchanged: a shift closed without a count of its own, every shift that ended before this file (no number kept: the old rule), the case, the review,
--   signatures, grants, search_path. No row and no amount is changed here.
-- Works whether or not 20261231570000 (one case per main-safe shortage, which patches clinic_finance.cash_case_new_difference) has run.
-- Rollback: supabase/rollbacks/20270104150000_shift_difference_by_movement.rollback.sql — test: tests/shift-difference-by-movement-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.shift_end_event()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if md5(pg_get_functiondef('clinic_finance.shift_own_difference(uuid)'::regprocedure)) <> '02cc7f449975b174d7f12410d13a4571' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
alter table clinic_finance.shifts add column end_event_no bigint;
comment on column clinic_finance.shifts.end_event_no is 'the last movement of this shift when its count was saved; null = ended before 20270104150000, or not ended';

create function clinic_finance.shift_end_event() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.ended_at is null then new.end_event_no := null;                     -- taken back («رجوع عن التسليم»): the next end keeps a new number
  elsif old.ended_at is null then
    new.end_event_no := coalesce((select max(e.event_no) from clinic_finance.entries e where e.shift_id = new.id), 0);
  end if;
  return new;
end $$;
revoke all on function clinic_finance.shift_end_event() from public, anon, authenticated;
create trigger shift_end_event before update of ended_at on clinic_finance.shifts for each row execute function clinic_finance.shift_end_event();

do $m$ declare g regprocedure := 'clinic_finance.shift_own_difference(uuid)'; d text := pg_get_functiondef(g);
  a constant text := $a$and e.created_at < coalesce(s.ended_at, s.closed_at)$a$;
begin
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  execute replace(d, a, 'and case when s.end_event_no is not null then e.event_no <= s.end_event_no else e.created_at < coalesce(s.ended_at, s.closed_at) end');
end $m$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
