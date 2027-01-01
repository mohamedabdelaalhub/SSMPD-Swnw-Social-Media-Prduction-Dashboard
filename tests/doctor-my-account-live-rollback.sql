-- Live dry-run of 20261221330000_doctor_my_account.sql («حسابي» — the doctor's own account). ONE transaction ending in ROLLBACK,
-- run as postgres; nothing is kept. Read-only calls; no patient name, phone or amount is printed — only counts, true/false and
-- whether two totals are equal. The rollback file is also run inside the same transaction and checked. Output: ONE table, FAILURES FIRST.
-- Calls run AS real accounts (set local role authenticated + jwt sub; docs/LIVE-TESTS.md plain-admin pick): two linked sono_doctor
-- accounts (A, B), a plain nursing account, and — only to read the existing report for the comparison — an active super_admin.
--   A1 before: no doctor_my_account                    A2 after: definer, args (p_from,p_to,p_branch) only, authenticated yes / anon no
--   A3 doctor A: answers for the last 90 work days     A4 doctor A: accrued / adjustments / paid / closing = report_doctor_dues (same period)
--   A5 doctor A: cases = his own 2120 fee lines only    A6 doctor B: his own numbers, not A's (same check)
--   A7 masked: no phone key, every patient = one word   A8 bad period refused (from > to, > 366 days)
--   A9 nursing (no doctor link): refused 42501          R1 rollback: function gone
begin;
savepoint dma_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, expected text, actual text, ok boolean);
insert into dry select 'A1 before: no doctor_my_account', 'absent', coalesce(to_regprocedure('public.doctor_my_account(date,date,uuid)')::text, 'absent'),
  to_regprocedure('public.doctor_my_account(date,date,uuid)') is null;
grant select, insert on dry to authenticated;
-- >>> BEGIN migration body (verbatim, without begin/commit) <<<
-- «حسابي» — a doctor sees his own account (owner 2026-12-21: «طبّق 1676 وابني حسابي»). Read-only.
-- public.doctor_my_account(p_from, p_to, p_branch) → his cases day by day (share after discount, per his contract as posted),
-- what was paid to him, what is left, and what is ready / waiting now.
--   * WHO: only the caller's own doctor keys, through public.report_my_doctor_keys() (clinic_people.people.admin_id → doctor_key).
--     No key → refused (42501). Nobody can pass another doctor's key: there is no key argument.
--   * WHAT a case shows: service, patient FIRST NAME + file no, price, quantity, discount %, his share, the case status.
--     No phone, no full name, no other doctor, no medical data.
--   * NUMBERS are the same as public.report_doctor_dues for the same period (reception 2120 lines on j.business_date, approved
--     clinic_finance.doctor_payouts on the Cairo date), summed once per doctor key; «المتبقي لي» = the closing balance at p_to the
--     same way the report computes it. «جاهز للصرف / بانتظار التحصيل / بانتظار التأمين» are as of NOW, from the payout helpers.
--   * Nothing existing changes: one new function; the helpers it reads are not granted to anyone.
-- Rollback: supabase/rollbacks/20261221330000_doctor_my_account.rollback.sql

