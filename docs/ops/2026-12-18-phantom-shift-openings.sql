-- OPS (data op, needs the owner's words in the main chat before the COMMIT run) — phantom shift openings, 2026-12-17.
-- Cause and code fix: supabase/migrations/20261218010000_shift_opening_zero.sql (collection drawers open at 0 from now on).
-- This script cleans the shifts that were ALREADY opened with a copied opening_book:
--   step 1  save every value it touches (clinic_finance.ops_phantom_opening_20261218 — kept after COMMIT for audit / undo);
--   step 2  opening_book → 0 on non-main 'collection' shifts (platform custody excluded) that are still running, or whose stored
--           difference gets SMALLER without the copied opening (a carry the count already matched is kept and listed);
--           stored end_expected and the reception mirror row (expected / difference — the «الخزن والورديات» screen and its
--           «الفرق في كل الورديات» tile) lose the same copied opening; counted is never changed;
--   step 3  Zeina's pending end-of-shift handover of 527d45ba (5,710 → «مريم هشام هاشم») is the phantom itself: it is REJECTED with a note
--           and the shift re-opened for a real count (same effect as the receiver's «رفض»: ended_at / end_counted cleared). Nothing posted.
--   step 4  cash cases on shifts opened since 12-06 whose amount ≠ the shift's own difference (reviews done while the phantom was still in
--           expected): same rule as 20261206610000 — own 0 → closed as duplicate (no entry, nobody charged); else amount → own; decided /
--           settled cases are only listed ('skipped') for the owner.
-- Everything is re-read at run time (no hard-coded amounts); a second run changes nothing.
-- NOT in this script (separate, owner decides): the intermediate register's real book −2,580 (needs the main custodian's physical count
-- first), the reception «خزينة مريم» 145 residue (accountant settles it as a cash case), auto-closing fully-handed 'submitted' shifts.
-- No ledger line is written or deleted: opening_book is a column, not an entry. Register books (treasury_balance) do not change.
-- DRY-RUN by default: it ends with ROLLBACK. For the real run replace the last line with COMMIT — only after the owner's words.
-- Undo (after a COMMIT): update clinic_finance.shifts s set opening_book = o.old_opening, end_expected = o.old_end_expected,
--   ended_at = o.old_ended_at, end_counted = o.old_end_counted from clinic_finance.ops_phantom_opening_20261218 o where o.shift_id = s.id;
--   update clinic_reception.shifts rs set expected = (o.old_reception->>'expected')::numeric, difference = (o.old_reception->>'difference')::numeric
--     from clinic_finance.ops_phantom_opening_20261218 o where rs.id = (o.old_reception->>'id')::uuid;
--   + the handover back to 'pending' (old row saved in the same table, column old_handover).
begin;
set local lock_timeout = '5s';

create table if not exists clinic_finance.ops_phantom_opening_20261218 (
  shift_id uuid primary key, register text, cashier text, status text,
  old_opening numeric, old_end_expected numeric, old_ended_at timestamptz, old_end_counted numeric, old_shift_cash numeric,
  new_shift_cash numeric, old_handover jsonb, old_reception jsonb, saved_at timestamptz not null default now());
alter table clinic_finance.ops_phantom_opening_20261218 add column if not exists old_reception jsonb;
revoke all on clinic_finance.ops_phantom_opening_20261218 from public, anon, authenticated;

