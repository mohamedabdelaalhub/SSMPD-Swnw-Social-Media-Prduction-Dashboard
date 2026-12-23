-- Live rollback dry-run for 20261223210000_cash_flow_drawers.sql. ONE transaction ending with ROLLBACK; nothing kept, nothing posted.
-- Prints the last 30 days before and after (totals only), then checks the new report against the ledger itself.
begin;
create temp table t_cf(step text, r jsonb) on commit drop;
grant all on t_cf to authenticated;
do $$
declare u uuid; f date := (now() at time zone 'Africa/Cairo')::date - 30; t date := (now() at time zone 'Africa/Cairo')::date; r jsonb;
begin
  select user_id into u from public.admins where active and user_id is not null and role = 'super_admin' order by id limit 1;
  if u is null then raise exception 'need a super admin with a login'; end if;
  perform set_config('request.jwt.claim.sub', u::text, true); perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated'; r := public.report_cash_flow(f, t, null); execute 'reset role';
  insert into t_cf values ('before', r);
end $$;
-- >>> body 20261223210000 >>>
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

-- <<< body 20261223210000 <<<
do $$
declare f date := (now() at time zone 'Africa/Cairo')::date - 30; t date := (now() at time zone 'Africa/Cairo')::date; b jsonb; r jsonb; k jsonb; led numeric; u uuid; ok boolean; bad int;
begin
  execute 'set local role authenticated'; r := public.report_cash_flow(f, t, null); execute 'reset role';
  insert into t_cf values ('after', r);
  select x.r into b from t_cf x where x.step = 'before';
  raise notice 'BEFORE totals % | activities - net = %', b->'totals', (b#>>'{totals,operating}')::numeric + (b#>>'{totals,investing}')::numeric + (b#>>'{totals,financing}')::numeric - (b#>>'{totals,net}')::numeric;
  raise notice 'AFTER  totals %', r->'totals';
  select count(*) into bad from jsonb_array_elements(b->'rows') x where x->>'account' in (select code from clinic_finance.cash_accounts);
  raise notice 'before: % drawer or safe accounts were listed as money in / out', bad;
  k := r->'totals';
  if abs((k->>'opening')::numeric + (k->>'operating')::numeric + (k->>'investing')::numeric + (k->>'financing')::numeric - (k->>'closing')::numeric) > 0.05 then raise exception 'FAIL 1: opening + activities <> closing'; end if;
  raise notice 'PASS 1: opening + activities = closing';
  select coalesce(sum(l.debit - l.credit), 0) into led from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id
   where e.business_date <= t and (l.account like '111%' or l.account in (select code from clinic_finance.cash_accounts));
  if round(led, 2) <> (k->>'closing')::numeric then raise exception 'FAIL 2: closing <> ledger'; end if;
  raise notice 'PASS 2: closing = the ledger balance of the same accounts';
  if exists (select 1 from jsonb_array_elements(r->'rows') x where x->>'account' like '111%' or x->>'account' in (select code from clinic_finance.cash_accounts)) then raise exception 'FAIL 3: a cash account is still a counter-account'; end if;
  raise notice 'PASS 3: no drawer, safe or 1119 appears as money in or out';
  select a.user_id into u from public.admins a where a.active and a.user_id is not null and a.role = 'reception'
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id) order by a.id limit 1;
  if u is not null then
    perform set_config('request.jwt.claim.sub', u::text, true); perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
    ok := false; execute 'set local role authenticated'; begin perform public.report_cash_flow(f, t, null); exception when others then ok := sqlerrm like '%صلاحية%'; end; execute 'reset role';
    if not ok then raise exception 'FAIL 4: reception read the report'; end if;
    raise notice 'PASS 4: reception is refused';
  end if;
end $$;
rollback;
