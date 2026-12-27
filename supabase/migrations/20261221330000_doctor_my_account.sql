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
begin;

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

commit;
