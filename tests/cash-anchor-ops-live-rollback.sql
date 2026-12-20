-- LIVE DRY-RUN of docs/ops/2026-12-18-cash-anchor-close-event.sql (+ its undo) — run the WHOLE file; everything ROLLS BACK.
-- No fixture: the real NULL anchors are filled, then undone, inside one transaction.
--   01 before: closed shifts with close_event_no NULL (count) and every open shift cash / cash_limit saved
--   02 after the op: no closed shift left with NULL; one saved row per filled shift; nothing else in shifts changed (row hash)
--   03 open shifts: cash_limit never went DOWN; listed per shift (before → after, cash)
--   04 the undo restores every NULL exactly; 05 a second run of the op changes nothing (checked before the undo)
do $g$ begin
  if to_regclass('clinic_finance.ops_cash_anchor_20261218') is not null then raise exception 'ops_cash_anchor_20261218 already exists — the op ran; this dry-run is for before'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create temp table _null on commit drop as select id from clinic_finance.shifts where closed_at is not null and close_event_no is null;
create temp table _open on commit drop as
  select s.id, r.name register, clinic_finance.shift_cash(s.id) cash, clinic_finance.cash_limit(s.id) lim_before
    from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.status = 'open' and s.ended_at is null;
create temp table _hash on commit drop as
  select id, md5((to_jsonb(s) - 'close_event_no')::text) h from clinic_finance.shifts s;
insert into _r(step, ok, detail) select '01 before', true, (select count(*) from _null) || ' closed shifts with NULL close_event_no · ' || (select count(*) from _open) || ' open shifts';
-- >>> op >>>
set local lock_timeout = '5s';
-- before: who is affected (read-only listing; no patient data)
select left(s.id::text, 8) shift, r.name register, r.treasury_kind, coalesce(s.is_main, false) is_main, s.status, s.closed_at, s.counted,
       coalesce((select max(e.event_no) from clinic_finance.entries e where e.created_at <= s.closed_at), 0) new_close_event_no,
       (select s2.id from clinic_finance.shifts s2 where s2.register_id = s.register_id and s2.closed_at is not null order by s2.closed_at desc, s2.id desc limit 1) = s.id is_register_anchor
  from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
 where s.closed_at is not null and s.close_event_no is null
 order by s.closed_at;
create table if not exists clinic_finance.ops_cash_anchor_20261218(shift_id uuid primary key, old_close_event_no bigint, new_close_event_no bigint not null,
  saved_at timestamptz not null default now());
alter table clinic_finance.ops_cash_anchor_20261218 enable row level security;
revoke all on clinic_finance.ops_cash_anchor_20261218 from public, anon, authenticated;
insert into clinic_finance.ops_cash_anchor_20261218(shift_id, old_close_event_no, new_close_event_no)
select s.id, s.close_event_no, coalesce((select max(e.event_no) from clinic_finance.entries e where e.created_at <= s.closed_at), 0)
  from clinic_finance.shifts s where s.closed_at is not null and s.close_event_no is null
on conflict (shift_id) do nothing;
update clinic_finance.shifts s set close_event_no = o.new_close_event_no
  from clinic_finance.ops_cash_anchor_20261218 o where o.shift_id = s.id and s.close_event_no is null;
-- after: every open shift, cash vs cash_limit
select left(s.id::text, 8) shift, r.name register, clinic_finance.shift_cash(s.id) shift_cash, clinic_finance.cash_limit(s.id) cash_limit
  from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
 where s.status = 'open' and s.ended_at is null order by r.name;
-- <<< op <<<
insert into _r(step, ok, detail)
select '02 op: NULLs filled, one saved row each, no other column changed',
  not exists (select 1 from clinic_finance.shifts where closed_at is not null and close_event_no is null)
  and (select count(*) from clinic_finance.ops_cash_anchor_20261218) = (select count(*) from _null)
  and not exists (select 1 from clinic_finance.shifts s join _hash h on h.id = s.id where md5((to_jsonb(s) - 'close_event_no')::text) <> h.h),
  (select count(*) from clinic_finance.ops_cash_anchor_20261218) || ' saved / ' || (select count(*) from _null) || ' NULL before';
