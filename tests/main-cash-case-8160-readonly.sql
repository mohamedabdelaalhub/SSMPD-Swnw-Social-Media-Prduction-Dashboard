-- READ-ONLY (begin … rollback; only temp helpers and temp tables, nothing kept). Owner «٤ ماشي» via Main 10, 2026-12-19: the full story of the cash-case settlement the FM
-- approved on 2026-12-18 ~19:00 Cairo on the MAIN treasury — shortage_expense 8,160 (Dr 5227 / Cr main cash), note «العدد خطا».
-- Prints: 00 candidates · 01 the case · 02 its shift (the count) · 03 every count of that register 12-10 → now (expected vs counted,
-- case per count) · 04 main custody takes · 05 movements between the last matching count and this one (by source, then each cash
-- line) · 06 handovers / transfers in that window · 07 the settlement (maker / checker / entry lines) · 08 audit of the case ·
-- 09 anything after the settlement on that register · 10 the register book now. Staff / register names only; ids cut to 8 characters;
-- entry descriptions printed only for treasury / case / bank sources (no patient text).
begin;
set local statement_timeout = '60s';
create function pg_temp.cut(t text) returns text language sql immutable as
  $f$ select regexp_replace(t, '([0-9a-f]{8})-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}', '\1', 'g') $f$;
