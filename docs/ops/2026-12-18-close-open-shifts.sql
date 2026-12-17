-- OPS — «واقفل الورديات المفتوحة» (owner 2026-12-18 via main chat 10). Closes every RUNNING collection-drawer shift as a normal zero-count
-- close, reviewed «قفل بأمر المالك 2026-12-18». Refuses the whole run if any of them still holds cash (shift_cash ≠ 0) or has a pending
-- handover. The MAIN treasury (custody that really carries 8,160) and platform custody are NOT touched. No ledger line is written.
-- Before-images in clinic_finance.ops_close_shifts_20261218 → reverse: docs/ops/2026-12-18-close-open-shifts-reverse.sql.
-- Dry-run as shipped (ROLLBACK); real run = COMMIT with the owner's words.
begin;
set local lock_timeout = '10s';
create temp table t_cfg on commit drop as select 'قفل بأمر المالك 2026-12-18'::text as why,
  coalesce((select id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'),
           (select id from public.admins where role = 'super_admin' and active order by id limit 1)) as actor;
create table if not exists clinic_finance.ops_close_shifts_20261218 (
  id bigserial primary key, tbl text not null, row_id text not null, before jsonb not null, saved_at timestamptz not null default now());
revoke all on clinic_finance.ops_close_shifts_20261218 from public, anon, authenticated;

create temp table t_open on commit drop as
select s.id, r.name register, a.name cashier, s.opened_at, s.ended_at, round(clinic_finance.shift_cash(s.id), 2) cash,
       (select count(*) from clinic_finance.peer_handovers h where (h.from_shift = s.id or h.to_shift = s.id) and h.status = 'pending')
     + (select count(*) from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status = 'pending') pending
  from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'collection'
  join public.admins a on a.id = s.cashier_id
 where s.status = 'open' and not coalesce(s.is_main, false)
   and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = s.register_id);
select 'BEFORE open collection shifts' t, register, cashier, left(id::text, 8) shift, opened_at, ended_at, cash, pending from t_open order by register;
do $$ begin
  if exists (select 1 from t_open where cash <> 0 or pending > 0) then
    raise exception 'فيه وردية لسه شايلة كاش أو عليها تسليم معلّق — مش هتتقفل بالأمر ده (شوف الجدول)'; end if;
end $$;

insert into clinic_finance.ops_close_shifts_20261218(tbl, row_id, before)
  select 'clinic_finance.shifts', s.id::text, to_jsonb(s) from clinic_finance.shifts s where s.id in (select id from t_open);
insert into clinic_finance.ops_close_shifts_20261218(tbl, row_id, before)
  select 'clinic_reception.shifts', rs.id::text, to_jsonb(rs) from clinic_reception.shifts rs where rs.finance_shift_id in (select id from t_open) and rs.status <> 'reviewed';

update clinic_finance.shifts s set ended_at = coalesce(s.ended_at, now()), end_counted = 0, end_expected = 0, counted = 0,
       closed_at = coalesce(s.closed_at, now()), status = 'reviewed', reviewed_by = (select actor from t_cfg), reviewed_at = now(),
       review_note = (select why from t_cfg)
 where s.id in (select id from t_open);
update clinic_reception.shifts rs set status = 'reviewed', closed_at = coalesce(rs.closed_at, now()), counted = 0, expected = 0, difference = 0,
       reviewed_by = (select actor from t_cfg), review_note = (select why from t_cfg)
 where rs.finance_shift_id in (select id from t_open) and rs.status <> 'reviewed';
insert into clinic_finance.audit(actor, action, entity_id, detail)
  select (select actor from t_cfg), 'shift_reviewed', o.id, jsonb_build_object('difference', 0, 'note', (select why from t_cfg), 'ops', '2026-12-18-close-open-shifts')
    from t_open o;

select 'AFTER' t, r.name register, r.treasury_kind, clinic_finance.treasury_balance(r.id) book,
       (select count(*) from clinic_finance.shifts s where s.register_id = r.id and s.status <> 'reviewed') not_reviewed
  from clinic_finance.registers r order by r.treasury_kind, r.name;
select 'AFTER reception open' t, count(*) from clinic_reception.shifts rs where rs.status <> 'reviewed';
select 'SAVED' t, tbl, count(*) from clinic_finance.ops_close_shifts_20261218 group by tbl;
rollback;   -- DRY-RUN. Real run: COMMIT (owner's words).