insert into _r(step, ok, detail)
select '03 open shifts: cash_limit never lower', bool_and(clinic_finance.cash_limit(o.id) >= o.lim_before),
  string_agg(left(o.id::text, 8) || ' ' || o.register || ': ' || o.lim_before || ' → ' || clinic_finance.cash_limit(o.id) || ' (cash ' || o.cash || ')', ' · ' order by o.register)
  from _open o;
-- a second run is a no-op
set local lock_timeout = '5s';
-- before: who is affected (read-only listing; no patient data)
select left(s.id::text, 8) shift, r.name register, r.treasury_kind, coalesce(s.is_main, false) is_main, s.status, s.closed_at, s.counted,
       coalesce((select max(e.event_no) from clinic_finance.entries e where e.created_at <= s.closed_at), 0) new_close_event_no,
       (select s2.id from clinic_finance.shifts s2 where s2.register_id = s.register_id and s2.closed_at is not null order by s2.closed_at desc, s2.id desc limit 1) = s.id is_register_anchor
  from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
 where s.closed_at is not null and s.close_event_no is null
 order by s.closed_at;
create table if not exists clinic_finance.ops_cash_anchor_20261218(shift_id uuid primary key, old_close_event_no bigint, new_close_event_no bigint not null,
  saved_at timestamptz not null default now());
alter table clinic_finance.ops_cash_anchor_20261218 enable row level security;
revoke all on clinic_finance.ops_cash_anchor_20261218 from public, anon, authenticated;
insert into clinic_finance.ops_cash_anchor_20261218(shift_id, old_close_event_no, new_close_event_no)
select s.id, s.close_event_no, coalesce((select max(e.event_no) from clinic_finance.entries e where e.created_at <= s.closed_at), 0)
  from clinic_finance.shifts s where s.closed_at is not null and s.close_event_no is null
on conflict (shift_id) do nothing;
update clinic_finance.shifts s set close_event_no = o.new_close_event_no
  from clinic_finance.ops_cash_anchor_20261218 o where o.shift_id = s.id and s.close_event_no is null;
-- after: every open shift, cash vs cash_limit
select left(s.id::text, 8) shift, r.name register, clinic_finance.shift_cash(s.id) shift_cash, clinic_finance.cash_limit(s.id) cash_limit
  from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
 where s.status = 'open' and s.ended_at is null order by r.name;
insert into _r(step, ok, detail)
select '05 second run changes nothing', (select count(*) from clinic_finance.ops_cash_anchor_20261218) = (select count(*) from _null), 'ok';
-- >>> undo >>>
set local lock_timeout = '5s';
update clinic_finance.shifts s set close_event_no = o.old_close_event_no
  from clinic_finance.ops_cash_anchor_20261218 o where o.shift_id = s.id and s.close_event_no is not distinct from o.new_close_event_no;
select count(*) restored from clinic_finance.ops_cash_anchor_20261218 o join clinic_finance.shifts s on s.id = o.shift_id
 where s.close_event_no is not distinct from o.old_close_event_no;
-- <<< undo <<<
insert into _r(step, ok, detail)
select '04 undo: every NULL back, nothing else',
  (select count(*) from clinic_finance.shifts where closed_at is not null and close_event_no is null) = (select count(*) from _null)
  and not exists (select 1 from _null n join clinic_finance.shifts s on s.id = n.id where s.close_event_no is not null)
  and not exists (select 1 from clinic_finance.shifts s join _hash h on h.id = s.id where md5((to_jsonb(s) - 'close_event_no')::text) <> h.h),
  (select count(*) from clinic_finance.shifts where closed_at is not null and close_event_no is null) || ' NULL again';
select step, ok, detail from _r order by n;
rollback;