do $$ begin
  if to_regprocedure('public.report_my_doctor_keys()') is null then raise exception 'report_my_doctor_keys مش موجودة'; end if;
  if to_regprocedure('public.report_workspaces(uuid)') is null or to_regprocedure('public.report_doctor_dues(date,date,uuid,uuid)') is null then
    raise exception 'طبّق مركز التقارير الأول'; end if;
  if to_regprocedure('clinic_finance.rx_dues(text,uuid[])') is null or to_regprocedure('clinic_finance.doctor_balance(text,uuid[])') is null
     or to_regprocedure('clinic_finance.doctor_payable_now(text,uuid[])') is null or to_regprocedure('clinic_finance.doctor_held_fees_before_rx(text,uuid[])') is null then
    raise exception 'طبّق رصيد الطبيب لكل فرع (20261210140000) الأول'; end if;
  if not exists (select 1 from pg_attribute where attrelid = 'clinic_reception.journal'::regclass and attname = 'business_date' and not attisdropped) then
    raise exception 'طبّق يوم العمل (20261214240000) الأول'; end if;
  if to_regprocedure('public.doctor_my_account(date,date,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function public.doctor_my_account(p_from date default null, p_to date default null, p_branch uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare
  keys text[]; t date := clinic_reception.business_day(now()); f date; tt date; brs uuid[]; v jsonb; nm text;
begin
  if public.my_admin_id() is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  keys := array(select distinct k from public.report_my_doctor_keys() k where nullif(btrim(k), '') is not null);
  if coalesce(cardinality(keys), 0) = 0 then
    raise exception 'هذه الشاشة للطبيب المرتبط ملفه بحسابه فقط' using errcode = '42501'; end if;
  f := coalesce(p_from, date_trunc('month', t)::date);
  tt := coalesce(p_to, t);
  if f > tt or tt - f > 366 then raise exception 'راجع الفترة (حتى 366 يومًا)'; end if;
  brs := case when p_branch is null then null else array[p_branch] end;
  select p.full_name into nm from clinic_people.people p where p.admin_id = public.my_admin_id() limit 1;

  with mv as (
    select j.id entry_id, j.source, j.source_id, j.business_date as day, j.dimensions, l.credit, l.debit, j.created_at
      from clinic_reception.journal j
      join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
      join public.report_workspaces(p_branch) ws on ws.workspace_id = j.workspace_id
      join clinic_reception.providers pr on pr.id = nullif(j.dimensions->>'provider_id', '')::uuid and pr.workspace_id = j.workspace_id
     where pr.doctor_key = any(keys) and j.business_date between f and tt),
  rx as (select k, r.* from unnest(keys) k, clinic_finance.rx_dues(k, brs) r),
  cs as (
    select mv.entry_id, mv.day, mv.created_at, mv.source,
           coalesce(o.snapshot->>'name', s.name, mv.source) service,
           split_part(regexp_replace(btrim(coalesce(pt.name, '')), '\s+', ' ', 'g'), ' ', 1) first_name, pt.file_no,
           o.price, o.quantity, o.discount,
           case when o.id is not null then round(o.price * o.quantity * (1 - o.discount / 100), 2) end net,
           mv.credit - mv.debit share,
           exists (select 1 from clinic_reception.claims c where c.invoice_id = nullif(mv.dimensions->>'invoice_id', '')::uuid) insured,
           case when rx.invoice_id is null then 'recorded'
                when rx.left_fee <= 0 and rx.approved > 0 then 'paid'
                when rx.paid then 'ready'
                when rx.patient_open > 0 then 'waiting_patient'
                when rx.insurer_open > 0 then 'waiting_insurer'
                else 'ready' end status
      from mv
      left join clinic_reception.orders o on o.id = mv.source_id and mv.source in ('doctor_fee', 'referral_fee')
      left join clinic_reception.services s on s.id = o.service_id
      left join clinic_reception.visits vi on vi.id = o.visit_id
      left join clinic_reception.patients pt on pt.id = vi.patient_id
      left join lateral (select x.* from rx x where x.invoice_id = nullif(mv.dimensions->>'invoice_id', '')::uuid limit 1) rx on true
     where mv.source in ('doctor_fee', 'referral_fee') and mv.credit > 0),
  pay as (
    select (q.created_at at time zone 'Africa/Cairo')::date as day, q.gross amount, q.method, q.created_at
      from clinic_finance.doctor_payouts q
     where q.doctor_key = any(keys) and q.status = 'approved'
       and (q.created_at at time zone 'Africa/Cairo')::date between f and tt and (p_branch is null or q.branch_id = p_branch)
    union all
    select mv.day, mv.debit, 'desk', mv.created_at from mv where mv.source = 'doctor_payout' and mv.debit > 0),
  later as (
    select coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j
                       join clinic_reception.journal_lines l on l.entry_id = j.id and l.account in ('2120', '1194')
                       join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
                        and (p_branch is null or coalesce(w.branch_id, public.default_branch_id()) = p_branch)
                       join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id
                      where p.doctor_key = any(keys) and j.business_date > tt), 0) moved,
           coalesce((select sum(q.gross) from clinic_finance.doctor_payouts q
                      where q.doctor_key = any(keys) and q.status = 'approved' and (q.created_at at time zone 'Africa/Cairo')::date > tt
                        and (p_branch is null or q.branch_id = p_branch)), 0) paid_after),
  tot as (
    select coalesce((select sum(credit) from mv), 0) accrued,
           coalesce((select sum(debit) from mv where source <> 'doctor_payout'), 0) adjustments,
           coalesce((select sum(amount) from pay), 0) paid,
           (select count(*) from pay) pay_count,
           (select sum(clinic_finance.doctor_balance(k, brs)) from unnest(keys) k) balance_now)
  select jsonb_build_object(
    'doctor', coalesce(nm, ''),
    'from', f, 'to', tt, 'today', t, 'branch', p_branch,
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.branch_id, 'name', b.branch_name) order by b.branch_name)
                  from (select distinct ws.branch_id, ws.branch_name from public.report_workspaces(null) ws
                         where ws.branch_id is not null and exists (select 1 from clinic_reception.providers pr
                                where pr.workspace_id = ws.workspace_id and pr.doctor_key = any(keys))) b), '[]'::jsonb),
    'summary', jsonb_build_object(
       'cases', (select count(*) from cs),
       'top_services', coalesce((select jsonb_agg(jsonb_build_object('service', z.service, 'count', z.n) order by z.n desc, z.service)
                         from (select service, count(*) n from cs group by service order by count(*) desc, service limit 3) z), '[]'::jsonb),
       'accrued', tot.accrued, 'adjustments', tot.adjustments,
       'share', tot.accrued - tot.adjustments,
       'paid', tot.paid, 'pay_count', tot.pay_count,
       'closing_balance', round(tot.balance_now - later.moved + later.paid_after, 2),
       'opening_balance', round(tot.balance_now - later.moved + later.paid_after - (tot.accrued - tot.adjustments - tot.paid), 2),
       'ready_now', coalesce((select sum(clinic_finance.doctor_payable_now(k, brs)) from unnest(keys) k), 0),
       'waiting_patient', coalesce((select sum(greatest(left_fee, 0)) from rx where not paid and patient_open > 0), 0)
                        + coalesce((select sum(clinic_finance.doctor_held_fees_before_rx(k, brs)) from unnest(keys) k), 0),
       'waiting_insurer', coalesce((select sum(greatest(left_fee, 0)) from rx where not paid and patient_open <= 0 and insurer_open > 0), 0)),
    'days', coalesce((select jsonb_agg(jsonb_build_object('day', d.day, 'count', d.n, 'share', d.share, 'cases', d.cases) order by d.day desc)
               from (select cs.day, count(*) n, sum(cs.share) share,
                            jsonb_agg(jsonb_build_object('service', cs.service, 'patient', nullif(cs.first_name, ''), 'file_no', cs.file_no,
                              'price', cs.price, 'quantity', cs.quantity, 'discount', cs.discount, 'net', cs.net, 'share', cs.share,
                              'share_pct', case when cs.net > 0 then round(cs.share * 100 / cs.net) end,
                              'insured', cs.insured, 'status', cs.status, 'referral', cs.source = 'referral_fee')
                              order by cs.created_at, cs.entry_id) cases
                       from cs group by cs.day) d), '[]'::jsonb),
    'payouts', coalesce((select jsonb_agg(jsonb_build_object('day', p.day, 'amount', p.amount, 'method', p.method) order by p.created_at desc)
                  from pay p), '[]'::jsonb))
    into v
    from tot, later;
  return v;
