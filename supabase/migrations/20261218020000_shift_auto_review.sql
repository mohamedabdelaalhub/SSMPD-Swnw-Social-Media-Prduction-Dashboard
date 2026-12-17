-- «اللي سلّم خزنته ما يظهرلوش تاني» — part 2 (owner via main chat 10, 2026-12-17: «لما حد بيسلم خزنة وما يتمش استلامها بيبعتله تانية
-- انه لازم يسلمها ودا مش طبيعي»; nightly review: 18 shifts «submitted» for days although their cash was received).
-- Today a collection shift whose END-OF-SHIFT handover was received (peer «استلمت» / main treasury approval) stays 'submitted' until someone
-- presses «مراجعة» by hand; the cashier and the nightly lists keep showing it as open business.
-- Rule: the moment the receipt is confirmed, a shift that is ENDED, 'submitted', on a non-main 'collection' drawer and has NO other pending
-- handover becomes 'reviewed' — exactly what public.clinic_finance_review_shift writes (status, review_note, reviewed_by, reviewed_at + the
-- 'shift_reviewed' audit row with the difference), with reviewed_by = the person who confirmed the receipt (never the cashier: the
-- receiver / approver is always someone else) and the note «اتقفلت تلقائي بعد الاستلام».
--   * a count difference is NOT hidden: its cash case (clinic_finance.cash_cases, opened at submission) keeps its own review path;
--   * main custody, platform custody and shifts with a pending handover are untouched; manual «مراجعة» keeps working for everything else.
-- Hooks (no existing function is patched): AFTER UPDATE triggers on clinic_finance.peer_handovers (→ accepted) and
-- clinic_finance.treasury_transfers (→ approved), and on clinic_finance.shifts (→ submitted, for the order where the receipt came first).
-- Rollback: supabase/rollbacks/20261218020000_shift_auto_review.rollback.sql — live dry-run: tests/shift-auto-review-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.shift_auto_review(uuid,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.peer_handovers') is null or to_regclass('clinic_finance.treasury_transfers') is null
     or to_regprocedure('clinic_finance.shift_cash(uuid)') is null or to_regclass('clinic_finance.audit') is null then
    raise exception 'مكونات التسليم مش موجودة'; end if;
end $$;

create function clinic_finance.shift_auto_review(p_shift uuid, p_actor uuid) returns boolean
language plpgsql security definer set search_path = pg_catalog, public as $$
declare s clinic_finance.shifts%rowtype; custody boolean := false;
begin
  select * into s from clinic_finance.shifts where id = p_shift for update;
  if not found or s.status <> 'submitted' or s.ended_at is null or coalesce(s.is_main, false) or p_actor is null or p_actor = s.cashier_id then
    return false; end if;
  if not exists (select 1 from clinic_finance.registers r where r.id = s.register_id and r.treasury_kind = 'collection') then return false; end if;
  if to_regclass('clinic_finance.platform_custody') is not null then
    execute 'select exists (select 1 from clinic_finance.platform_custody where register_id = $1)' into custody using s.register_id;
    if custody then return false; end if;
  end if;
  if exists (select 1 from clinic_finance.peer_handovers h where h.from_shift = s.id and h.status = 'pending')
     or exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status = 'pending') then return false; end if;
  -- the end of the shift really went somewhere and was received
  if not (exists (select 1 from clinic_finance.peer_handovers h where h.from_shift = s.id and h.status = 'accepted' and h.end_of_shift)
          or exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status = 'approved')) then return false; end if;
  update clinic_finance.shifts set status = 'reviewed', review_note = 'اتقفلت تلقائي بعد الاستلام', reviewed_by = p_actor, reviewed_at = now()
   where id = s.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  values (p_actor, 'shift_reviewed', s.id, jsonb_build_object('difference', s.counted - clinic_finance.shift_cash(s.id), 'note', 'اتقفلت تلقائي بعد الاستلام', 'auto', true));
  return true;
end $$;
revoke all on function clinic_finance.shift_auto_review(uuid, uuid) from public, anon, authenticated;

create function clinic_finance.shift_auto_review_peer() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'accepted' and old.status is distinct from 'accepted' then
    perform clinic_finance.shift_auto_review(new.from_shift, coalesce(new.decided_by, public.my_admin_id()));
  end if;
  return null;
end $$;
revoke all on function clinic_finance.shift_auto_review_peer() from public, anon, authenticated;
create trigger zz_shift_auto_review after update on clinic_finance.peer_handovers
  for each row execute function clinic_finance.shift_auto_review_peer();

create function clinic_finance.shift_auto_review_transfer() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'approved' and old.status is distinct from 'approved' then
    perform clinic_finance.shift_auto_review(new.from_shift, coalesce(new.reviewed_by, public.my_admin_id()));
  end if;
  return null;
end $$;
revoke all on function clinic_finance.shift_auto_review_transfer() from public, anon, authenticated;
create trigger zz_shift_auto_review after update on clinic_finance.treasury_transfers
  for each row execute function clinic_finance.shift_auto_review_transfer();

-- the receipt may be recorded BEFORE the sender shift is marked 'submitted' (same transaction, either order)
create function clinic_finance.shift_auto_review_submit() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare who uuid;
begin
  if new.status = 'submitted' and old.status is distinct from 'submitted' and new.ended_at is not null then
    select x.who_id into who from (
      select h.decided_by who_id, h.decided_at at_ts from clinic_finance.peer_handovers h where h.from_shift = new.id and h.status = 'accepted' and h.end_of_shift
      union all
      select t.reviewed_by, t.reviewed_at from clinic_finance.treasury_transfers t where t.from_shift = new.id and t.status = 'approved') x
     order by x.at_ts desc nulls last limit 1;
    if who is not null then perform clinic_finance.shift_auto_review(new.id, who); end if;
  end if;
  return null;
end $$;
revoke all on function clinic_finance.shift_auto_review_submit() from public, anon, authenticated;
create trigger zz_shift_auto_review after update of status on clinic_finance.shifts
  for each row execute function clinic_finance.shift_auto_review_submit();
commit;
