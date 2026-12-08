-- Live dry-run for 20261208920000_cash_limit_post_close — ONE transaction ending in ROLLBACK, nothing stays.
begin;
set local lock_timeout = '5s';
create temp table cl_res(n serial, step text, ok boolean, detail text);
create temp table cl_before as
  select s.id, s.register_id, clinic_finance.cash_limit(s.id) lim, clinic_finance.shift_cash(s.id) cash from clinic_finance.shifts s where s.status = 'open' and s.closed_at is null;
-- >>> migration body >>>

do $$
declare d text; a text := 'and e.event_no>c.close_event_no),0) v from last_count c)'; b text := 'and e.event_no>c.close_event_no and s.closed_at is null),0) v from last_count c)'; n int;
begin
  if to_regprocedure('clinic_finance.cash_limit_before_post_close(uuid)') is not null then raise exception '20261208920000 متطبّق قبل كده'; end if;
  d := pg_get_functiondef('clinic_finance.cash_limit(uuid)'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في cash_limit اتغيّرت (لقيتها % مرة، md5 %)', n, md5(d); end if;
  -- keep the exact previous body for the rollback
  execute replace(replace(d, 'FUNCTION clinic_finance.cash_limit(', 'FUNCTION clinic_finance.cash_limit_before_post_close('), 'CREATE OR REPLACE', 'CREATE');
  execute replace(d, a, b);
end $$;
revoke all on function clinic_finance.cash_limit_before_post_close(uuid) from public, anon, authenticated;

-- <<< migration body <<<
create temp table cl_after as select b.id, b.register_id, b.lim before, clinic_finance.cash_limit(b.id) after, b.cash from cl_before b;
select a.*, (select g.name from clinic_finance.registers g where g.id = a.register_id) register from cl_after a where a.after <> a.before;
do $t$ declare r record; ok boolean; exp numeric; begin
  -- 01 never lower than before
  insert into cl_res(step, ok, detail) select '01 no open shift got a lower limit', coalesce(bool_and(after >= before), true), count(*) filter (where after < before) || ' lower' from cl_after;
  -- 02 the limit = least(book, last count + cash lines of OPEN shifts after it), recomputed independently, for every open shift
  ok := true;
  for r in select a.id, a.register_id, a.after from cl_after a loop
    select greatest(0, least(
      (select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id join clinic_finance.shifts s on s.id = e.shift_id
        where s.register_id = r.register_id and clinic_finance.is_cash_account(l.account)),
      coalesce((select c.counted + coalesce((select sum(l.debit - l.credit) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id join clinic_finance.shifts s on s.id = e.shift_id
                 where s.register_id = r.register_id and clinic_finance.is_cash_account(l.account) and e.event_no > c.close_event_no and s.closed_at is null), 0)
                from clinic_finance.shifts c where c.register_id = r.register_id and c.closed_at is not null order by c.closed_at desc, c.id desc limit 1),
               (select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id join clinic_finance.shifts s on s.id = e.shift_id
                 where s.register_id = r.register_id and clinic_finance.is_cash_account(l.account)))))
      into exp;
    if exp is distinct from r.after then ok := false; insert into cl_res(step, ok, detail) values ('02 detail', false, r.id || ': ' || r.after || ' ≠ ' || exp); end if;
  end loop;
  insert into cl_res(step, ok, detail) values ('02 every open shift: limit = least(book, count + open-shift cash after it)', ok, (select count(*) from cl_after)::text || ' open shifts');
  -- 03 a limit only changed where a closed shift has cash lines after the last count (post-close settlements)
  insert into cl_res(step, ok, detail) select '03 changed only where a closed shift posted cash after its count',
    coalesce(bool_and(exists (select 1 from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id join clinic_finance.shifts s on s.id = e.shift_id
       where s.register_id = a.register_id and s.closed_at is not null and clinic_finance.is_cash_account(l.account)
         and e.event_no > (select c.close_event_no from clinic_finance.shifts c where c.register_id = a.register_id and c.closed_at is not null order by c.closed_at desc, c.id desc limit 1))), true),
    count(*) || ' changed' from cl_after a where a.after <> a.before;
  -- 04 خزينة زينة's shift (if still open): the 315 settlement no longer counted twice
  insert into cl_res(step, ok, detail) select '04 Zeina c116ff70: limit = drawer cash (was 135)', a.after = least(a.cash, a.after) and a.after > a.before and a.after >= 375, a.before || ' → ' || a.after || ' (cash ' || a.cash || ')'
    from cl_after a where a.id::text like 'c116ff70%';
  if not found then insert into cl_res(step, ok, detail) values ('04 Zeina c116ff70', true, 'shift closed since — INFO'); end if;
  insert into cl_res(step, ok, detail) values ('05 previous body saved, closed to clients', to_regprocedure('clinic_finance.cash_limit_before_post_close(uuid)') is not null
    and not has_function_privilege('authenticated', 'clinic_finance.cash_limit_before_post_close(uuid)', 'execute'), '');
end $t$;
select n, step, ok, detail from cl_res order by n;
select case when bool_and(ok) then 'VERDICT: PASS' else 'VERDICT: FAIL' end || ' (' || count(*) filter (where ok) || '/' || count(*) || ')' verdict from cl_res;
rollback;
