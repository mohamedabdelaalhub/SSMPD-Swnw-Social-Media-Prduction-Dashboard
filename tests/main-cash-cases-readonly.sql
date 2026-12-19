-- READ-ONLY (begin … rollback; only pg_temp helpers + temp tables, nothing kept). Owner «٤ ماشي» via Main 10, 2026-12-19 (v2, replaces
-- main-cash-case-8160-readonly.sql whose 12-18 filter matched nothing). Subjects:
--   A = the 8,160 shortage settlement: any APPROVED cash case since 12-10 with |difference| or settle amount 8,160 and kind
--       shortage_expense, or whose settlement entry debits 5227 by 8,160. If not exactly ONE, part 00 lists them all and A is skipped.
--   B = the main-treasury case of −48,962.50 (approved 2026-12-18 ~00:37 Cairo).
-- Part 00b also lists EVERY entry since 12-10 with a 5227 line of 8,160 (any source: the 8,160 may not be a case settlement at all).
-- Per subject: 01 the case · 02 its shift (the count) · 03 every count of that register since 12-10 · 04 main custody takes ·
-- 05 movements between the last matching count and this one (by source, then each cash line) · 06 handovers · 07 settlement entry ·
-- 08 audit + count attempts · 09 after the settlement · 10 the register book now.
-- Staff / register names only; ids cut to 8; entry descriptions only for treasury / case / bank / voucher sources (no patient text).
begin;
set local statement_timeout = '90s';
create function pg_temp.cut(t text) returns text language sql immutable as
  $f$ select regexp_replace(t, '([0-9a-f]{8})-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}', '\1', 'g') $f$;