create function pg_temp.who(p uuid) returns text language sql stable as $f$ select coalesce((select name from public.admins where id = p), left(p::text, 8)) $f$;
create function pg_temp.cairo(t timestamptz) returns text language sql stable as $f$ select to_char(t at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI:SS') $f$;

-- 00 candidates: shortage_expense settlements approved 2026-12-18 (Cairo) of 8,160
create temp table cc on commit drop as
select c.*, s.register_id from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id
 where c.settle_kind = 'shortage_expense' and c.settle_status = 'approved'
   and (c.settle_reviewed_at at time zone 'Africa/Cairo')::date = date '2026-12-18'
   and exists (select 1 from clinic_finance.lines l where l.entry_id = c.settle_entry_id and l.account = '5227' and l.debit = 8160);
select '00 candidates' part, left(c.id::text, 8) case_id, r.name register, r.treasury_kind, c.difference, pg_temp.cairo(c.settle_reviewed_at) approved_cairo,
       (select count(*) from cc) n_matching
  from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id join clinic_finance.registers r on r.id = s.register_id
 where c.settle_status = 'approved' and (c.settle_reviewed_at at time zone 'Africa/Cairo')::date = date '2026-12-18'
 order by c.settle_reviewed_at;

-- 01 the case
select '01 case' part, left(c.id::text, 8) case_id, c.difference, c.status, clinic_finance.case_settle_amount(c.id) settle_amount_now,
       c.review_note, c.responsibility, pg_temp.who(c.responsible_id) responsible, c.responsibility_note, c.decision, c.decision_note,
       c.settle_kind, c.settle_status, c.settle_note, pg_temp.who(c.settle_by) settle_requested_by, pg_temp.cairo(c.settle_at) requested_cairo,
       pg_temp.who(c.settle_reviewed_by) settle_approved_by, pg_temp.cairo(c.settle_reviewed_at) approved_cairo, c.settle_review_note,
       c.settle_by is distinct from c.settle_reviewed_by maker_not_checker, pg_temp.who(c.updated_by) last_updated_by, pg_temp.cairo(c.updated_at) updated_cairo
  from cc c;
select '01b case row (raw)' part, pg_temp.cut((to_jsonb(c) - 'register_id')::text) row from cc c;

-- 02 the shift the case belongs to (= the count that made it)
select '02 shift' part, left(s.id::text, 8) shift_id, r.name register, r.treasury_kind, s.is_main, pg_temp.who(s.cashier_id) holder,
       pg_temp.cairo(s.opened_at) opened, pg_temp.cairo(s.ended_at) ended, pg_temp.cairo(s.closed_at) closed, s.status,
       s.end_expected, s.end_counted, s.end_counted - s.end_expected count_diff, s.end_counts denominations
  from cc c join clinic_finance.shifts s on s.id = c.shift_id join clinic_finance.registers r on r.id = s.register_id;
select '02b shift row (raw)' part, pg_temp.cut((to_jsonb(s) - 'token')::text) row from cc c join clinic_finance.shifts s on s.id = c.shift_id;

-- 03 every count on that register since 2026-12-10, with its case
select '03 counts' part, left(s.id::text, 8) shift_id, pg_temp.who(s.cashier_id) holder, pg_temp.cairo(s.opened_at) opened, pg_temp.cairo(s.ended_at) ended,
       pg_temp.cairo(s.closed_at) closed, s.status, s.end_expected, s.end_counted, s.end_counted - s.end_expected count_diff,
       left(k.id::text, 8) case_id, k.difference case_diff, k.status case_status, k.settle_kind, k.settle_status,
       (select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
         where e.shift_id = s.id and clinic_finance.is_cash_account(l.account)) shift_cash_net,
       s.id = (select shift_id from cc) is_this_case
  from clinic_finance.shifts s left join clinic_finance.cash_cases k on k.shift_id = s.id
 where s.register_id = (select register_id from cc) and s.opened_at >= timestamptz '2026-12-10 00:00+02'
 order by s.opened_at;

-- 04 main custody takes around then
select '04 custody' part, pg_temp.who(m.from_admin) from_holder, pg_temp.who(m.to_admin) to_holder, m.expected, m.counted, m.counted - m.expected diff,
       left(m.closed_shift::text, 8) closed_shift, left(m.new_shift::text, 8) new_shift, pg_temp.cut((to_jsonb(m) - 'register_id' - 'from_admin' - 'to_admin')::text) row
  from clinic_finance.main_custody_log m where m.register_id = (select register_id from cc)
 order by (to_jsonb(m)->>'created_at') desc nulls last limit 20;

-- window = from the end of the last count on this register that matched (counted = expected) before the case shift, to the case shift's end
create temp table win on commit drop as
select coalesce((select max(coalesce(p.ended_at, p.closed_at)) from clinic_finance.shifts p
                  where p.register_id = c.register_id and p.opened_at < s.opened_at and p.end_counted = p.end_expected), timestamptz '2026-12-01 00:00+02') t0,
       coalesce(s.ended_at, s.closed_at, now()) t1, c.register_id
  from cc c join clinic_finance.shifts s on s.id = c.shift_id;
select '05 window' part, pg_temp.cairo(t0) from_cairo, pg_temp.cairo(t1) to_cairo from win;

-- 05 cash movements on this register's shifts in the window, by source
select '05a by source' part, e.source, count(distinct e.id) entries, sum(l.debit) cash_in, sum(l.credit) cash_out, sum(l.debit - l.credit) net
  from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id join clinic_finance.shifts s on s.id = e.shift_id, win
 where s.register_id = win.register_id and clinic_finance.is_cash_account(l.account) and e.created_at > win.t0 and e.created_at <= win.t1 + interval '5 minutes'
 group by e.source order by abs(sum(l.debit - l.credit)) desc;
select '05b each cash line' part, pg_temp.cairo(e.created_at) at_cairo, e.source, left(e.source_id::text, 8) source_id, left(e.shift_id::text, 8) shift_id,
       l.account, l.debit, l.credit, pg_temp.who(e.created_by) by_whom,
       case when e.source ~ '^(treasury|cash_case|bank|main|transfer|voucher)' then e.description end description
  from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id join clinic_finance.shifts s on s.id = e.shift_id, win
 where s.register_id = win.register_id and clinic_finance.is_cash_account(l.account) and e.created_at > win.t0 and e.created_at <= win.t1 + interval '5 minutes'
 order by e.created_at, l.debit desc;

-- 06 handovers to / from this register in the window (+ 1 day after)
select '06 transfers' part, pg_temp.cairo(t.created_at) created_cairo, t.status, fr.name from_register, pg_temp.who(fs.cashier_id) giver, tr.name to_register,
       t.sent_amount, t.amount, t.expected_amount, t.difference, left(t.from_shift::text, 8) from_shift, pg_temp.cut((to_jsonb(t) - 'counts' - 'reason')::text) row
  from clinic_finance.treasury_transfers t join clinic_finance.shifts fs on fs.id = t.from_shift
  join clinic_finance.registers fr on fr.id = fs.register_id join clinic_finance.registers tr on tr.id = t.to_register, win
 where (t.to_register = win.register_id or fs.register_id = win.register_id) and t.created_at > win.t0 - interval '1 day' and t.created_at <= win.t1 + interval '1 day'
 order by t.created_at;

-- 07 the settlement entry
select '07 settlement' part, left(e.id::text, 8) entry_id, pg_temp.cairo(e.created_at) at_cairo, e.source, e.description, left(e.shift_id::text, 8) shift_id,
       pg_temp.who(e.created_by) posted_by, l.account, a.name account_name, l.debit, l.credit
  from cc c join clinic_finance.entries e on e.id = c.settle_entry_id join clinic_finance.lines l on l.entry_id = e.id
  left join clinic_finance.accounts a on a.code = l.account order by l.debit desc;

-- 08 audit of the case (every step, who, when, note)
select '08 audit' part, pg_temp.cairo(au.created_at) at_cairo, au.action, pg_temp.who(au.actor) actor, pg_temp.cut(au.detail::text) detail
  from clinic_finance.audit au where au.entity_id = (select id from cc) order by au.created_at;
select '08b count attempts' part, pg_temp.cut((to_jsonb(x))::text) row from clinic_finance.count_attempts x where x.shift_id = (select shift_id from cc);

-- 09 after the settlement on this register: counts, cases, corrections
select '09 after' part, pg_temp.cairo(s.opened_at) opened, pg_temp.cairo(s.ended_at) ended, s.status, pg_temp.who(s.cashier_id) holder,
       s.end_expected, s.end_counted, left(k.id::text, 8) case_id, k.difference, k.settle_kind, k.settle_status
  from clinic_finance.shifts s left join clinic_finance.cash_cases k on k.shift_id = s.id
 where s.register_id = (select register_id from cc) and coalesce(s.ended_at, s.closed_at, now()) > (select settle_reviewed_at from cc) order by s.opened_at;
select '09b entries touching the case after' part, pg_temp.cairo(e.created_at) at_cairo, e.source, l.account, l.debit, l.credit, pg_temp.who(e.created_by) by_whom
  from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
 where e.source_id = (select id from cc) and e.id <> (select settle_entry_id from cc) order by e.created_at;

-- 10 the register book now
select '10 book now' part, r.name, clinic_finance.case_settle_book(r.id) closed_shifts_book, clinic_finance.treasury_balance(r.id) treasury_balance
  from clinic_finance.registers r where r.id = (select register_id from cc);
rollback;
