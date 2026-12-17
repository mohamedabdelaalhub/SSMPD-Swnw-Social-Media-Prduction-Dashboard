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
--   step 5  «رجّع كل الخزن صفر»: a collection-register book left ≠ 0 is moved between collection drawers via 1119 (balanced, no main,
--           no P&L); stops if the residues don't net to 0.  step 6 lists remaining per-shift differences only (no change).
--   «ننضف المديونيات والعجز فقط» (owner 2026-12-18): step 6a every open cash case on a collection drawer → decided, no entry, nobody
--           charged; 6b stored differences of ENDED collection shifts → 0 (finance end_expected := end_counted; reception expected :=
--           counted, difference := 0); step 7 employee shortage debts (switch clear_employee_debts, default OFF); step 8 the intermediate's
--           negative residue filled from the running drawer shift holding that exact amount (switch move_645, default ON; main untouched).
--           Every old value is in clinic_finance.ops_cleanup_20261218. Running shifts are never touched by 6–8.
-- Undo: docs/ops/2026-12-18-phantom-shift-openings-reverse.sql (entries reversed, rows restored, newest first).
-- NOT in this script: anything on the main treasury, bank, patients, packages, doctors, suppliers, stock.
-- Steps 1–4 write no ledger line (opening_book is a column). Step 5 writes the only entries: balanced pairs through 1119 between
-- collection drawers (saved in clinic_finance.ops_register_zero_20261218); register books outside the collection drawers never change.
-- DRY-RUN by default: it ends with ROLLBACK. For the real run replace the last line with COMMIT — only after the owner's words.
-- Undo (after a COMMIT): update clinic_finance.shifts s set opening_book = o.old_opening, end_expected = o.old_end_expected,
--   ended_at = o.old_ended_at, end_counted = o.old_end_counted from clinic_finance.ops_phantom_opening_20261218 o where o.shift_id = s.id;
--   update clinic_reception.shifts rs set expected = (o.old_reception->>'expected')::numeric, difference = (o.old_reception->>'difference')::numeric
--     from clinic_finance.ops_phantom_opening_20261218 o where rs.id = (o.old_reception->>'id')::uuid;
--   + the handover back to 'pending' (old row saved in the same table, column old_handover);
--   + step 5: insert reversing entries for each clinic_finance.ops_register_zero_20261218.entry_id (swap debit/credit), never delete.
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
declare c record; own numeric; b jsonb; a jsonb; actor uuid := coalesce((select id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'), (select id from public.admins where role = 'super_admin' and active order by id limit 1));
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

-- ======================= «ننضف المديونيات والعجز فقط» (owner 2026-12-18, main chat 10) =======================
-- SWITCHES (owner): clear_employee_debts — the employee shortage debts (1142 / clinic_finance.employee_debts); move_645 — the reception
-- Mariam open shift's 645 is booked into the intermediate «خزينة مريم — الحسابات» (−645) so nobody owes it, main treasury untouched.
create temp table t_sw on commit drop as select
  false as clear_employee_debts,         -- true = write the employee shortage debts off (needs the owner: «المديونيات» includes them?)
  '5227'::text as debt_writeoff_account, -- 5227 «عجز خزينة» (expense) — or '3199' if the owner wants it outside P&L
  true  as move_645,                     -- false = leave the ±645 as is (her drawer then still owes 645)
  'خطأ في النظام — تنضيف بأمر المالك 2026-12-18'::text as why,
  coalesce((select id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'),
           (select id from public.admins where role = 'super_admin' and active order by id limit 1)) as actor;
create table if not exists clinic_finance.ops_cleanup_20261218 (
  id bigserial primary key, step text not null, tbl text, row_id text, before jsonb, entry_id uuid, note text, saved_at timestamptz not null default now());
revoke all on clinic_finance.ops_cleanup_20261218 from public, anon, authenticated;
-- before: per cashier, the difference the screens add up (reception mirror) and the finance one (end_counted − end_expected)
create temp table t_diff_before on commit drop as
select a.name cashier, coalesce(sum(rs.difference), 0) reception_diff,
       coalesce(sum(s.end_counted - s.end_expected) filter (where s.ended_at is not null), 0) finance_diff
  from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'collection'
  join public.admins a on a.id = s.cashier_id left join clinic_reception.shifts rs on rs.finance_shift_id = s.id
 where not coalesce(s.is_main, false) group by 1;

-- step 6a: every cash case still open (not decided, or a settlement still pending) on a collection drawer → closed, NO entry, nobody charged
insert into clinic_finance.ops_cleanup_20261218(step, tbl, row_id, before)
select 'case', 'clinic_finance.cash_cases', c.id::text, to_jsonb(c)
  from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id
  join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'collection'
 where not coalesce(s.is_main, false) and (c.status <> 'decided' or c.settle_status = 'pending');
update clinic_finance.cash_cases c set status = 'decided', decision = 'correct_records', responsibility = coalesce(c.responsibility, 'process_error'),
       decision_note = (select why from t_sw) || ' — اتقفل من غير قيد ومن غير تحميل على حد',
       settle_status = case when c.settle_status = 'pending' then 'rejected' else c.settle_status end,
       updated_by = (select actor from t_sw), updated_at = now()
 where c.id::text in (select row_id from clinic_finance.ops_cleanup_20261218 where step = 'case');
-- step 6b: the stored differences the screens show / add up → 0 (only ENDED collection shifts; running shifts are not touched):
--   finance:   end_expected := end_counted  (finance-cash.js «الفرق» = end_counted − end_expected)
--   reception: expected := counted, difference := 0  (reception-shifts-view.js «الفرق» / «الفرق في كل الورديات»)
insert into clinic_finance.ops_cleanup_20261218(step, tbl, row_id, before)
select 'diff', 'clinic_finance.shifts', s.id::text, to_jsonb(s)
  from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'collection'
 where not coalesce(s.is_main, false) and s.ended_at is not null and s.end_counted is not null and s.end_expected is distinct from s.end_counted;
update clinic_finance.shifts s set end_expected = s.end_counted
 where s.id::text in (select row_id from clinic_finance.ops_cleanup_20261218 where step = 'diff' and tbl = 'clinic_finance.shifts');
insert into clinic_finance.ops_cleanup_20261218(step, tbl, row_id, before)
select 'diff', 'clinic_reception.shifts', rs.id::text, to_jsonb(rs)
  from clinic_reception.shifts rs join clinic_finance.shifts s on s.id = rs.finance_shift_id
  join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'collection'
 where not coalesce(s.is_main, false) and rs.status <> 'open' and coalesce(rs.difference, 0) <> 0;
update clinic_reception.shifts rs set expected = rs.counted, difference = 0
 where rs.id::text in (select row_id from clinic_finance.ops_cleanup_20261218 where step = 'diff' and tbl = 'clinic_reception.shifts');

-- step 7 (switch clear_employee_debts, default OFF): the employee shortage debts — listed always, written off only when switched on
select 'employee debts (1142)' t, coalesce(sum(l.debit - l.credit), 0) balance_1142 from clinic_finance.lines l where l.account = '1142';
create temp table t_debts(row jsonb) on commit drop;
do $$ begin if to_regclass('clinic_finance.employee_debts') is not null then
  execute 'insert into t_debts select to_jsonb(d) from clinic_finance.employee_debts d'; end if; end $$;
select 'employee_debts rows' t, row from t_debts;
do $$
declare b numeric; e uuid; sw t_sw%rowtype; st text;
begin
  select * into sw from t_sw;
  if not sw.clear_employee_debts or to_regclass('clinic_finance.employee_debts') is null then return; end if;
  b := round(coalesce((select sum(debit - credit) from clinic_finance.lines where account = '1142'), 0), 2);
  if b <> 0 then
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
    values ('manual_reversal', gen_random_uuid(), sw.why || ' — شطب مديونيات عجز الموظفين', null, sw.actor) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values
      (e, sw.debt_writeoff_account, greatest(b, 0), greatest(-b, 0)), (e, '1142', greatest(-b, 0), greatest(b, 0));
    insert into clinic_finance.ops_cleanup_20261218(step, entry_id, note) values ('debt_entry', e, '1142 ' || b);
  end if;
  select case when d like '%''cancelled''%' then 'cancelled' when d like '%''written_off''%' then 'written_off' end into st
    from (select pg_get_constraintdef(oid) d from pg_constraint where conrelid = 'clinic_finance.employee_debts'::regclass and contype = 'c'
           and pg_get_constraintdef(oid) ~ '\mstatus\M') x limit 1;
  if st is not null then
    insert into clinic_finance.ops_cleanup_20261218(step, tbl, row_id, before)
      select 'debt', 'clinic_finance.employee_debts', d.id::text, to_jsonb(d) from clinic_finance.employee_debts d where d.status not in ('cancelled', 'written_off', 'paid', 'settled');
    execute format('update clinic_finance.employee_debts set status = %L where id::text in (select row_id from clinic_finance.ops_cleanup_20261218 where step = %L)', st, 'debt');
  end if;
end $$;

-- step 8 (switch move_645, default ON): the intermediate's negative residue is filled from the reception drawer whose RUNNING shift holds
-- exactly that amount (reception Mariam 86863ef2: 645) — both books → 0, nobody owes it, the main treasury is NOT touched.
-- Precondition (owner): that 645 is not physically in the reception Mariam drawer (or she hands it to «مريم هشام (الحسابات)» in cash).
do $$
declare sw t_sw%rowtype; ir record; src record; e uuid; amt numeric;
begin
  select * into sw from t_sw;
  if not sw.move_645 then return; end if;
  for ir in select r.id, r.name, round(clinic_finance.treasury_balance(r.id)
                     - (select coalesce(sum(clinic_finance.shift_cash(x.id)), 0) from clinic_finance.shifts x where x.register_id = r.id and x.status <> 'reviewed'), 2) residue,
                   (select x.id from clinic_finance.shifts x where x.register_id = r.id order by x.opened_at desc limit 1) last_shift
              from clinic_finance.registers r join clinic_finance.intermediate_registers i on i.register_id = r.id and i.active loop
    if ir.residue >= 0 then continue; end if;
    amt := -ir.residue;
    select s.id, s.register_id, r2.name into src from clinic_finance.shifts s join clinic_finance.registers r2 on r2.id = s.register_id and r2.treasury_kind = 'collection'
     where s.status = 'open' and s.ended_at is null and not coalesce(s.is_main, false) and s.register_id <> ir.id
       and round(clinic_finance.shift_cash(s.id), 2) = amt order by s.opened_at limit 1;
    if src.id is null then
      insert into clinic_finance.ops_cleanup_20261218(step, note) values ('move_skipped', ir.name || ' ' || ir.residue || ': مفيش وردية مفتوحة شايلة نفس المبلغ');
      continue;
    end if;
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
    values ('treasury_transfer_out', gen_random_uuid(), sw.why || ' — من ' || src.name || ' إلى ' || ir.name, src.id, sw.actor) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1119', amt, 0), (e, '1111', 0, amt);
    insert into clinic_finance.ops_cleanup_20261218(step, entry_id, note) values ('move_out', e, src.name || ' ' || amt);
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
    values ('treasury_binding', gen_random_uuid(), sw.why || ' — إلى ' || ir.name || ' من ' || src.name, ir.last_shift, sw.actor) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', amt, 0), (e, '1119', 0, amt);
    insert into clinic_finance.ops_cleanup_20261218(step, entry_id, note) values ('move_in', e, ir.name || ' ' || amt);
  end loop;
end $$;
select 'step 7/8 notes' t, step, note from clinic_finance.ops_cleanup_20261218 where note is not null order by id;

-- step 5 («رجّع كل الخزن صفر», owner 2026-12-18 — scope: COLLECTION drawers only, not the main treasury, not platform custody):
-- a register book residue (book − cash its not-reviewed shifts still hold) left ≠ 0 after steps 1–4 is moved between the collection drawers themselves through the transit account 1119, so the
-- books end at 0 WITHOUT touching the main treasury or any revenue / expense account. Allowed only when the residues add up to exactly 0
-- otherwise step 5 is SKIPPED with a message (that would need main / P&L — owner decides); steps 1–4 still apply.
-- Precondition for the real run (owner): the reception Mariam drawer does not physically hold that 645 (it is the money her open shift
-- received from colleagues, which the intermediate already handed to the main treasury twice).
-- Entries: on each register's latest shift — out: source 'treasury_transfer_out' (Dr 1119 / Cr drawer), in: source 'treasury_binding'
-- (Dr drawer / Cr 1119); both sources are the ones the ended-shift / cash-line guards already allow for custody moves.
create table if not exists clinic_finance.ops_register_zero_20261218 (register_id uuid primary key, register text, book_before numeric, shift_id uuid, entry_id uuid, saved_at timestamptz not null default now());
revoke all on clinic_finance.ops_register_zero_20261218 from public, anon, authenticated;
create temp table t_residue on commit drop as
select r.id register_id, r.name,
       round(clinic_finance.treasury_balance(r.id)
             - (select coalesce(sum(clinic_finance.shift_cash(s.id)), 0) from clinic_finance.shifts s where s.register_id = r.id and s.status <> 'reviewed'), 2) book,
       (select x.id from clinic_finance.shifts x where x.register_id = r.id order by x.opened_at desc limit 1) last_shift
  from clinic_finance.registers r
 where r.treasury_kind = 'collection' and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = r.id)
   and round(clinic_finance.treasury_balance(r.id)
             - (select coalesce(sum(clinic_finance.shift_cash(s.id)), 0) from clinic_finance.shifts s where s.register_id = r.id and s.status <> 'reviewed'), 2) <> 0;
create temp table t_res5(step text, detail text) on commit drop;
-- residue = book − what the not-reviewed shifts still hold (cash a running shift really holds is NOT residue)
select name register, book residue_before_step5, left(last_shift::text, 8) on_shift from t_residue order by book desc;
do $$
declare x record; e uuid; actor uuid := coalesce((select id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'), (select id from public.admins where role = 'super_admin' and active order by id limit 1)); total numeric;
  why text := 'خطأ في النظام — تصفير الخزن بأمر المالك 2026-12-18';
begin
  select coalesce(sum(book), 0) into total from t_residue;
  if not exists (select 1 from t_residue) then return; end if;
  if total <> 0 then   -- STOP step 5 only (steps 1–4 stay): this would need the main treasury or P&L — owner decides
    insert into t_res5 values ('step 5 NOT done', 'رصيد خزن التحصيل المتبقي مش بيصفّر بين بعضه (المجموع ' || total || ') — محتاج الخزينة الرئيسية أو حساب إيراد/مصروف: قرار المالك');
    return;
  end if;
  if exists (select 1 from t_residue where last_shift is null) then raise exception 'خزنة من غير ولا وردية'; end if;
  for x in select * from t_residue loop
    if x.book > 0 then
      insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
      values ('treasury_transfer_out', x.register_id, why || ' — ' || x.name, x.last_shift, actor) returning id into e;
      insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1119', x.book, 0), (e, '1111', 0, x.book);
    else
      insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
      values ('treasury_binding', x.register_id, why || ' — ' || x.name, x.last_shift, actor) returning id into e;
      insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', -x.book, 0), (e, '1119', 0, -x.book);
    end if;
    insert into clinic_finance.ops_register_zero_20261218(register_id, register, book_before, shift_id, entry_id) values (x.register_id, x.name, x.book, x.last_shift, e);
    insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (actor, 'ops_register_zeroed', x.register_id, jsonb_build_object('book_before', x.book, 'entry', e, 'reason', why));
  end loop;
end $$;

-- step 6 (LISTED ONLY — nothing changed): per-shift differences that are left on collection shifts since 12-06 after steps 1–5.
-- They are each shift's own count − its own cash lines (the cash-case rule): real as recorded. «Zero» for them is a decision per case
-- (a shortage closed «خطأ في النظام» without charging anyone = no entry; a settlement = an expense / income entry → P&L). Not done here.
select a.name cashier, left(s.id::text, 8) shift, s.status, clinic_finance.shift_own_difference(s.id) own_difference,
       (select rs.difference from clinic_reception.shifts rs where rs.finance_shift_id = s.id limit 1) reception_difference,
       (select c.status || coalesce(' / ' || c.settle_status, '') from clinic_finance.cash_cases c where c.shift_id = s.id) cash_case
  from clinic_finance.shifts s
  join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'collection'
  join public.admins a on a.id = s.cashier_id
 where not coalesce(s.is_main, false) and s.opened_at >= '2026-12-06'
   and (coalesce(clinic_finance.shift_own_difference(s.id), 0) <> 0
        or coalesce((select rs.difference from clinic_reception.shifts rs where rs.finance_shift_id = s.id limit 1), 0) <> 0)
 order by a.name, s.opened_at;

select * from t_res5;
select 'per cashier diff' t, b.cashier, b.reception_diff reception_before, coalesce(a.reception_diff, 0) reception_after, b.finance_diff finance_before, coalesce(a.finance_diff, 0) finance_after
  from t_diff_before b left join (
    select a.name cashier, coalesce(sum(rs.difference), 0) reception_diff, coalesce(sum(s.end_counted - s.end_expected) filter (where s.ended_at is not null), 0) finance_diff
      from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'collection'
      join public.admins a on a.id = s.cashier_id left join clinic_reception.shifts rs on rs.finance_shift_id = s.id
     where not coalesce(s.is_main, false) group by 1) a on a.cashier = b.cashier
 where b.reception_diff <> 0 or b.finance_diff <> 0 or coalesce(a.reception_diff, 0) <> 0 or coalesce(a.finance_diff, 0) <> 0 order by 1;
select 'open cash cases (collection)' t, count(*) n from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id
  join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'collection' where c.status <> 'decided' or c.settle_status = 'pending';
-- final checks: every collection drawer book 0, nothing owed, no pending handover, which shifts are still open
select r.name register, clinic_finance.treasury_balance(r.id) book_after,
       (select coalesce(sum(clinic_finance.shift_cash(s.id)), 0) from clinic_finance.shifts s where s.register_id = r.id and s.status <> 'reviewed') owed_after,
       (select count(*) from clinic_finance.peer_handovers h join clinic_finance.shifts s on s.id = h.from_shift where s.register_id = r.id and h.status = 'pending')
     + (select count(*) from clinic_finance.treasury_transfers t join clinic_finance.shifts s on s.id = t.from_shift where s.register_id = r.id and t.status = 'pending') pending_handovers,
       (select string_agg(a.name || ' ' || left(s.id::text, 8) || ' ' || s.status || case when s.ended_at is null then '' else ' (ended)' end, ', ')
          from clinic_finance.shifts s join public.admins a on a.id = s.cashier_id where s.register_id = r.id and s.status <> 'reviewed') not_reviewed_shifts
  from clinic_finance.registers r where r.treasury_kind = 'collection' order by 1;
select coalesce(sum(l.debit - l.credit), 0) transit_1119_change_from_step5 from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id
 where l.account = '1119' and e.description like 'خطأ في النظام — تصفير الخزن%';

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
