-- Live dry-run of 20261206213200_report_doctor_dues_balances.sql in ONE transaction that ends in ROLLBACK (nothing persists).
-- The migration body is copied here verbatim (tests/report-doctor-dues-balances-sql.cjs checks it). Then on the live server,
-- for 2026-11-01..2026-12-05 «كل الفروع»:
--   1) super_admin: every row with a balance adds up — opening + accrued − adjustments − paid = closing; prints each doctor's numbers;
--   2) the financial manager (seeded access) gets the same rows;
--   3) anon cannot execute it.
-- Run: psql -v ON_ERROR_STOP=1 -f tests/report-doctor-dues-balances-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.report_doctor_dues(date,date,uuid,uuid)') is null then raise exception 'طبّق مركز التقارير (الموجة 1) الأول'; end if;
  if to_regprocedure('public.report_doctor_dues_before_balances(date,date,uuid,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter function public.report_doctor_dues(date, date, uuid, uuid) rename to report_doctor_dues_before_balances;
revoke all on function public.report_doctor_dues_before_balances(date, date, uuid, uuid) from public, anon, authenticated;

create function public.report_doctor_dues(p_from date, p_to date, p_branch uuid default null, p_provider uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb; v_rows jsonb;
begin
  v := public.report_doctor_dues_before_balances(p_from, p_to, p_branch, p_provider);
  with r as (
    select e.rw, e.ord, nullif(e.rw->>'doctor_key', '') dk, (e.rw->>'balance')::numeric bal,
           coalesce((e.rw->>'accrued')::numeric, 0) - coalesce((e.rw->>'adjustments')::numeric, 0) - coalesce((e.rw->>'paid')::numeric, 0) movement
      from jsonb_array_elements(coalesce(v->'rows', '[]'::jsonb)) with ordinality e(rw, ord)),
  c as (
    select r.*, case when r.dk is null or r.bal is null then null else round(r.bal
             - coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j
                           join clinic_reception.journal_lines l on l.entry_id = j.id and l.account in ('2120', '1194')
                           join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
                           join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id
                          where p.doctor_key = r.dk and (j.created_at at time zone 'Africa/Cairo')::date > p_to), 0)
             + coalesce((select sum(q.gross) from clinic_finance.doctor_payouts q
                          where q.doctor_key = r.dk and q.status = 'approved' and (q.created_at at time zone 'Africa/Cairo')::date > p_to), 0), 2) end closing
      from r)
  select coalesce(jsonb_agg(c.rw || jsonb_build_object('closing_balance', c.closing, 'opening_balance', round(c.closing - c.movement, 2)) order by c.ord), '[]'::jsonb)
    into v_rows from c;
  return v || jsonb_build_object('rows', v_rows,
    'totals', coalesce(v->'totals', '{}'::jsonb) || jsonb_build_object(
      'opening_balance', coalesce((select sum((x->>'opening_balance')::numeric) from jsonb_array_elements(v_rows) x), 0),
      'closing_balance', coalesce((select sum((x->>'closing_balance')::numeric) from jsonb_array_elements(v_rows) x), 0)));
end $$;
revoke all on function public.report_doctor_dues(date, date, uuid, uuid) from public, anon;
grant execute on function public.report_doctor_dues(date, date, uuid, uuid) to authenticated;


notify pgrst, 'reload schema';

create temp table dd_result(step text, ok boolean, detail text) on commit drop;
do $$ declare sa uuid; fm uuid; r jsonb; r2 jsonb; bad int;
begin
  select coalesce(user_id, id) into sa from public.admins where active and role = 'super_admin' order by id limit 1;
  select coalesce(user_id, id) into fm from public.admins where active and (id::text like 'cfa7a0c3%' or role = 'financial_manager') order by (id::text like 'cfa7a0c3%') desc, id limit 1;
  if sa is null or fm is null then raise exception 'super_admin / financial_manager user missing'; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa::text, true);
  execute 'set local role authenticated';
  r := public.report_doctor_dues(date '2026-11-01', date '2026-12-05', null, null);
  execute 'reset role';
  select count(*) into bad from jsonb_array_elements(r->'rows') x
   where x->>'closing_balance' is not null
     and abs((x->>'opening_balance')::numeric + (x->>'accrued')::numeric - (x->>'adjustments')::numeric - (x->>'paid')::numeric - (x->>'closing_balance')::numeric) > 0.01;
  insert into dd_result values ('1 super_admin: every row adds up', bad = 0 and jsonb_array_length(r->'rows') > 0,
    bad || ' rows off | ' || (select string_agg(format('%s: open %s + acc %s - adj %s - paid %s = close %s (today %s)', x->>'doctor', x->>'opening_balance', x->>'accrued',
      x->>'adjustments', x->>'paid', x->>'closing_balance', x->>'balance'), ' ; ') from jsonb_array_elements(r->'rows') x) || ' | totals ' || (r->'totals')::text);

  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fm::text, true);
  begin
    execute 'set local role authenticated';
    r2 := public.report_doctor_dues(date '2026-11-01', date '2026-12-05', null, null);
    execute 'reset role';
    insert into dd_result values ('2 financial_manager: same rows', r2->'rows' = r->'rows', jsonb_array_length(r2->'rows') || ' rows');
  exception when others then execute 'reset role'; insert into dd_result values ('2 financial_manager: same rows', false, sqlerrm);
  end;

  begin
    execute 'set local role anon';
    r2 := public.report_doctor_dues(date '2026-11-01', date '2026-12-05', null, null);
    execute 'reset role';
    insert into dd_result values ('3 anon cannot execute', false, 'NOT refused');
  exception when insufficient_privilege then execute 'reset role'; insert into dd_result values ('3 anon cannot execute', true, sqlerrm);
  end;
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from dd_result order by step;
do $$ begin if exists (select 1 from dd_result where not ok) then raise exception 'report_doctor_dues live check failed'; end if; end $$;
rollback;