end $$;
revoke all on function public.doctor_my_account(date, date, uuid) from public, anon;
grant execute on function public.doctor_my_account(date, date, uuid) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- >>> END migration body <<<
do $t$
declare
  v jsonb; rep jsonb; err text; st text; t date := clinic_reception.business_day(now()); f date := clinic_reception.business_day(now()) - 90;
  a_admin uuid; a_uid uuid; b_admin uuid; b_uid uuid; n_uid uuid; s_uid uuid; who text; k text[]; uid uuid;
  exp_acc numeric; exp_adj numeric; c_acc numeric; c_adj numeric; c_close numeric; exp_paid numeric; exp_close numeric; exp_cases bigint; fin numeric; nrow int; kk text;
begin
  insert into dry select 'A2 definer + args + grants', 'definer=true args={p_from,p_to,p_branch} auth=true anon=false',
    'definer=' || p.prosecdef || ' args=' || p.proargnames::text || ' auth=' || has_function_privilege('authenticated', p.oid, 'execute')
      || ' anon=' || has_function_privilege('anon', p.oid, 'execute'),
    p.prosecdef and p.proargnames = array['p_from','p_to','p_branch'] and has_function_privilege('authenticated', p.oid, 'execute')
      and not has_function_privilege('anon', p.oid, 'execute')
    from pg_proc p where p.oid = 'public.doctor_my_account(date,date,uuid)'::regprocedure;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'sono_doctor', signed in, linked, no privileged extra role — two of them
  for a_admin, a_uid in
    select xr_a.id, xr_a.user_id
      from public.admins xr_a join clinic_people.people xr_pe on xr_pe.admin_id = xr_a.id and nullif(btrim(xr_pe.doctor_key), '') is not null
     where xr_a.active and xr_a.role = 'sono_doctor' and xr_a.user_id is not null
       and not exists (select 1 from public.admin_extra_roles xr_e
                        where xr_e.admin_id = xr_a.id
                          and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     order by xr_a.created_at, xr_a.id limit 2 loop
    if b_admin is null and who is not null then b_admin := a_admin; b_uid := a_uid; end if;
    if who is null then who := a_uid::text; end if;
  end loop;
  a_uid := who::uuid; select id into a_admin from public.admins where user_id = a_uid;
  if a_admin is null then raise exception 'no plain linked sono_doctor account to test with'; end if;
  select xr_a.user_id into n_uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'nursing' and xr_a.user_id is not null
     and not exists (select 1 from clinic_people.people p where p.admin_id = xr_a.id and nullif(btrim(p.doctor_key), '') is not null)
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if n_uid is null then raise exception 'no plain nursing account to test with'; end if;
  select xr_a.user_id into s_uid from public.admins xr_a where xr_a.active and xr_a.role = 'super_admin' and xr_a.user_id is not null
   order by xr_a.created_at, xr_a.id limit 1;
  if s_uid is null then raise exception 'no super_admin account to read the report with'; end if;

  -- ---- the report, read as the super admin (the source of truth for the comparison)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', s_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', s_uid::text, true);
  execute 'set local role authenticated';
  rep := public.report_doctor_dues(f, t, null, null);
  execute 'reset role';

  foreach uid in array array_remove(array[a_uid, b_uid], null) loop
    select array_agg(distinct p.doctor_key) into k from clinic_people.people p join public.admins a on a.id = p.admin_id
     where a.user_id = uid and nullif(btrim(p.doctor_key), '') is not null;
    who := case when uid = a_uid then 'A' else 'B' end;
    -- expected numbers from the report, once per doctor key (each provider row of a key repeats the finance payouts and the balance)
    exp_acc := 0; exp_adj := 0; exp_paid := 0; exp_close := 0;
    foreach kk in array k loop
      select count(*), coalesce(sum((r->>'accrued')::numeric), 0), coalesce(sum((r->>'adjustments')::numeric), 0), coalesce(sum((r->>'paid')::numeric), 0),
             coalesce(max((r->>'closing_balance')::numeric), 0)
        into nrow, c_acc, c_adj, fin, c_close
        from jsonb_array_elements(coalesce(rep->'rows', '[]'::jsonb)) r where r->>'doctor_key' = kk;
      exp_acc := exp_acc + c_acc; exp_adj := exp_adj + c_adj;
      exp_paid := exp_paid + fin - greatest(nrow - 1, 0) * coalesce((select sum(q.gross) from clinic_finance.doctor_payouts q where q.doctor_key = kk
                     and q.status = 'approved' and (q.created_at at time zone 'Africa/Cairo')::date between f and t), 0);
      exp_close := exp_close + case when nrow = 0 then coalesce(clinic_finance.doctor_balance(kk, null), 0)
                       - coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account in ('2120','1194')
                                    join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
                                    join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id
                                   where p.doctor_key = kk and j.business_date > t), 0)
                       + coalesce((select sum(q.gross) from clinic_finance.doctor_payouts q where q.doctor_key = kk and q.status = 'approved'
                                    and (q.created_at at time zone 'Africa/Cairo')::date > t), 0) else c_close end;
    end loop;
    select count(*) into exp_cases from clinic_reception.journal j
      join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120' and l.credit > 0
      join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
      join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = j.workspace_id
     where p.doctor_key = any(k) and j.source in ('doctor_fee', 'referral_fee') and j.business_date between f and t;

    perform set_config('request.jwt.claims', jsonb_build_object('sub', uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', uid::text, true);
    begin
      execute 'set local role authenticated';
      v := public.doctor_my_account(f, t, null);
      execute 'reset role'; err := 'ok'; st := '';
    exception when others then execute 'reset role'; v := null; err := sqlerrm; st := sqlstate; end;
    if who = 'A' then
      insert into dry values ('A3 doctor A: answers (90 work days)', 'ok', err || case when st <> '' then ' [' || st || ']' else '' end, v is not null);
    end if;
    insert into dry values ('A4 doctor ' || who || ': numbers = report_doctor_dues', 'equal=true',
      'accrued=' || (coalesce((v->'summary'->>'accrued')::numeric, -1) = exp_acc) || ' adjustments=' || (coalesce((v->'summary'->>'adjustments')::numeric, -1) = exp_adj)
        || ' paid=' || (coalesce((v->'summary'->>'paid')::numeric, -1) = exp_paid) || ' closing=' || (coalesce((v->'summary'->>'closing_balance')::numeric, -1) = round(exp_close, 2)),
      coalesce((v->'summary'->>'accrued')::numeric, -1) = exp_acc and coalesce((v->'summary'->>'adjustments')::numeric, -1) = exp_adj
        and coalesce((v->'summary'->>'paid')::numeric, -1) = exp_paid and coalesce((v->'summary'->>'closing_balance')::numeric, -1) = round(exp_close, 2));
    insert into dry values ('A5 doctor ' || who || ': cases = own fee lines only', exp_cases::text, coalesce(v->'summary'->>'cases', 'null'),
      coalesce((v->'summary'->>'cases')::bigint, -1) = exp_cases
        and coalesce((select sum(jsonb_array_length(d->'cases')) from jsonb_array_elements(v->'days') d), 0) = exp_cases);
    if who = 'A' then
      insert into dry values ('A7 masked: no phone, patient = first name only', 'phone=false multiword=0',
        'phone=' || (strpos(coalesce(v::text, ''), 'phone') > 0) || ' multiword=' ||
          coalesce((select count(*) from jsonb_array_elements(v->'days') d, jsonb_array_elements(d->'cases') c where c->>'patient' ~ '\s'), 0),
        v is not null and strpos(v::text, 'phone') = 0
          and not exists (select 1 from jsonb_array_elements(v->'days') d, jsonb_array_elements(d->'cases') c where c->>'patient' ~ '\s'));
      begin
        execute 'set local role authenticated';
        perform public.doctor_my_account(t, t - 1, null);
        execute 'reset role'; err := 'answered';
      exception when others then execute 'reset role'; err := sqlerrm; end;
      begin
        execute 'set local role authenticated';
        perform public.doctor_my_account(t - 400, t, null);
        execute 'reset role'; err := err || ' | answered';
      exception when others then execute 'reset role'; err := err || ' | ' || sqlerrm; end;
      insert into dry values ('A8 bad period refused', 'راجع الفترة twice', err, err not like '%answered%' and err like '%راجع الفترة%|%راجع الفترة%');
    end if;
  end loop;
  if b_uid is null then insert into dry values ('A6 doctor B', 'second linked doctor', 'only one linked doctor on the server — B skipped', true); end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', n_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', n_uid::text, true);
  begin
    execute 'set local role authenticated';
    perform public.doctor_my_account(null, null, null);
    execute 'reset role'; err := 'answered'; st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('A9 nursing (no doctor link): refused', '42501', st || ' ' || err, st = '42501');
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
end $t$;
-- >>> BEGIN rollback body (verbatim, without begin/commit) <<<
-- Rollback of 20261221330000_doctor_my_account.sql: removes the one function it added. Nothing else changed.
drop function if exists public.doctor_my_account(date, date, uuid);
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- >>> END rollback body <<<
insert into dry select 'R1 rollback: function gone', 'absent', coalesce(to_regprocedure('public.doctor_my_account(date,date,uuid)')::text, 'absent'),
  to_regprocedure('public.doctor_my_account(date,date,uuid)') is null;
select step, expected, actual, case when ok then 'PASS' else 'FAIL' end result from dry order by ok, step;
rollback;
