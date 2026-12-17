-- OPS — close the running MAIN treasury shift(s) (owner 2026-12-18 via main chat 10: «أقفلها»). A clean close: counted = expected =
-- the shift's own cash (opening + its lines), difference 0, reviewed «قفل بأمر المالك 2026-12-18». No ledger line: the main register book
-- (8,160) stays, and the next main shift opens carrying it (main keeps its opening — 20261218010000 only zeroes collection drawers).
-- REFUSES if anything still waits on that shift: a pending treasury transfer / peer handover to or from it, or any pending row in a
-- clinic_finance table that points at it (shift_id / to_shift / target_shift) — they are printed instead.
-- Afterwards: the next «استلمت» of a drawer's handover to the main treasury needs the receiver to open a main shift first (that is the
-- existing rule: «افتح وردية الخزينة الرئيسية باسم المستلم قبل الاعتماد») — same as every morning.
-- Before-images in clinic_finance.ops_close_shifts_20261218 (same table as the drawer close) → reverse: docs/ops/2026-12-18-close-open-shifts-reverse.sql
-- restores both. Dry-run as shipped (ROLLBACK); real run = COMMIT with the owner's words.
begin;
set local lock_timeout = '10s';
create temp table t_cfg on commit drop as select 'قفل بأمر المالك 2026-12-18'::text as why,
  coalesce((select id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'),
           (select id from public.admins where role = 'super_admin' and active order by id limit 1)) as actor;
create table if not exists clinic_finance.ops_close_shifts_20261218 (
  id bigserial primary key, tbl text not null, row_id text not null, before jsonb not null, saved_at timestamptz not null default now());
revoke all on clinic_finance.ops_close_shifts_20261218 from public, anon, authenticated;

create temp table t_main on commit drop as
select s.id, r.name register, a.name holder, s.opened_at, round(clinic_finance.shift_cash(s.id), 2) cash, round(clinic_finance.treasury_balance(r.id), 2) book
  from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
  join public.admins a on a.id = s.cashier_id
 where s.status = 'open' and (coalesce(s.is_main, false) or r.treasury_kind = 'main');
select 'BEFORE main shifts' t, register, holder, left(id::text, 8) shift, opened_at, cash, book from t_main;

-- anything still waiting on those shifts
create temp table t_wait(tbl text, n bigint) on commit drop;
do $$
declare t record; n bigint;
begin
  insert into t_wait select 'clinic_finance.treasury_transfers', count(*) from clinic_finance.treasury_transfers x
   where x.status = 'pending' and (x.from_shift in (select id from t_main) or x.to_register in (select r.id from clinic_finance.registers r where r.treasury_kind = 'main'));
  insert into t_wait select 'clinic_finance.peer_handovers', count(*) from clinic_finance.peer_handovers x
   where x.status = 'pending' and (x.from_shift in (select id from t_main) or x.to_shift in (select id from t_main));
  for t in select c.table_schema s, c.table_name r, c.column_name col from information_schema.columns c
            where c.table_schema = 'clinic_finance' and c.column_name in ('shift_id', 'to_shift', 'target_shift', 'source_shift')
              and c.table_name not in ('shifts', 'entries', 'treasury_transfers', 'peer_handovers')
              and exists (select 1 from information_schema.columns c2 where c2.table_schema = c.table_schema and c2.table_name = c.table_name and c2.column_name = 'status')
              and exists (select 1 from information_schema.tables tt where tt.table_schema = c.table_schema and tt.table_name = c.table_name and tt.table_type = 'BASE TABLE') loop
    execute format('select count(*) from %I.%I where status = %L and %I in (select id from t_main)', t.s, t.r, 'pending', t.col) into n;
    if n > 0 then insert into t_wait values (t.s || '.' || t.r || '.' || t.col, n); end if;
  end loop;
end $$;
select 'WAITING on the main shift' t, tbl, n from t_wait where n > 0;
do $$ begin
  if exists (select 1 from t_wait where n > 0) then raise exception 'فيه حاجات مستنية على وردية الخزينة الرئيسية — مش هتتقفل (شوف الجدول)'; end if;
end $$;

insert into clinic_finance.ops_close_shifts_20261218(tbl, row_id, before)
  select 'clinic_finance.shifts', s.id::text, to_jsonb(s) from clinic_finance.shifts s where s.id in (select id from t_main);
update clinic_finance.shifts s set ended_at = coalesce(s.ended_at, now()), end_counted = m.cash, end_expected = m.cash, counted = m.cash,
       closed_at = coalesce(s.closed_at, now()), status = 'reviewed', reviewed_by = (select actor from t_cfg), reviewed_at = now(),
       review_note = (select why from t_cfg)
  from t_main m where m.id = s.id;
insert into clinic_finance.audit(actor, action, entity_id, detail)
  select (select actor from t_cfg), 'shift_reviewed', m.id, jsonb_build_object('difference', 0, 'counted', m.cash, 'note', (select why from t_cfg), 'ops', '2026-12-18-close-main-shift')
    from t_main m;

select 'AFTER' t, r.name register, clinic_finance.treasury_balance(r.id) book_unchanged,
       (select count(*) from clinic_finance.shifts s where s.register_id = r.id and s.status <> 'reviewed') not_reviewed
  from clinic_finance.registers r where r.treasury_kind = 'main' order by 1;
rollback;   -- DRY-RUN. Real run: COMMIT (owner's words).
