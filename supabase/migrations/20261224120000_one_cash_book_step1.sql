-- One cash book, step 1 of 5 (owner 2026-12-23 «موافق علي تصميم الحساب الواحد»): the three functions and a nightly check. NOTHING USES THEM YET:
-- no screen, no button, no existing function is changed, and nothing is posted. They run beside today's formulas for a few nights and say where
-- the two disagree; step 2 starts only after that, with his own word.
--   1. drawer_now(shift)        what should be in the drawer now = the cash book − cash on its way + differences counted at hand-overs, with its parts.
--        The book of a collection drawer is this shift's own cash lines (it starts empty, 20261218010000). A place that keeps its money between
--        shifts (main safe, platform custody: carries_cash) has the register's ledger up to this shift. opening_book is never read.
--   2. shift_difference(shift)  counted − the book at the moment of the count. Lines posted later (the end hand-over itself, a settlement, a late
--        correction) are not part of it. null = nobody counted.
--   3. case_state(case)         what the case waits for, and the amount left = its difference − what was posted later on THAT shift, never past
--        zero. Another shift's lines cannot change it.
--   4. cash_check() / cash_check_run() + clinic_finance.cash_check_runs: read-only rules, once a night at 03:37 UTC; only shift / case / hand-over
--        ids and counts are kept. A failed check is saved as failed, never silently skipped.
-- Rollback: supabase/rollbacks/20261224120000_one_cash_book_step1.rollback.sql — live dry-run: tests/one-cash-book-step1-live-rollback.sql
begin;
set local lock_timeout = '5s';

-- >>> body >>>
do $$ begin
  if to_regprocedure('clinic_finance.drawer_now(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.carries_cash(uuid)') is null or to_regprocedure('clinic_finance.case_todo(uuid)') is null
     or to_regprocedure('clinic_finance.shift_in_transit(uuid)') is null or to_regprocedure('clinic_finance.shift_handover_diff(uuid)') is null
     or to_regprocedure('clinic_finance.is_cash_account(text)') is null then
    raise exception 'طبّق 20261223235000 و20261223236000 الأول'; end if;
end $$;