-- step 1: the affected shifts
insert into clinic_finance.ops_phantom_opening_20261218(shift_id, register, cashier, status, old_opening, old_end_expected, old_ended_at, old_end_counted, old_shift_cash)
select s.id, r.name, a.name, s.status, s.opening_book, s.end_expected, s.ended_at, s.end_counted, clinic_finance.shift_cash(s.id)
  from clinic_finance.shifts s
  join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'collection'
  join public.admins a on a.id = s.cashier_id
 where not coalesce(s.is_main, false) and s.opening_book <> 0   -- ALL statuses: reviewed shifts too (their stored expected / difference carry it)
   and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = s.register_id)
   -- only where the copy is the error: a shift that is still running (no count yet), or one whose stored difference gets SMALLER without
   -- the opening. A legitimate carry that the count already included (old difference ≈ 0) would turn into a fake ± — those are kept as is.
   and (s.ended_at is null and s.status = 'open'
        -- Zeina 527d45ba: ended with the copied 5,710 counted and handed (pending) — the owner confirmed she collected 0 that shift;
        -- step 3 rejects that handover and re-opens the shift, so it is treated as still running
        or s.id::text like '527d45ba%' and exists (select 1 from clinic_finance.peer_handovers h where h.from_shift = s.id and h.status = 'pending' and h.end_of_shift)
        or abs(coalesce((select rs.difference from clinic_reception.shifts rs where rs.finance_shift_id = s.id and rs.difference is not null limit 1),
                        s.end_counted - s.end_expected) + s.opening_book)
           < abs(coalesce((select rs.difference from clinic_reception.shifts rs where rs.finance_shift_id = s.id and rs.difference is not null limit 1),
                          s.end_counted - s.end_expected)))
on conflict (shift_id) do nothing;
-- for the owner: the rows deliberately LEFT as they are (copied opening but the count already matched it)
select r.name register, a.name cashier, left(s.id::text, 8) shift, s.status, s.opening_book kept_opening,
       coalesce((select rs.difference from clinic_reception.shifts rs where rs.finance_shift_id = s.id and rs.difference is not null limit 1),
                s.end_counted - s.end_expected) difference_kept
  from clinic_finance.shifts s
  join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'collection'
  join public.admins a on a.id = s.cashier_id
 where not coalesce(s.is_main, false) and s.opening_book <> 0
   and not exists (select 1 from clinic_finance.ops_phantom_opening_20261218 o where o.shift_id = s.id)
 order by 1, s.opened_at;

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
-- stored figures: the old opening is taken out of what was saved at the end (NOT recomputed — later handover entries must not leak in)
update clinic_finance.shifts s set end_expected = o.old_end_expected - o.old_opening
  from clinic_finance.ops_phantom_opening_20261218 o where o.shift_id = s.id and s.ended_at is not null and o.old_end_expected is not null;
-- the reception mirror row («الخزن والورديات»: الفعلي / الفرق / «الفرق في كل الورديات») stores expected + difference at its close
update clinic_finance.ops_phantom_opening_20261218 o set old_reception = to_jsonb(rs)
  from clinic_reception.shifts rs where rs.finance_shift_id = o.shift_id and o.old_reception is null;
update clinic_reception.shifts rs set expected = rs.expected - o.old_opening, difference = rs.counted - (rs.expected - o.old_opening)
  from clinic_finance.ops_phantom_opening_20261218 o
 where rs.finance_shift_id = o.shift_id and rs.expected is not null and rs.counted is not null
   and (o.old_reception->>'expected')::numeric = rs.expected;   -- only once
update clinic_finance.ops_phantom_opening_20261218 o set new_shift_cash = clinic_finance.shift_cash(o.shift_id);

insert into clinic_finance.audit(actor, action, entity_id, detail)
select coalesce(public.my_admin_id(), (select id from public.admins where role = 'super_admin' and active order by id limit 1)),
       'ops_phantom_opening_zeroed', o.shift_id, to_jsonb(o)
  from clinic_finance.ops_phantom_opening_20261218 o;