create function pg_temp.who(p uuid) returns text language sql stable as $f$ select coalesce((select name from public.admins where id = p), left(p::text, 8)) $f$;
create function pg_temp.cairo(t timestamptz) returns text language sql stable as $f$ select to_char(t at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI:SS') $f$;

create temp table a_all on commit drop as
select c.id from clinic_finance.cash_cases c
 where c.settle_status = 'approved' and c.settle_reviewed_at >= timestamptz '2026-12-10 00:00+02'
   and ((c.settle_kind = 'shortage_expense' and (abs(c.difference) = 8160 or exists (select 1 from clinic_finance.lines l where l.entry_id = c.settle_entry_id and l.debit = 8160)))
        or exists (select 1 from clinic_finance.lines l where l.entry_id = c.settle_entry_id and l.account = '5227' and l.debit = 8160));
create temp table cc on commit drop as
select 'A 8160'::text subject, c.*, s.register_id from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id
 where (select count(*) from a_all) = 1 and c.id in (select id from a_all)
union all
select 'B 48962.50', c.*, s.register_id from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id
  join clinic_finance.registers r on r.id = s.register_id
 where r.treasury_kind = 'main' and c.difference = -48962.50;

-- 00 subjects found
select '00 A candidates' part, left(c.id::text, 8) case_id, r.name register, r.treasury_kind, c.difference, c.settle_kind,
       clinic_finance.case_settle_amount(c.id) settle_amount_now, pg_temp.cairo(c.settle_reviewed_at) approved_cairo, (select count(*) from a_all) n
  from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id join clinic_finance.registers r on r.id = s.register_id
 where c.id in (select id from a_all) order by c.settle_reviewed_at;
select '00b every 5227 line of 8160 since 12-10' part, left(e.id::text, 8) entry_id, pg_temp.cairo(e.created_at) at_cairo, e.source, left(e.source_id::text, 8) source_id,
       l.debit, l.credit, r.name register, pg_temp.who(e.created_by) posted_by,
       (select string_agg(l2.account || ' ' || l2.debit || '/' || l2.credit, ' · ') from clinic_finance.lines l2 where l2.entry_id = e.id) all_lines,
       case when e.source ~ '^(treasury|cash_case|bank|main|transfer|voucher|manual|journal)' then e.description end description
  from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
  left join clinic_finance.shifts s on s.id = e.shift_id left join clinic_finance.registers r on r.id = s.register_id
 where l.account = '5227' and (l.debit = 8160 or l.credit = 8160) and e.created_at >= timestamptz '2026-12-10 00:00+02' order by e.created_at;
select '00c subjects' part, subject, left(id::text, 8) case_id, difference from cc order by subject;

-- 01 the case
select '01 case' part, c.subject, left(c.id::text, 8) case_id, c.difference, c.status, clinic_finance.case_settle_amount(c.id) settle_amount_now,
       c.review_note, c.responsibility, pg_temp.who(c.responsible_id) responsible, c.responsibility_note, c.decision, c.decision_note,
       c.settle_kind, c.settle_status, c.settle_note, pg_temp.who(c.settle_by) settle_requested_by, pg_temp.cairo(c.settle_at) requested_cairo,
       pg_temp.who(c.settle_reviewed_by) settle_approved_by, pg_temp.cairo(c.settle_reviewed_at) approved_cairo, c.settle_review_note,
       c.settle_by is distinct from c.settle_reviewed_by maker_not_checker, pg_temp.who(c.updated_by) last_updated_by, pg_temp.cairo(c.updated_at) updated_cairo
  from cc c order by c.subject;
select '01b case row (raw)' part, c.subject, pg_temp.cut((to_jsonb(c) - 'register_id' - 'subject')::text) row from cc c order by c.subject;

-- 02 the shift = the count that made the case
select '02 shift' part, c.subject, left(s.id::text, 8) shift_id, r.name register, r.treasury_kind, s.is_main, pg_temp.who(s.cashier_id) holder,
       pg_temp.cairo(s.opened_at) opened, pg_temp.cairo(s.ended_at) ended, pg_temp.cairo(s.closed_at) closed, s.status,
       s.end_expected, s.end_counted, s.end_counted - s.end_expected count_diff, s.end_counts denominations
  from cc c join clinic_finance.shifts s on s.id = c.shift_id join clinic_finance.registers r on r.id = s.register_id order by c.subject;
select '02b shift row (raw)' part, c.subject, pg_temp.cut((to_jsonb(s) - 'token')::text) row from cc c join clinic_finance.shifts s on s.id = c.shift_id order by c.subject;

-- 03 every count on that register since 2026-12-10, with its case
select '03 counts' part, c.subject, left(s.id::text, 8) shift_id, pg_temp.who(s.cashier_id) holder, pg_temp.cairo(s.opened_at) opened, pg_temp.cairo(s.ended_at) ended,
       pg_temp.cairo(s.closed_at) closed, s.status, s.end_expected, s.end_counted, s.end_counted - s.end_expected count_diff,
       left(k.id::text, 8) case_id, k.difference case_diff, k.status case_status, k.settle_kind, k.settle_status,
       (select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
         where e.shift_id = s.id and clinic_finance.is_cash_account(l.account)) shift_cash_net,
       s.id = c.shift_id is_this_case
  from cc c join clinic_finance.shifts s on s.register_id = c.register_id left join clinic_finance.cash_cases k on k.shift_id = s.id
 where s.opened_at >= timestamptz '2026-12-10 00:00+02'
 order by c.subject, s.opened_at;

-- 04 main custody takes on that register
select '04 custody' part, c.subject, pg_temp.who(m.from_admin) from_holder, pg_temp.who(m.to_admin) to_holder, m.expected, m.counted, m.counted - m.expected diff,
       left(m.closed_shift::text, 8) closed_shift, left(m.new_shift::text, 8) new_shift, m.closed_shift = c.shift_id closed_this_case_shift,
       pg_temp.cut((to_jsonb(m) - 'register_id' - 'from_admin' - 'to_admin')::text) row
  from cc c join clinic_finance.main_custody_log m on m.register_id = c.register_id
 order by c.subject, (to_jsonb(m)->>'created_at') nulls last;

-- window = from the end of the last count on this register that matched (counted = expected) before the case shift, to the case shift's end
create temp table win on commit drop as
select c.subject, c.register_id,
       coalesce((select max(coalesce(p.ended_at, p.closed_at)) from clinic_finance.shifts p
                  where p.register_id = c.register_id and p.opened_at < s.opened_at and p.end_counted = p.end_expected), timestamptz '2026-12-01 00:00+02') t0,
       coalesce(s.ended_at, s.closed_at, now()) t1
  from cc c join clinic_finance.shifts s on s.id = c.shift_id;
select '05 window' part, subject, pg_temp.cairo(t0) from_cairo, pg_temp.cairo(t1) to_cairo from win order by subject;

-- 05 cash movements on this register's shifts in the window
select '05a by source' part, w.subject, e.source, count(distinct e.id) entries, sum(l.debit) cash_in, sum(l.credit) cash_out, sum(l.debit - l.credit) net
  from win w join clinic_finance.shifts s on s.register_id = w.register_id join clinic_finance.entries e on e.shift_id = s.id
  join clinic_finance.lines l on l.entry_id = e.id
 where clinic_finance.is_cash_account(l.account) and e.created_at > w.t0 and e.created_at <= w.t1 + interval '5 minutes'
 group by w.subject, e.source order by w.subject, abs(sum(l.debit - l.credit)) desc;
select '05b each cash line' part, w.subject, pg_temp.cairo(e.created_at) at_cairo, e.source, left(e.source_id::text, 8) source_id, left(e.shift_id::text, 8) shift_id,
       l.account, l.debit, l.credit, pg_temp.who(e.created_by) by_whom,
       case when e.source ~ '^(treasury|cash_case|bank|main|transfer|voucher)' then e.description end description
  from win w join clinic_finance.shifts s on s.register_id = w.register_id join clinic_finance.entries e on e.shift_id = s.id
  join clinic_finance.lines l on l.entry_id = e.id
 where clinic_finance.is_cash_account(l.account) and e.created_at > w.t0 and e.created_at <= w.t1 + interval '5 minutes'
 order by w.subject, e.created_at, l.debit desc;

-- 06 handovers to / from this register in the window (± 1 day)
select '06 transfers' part, w.subject, pg_temp.cairo(t.created_at) created_cairo, t.status, fr.name from_register, pg_temp.who(fs.cashier_id) giver, tr.name to_register,
       t.sent_amount, t.amount, t.expected_amount, t.difference, left(t.from_shift::text, 8) from_shift, pg_temp.who(t.reviewed_by) received_by,
       pg_temp.cairo(t.reviewed_at) received_cairo, pg_temp.cut((to_jsonb(t) - 'counts' - 'reason')::text) row
  from win w join clinic_finance.treasury_transfers t on true join clinic_finance.shifts fs on fs.id = t.from_shift
  join clinic_finance.registers fr on fr.id = fs.register_id join clinic_finance.registers tr on tr.id = t.to_register
 where (t.to_register = w.register_id or fs.register_id = w.register_id) and t.created_at > w.t0 - interval '1 day' and t.created_at <= w.t1 + interval '1 day'
 order by w.subject, t.created_at;

-- 07 the settlement entry
select '07 settlement' part, c.subject, left(e.id::text, 8) entry_id, pg_temp.cairo(e.created_at) at_cairo, e.source, e.description, left(e.shift_id::text, 8) shift_id,
       pg_temp.who(e.created_by) posted_by, l.account, a.name account_name, l.debit, l.credit
  from cc c join clinic_finance.entries e on e.id = c.settle_entry_id join clinic_finance.lines l on l.entry_id = e.id
  left join clinic_finance.accounts a on a.code = l.account order by c.subject, l.debit desc;

-- 08 audit of the case (every step, who, when, note) + count-check attempts of its shift
select '08 audit' part, c.subject, pg_temp.cairo(au.created_at) at_cairo, au.action, pg_temp.who(au.actor) actor, pg_temp.cut(au.detail::text) detail
  from cc c join clinic_finance.audit au on au.entity_id = c.id order by c.subject, au.created_at;
select '08b count attempts' part, c.subject, pg_temp.cut((to_jsonb(x))::text) row from cc c join clinic_finance.count_attempts x on x.shift_id = c.shift_id order by c.subject;

-- 09 after the settlement on this register: counts, cases; entries on the case other than its settlement
select '09 after' part, c.subject, pg_temp.cairo(s.opened_at) opened, pg_temp.cairo(s.ended_at) ended, s.status, pg_temp.who(s.cashier_id) holder,
       s.end_expected, s.end_counted, left(k.id::text, 8) case_id, k.difference, k.settle_kind, k.settle_status
  from cc c join clinic_finance.shifts s on s.register_id = c.register_id left join clinic_finance.cash_cases k on k.shift_id = s.id
 where coalesce(s.ended_at, s.closed_at, now()) > coalesce(c.settle_reviewed_at, c.updated_at) order by c.subject, s.opened_at;
select '09b entries on the case after' part, c.subject, pg_temp.cairo(e.created_at) at_cairo, e.source, l.account, l.debit, l.credit, pg_temp.who(e.created_by) by_whom
  from cc c join clinic_finance.entries e on e.source_id = c.id join clinic_finance.lines l on l.entry_id = e.id
 where e.id is distinct from c.settle_entry_id order by c.subject, e.created_at;

-- 10 the register book now
select '10 book now' part, c.subject, r.name, clinic_finance.case_settle_book(r.id) closed_shifts_book, clinic_finance.treasury_balance(r.id) treasury_balance
  from cc c join clinic_finance.registers r on r.id = c.register_id order by c.subject;
rollback;
