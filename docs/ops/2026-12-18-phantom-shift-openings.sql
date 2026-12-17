-- OPS (data op, needs the owner's words in the main chat before the COMMIT run) — phantom shift openings, 2026-12-17.
-- Cause and code fix: supabase/migrations/20261218010000_shift_opening_zero.sql (collection drawers open at 0 from now on).
-- This script cleans the shifts that were ALREADY opened with a copied opening_book:
--   step 1  save every value it touches (clinic_finance.ops_phantom_opening_20261218 — kept after COMMIT for audit / undo);
--   step 2  opening_book → 0 on every NOT-reviewed, non-main shift of a 'collection' register (platform custody excluded);
--           end_expected of the ENDED ones is recomputed (= their own cash lines, what they really moved);
--   step 3  Zeina's pending end-of-shift handover of 527d45ba (5,710 → «مريم هشام هاشم») is the phantom itself: it is REJECTED with a note
--           and the shift re-opened for a real count (same effect as the receiver's «رفض»: ended_at / end_counted cleared). Nothing posted.
-- NOT in this script (separate, owner decides): the intermediate register's real book −2,580 (needs the main custodian's physical count
-- first), the reception «خزينة مريم» 145 residue (accountant settles it as a cash case), auto-closing fully-handed 'submitted' shifts.
-- No ledger line is written or deleted: opening_book is a column, not an entry. Register books (treasury_balance) do not change.
-- DRY-RUN by default: it ends with ROLLBACK. For the real run replace the last line with COMMIT — only after the owner's words.
-- Undo (after a COMMIT): update clinic_finance.shifts s set opening_book = o.old_opening, end_expected = o.old_end_expected,
--   ended_at = o.old_ended_at, end_counted = o.old_end_counted from clinic_finance.ops_phantom_opening_20261218 o where o.shift_id = s.id;
--   + the handover back to 'pending' (old row saved in the same table, column old_handover).
begin;
set local lock_timeout = '5s';

create table if not exists clinic_finance.ops_phantom_opening_20261218 (
  shift_id uuid primary key, register text, cashier text, status text,
  old_opening numeric, old_end_expected numeric, old_ended_at timestamptz, old_end_counted numeric, old_shift_cash numeric,
  new_shift_cash numeric, old_handover jsonb, saved_at timestamptz not null default now());
revoke all on clinic_finance.ops_phantom_opening_20261218 from public, anon, authenticated;

-- step 1: the affected shifts
insert into clinic_finance.ops_phantom_opening_20261218(shift_id, register, cashier, status, old_opening, old_end_expected, old_ended_at, old_end_counted, old_shift_cash)
select s.id, r.name, a.name, s.status, s.opening_book, s.end_expected, s.ended_at, s.end_counted, clinic_finance.shift_cash(s.id)
  from clinic_finance.shifts s
  join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'collection'
  join public.admins a on a.id = s.cashier_id
 where not coalesce(s.is_main, false) and s.status <> 'reviewed' and s.opening_book <> 0
   and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = s.register_id)
on conflict (shift_id) do nothing;

-- step 3 first (it needs the old values): Zeina's phantom handover
update clinic_finance.ops_phantom_opening_20261218 o set old_handover = to_jsonb(h)
  from clinic_finance.peer_handovers h
 where h.from_shift = o.shift_id and h.status = 'pending' and h.end_of_shift and o.shift_id::text like '527d45ba%';
update clinic_finance.peer_handovers h set status = 'rejected', decided_at = now(),
       decision_note = 'تسليم وهمي — رصيد أول الوردية اتنسخ من وردية قبلها اتسلّمت (fb56024d). الوردية رجعت مفتوحة للعدّ الحقيقي. — ops 2026-12-18'
 where h.status = 'pending' and h.end_of_shift and h.from_shift::text like '527d45ba%';
update clinic_finance.shifts s set ended_at = null, end_counted = null, end_expected = null
 where s.id::text like '527d45ba%' and s.status = 'open'
   and exists (select 1 from clinic_finance.ops_phantom_opening_20261218 o where o.shift_id = s.id and o.old_handover is not null);

-- step 2
update clinic_finance.shifts s set opening_book = 0
  from clinic_finance.ops_phantom_opening_20261218 o where o.shift_id = s.id;
update clinic_finance.shifts s set end_expected = clinic_finance.shift_cash(s.id)
  from clinic_finance.ops_phantom_opening_20261218 o where o.shift_id = s.id and s.ended_at is not null;
update clinic_finance.ops_phantom_opening_20261218 o set new_shift_cash = clinic_finance.shift_cash(o.shift_id);

insert into clinic_finance.audit(actor, action, entity_id, detail)
select coalesce(public.my_admin_id(), (select id from public.admins where role = 'super_admin' and active order by id limit 1)),
       'ops_phantom_opening_zeroed', o.shift_id, to_jsonb(o)
  from clinic_finance.ops_phantom_opening_20261218 o;

-- the result (read it before deciding COMMIT)
select register, cashier, left(shift_id::text, 8) shift, status, old_opening, old_shift_cash, new_shift_cash, old_end_counted,
       old_handover is not null handover_rejected
  from clinic_finance.ops_phantom_opening_20261218 order by register, saved_at;
select r.name register, clinic_finance.treasury_balance(r.id) book_unchanged,
       (select coalesce(sum(clinic_finance.shift_cash(s.id)), 0) from clinic_finance.shifts s where s.register_id = r.id and s.status <> 'reviewed') owed_now
  from clinic_finance.registers r where r.treasury_kind = 'collection' order by 1;

rollback;   -- DRY-RUN. Real run: COMMIT (owner's words first).