create function clinic_finance.drawer_now(p_shift uuid, out book numeric, out on_its_way numeric, out differences numeric, out amount numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select b.v, w.v, d.v, round(b.v - w.v + d.v, 2)
    from clinic_finance.shifts s
    cross join lateral (select clinic_finance.carries_cash(s.register_id) keeps offset 0) k
    cross join lateral (select coalesce(sum(l.debit - l.credit), 0) v
        from clinic_finance.shifts x join clinic_finance.entries e on e.shift_id = x.id join clinic_finance.lines l on l.entry_id = e.id
       where clinic_finance.is_cash_account(l.account) and x.register_id = s.register_id
         and (x.id = s.id or (k.keeps and (x.opened_at, x.id) < (s.opened_at, s.id)))) b
    cross join lateral (select clinic_finance.shift_in_transit(s.id) v) w
    cross join lateral (select clinic_finance.shift_handover_diff(s.id) v) d
   where s.id = p_shift $$;
revoke all on function clinic_finance.drawer_now(uuid) from public, anon, authenticated;

-- a line of the count's own second belongs to the book, except the end hand-over and a settlement: those come after the count
create function clinic_finance.shift_difference(p_shift uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select round(c.counted - coalesce((select sum(l.debit - l.credit)
        from clinic_finance.shifts x join clinic_finance.entries e on e.shift_id = x.id join clinic_finance.lines l on l.entry_id = e.id
       where clinic_finance.is_cash_account(l.account) and x.register_id = c.register_id
         and (x.id = c.id or (c.keeps and (x.opened_at, x.id) < (c.opened_at, c.id)))
         and (e.created_at < c.at or (e.created_at = c.at and e.source not in ('treasury_transfer_out', 'cash_case_settlement')))), 0), 2)
    from (select s.id, s.register_id, s.opened_at, k.keeps, case when k.keeps then s.counted else coalesce(s.end_counted, s.counted) end counted,
                 case when k.keeps then s.closed_at else coalesce(s.ended_at, s.closed_at) end at
            from clinic_finance.shifts s cross join lateral (select clinic_finance.carries_cash(s.register_id) keeps offset 0) k where s.id = p_shift) c
   where c.counted is not null and c.at is not null $$;
revoke all on function clinic_finance.shift_difference(uuid) from public, anon, authenticated;

-- state: decide = waits for a decision, settle = decided, waits for its settlement, second_sign = the settlement waits for its reviewer, done
create function clinic_finance.case_state(p_case uuid, out state text, out amount_left numeric, out difference numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when c.settle_status = 'approved' or c.carried_duplicate or (c.status = 'decided' and c.decision = 'correct_records') then 'done'
              when c.settle_status = 'pending' then 'second_sign' when a.v = 0 then 'done' when c.status = 'decided' then 'settle' else 'decide' end,
         a.v, c.difference
    from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id
    cross join lateral (select case when clinic_finance.carries_cash(s.register_id) then s.closed_at else coalesce(s.ended_at, s.closed_at) end at) t
    cross join lateral (select coalesce(sum(l.debit - l.credit), 0) v from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
       where e.shift_id = s.id and clinic_finance.is_cash_account(l.account) and e.source <> 'treasury_transfer_out'
         and (e.created_at > t.at or (e.created_at = t.at and e.source = 'cash_case_settlement'))) p
    cross join lateral (select round(case when c.difference > 0 then greatest(0, c.difference - p.v) else greatest(0, p.v - c.difference) end, 2) v) a
   where c.id = p_case $$;
revoke all on function clinic_finance.case_state(uuid) from public, anon, authenticated;

-- every rule that must hold, one row per break. Shifts opened from 19/12 on (drawers start empty since 18/12) and every open one.
create function clinic_finance.cash_check() returns table (rule text, id uuid, was numeric, should_be numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  with p as (select timestamptz '2026-12-19 00:00 Africa/Cairo' since),
  sh as materialized (select s.*, k.keeps, r.treasury_kind from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
           cross join lateral (select clinic_finance.carries_cash(s.register_id) keeps offset 0) k, p where s.status = 'open' or s.opened_at >= p.since),
  op as materialized (select h.id, h.keeps, n.*, clinic_finance.shift_cash(h.id) f_cash, clinic_finance.cash_limit(h.id) f_limit, clinic_finance.shift_available(h.id) f_avail
           from sh h cross join lateral clinic_finance.drawer_now(h.id) n where h.status = 'open' and h.ended_at is null and (h.keeps or h.treasury_kind = 'collection')),
  cl as materialized (select h.id, clinic_finance.shift_difference(h.id) diff, c.id case_id, c.difference case_diff
           from sh h left join clinic_finance.cash_cases c on c.shift_id = h.id where h.status in ('submitted', 'reviewed', 'closed')),
  cs as materialized (select c.id, n.state, n.amount_left, clinic_finance.case_todo(c.id) todo, clinic_finance.case_settle_amount(c.id) f_left, c.settle_status
           from clinic_finance.cash_cases c cross join lateral clinic_finance.case_state(c.id) n)
  select '1 shift_cash differs from the book', o.id, o.f_cash, o.book from op o where o.f_cash is distinct from o.book
  union all select '1 shift_available differs from the drawer', o.id, o.f_avail, o.amount from op o where o.f_avail is distinct from o.amount
  union all select '1 cash_limit differs from the drawer', o.id, o.f_limit, greatest(0, o.amount) from op o
     where o.on_its_way = 0 and o.differences = 0 and o.f_limit is distinct from greatest(0, o.amount)
  union all select '1 a drawer below zero', o.id, o.amount, 0 from op o where o.amount < 0
  union all select '2 a counted difference with no case', c.id, null, c.diff from cl c where c.diff <> 0 and c.case_id is null
  union all select '2 the case differs from what was counted', c.id, c.case_diff, c.diff from cl c where c.case_id is not null and c.case_diff is distinct from c.diff
  union all select '3 the amount to settle differs', c.id, c.f_left, c.amount_left from cs c where c.state in ('decide', 'settle') and c.f_left is distinct from c.amount_left
  union all select '3 listed on one side only', c.id, c.f_left, c.amount_left from cs c where c.state <> 'second_sign' and (c.todo is null) <> (c.state = 'done')
  union all select '3 settled but an amount is left', c.id, 0, c.amount_left from cs c, p where c.settle_status = 'approved' and c.amount_left <> 0
     and exists (select 1 from sh h join clinic_finance.cash_cases q on q.shift_id = h.id where q.id = c.id)
  union all select '4 a received hand-over not posted exactly once', h.id, (select count(*) from clinic_finance.entries e where e.source_id = h.id), 2
      from clinic_finance.peer_handovers h, p where h.status = 'accepted' and h.amount > 0 and h.created_at >= p.since
       and (select count(*) from clinic_finance.entries e where e.source_id = h.id) <> 2
  union all select '4 an approved transfer not posted exactly once', t.id, (select count(*) from clinic_finance.entries e where e.source_id = t.id), 2
      from clinic_finance.treasury_transfers t, p where t.status = 'approved' and t.amount > 0 and t.created_at >= p.since
       and (select count(*) from clinic_finance.entries e where e.source_id = t.id) <> 2
  union all select '4 the same shift ended twice', h.from_shift, count(*), 1 from clinic_finance.peer_handovers h, p
     where h.end_of_shift and h.status in ('pending', 'accepted') and h.created_at >= p.since group by h.from_shift having count(*) > 1
  union all select '5 look: the same hand-over twice within 10 minutes', b.id, b.amount, null from clinic_finance.peer_handovers a join clinic_finance.peer_handovers b
       on b.from_shift = a.from_shift and b.to_shift = a.to_shift and b.amount = a.amount and b.id <> a.id and b.created_at > a.created_at
      and b.created_at <= a.created_at + interval '10 minutes', p
     where a.status in ('pending', 'accepted') and b.status in ('pending', 'accepted') and a.amount > 0 and a.created_at >= p.since
$$;
revoke all on function clinic_finance.cash_check() from public, anon, authenticated;

create table clinic_finance.cash_check_runs (
  id bigint generated always as identity primary key, at timestamptz not null default now(), took_ms integer, open_shifts integer, closed_shifts integer, cases integer,
  broken integer, findings jsonb not null default '[]', failed text);
alter table clinic_finance.cash_check_runs enable row level security;
revoke all on clinic_finance.cash_check_runs from public, anon, authenticated;

create function clinic_finance.cash_check_run() returns bigint
language plpgsql security definer set search_path = pg_catalog, public as $$
declare f jsonb; bad integer; t0 timestamptz := clock_timestamp(); run_id bigint;
begin
  begin
    select coalesce(jsonb_agg(to_jsonb(c) order by c.rule, c.id), '[]'), count(*) into f, bad from clinic_finance.cash_check() c;
    insert into clinic_finance.cash_check_runs(took_ms, open_shifts, closed_shifts, cases, broken, findings)
      select (extract(epoch from clock_timestamp() - t0) * 1000)::int, count(*) filter (where s.status = 'open'), count(*) filter (where s.status <> 'open'),
             (select count(*) from clinic_finance.cash_cases), bad, f from clinic_finance.shifts s returning cash_check_runs.id into run_id;
  exception when others then
    insert into clinic_finance.cash_check_runs(took_ms, failed) values ((extract(epoch from clock_timestamp() - t0) * 1000)::int, sqlstate || ' ' || sqlerrm)
      returning cash_check_runs.id into run_id;
  end;
  return run_id;
end $$;
revoke all on function clinic_finance.cash_check_run() from public, anon, authenticated;

do $$ begin
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    perform cron.schedule('ssmpd-cash-check-nightly', '37 3 * * *', 'select clinic_finance.cash_check_run()');
  end if;
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<

commit;