-- step 4: cash cases on collection shifts opened since 12-06 (after 20261206610000) whose amount is not the shift's OWN difference (the owner reviewed 17 shifts
-- on 12-17/18 at ~00:00 while their expected still carried the phantom). Same rule and same table as 20261206610000 (cash_case_fixes):
--   own difference 0  → closed as a carried duplicate, no entry, nobody charged;
--   own ≠ amount      → amount corrected to the shift's own difference (original kept in original_difference);
--   already decided / settled → NOT touched, listed as 'skipped' for the owner.
do $$
declare c record; own numeric; b jsonb; a jsonb; actor uuid := (select id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92');
begin
  for c in select x.*, coalesce(s.is_main, false) is_main
             from clinic_finance.cash_cases x join clinic_finance.shifts s on s.id = x.shift_id
             join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'collection'
            where s.opened_at >= '2026-12-06' and not exists (select 1 from clinic_finance.cash_case_fixes f where f.case_id = x.id)
            order by s.opened_at, x.id for update of x loop
    own := clinic_finance.shift_own_difference(c.shift_id);
    b := (select to_jsonb(y) from clinic_finance.cash_cases y where y.id = c.id);
    if c.is_main or own is null or own = c.difference then
      continue;
    elsif c.status = 'decided' or c.settle_status is not null then
      insert into clinic_finance.cash_case_fixes(case_id, kind, own_difference, before, reason)
      values (c.id, 'skipped', own, b, 'ops 2026-12-18: المبلغ ' || c.difference || ' وفرق الوردية نفسها ' || own || ' — عليه قرار/تسوية قبل كده، للمالك يقرر');
    elsif own = 0 then
      update clinic_finance.cash_cases set original_difference = difference, carried_duplicate = true, status = 'decided',
             review_note = coalesce(review_note, 'ops 2026-12-18'), responsibility = 'process_error',
             responsibility_note = coalesce(responsibility_note, 'رصيد أول الوردية كان منسوخ من تسليم لسه ما اتستلمش — مش من الوردية دي'),
             decision = 'correct_records',
             decision_note = 'وهمي — مفيش فرق في الوردية دي (المبلغ ' || c.difference || ' جه من رصيد أول وردية منسوخ). اتقفل من غير قيد — ops 2026-12-18',
             updated_by = actor, updated_at = now()
       where id = c.id;
      a := (select to_jsonb(y) from clinic_finance.cash_cases y where y.id = c.id);
      insert into clinic_finance.cash_case_fixes(case_id, kind, own_difference, before, after, reason)
      values (c.id, 'duplicate', 0, b, a, 'ops 2026-12-18: فرق الوردية نفسها صفر — الفرق من رصيد أول وردية وهمي');
    else
      update clinic_finance.cash_cases set original_difference = difference, difference = own, updated_by = actor, updated_at = now() where id = c.id;
      a := (select to_jsonb(y) from clinic_finance.cash_cases y where y.id = c.id);
      insert into clinic_finance.cash_case_fixes(case_id, kind, own_difference, before, after, reason)
      values (c.id, 'amount', own, b, a, 'ops 2026-12-18: المبلغ كان ' || c.difference || ' (شامل رصيد أول وردية وهمي) — فرق الوردية نفسها ' || own);
    end if;
  end loop;
end $$;

-- the result (read it before deciding COMMIT)
select f.kind, f.reason, f.before->>'difference' was, f.own_difference own, left(f.case_id::text, 8) case_id
  from clinic_finance.cash_case_fixes f where f.reason like 'ops 2026-12-18%' order by f.kind;
select register, cashier, left(shift_id::text, 8) shift, status, old_opening, old_shift_cash, new_shift_cash, old_end_counted,
       old_handover is not null handover_rejected
  from clinic_finance.ops_phantom_opening_20261218 order by register, saved_at;
select rs_cashier, count(*) shifts, sum(old_diff) diff_before, sum(new_diff) diff_after from (
  select a.name rs_cashier, (o.old_reception->>'difference')::numeric old_diff, rs.difference new_diff
    from clinic_finance.ops_phantom_opening_20261218 o join clinic_reception.shifts rs on rs.id = (o.old_reception->>'id')::uuid
    join public.admins a on a.id = rs.cashier_id) x group by 1 order by 1;
select r.name register, clinic_finance.treasury_balance(r.id) book_unchanged,
       (select coalesce(sum(clinic_finance.shift_cash(s.id)), 0) from clinic_finance.shifts s where s.register_id = r.id and s.status <> 'reviewed') owed_now
  from clinic_finance.registers r where r.treasury_kind = 'collection' order by 1;

rollback;   -- DRY-RUN. Real run: COMMIT (owner's words first).
