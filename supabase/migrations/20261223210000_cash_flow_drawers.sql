-- «التدفقات النقدية» (public.report_cash_flow): two faults in the live report, both read-only arithmetic. Nothing is posted or changed.
-- 1) It took only accounts 111x as cash. Every drawer and safe has its own account (clinic_finance.registers.account_code, listed in
--    clinic_finance.cash_accounts) outside 111x, so cash collected in a drawer was missing, and a hand-over (drawer -> 1119 -> safe)
--    read as money coming in and going out. Cash is now 111x or an account in cash_accounts.
-- 2) An entry with other lines on both sides (a payout with tax withheld, a visit shared with an insurer) gave only part of its cash to
--    the activities, so opening + activities did not reach closing. The share is now taken over the lines of the cash's own opposite side.
-- Anchor patch on the live body with a count check; the previous body is saved for the rollback.
-- Rollback: supabase/rollbacks/20261223210000_cash_flow_drawers.rollback.sql — live dry-run: tests/cash-flow-drawers-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.cash_flow_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.report_cash_flow(date,date,uuid)') is null or to_regclass('clinic_finance.cash_accounts') is null
  then raise exception 'تقرير التدفقات النقدية أو حسابات الخزن مش موجودة'; end if;
end $$;

create table public.cash_flow_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table public.cash_flow_saved_defs enable row level security;
revoke all on public.cash_flow_saved_defs from public, anon, authenticated;
insert into public.cash_flow_saved_defs(name, def) values ('report_cash_flow', pg_get_functiondef('public.report_cash_flow(date,date,uuid)'::regprocedure));

do $$
declare
  d text := pg_get_functiondef('public.report_cash_flow(date,date,uuid)'::regprocedure);
  p text[] := array[
    'with gl as (select * from public.report_gl(p_branch) where in_branch)',
    'with gl as (select r.*, (r.account like ''111%'' or r.account in (select code from clinic_finance.cash_accounts)) is_cash from public.report_gl(p_branch) r where r.in_branch)',
    'where account like ''111%'' and day between', 'where is_cash and day between',
    'where g.account not like ''111%''', 'where not g.is_cash',
    'from gl where account like ''111%'')', 'from gl where is_cash)',
    'from gl where account like ''111%'' group by account, account_name', 'from gl where is_cash group by account, account_name',
    'w as (select entry_id, sum(abs(amt)) total from other group by entry_id)',
    'w as (select x.entry_id, sum(abs(x.amt)) total from other x join cash k on k.entry_id = x.entry_id where sign(x.amt) = sign(k.net) group by x.entry_id)'];
  i int; n int;
begin
  for i in 1 .. array_length(p, 1) by 2 loop
    n := (length(d) - length(replace(d, p[i], ''))) / length(p[i]);
    if n <> 1 then raise exception 'نقطة التعديل رقم % في report_cash_flow اتغيرت (لقيتها % مرة) — راجع', (i + 1) / 2, n; end if;
    d := replace(d, p[i], p[i + 1]);
  end loop;
  execute d;
end $$;
revoke all on function public.report_cash_flow(date, date, uuid) from public, anon;
grant execute on function public.report_cash_flow(date, date, uuid) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';

commit;
