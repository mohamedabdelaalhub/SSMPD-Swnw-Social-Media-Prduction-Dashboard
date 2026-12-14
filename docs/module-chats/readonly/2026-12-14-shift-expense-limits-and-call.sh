# READ-ONLY
# Reception chat 2 — owner list item (b): «حد المصروف اليومي 1000 → 2000» and «زرار النداء يفضل لحد بدء الكشف».
# 1) every register's shift expense limits (per shift = shift_expense_allowance, per spend = shift_expense_max) and whether it is an
#    intermediate register (those are open since 20261213930000); last 30 days of shift expenses per register (count / total / biggest).
# 2) the call button: «نادي» already stays until «بدأ الكشف» (journey_command 'call' allows waiting / on_hold / called → called, board
#    «إعادة النداء»); this only checks the «WhatsApp once» patch (#1422, 20261213910000) is live.
# Names / amounts / counts only — no patient data. One transaction, ROLLBACK.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '60s';
select '01 limits' q, r.name, r.shift_expense_allowance per_shift, r.shift_expense_max per_spend, r.petty_limit,
       case when to_regprocedure('clinic_finance.intermediate_register_of(uuid)') is null then null
            else exists (select 1 from clinic_finance.shifts s where s.register_id = r.id) end has_shifts
  from clinic_finance.registers r order by r.name;
select '02 last30 shift expenses' q, r.name, count(q.*) n, coalesce(sum(q.amount), 0) total, coalesce(max(q.amount), 0) biggest
  from clinic_finance.registers r
  join clinic_finance.shifts s on s.register_id = r.id
  join clinic_finance.requests q on q.shift_id = s.id and q.kind = 'expense' and q.created_at > now() - interval '30 days'
 group by r.name order by total desc;
select '03 call WhatsApp-once patch live' q, to_regclass('clinic_reception.call_once_saved_defs') is not null applied;
rollback;
SQL
