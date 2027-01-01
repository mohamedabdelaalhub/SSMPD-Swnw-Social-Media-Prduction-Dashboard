-- «كمّل الوردية» (owner 2026-12-18 via main chat 10): a cashier may hand over several times a day from the SAME running shift
-- (mid-shift handovers, end_shift = false) and, when nothing is left, finish with a plain «قفل الوردية» at 0. 20261218020000 closes a
-- shift by itself only after an END-of-shift handover / an approved main transfer, so that last zero close stayed 'submitted' waiting for
-- a manual «مراجعة» — the «submitted forever» pattern again.
-- Change (two functions of 20261218020000 replaced, old bodies saved for the exact rollback):
--   clinic_finance.shift_auto_review: besides the received end handover, a shift is also closed when it is ended/closed, nothing is
--     pending, the count is 0 and its OWN difference is 0 (count − its own cash lines before the end) — everything it collected left
--     through received handovers. Reviewed by the last receiver; with no receiver at all (a shift that never collected) reviewed_by stays
--     empty and the note says it was closed automatically. A count ≠ 0 or any difference still waits for a person (and its cash case).
--   clinic_finance.shift_auto_review_submit: fires on «submitted» with ended_at OR closed_at (a plain close may set only closed_at) and
--     passes the latest receiver of ANY received handover / approved transfer of that shift.
-- Rollback: supabase/rollbacks/20261218150000_shift_auto_review_zero.rollback.sql — live dry-run: tests/shift-auto-review-zero-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.shift_auto_review(uuid,uuid)') is null or to_regprocedure('clinic_finance.shift_auto_review_submit()') is null then
    raise exception 'طبّق 20261218020000 الأول'; end if;
  if to_regclass('clinic_finance.shift_auto_review_zero_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.shift_auto_review_zero_saved(name text primary key, def text not null);
alter table clinic_finance.shift_auto_review_zero_saved enable row level security;
revoke all on clinic_finance.shift_auto_review_zero_saved from public, anon, authenticated;
insert into clinic_finance.shift_auto_review_zero_saved values
  ('shift_auto_review', pg_get_functiondef('clinic_finance.shift_auto_review(uuid,uuid)'::regprocedure)),
  ('shift_auto_review_submit', pg_get_functiondef('clinic_finance.shift_auto_review_submit()'::regprocedure));

create or replace function clinic_finance.shift_auto_review(p_shift uuid, p_actor uuid) returns boolean
language plpgsql security definer set search_path = pg_catalog, public as $$
declare s clinic_finance.shifts%rowtype; custody boolean := false; endat timestamptz; cnt numeric; own numeric; rnote text;
begin
  select * into s from clinic_finance.shifts where id = p_shift for update;
  endat := coalesce(s.ended_at, s.closed_at);
  if not found or s.status <> 'submitted' or endat is null or coalesce(s.is_main, false) or p_actor = s.cashier_id then return false; end if;
  if not exists (select 1 from clinic_finance.registers r where r.id = s.register_id and r.treasury_kind = 'collection') then return false; end if;
  if to_regclass('clinic_finance.platform_custody') is not null then
    execute 'select exists (select 1 from clinic_finance.platform_custody where register_id = $1)' into custody using s.register_id;
    if custody then return false; end if;
  end if;
  if exists (select 1 from clinic_finance.peer_handovers h where h.from_shift = s.id and h.status = 'pending')
     or exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status = 'pending') then return false; end if;
  if p_actor is not null and (exists (select 1 from clinic_finance.peer_handovers h where h.from_shift = s.id and h.status = 'accepted' and h.end_of_shift)
          or exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status = 'approved')) then
    rnote := 'اتقفلت تلقائي بعد الاستلام';
  else
    -- everything left through received handovers: counted 0 and nothing missing
    cnt := coalesce(s.end_counted, s.counted, 0);
    own := round(cnt - s.opening_book - coalesce((select sum(l.debit - l.credit) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
                                   where e.shift_id = s.id and clinic_finance.is_cash_account(l.account) and e.created_at <= endat), 0), 2);
    if cnt <> 0 or own <> 0 then return false; end if;
    rnote := 'اتقفلت تلقائي — الدرج فاضي واتسلّم كله قبل القفل';
  end if;
  update clinic_finance.shifts set status = 'reviewed', review_note = rnote, reviewed_by = p_actor, reviewed_at = now() where id = s.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  values (p_actor, 'shift_reviewed', s.id, jsonb_build_object('difference', coalesce(s.counted, s.end_counted, 0) - clinic_finance.shift_cash(s.id), 'note', rnote, 'auto', true));
  return true;
end $$;
revoke all on function clinic_finance.shift_auto_review(uuid, uuid) from public, anon, authenticated;

create or replace function clinic_finance.shift_auto_review_submit() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare who uuid;
begin
  if new.status = 'submitted' and old.status is distinct from 'submitted' and coalesce(new.ended_at, new.closed_at) is not null then
    select x.who_id into who from (
      select h.decided_by who_id, h.decided_at at_ts from clinic_finance.peer_handovers h where h.from_shift = new.id and h.status = 'accepted'
      union all
      select t.reviewed_by, t.reviewed_at from clinic_finance.treasury_transfers t where t.from_shift = new.id and t.status = 'approved') x
     order by x.at_ts desc nulls last limit 1;
    perform clinic_finance.shift_auto_review(new.id, who);
  end if;
  return null;
end $$;
revoke all on function clinic_finance.shift_auto_review_submit() from public, anon, authenticated;
commit;
