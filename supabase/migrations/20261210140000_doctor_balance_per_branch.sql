-- Zamzam step 1 / PR 5 — a doctor's balance PER BRANCH (owner 2026-12-09, final: «حساب كل فرع لوحده»).
-- Each doctor has a separate balance in each branch; a branch's cash box pays only what the doctor earned in THAT branch; no payout
-- crosses branches. Today every row is Sono (Hadayek, the default branch), so Sono's numbers and flows stay exactly as they are.
--
-- Where an earning / a payment belongs:
--   * reception fees (clinic_reception.journal 2120 / 1194 lines) → the branch of their live workspace (workspaces.branch_id, else Sono);
--   * finance accruals / allocations → clinic_finance.invoices.branch_id; the 2120 opening balance → the default branch (Sono);
--   * a payout → NEW clinic_finance.doctor_payouts.branch_id: the paying shift's branch (shifts.branch_id); a payout with no shift
--     (bank / InstaPay) → payload 'branch_id' (must be one of the person's branches), else public.write_branch_id(). The 51 existing
--     payouts (all from Sono shifts) take the constant default Hadayek (metadata-only). clinic_finance.desk_payouts.branch_id copies it
--     and must equal the reception workspace's branch. A payout's branch never changes.
--
-- New (overloads with an explicit branch list; null = every branch = the 1-arg function, which is NOT changed):
--   legacy_doctor_balance / doctor_balance / desk_rx_fees / doctor_held_fees_before_rx / doctor_held_fees / desk_held / desk_payable /
--   doctor_payable_now / rx_dues / desk_overpaid_cases / doctor_debts (text, uuid[]); helpers ws_branch(ws), payout_branch(shift, hint),
--   doctor_view_branches() (what the signed-in person may read: null = all for owners / FM / cron, else my_branch_ids(), or the one
--   branch asked for through the new public 4-arg statement / detail / dues RPCs) and doctor_report_branches(p_branch).
-- Enforcement (one place for every payout path): trigger aa_payout_branch on doctor_payouts — at INSERT a pending / approved payout
--   must fit the doctor's balance IN ITS BRANCH minus that branch's other pending payouts; at approval the gross must fit the balance in
--   its branch. Every existing path already guarantees the same against the group balance, and with every row in Sono the group balance
--   IS the Sono balance, so nothing that works today is refused. The branch cap applies even under swnw.offboarding_bypass (owner
--   2026-12-10 «سونو وزمزم كيانين منفصلين تماما»: the final settlement too is per branch).
-- Patched (exact anchors with count checks; previous bodies saved for the rollback; each body is first checked against its live md5):
--   payout paths — doctor_payout_before_review (desk request: payable / cap / «one pending at a time» of the workspace's branch, the
--   cashier's shift must be in that branch; approve: payable of the payout's branch), desk_row (payable / held / pending / approved /
--   paid today of the workspace's branch) and public.clinic_reception_doctor_payout ('detail' limit: the workspace's branch),
--   doctor_command_before_fixed (accounting payout cap and review: the paying branch), float_doctor_pay (the drawer float belongs to the
--   default branch: another branch's payout is never paid from it);
--   reads — doctor_statement / doctor_statement_detail / doctor_dues_before_rx / doctor_dues_before_overpaid / doctor_dues /
--   doctor_accounts / public.clinic_finance_doctor_payable (the person's visible branches), public.report_doctor_dues(+_before_balances)
--   (p_branch, checked with can-see), public.clinic_reception_doctor_debts (the workspace's branch);
--   the final settlement — public.hr_offboarding_command 'load_defaults' writes one doctor-balance line PER BRANCH (no netting across
--   branches; the default branch's line keeps its exact label).
-- Not changed on purpose: payout_cash / workday_payout (already per shift), desk_held_cases / desk_not_today (display lists, group-wide).
-- Rollback: supabase/rollbacks/20261210140000_doctor_balance_per_branch.rollback.sql — live dry-run: tests/doctor-balance-per-branch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.doctor_branch_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.inventory_branches') is null or to_regprocedure('public.default_branch_id()') is null or to_regprocedure('public.write_branch_id()') is null
     or to_regprocedure('public.sees_all_branches()') is null or to_regprocedure('public.my_branch_ids()') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'shifts' and column_name = 'branch_id')
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'invoices' and column_name = 'branch_id')
     or exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'doctor_payouts' and column_name = 'branch_id')
  then raise exception 'مكونات الفروع مش موجودة أو عمود فرع الصرف موجود قبل كده'; end if;
  if public.default_branch_id() is distinct from '00000000-0000-4000-8000-000000000002'::uuid then raise exception 'الفرع الافتراضي مش حدائق الأهرام — راجع'; end if;
end $$;

-- the exact live bodies this file was built on (read 2026-12-10 through the mailbox)
do $$
declare r record; m text;
begin
  for r in select * from (values
    ('clinic_finance.legacy_doctor_balance(text)', '6cdbe1ea5155567e60d183a5324ebdda'), ('clinic_finance.doctor_balance(text)', 'af38b556951452b2b970b399d3fdffd4'),
    ('clinic_finance.desk_rx_fees(text)', 'dad8366b82345644ad2563d3796f30b2'), ('clinic_finance.doctor_held_fees_before_rx(text)', '5dd47987087efeba98a43a0c6a77373d'),
    ('clinic_finance.doctor_held_fees(text)', '7dd21a1942c10023bb9d1bafec154ed0'), ('clinic_finance.desk_held(text)', 'f21b0d2da426df26e74dfdf67ab842c0'),
    ('clinic_finance.desk_payable(text)', 'a7b0566d7eb8fc64fca3ae5bbb9fa8fb'), ('clinic_finance.doctor_payable_now(text)', '46e34d21fa81d6d48c86c1bb6bedfdb5'),
    ('clinic_finance.rx_dues(text)', 'd13251d91e71caa1a2cc67af94b4785e'), ('clinic_finance.desk_overpaid_cases(text)', '48d1fec8057c1848889429c2f1e2d3be'),
    ('clinic_finance.doctor_debts(text)', 'd435b4c5ee6985d293b7931645c5c023'),
    ('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)', 'f31727919f9ee3f5aedd5990bb95f795'),
    ('clinic_finance.desk_row(clinic_reception.providers,date)', '5a9427390db165bf7b9bbefc1bb3782d'),
    ('public.clinic_reception_doctor_payout(text,jsonb,uuid)', 'a7ea1e3f2e6f3baa90cfcca5df645bc8'),
    ('clinic_finance.doctor_command_before_fixed(text,jsonb,uuid)', '94205ffe4cdffb0db27c1c215906ff23'),
    ('clinic_finance.float_doctor_pay(uuid)', '0ff8441471c134d6d9ca4363725a16af'),
    ('clinic_finance.doctor_statement(text,date,date)', 'a10141842e9f9c2b41ca370b4f9f265a'),
    ('clinic_finance.doctor_statement_detail(text,date,date)', '36107c1396eb46be84ed5d0e24195474'),
    ('clinic_finance.doctor_dues_before_rx(text,date,date)', '4623ac7a338550387105253ae6295877'),
    ('clinic_finance.doctor_dues_before_overpaid(text,date,date)', '5e799b21d5b04ed7011abbb7e8d46a63'),
    ('clinic_finance.doctor_dues(text,date,date)', 'bfc53ffdc73867ea50d9261a78312ff2'),
    ('clinic_finance.doctor_accounts()', '9a5b8f3a136aa6cbe08d836e9d02859c'),
    ('public.clinic_finance_doctor_payable(text)', '39e4b78f23a8dfda8ab95e478bd24a10'),
    ('public.report_doctor_dues_before_balances(date,date,uuid,uuid)', 'c3feb165da9a34fa4b8de703a23122c8'),
    ('public.report_doctor_dues(date,date,uuid,uuid)', '59433d187cce2ee6b3fe2742a8cdf3db'),
    ('public.clinic_reception_doctor_debts(uuid,uuid)', 'acceb8be39d038adad0d066a8c4c6ac2'),
    ('public.clinic_finance_doctor_statement(text,date,date)', '48c2aeef5b1a0c39d536d9cc958316fd'),
    ('public.clinic_finance_doctor_statement_detail(text,date,date)', '5fc3d805e5549625f86b19ae2f8dba5e'),
    ('public.clinic_finance_doctor_dues(text,date,date)', '958b3d621b9b6ea24de10efad3e96411'),
    ('public.hr_offboarding_command(text,jsonb)', 'dd64f9a976bc9d201757cd5b7103b99a')) v(f, m5) loop
    if to_regprocedure(r.f) is null then raise exception 'الدالة % مش موجودة', r.f; end if;
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(r.f);
    if m is distinct from r.m5 then raise exception 'الدالة % اتغيرت عن النسخة اللي اتبنى عليها الملف ده — راجع قبل التطبيق', r.f; end if;
  end loop;
  if to_regprocedure('clinic_finance.doctor_balance(text,uuid[])') is not null then raise exception 'دوال رصيد الفرع موجودة قبل كده'; end if;
end $$;

create table clinic_finance.doctor_branch_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.doctor_branch_saved_defs enable row level security;
revoke all on clinic_finance.doctor_branch_saved_defs from public, anon, authenticated;
insert into clinic_finance.doctor_branch_saved_defs(name, def)
  select v.f, pg_get_functiondef(v.f::regprocedure) from (values
    ('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)'), ('clinic_finance.desk_row(clinic_reception.providers,date)'),
    ('public.clinic_reception_doctor_payout(text,jsonb,uuid)'), ('clinic_finance.doctor_command_before_fixed(text,jsonb,uuid)'),
    ('clinic_finance.float_doctor_pay(uuid)'), ('clinic_finance.doctor_statement(text,date,date)'), ('clinic_finance.doctor_statement_detail(text,date,date)'),
    ('clinic_finance.doctor_dues_before_rx(text,date,date)'), ('clinic_finance.doctor_dues_before_overpaid(text,date,date)'), ('clinic_finance.doctor_dues(text,date,date)'),
    ('clinic_finance.doctor_accounts()'), ('public.clinic_finance_doctor_payable(text)'), ('public.report_doctor_dues_before_balances(date,date,uuid,uuid)'),
    ('public.report_doctor_dues(date,date,uuid,uuid)'), ('public.clinic_reception_doctor_debts(uuid,uuid)'), ('public.hr_offboarding_command(text,jsonb)')) v(f);

-- 1) the payout's branch (metadata-only backfill: every existing payout was paid from a Sono shift)
alter table clinic_finance.doctor_payouts add column branch_id uuid not null default '00000000-0000-4000-8000-000000000002'::uuid references public.inventory_branches(id);
alter table clinic_finance.desk_payouts add column branch_id uuid not null default '00000000-0000-4000-8000-000000000002'::uuid references public.inventory_branches(id);
create index doctor_payouts_branch on clinic_finance.doctor_payouts (doctor_key, branch_id, status);

-- 2) helpers
create function clinic_finance.ws_branch(p_ws uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select w.branch_id from clinic_reception.workspaces w where w.id = p_ws), public.default_branch_id()) $$;

-- the paying branch: the shift's branch; without a shift (bank / InstaPay) the branch named in the payload (one of the person's
-- branches), else the person's branch (write_branch_id), else the default branch
create function clinic_finance.payout_branch(p_shift uuid, p_hint uuid) returns uuid
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare b uuid;
begin
  if p_shift is not null then select s.branch_id into b from clinic_finance.shifts s where s.id = p_shift; end if;
  if b is null and p_hint is not null then
    if public.my_admin_id() is not null and not public.sees_all_branches() and not coalesce(p_hint = any(public.my_branch_ids()), false) then
      raise exception 'الفرع ده مش من فروعك' using errcode = '42501'; end if;
    b := p_hint;
  end if;
  return coalesce(b, public.write_branch_id(), public.default_branch_id());
end $$;

-- what the signed-in person reads: one branch asked for (the 4-arg RPCs set ssmpd.doctor_branch), else every branch for owners / FM /
-- cron (null), else the person's branches
create function clinic_finance.doctor_view_branches() returns uuid[]
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare b uuid := nullif(current_setting('ssmpd.doctor_branch', true), '')::uuid;
begin
  if b is not null then
    if public.my_admin_id() is not null and not public.sees_all_branches() and not coalesce(b = any(public.my_branch_ids()), false) then
      raise exception 'الفرع ده مش من فروعك' using errcode = '42501'; end if;
    return array[b];
  end if;
  if public.my_admin_id() is null or public.sees_all_branches() then return null; end if;
  return public.my_branch_ids();
end $$;

create function clinic_finance.doctor_report_branches(p_branch uuid) returns uuid[]
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if p_branch is null then return clinic_finance.doctor_view_branches(); end if;
  if public.my_admin_id() is not null and not public.sees_all_branches() and not coalesce(p_branch = any(public.my_branch_ids()), false) then
    raise exception 'الفرع ده مش من فروعك' using errcode = '42501'; end if;
  return array[p_branch];
end $$;

-- 3) per-branch balances (p_branches null = every branch, exactly the 1-arg result)
create function clinic_finance.legacy_doctor_balance(p_key text, p_branches uuid[]) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select sum(a.delta) from clinic_finance.doctor_accruals a where a.doctor_key = p_key
                     and (p_branches is null or exists (select 1 from clinic_finance.invoices bi where bi.id = a.invoice_id and bi.branch_id = any(p_branches)))), 0)
       - coalesce((select sum(q.gross) from clinic_finance.doctor_payouts q where q.doctor_key = p_key and q.status = 'approved'
                     and (p_branches is null or q.branch_id = any(p_branches))), 0)
       + coalesce((select sum(o.credit - o.debit) from clinic_finance.opening_details o where o.account = '2120' and o.subject = p_key
                     and (p_branches is null or public.default_branch_id() = any(p_branches))), 0) $$;

create function clinic_finance.doctor_balance(p_key text, p_branches uuid[]) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.legacy_doctor_balance(p_key, p_branches) + coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j
           join clinic_reception.journal_lines l on l.entry_id = j.id join clinic_reception.workspaces w on w.id = j.workspace_id
           join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id
          where w.mode = 'live' and p.doctor_key = p_key and l.account in ('2120', '1194')
            and (p_branches is null or coalesce(w.branch_id, public.default_branch_id()) = any(p_branches))), 0) $$;

create function clinic_finance.desk_rx_fees(p_doctor text, p_branches uuid[])
returns table(invoice_id uuid, reference text, description text, amount numeric, fee numeric, created_at timestamptz, paid boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  select i.id, 'RX-' || i.invoice_no, i.description, i.amount, f.fee, i.created_at,
         clinic_reception.due(i.id) <= 0 and not exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id and c.paid + c.contractual < c.amount)
  from (select nullif(j.dimensions->>'invoice_id', '')::uuid inv, sum(l.credit - l.debit) fee
          from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
          join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
           and (p_branches is null or coalesce(w.branch_id, public.default_branch_id()) = any(p_branches))
          join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id and p.doctor_key = p_doctor
         where nullif(j.dimensions->>'invoice_id', '') is not null
         group by 1 having sum(l.credit - l.debit) > 0) f
  join clinic_reception.invoices i on i.id = f.inv and i.finance_invoice_id is null $$;

create function clinic_finance.doctor_held_fees_before_rx(p_key text, p_branches uuid[]) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select sum(a.earned) from clinic_finance.doctor_allocations a where a.doctor_key = p_key and a.earned > 0 and not clinic_finance.invoice_fully_paid(a.invoice_id)
                     and (p_branches is null or exists (select 1 from clinic_finance.invoices bi where bi.id = a.invoice_id and bi.branch_id = any(p_branches)))), 0)
       + coalesce((select sum(x.earned) from clinic_finance.doctor_extra_allocations x where x.doctor_key = p_key and x.earned > 0 and not clinic_finance.invoice_fully_paid(x.invoice_id)
                     and (p_branches is null or exists (select 1 from clinic_finance.invoices bi where bi.id = x.invoice_id and bi.branch_id = any(p_branches)))), 0) $$;

create function clinic_finance.doctor_held_fees(p_key text, p_branches uuid[]) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.doctor_held_fees_before_rx(p_key, p_branches)
       + coalesce((select sum(r.fee) from clinic_finance.desk_rx_fees(p_key, p_branches) r where not r.paid), 0) $$;

create function clinic_finance.desk_held(p_doctor text, p_branches uuid[]) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select sum(f.fee) from (select a.invoice_id, sum(a.delta) fee from clinic_finance.doctor_accruals a where a.doctor_key = p_doctor group by a.invoice_id having sum(a.delta) > 0) f
    join clinic_finance.invoices i on i.id = f.invoice_id and not i.voided where not clinic_finance.invoice_fully_paid(i.id) and (p_branches is null or i.branch_id = any(p_branches))), 0)
  + coalesce((select sum(r.fee) from clinic_finance.desk_rx_fees(p_doctor, p_branches) r where not r.paid), 0) $$;

create function clinic_finance.desk_payable(p_doctor text, p_branches uuid[])
returns table(invoice_id uuid, reference text, description text, amount numeric, fee numeric, created_at timestamptz, src text)
language sql stable security definer set search_path = pg_catalog, public as $$
  with fin as (
    select i.id, i.reference, i.description, i.amount, f.fee, i.created_at
    from (select a.invoice_id, sum(a.delta) fee from clinic_finance.doctor_accruals a where a.doctor_key = p_doctor group by a.invoice_id having sum(a.delta) > 0) f
    join clinic_finance.invoices i on i.id = f.invoice_id and not i.voided
    where clinic_finance.invoice_fully_paid(i.id) and (p_branches is null or i.branch_id = any(p_branches))
      and not exists (select 1 from clinic_reception.invoices ri join clinic_reception.visits rv on rv.id = ri.visit_id where ri.finance_invoice_id = i.id and rv.status <> 'completed')
      and not exists (select 1 from clinic_finance.doctor_payout_invoices k join clinic_finance.doctor_payouts q on q.id = k.payout_id
                      where k.doctor_key = p_doctor and k.invoice_id = i.id and q.status in ('pending','approved'))),
  rx as (
    select r.invoice_id, r.reference, r.description, r.amount, r.created_at,
           r.fee - coalesce((select sum(k.fee) from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts q on q.id = k.payout_id
                             where k.doctor_key = p_doctor and k.rx_invoice_id = r.invoice_id and q.status in ('pending','approved')), 0) fee
    from clinic_finance.desk_rx_fees(p_doctor, p_branches) r where r.paid),
  -- fees already paid through the accounting payout screen consume the newest reception lines first (inside this branch)
  cap as (select greatest(0, clinic_finance.doctor_balance(p_doctor, p_branches) - clinic_finance.desk_held(p_doctor, p_branches) - coalesce((select sum(fee) from fin), 0)) c),
  rxo as (select rx.*, sum(rx.fee) over (order by rx.created_at desc, rx.invoice_id) cum from rx where rx.fee > 0)
  select id, reference, description, amount, fee, created_at, 'finance' from fin
  union all
  select rxo.invoice_id, rxo.reference, rxo.description, rxo.amount, least(rxo.fee, cap.c - (rxo.cum - rxo.fee)), rxo.created_at, 'reception'
  from rxo, cap where cap.c - (rxo.cum - rxo.fee) > 0 $$;

create function clinic_finance.doctor_payable_now(p_key text, p_branches uuid[]) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, clinic_finance.doctor_balance(p_key, p_branches) - clinic_finance.doctor_held_fees(p_key, p_branches)) $$;

create function clinic_finance.rx_dues(p_doctor text, p_branches uuid[])
returns table(invoice_id uuid, reference text, created_at timestamptz, fee numeric, left_fee numeric, paid boolean, pending boolean, approved numeric,
              patient_open numeric, insurer_open numeric, insurer text, patient_ref text, service text)
language sql stable security definer set search_path = pg_catalog, public as $$
  select r.invoice_id, r.reference, r.created_at, r.fee,
         r.fee - coalesce(lk.pending_fee, 0) - coalesce(lk.approved_fee, 0),
         r.paid, coalesce(lk.pending_fee, 0) > 0, coalesce(lk.approved_fee, 0),
         greatest(0, clinic_reception.due(r.invoice_id)),
         coalesce((select sum(c.amount - c.paid - c.contractual) from clinic_reception.claims c where c.invoice_id = r.invoice_id and c.paid + c.contractual < c.amount), 0),
         (select e.name from clinic_reception.claims c join clinic_reception.entities e on e.id = c.entity_id where c.invoice_id = r.invoice_id limit 1),
         (select pt.name || coalesce(' — ' || pt.file_no, '') from clinic_reception.invoices i join clinic_reception.patients pt on pt.id = i.patient_id where i.id = r.invoice_id),
         coalesce((select o.snapshot->>'name' from clinic_reception.invoices i join clinic_reception.orders o on o.id = i.order_id where i.id = r.invoice_id), r.description)
  from clinic_finance.desk_rx_fees(p_doctor, p_branches) r
  left join lateral (select sum(k.fee) filter (where q.status = 'pending') pending_fee, sum(k.fee) filter (where q.status = 'approved') approved_fee
                       from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts q on q.id = k.payout_id
                      where k.doctor_key = p_doctor and k.rx_invoice_id = r.invoice_id) lk on true $$;

create function clinic_finance.desk_overpaid_cases(p_doctor text, p_branches uuid[]) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('invoice_id', x.inv, 'reference', 'RX-' || i.invoice_no, 'created_at', i.created_at,
           'case', (select pt.name || coalesce(' — ' || pt.file_no, '') from clinic_reception.patients pt where pt.id = i.patient_id),
           'service', coalesce((select o.snapshot->>'name' from clinic_reception.orders o where o.id = i.order_id), i.description),
           'paid', x.paid, 'fee_now', greatest(x.fee_now, 0), 'overpaid', x.paid - greatest(x.fee_now, 0), 'voided_at', v.at,
           'paid_at', x.paid_at, 'reason', v.reason) order by v.at nulls last, i.created_at), '[]'::jsonb)
  from (select k.rx_invoice_id inv, sum(k.fee) paid, max(q.created_at) paid_at,
               coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                           join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
                            and (p_branches is null or coalesce(w.branch_id, public.default_branch_id()) = any(p_branches))
                           join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id and p.doctor_key = p_doctor
                          where j.dimensions->>'invoice_id' = k.rx_invoice_id::text), 0) fee_now
          from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts q on q.id = k.payout_id and q.status = 'approved'
           and (p_branches is null or q.branch_id = any(p_branches))
         where k.doctor_key = p_doctor group by k.rx_invoice_id) x
  join clinic_reception.invoices i on i.id = x.inv
  left join lateral (select j.created_at at, (select r.reason from clinic_reception.requests r where r.id::text = j.dimensions->>'request_id') reason
                       from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120' and l.debit > 0
                      where j.dimensions->>'invoice_id' = x.inv::text order by j.created_at desc limit 1) v on true
  where x.paid - greatest(x.fee_now, 0) > 0 $$;

-- exact anchor replace with a count check
create function pg_temp.dbpb_sub(d text, a text, b text, n int, what text) returns text language plpgsql as $f$
declare c int := (length(d) - length(replace(d, a, ''))) / length(a);
begin
  if c <> n then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل %) — راجع', what, c, n; end if;
  return replace(d, a, b);
end $f$;

-- doctor_debts(text, uuid[]): the live body with the branch filters (the 1-arg stays as it is)
do $$
declare d text := pg_get_functiondef('clinic_finance.doctor_debts(text)'::regprocedure); w text := 'doctor_debts';
  wb text := ' and (p_branches is null or coalesce(w.branch_id, public.default_branch_id()) = any(p_branches))';
begin
  d := pg_temp.dbpb_sub(d, 'clinic_finance.doctor_debts(p_doctor text)', 'clinic_finance.doctor_debts(p_doctor text, p_branches uuid[])', 1, w);
  d := pg_temp.dbpb_sub(d, 'join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = ''live''',
                           'join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = ''live''' || wb, 2, w);
  d := pg_temp.dbpb_sub(d, 'join clinic_reception.workspaces w on w.id = q.workspace_id and w.mode = ''live''',
                           'join clinic_reception.workspaces w on w.id = q.workspace_id and w.mode = ''live''' || wb, 1, w);
  d := pg_temp.dbpb_sub(d, 'where k.rx_invoice_id = i.id and k.doctor_key = p_doctor and dp.status = ''approved'') po',
                           'where k.rx_invoice_id = i.id and k.doctor_key = p_doctor and dp.status = ''approved'' and (p_branches is null or dp.branch_id = any(p_branches))) po', 1, w);
  d := pg_temp.dbpb_sub(d, 'v_owed := greatest(0, -clinic_finance.doctor_balance(p_doctor));', 'v_owed := greatest(0, -clinic_finance.doctor_balance(p_doctor, p_branches));', 1, w);
  execute d;
end $$;

-- internal like their 1-arg twins (owner postgres only)
revoke all on function clinic_finance.ws_branch(uuid), clinic_finance.payout_branch(uuid, uuid), clinic_finance.doctor_view_branches(),
  clinic_finance.doctor_report_branches(uuid), clinic_finance.legacy_doctor_balance(text, uuid[]), clinic_finance.doctor_balance(text, uuid[]),
  clinic_finance.desk_rx_fees(text, uuid[]), clinic_finance.doctor_held_fees_before_rx(text, uuid[]), clinic_finance.doctor_held_fees(text, uuid[]),
  clinic_finance.desk_held(text, uuid[]), clinic_finance.desk_payable(text, uuid[]), clinic_finance.doctor_payable_now(text, uuid[]),
  clinic_finance.rx_dues(text, uuid[]), clinic_finance.desk_overpaid_cases(text, uuid[]), clinic_finance.doctor_debts(text, uuid[])
  from public, anon, authenticated, service_role;

-- 4) one guard for every payout path
create function clinic_finance.payout_branch_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare b uuid; hint uuid; avail numeric;
begin
  if tg_op = 'UPDATE' then
    if new.branch_id is distinct from old.branch_id then raise exception 'فرع الصرف ثابت ولا يتغير'; end if;
    if tg_table_name = 'doctor_payouts' and new.status = 'approved' and old.status is distinct from 'approved' then
      avail := clinic_finance.doctor_balance(new.doctor_key, array[new.branch_id]);
      if new.gross > avail then
        raise exception 'رصيد الطبيب في الفرع ده (%) أقل من مبلغ الصرف (%) — كل فرع بيصرف بس اللي الطبيب اشتغله فيه', greatest(0, avail), new.gross; end if;
    end if;
    return new;
  end if;
  if tg_table_name = 'desk_payouts' then
    select q.branch_id into b from clinic_finance.doctor_payouts q where q.id = new.payout_id;
    if b is null then raise exception 'طلب الصرف مش موجود'; end if;
    if clinic_finance.ws_branch(new.workspace_id) is distinct from b then
      raise exception 'وردية الخزينة تخص فرع تاني غير فرع الاستقبال ده — كل فرع بيصرف من خزنته'; end if;
    new.branch_id := b;
    return new;
  end if;
  if new.shift_id is null then
    begin hint := nullif(new.payload->>'branch_id', '')::uuid; exception when others then raise exception 'الفرع غير صالح'; end;
  end if;
  new.branch_id := clinic_finance.payout_branch(new.shift_id, hint);
  if new.status in ('pending', 'approved') then
    avail := clinic_finance.doctor_balance(new.doctor_key, array[new.branch_id])
           - coalesce((select sum(q.gross) from clinic_finance.doctor_payouts q
                        where q.doctor_key = new.doctor_key and q.status = 'pending' and q.branch_id = new.branch_id and q.id <> new.id), 0);
    if new.gross > avail then
      raise exception 'رصيد الطبيب في الفرع ده (%) أقل من مبلغ الصرف (%) — كل فرع بيصرف بس اللي الطبيب اشتغله فيه', greatest(0, avail), new.gross; end if;
  end if;
  return new;
end $$;
revoke all on function clinic_finance.payout_branch_guard() from public, anon, authenticated, service_role;
create trigger aa_payout_branch before insert or update on clinic_finance.doctor_payouts for each row execute function clinic_finance.payout_branch_guard();
create trigger aa_desk_payout_branch before insert or update on clinic_finance.desk_payouts for each row execute function clinic_finance.payout_branch_guard();

-- 5) payout paths take the paying branch
do $$
declare d text; w text;
  wsb text := 'array[clinic_finance.ws_branch(p.workspace_id)]';
  pwb text := 'array[clinic_finance.ws_branch(nullif(p_payload->>''workspace_id'', '''')::uuid)]';
begin
  w := 'doctor_payout_before_review'; d := pg_get_functiondef('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.desk_payable(p.doctor_key) x', 'clinic_finance.desk_payable(p.doctor_key, ' || wsb || ') x', 4, w);
  d := pg_temp.dbpb_sub(d, 'if gross > clinic_finance.doctor_payable_now(p.doctor_key) then', 'if gross > clinic_finance.doctor_payable_now(p.doctor_key, ' || wsb || ') then', 1, w);
  d := pg_temp.dbpb_sub(d, 'if fin_shift is null then raise exception ''افتح وردية الخزينة الأول علشان تصرف من الكاش''; end if;',
    'if fin_shift is null then raise exception ''افتح وردية الخزينة الأول علشان تصرف من الكاش''; end if;' || E'\n'
    || '    if (select fs.branch_id from clinic_finance.shifts fs where fs.id = fin_shift) is distinct from clinic_finance.ws_branch(ws) then raise exception ''وردية الخزينة بتاعتك تخص فرع تاني غير فرع الاستقبال ده — كل فرع بيصرف من خزنته''; end if;', 1, w);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.doctor_payable_now(q.doctor_key)', 'clinic_finance.doctor_payable_now(q.doctor_key, array[q.branch_id])', 2, w);
  d := pg_temp.dbpb_sub(d, 'if exists (select 1 from clinic_finance.doctor_payouts where doctor_key = p.doctor_key and status = ''pending'') then',
    'if exists (select 1 from clinic_finance.doctor_payouts where doctor_key = p.doctor_key and status = ''pending'' and branch_id = clinic_finance.ws_branch(ws)) then', 1, w);
  execute d;

  w := 'desk_row'; d := pg_get_functiondef('clinic_finance.desk_row(clinic_reception.providers,date)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.desk_payable(p.doctor_key) x', 'clinic_finance.desk_payable(p.doctor_key, ' || wsb || ') x', 1, w);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.desk_held(p.doctor_key)', 'clinic_finance.desk_held(p.doctor_key, ' || wsb || ')', 1, w);
  d := pg_temp.dbpb_sub(d, 'where q.doctor_key = p.doctor_key and q.status = ''pending''', 'where q.doctor_key = p.doctor_key and q.status = ''pending'' and q.branch_id = clinic_finance.ws_branch(p.workspace_id)', 1, w);
  d := pg_temp.dbpb_sub(d, 'where q.doctor_key = p.doctor_key and q.status = ''approved''', 'where q.doctor_key = p.doctor_key and q.status = ''approved'' and q.branch_id = clinic_finance.ws_branch(p.workspace_id)', 2, w);
  execute d;

  w := 'clinic_reception_doctor_payout'; d := pg_get_functiondef('public.clinic_reception_doctor_payout(text,jsonb,uuid)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.doctor_balance(k)', 'clinic_finance.doctor_balance(k, ' || pwb || ')', 2, w);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.desk_held(k)', 'clinic_finance.desk_held(k, ' || pwb || ')', 2, w);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.desk_payable(k)', 'clinic_finance.desk_payable(k, ' || pwb || ')', 1, w);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.desk_overpaid_cases(k)', 'clinic_finance.desk_overpaid_cases(k, ' || pwb || ')', 1, w);
  execute d;

  w := 'doctor_command_before_fixed'; d := pg_get_functiondef('clinic_finance.doctor_command_before_fixed(text,jsonb,uuid)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'approve boolean;', 'approve boolean; pb uuid[];', 1, w);
  d := pg_temp.dbpb_sub(d, 'bal := clinic_finance.doctor_balance(p_payload->>''doctor_key''); held := clinic_finance.doctor_held_fees(p_payload->>''doctor_key''); pay := greatest(0, bal - held);',
    'pb := array[clinic_finance.payout_branch(case when p_payload->>''method'' = ''cash'' then nullif(p_payload->>''shift_id'', '''')::uuid end, nullif(p_payload->>''branch_id'', '''')::uuid)];' || E'\n'
    || '    bal := clinic_finance.doctor_balance(p_payload->>''doctor_key'', pb); held := clinic_finance.doctor_held_fees(p_payload->>''doctor_key'', pb); pay := greatest(0, bal - held);', 1, w);
  d := pg_temp.dbpb_sub(d, 'where q.doctor_key = p_payload->>''doctor_key'' and q.status = ''pending''), 0);',
    'where q.doctor_key = p_payload->>''doctor_key'' and q.status = ''pending'' and q.branch_id = any(pb)), 0);', 1, w);
  d := pg_temp.dbpb_sub(d, 'pay := clinic_finance.doctor_payable_now(r.doctor_key);', 'pay := clinic_finance.doctor_payable_now(r.doctor_key, array[r.branch_id]);', 1, w);
  execute d;

  w := 'float_doctor_pay'; d := pg_get_functiondef('clinic_finance.float_doctor_pay(uuid)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'then raise exception ''طلب الصرف مش موجود''; end if;',
    'then raise exception ''طلب الصرف مش موجود''; end if;' || E'\n'
    || '  if q.branch_id is distinct from public.default_branch_id() then raise exception ''عهدة الدرج تخص الفرع الرئيسي؛ صرف فرع تاني يكون من كاش وردية نفس الفرع''; end if;', 1, w);
  execute d;
end $$;

-- 6) reads: the person's visible branches (or the one asked for / the report's branch / the desk's workspace)
do $$
declare d text; w text;
  vb text := 'clinic_finance.doctor_view_branches()';
  rb text := 'clinic_finance.doctor_report_branches(p_branch)';
  inv_in text := 'exists (select 1 from clinic_finance.invoices bi where bi.id = a.invoice_id and bi.branch_id = any(v_br))';
begin
  w := 'doctor_statement'; d := pg_get_functiondef('clinic_finance.doctor_statement(text,date,date)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'declare v_name text;', 'declare v_br uuid[] := clinic_finance.doctor_view_branches(); v_name text;', 1, w);
  d := pg_temp.dbpb_sub(d, 'with acc as (select invoice_id, sum(delta) fee from clinic_finance.doctor_accruals where doctor_key = p_doctor group by invoice_id),',
    'with acc as (select a.invoice_id, sum(a.delta) fee from clinic_finance.doctor_accruals a where a.doctor_key = p_doctor and (v_br is null or ' || inv_in || ') group by a.invoice_id),', 1, w);
  d := pg_temp.dbpb_sub(d, 'coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key = p_doctor and status = ''approved''), 0)',
    'coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key = p_doctor and status = ''approved'' and (v_br is null or branch_id = any(v_br))), 0)', 2, w);
  d := pg_temp.dbpb_sub(d, '(select coalesce(sum(delta), 0) from clinic_finance.doctor_accruals where doctor_key = p_doctor)',
    '(select coalesce(sum(a.delta), 0) from clinic_finance.doctor_accruals a where a.doctor_key = p_doctor and (v_br is null or ' || inv_in || '))', 1, w);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.doctor_balance(p_doctor)', 'clinic_finance.doctor_balance(p_doctor, v_br)', 3, w);
  execute d;

  w := 'doctor_statement_detail'; d := pg_get_functiondef('clinic_finance.doctor_statement_detail(text,date,date)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = ''live''',
    'join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = ''live'' and (' || vb || ' is null or coalesce(w.branch_id, public.default_branch_id()) = any(' || vb || '))', 1, w);
  execute d;

  w := 'doctor_dues_before_rx'; d := pg_get_functiondef('clinic_finance.doctor_dues_before_rx(text,date,date)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'v_pending := coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key = p_doctor and status = ''pending''), 0);',
    'v_pending := coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key = p_doctor and status = ''pending'' and (' || vb || ' is null or branch_id = any(' || vb || '))), 0);', 1, w);
  d := pg_temp.dbpb_sub(d, 'v_now := clinic_finance.doctor_payable_now(p_doctor);', 'v_now := clinic_finance.doctor_payable_now(p_doctor, ' || vb || ');', 1, w);
  execute d;

  w := 'doctor_dues_before_overpaid'; d := pg_get_functiondef('clinic_finance.doctor_dues_before_overpaid(text,date,date)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'from clinic_finance.rx_dues(p_doctor) q', 'from clinic_finance.rx_dues(p_doctor, ' || vb || ') q', 1, w);
  execute d;

  w := 'doctor_dues'; d := pg_get_functiondef('clinic_finance.doctor_dues(text,date,date)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.desk_overpaid_cases(p_doctor)', 'clinic_finance.desk_overpaid_cases(p_doctor, ' || vb || ')', 1, w);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.doctor_balance(p_doctor)', 'clinic_finance.doctor_balance(p_doctor, ' || vb || ')', 1, w);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.desk_held(p_doctor)', 'clinic_finance.desk_held(p_doctor, ' || vb || ')', 2, w);
  execute d;

  w := 'doctor_accounts'; d := pg_get_functiondef('clinic_finance.doctor_accounts()'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'acc as (select doctor_key, invoice_id, sum(delta) fee from clinic_finance.doctor_accruals where invoice_id is not null group by doctor_key, invoice_id),',
    'acc as (select a.doctor_key, a.invoice_id, sum(a.delta) fee from clinic_finance.doctor_accruals a where a.invoice_id is not null and (' || vb || ' is null or exists (select 1 from clinic_finance.invoices bi where bi.id = a.invoice_id and bi.branch_id = any(' || vb || '))) group by a.doctor_key, a.invoice_id),', 1, w);
  d := pg_temp.dbpb_sub(d, 'count(*) cnt from clinic_finance.doctor_payouts group by doctor_key),',
    'count(*) cnt from clinic_finance.doctor_payouts where ' || vb || ' is null or branch_id = any(' || vb || ') group by doctor_key),', 1, w);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.doctor_balance(k.doctor_key) balance,', 'clinic_finance.doctor_balance(k.doctor_key, ' || vb || ') balance,', 1, w);
  execute d;

  w := 'clinic_finance_doctor_payable'; d := pg_get_functiondef('public.clinic_finance_doctor_payable(text)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'clinic_finance.doctor_balance(k.doctor_key) balance, clinic_finance.doctor_held_fees(k.doctor_key) held,',
    'clinic_finance.doctor_balance(k.doctor_key, ' || vb || ') balance, clinic_finance.doctor_held_fees(k.doctor_key, ' || vb || ') held,', 1, w);
  d := pg_temp.dbpb_sub(d, 'where q.doctor_key = k.doctor_key and q.status = ''pending''), 0) pending',
    'where q.doctor_key = k.doctor_key and q.status = ''pending'' and (' || vb || ' is null or q.branch_id = any(' || vb || '))), 0) pending', 1, w);
  d := pg_temp.dbpb_sub(d, 'where a.doctor_key = p_key and a.earned > 0 and not clinic_finance.invoice_fully_paid(a.invoice_id)',
    'where a.doctor_key = p_key and a.earned > 0 and not clinic_finance.invoice_fully_paid(a.invoice_id) and (' || vb || ' is null or i.branch_id = any(' || vb || '))', 1, w);
  execute d;

  w := 'report_doctor_dues_before_balances'; d := pg_get_functiondef('public.report_doctor_dues_before_balances(date,date,uuid,uuid)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'where q.status = ''approved'' and (q.created_at at time zone ''Africa/Cairo'')::date between p_from and p_to group by q.doctor_key),',
    'where q.status = ''approved'' and (q.created_at at time zone ''Africa/Cairo'')::date between p_from and p_to and (' || rb || ' is null or q.branch_id = any(' || rb || ')) group by q.doctor_key),', 1, w);
  d := pg_temp.dbpb_sub(d, 'case when d.doctor_key is not null then clinic_finance.doctor_balance(d.doctor_key) end balance',
    'case when d.doctor_key is not null then clinic_finance.doctor_balance(d.doctor_key, ' || rb || ') end balance', 1, w);
  execute d;

  w := 'report_doctor_dues'; d := pg_get_functiondef('public.report_doctor_dues(date,date,uuid,uuid)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'v := public.report_doctor_dues_before_balances(p_from, p_to, p_branch, p_provider);',
    'v := public.report_doctor_dues_before_balances(p_from, p_to, p_branch, p_provider);' || E'\n' || '  perform clinic_finance.doctor_report_branches(p_branch);   -- 20261210140000: a branch the person can''t see is refused', 1, w);
  d := pg_temp.dbpb_sub(d, 'join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = ''live''',
    'join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = ''live'' and (' || rb || ' is null or coalesce(w.branch_id, public.default_branch_id()) = any(' || rb || '))', 1, w);
  d := pg_temp.dbpb_sub(d, 'where q.doctor_key = r.dk and q.status = ''approved'' and (q.created_at at time zone ''Africa/Cairo'')::date > p_to), 0), 2) end closing',
    'where q.doctor_key = r.dk and q.status = ''approved'' and (q.created_at at time zone ''Africa/Cairo'')::date > p_to and (' || rb || ' is null or q.branch_id = any(' || rb || '))), 0), 2) end closing', 1, w);
  execute d;

  -- the final settlement (owner 2026-12-10: «سونو وزمزم كيانين منفصلين تماما»): one «رصيد الطبيب المستحق» line PER BRANCH where the doctor
  -- has money, each = that branch's balance; a debt in one branch is not netted against another branch's money. The default branch's line
  -- keeps its exact label, so a Sono-only doctor gets the same single line as before.
  w := 'hr_offboarding_command'; d := pg_get_functiondef('public.hr_offboarding_command(text,jsonb)'::regprocedure);
  d := pg_temp.dbpb_sub(d, E'      bal := greatest(0, coalesce(clinic_finance.doctor_balance(key), 0));\n      if bal > 0 then insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by) values (c.id, ''due_to_him'', ''doctor_balance'', ''رصيد الطبيب المستحق (حساب الطبيب)'', bal, me); end if;',
    E'      insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by)\n'
    || E'        select c.id, ''due_to_him'', ''doctor_balance'', ''رصيد الطبيب المستحق (حساب الطبيب)'' || case when ob.id = public.default_branch_id() then '''' else '' — '' || ob.name end, ob_amt.due_b, me\n'
    || E'          from public.inventory_branches ob cross join lateral (select greatest(0, coalesce(clinic_finance.doctor_balance(key, array[ob.id]), 0)) due_b) ob_amt\n'
    || E'         where ob_amt.due_b > 0 order by (ob.id = public.default_branch_id()) desc, ob.name;', 1, w);
  execute d;

  w := 'clinic_reception_doctor_debts'; d := pg_get_functiondef('public.clinic_reception_doctor_debts(uuid,uuid)'::regprocedure);
  d := pg_temp.dbpb_sub(d, 'return clinic_finance.doctor_debts(v_prov.doctor_key) ||', 'return clinic_finance.doctor_debts(v_prov.doctor_key, array[clinic_finance.ws_branch(p_workspace)]) ||', 1, w);
  execute d;
end $$;

-- 7) the statement / detail / dues for ONE branch (the 3-arg RPCs stay = the person's visible branches)
create function public.clinic_finance_doctor_statement(p_doctor_key text, p_from date, p_to date, p_branch uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb; prev text := coalesce(current_setting('ssmpd.doctor_branch', true), '');
begin
  perform set_config('ssmpd.doctor_branch', coalesce(p_branch::text, ''), true);
  v := public.clinic_finance_doctor_statement(p_doctor_key, p_from, p_to);
  perform set_config('ssmpd.doctor_branch', prev, true);
  return v;
end $$;
create function public.clinic_finance_doctor_statement_detail(p_doctor_key text, p_from date, p_to date, p_branch uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb; prev text := coalesce(current_setting('ssmpd.doctor_branch', true), '');
begin
  perform set_config('ssmpd.doctor_branch', coalesce(p_branch::text, ''), true);
  v := public.clinic_finance_doctor_statement_detail(p_doctor_key, p_from, p_to);
  perform set_config('ssmpd.doctor_branch', prev, true);
  return v;
end $$;
create function public.clinic_finance_doctor_dues(p_doctor_key text, p_from date, p_to date, p_branch uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb; prev text := coalesce(current_setting('ssmpd.doctor_branch', true), '');
begin
  perform set_config('ssmpd.doctor_branch', coalesce(p_branch::text, ''), true);
  v := public.clinic_finance_doctor_dues(p_doctor_key, p_from, p_to);
  perform set_config('ssmpd.doctor_branch', prev, true);
  return v;
end $$;
revoke all on function public.clinic_finance_doctor_statement(text, date, date, uuid), public.clinic_finance_doctor_statement_detail(text, date, date, uuid),
  public.clinic_finance_doctor_dues(text, date, date, uuid) from public, anon;
grant execute on function public.clinic_finance_doctor_statement(text, date, date, uuid), public.clinic_finance_doctor_statement_detail(text, date, date, uuid),
  public.clinic_finance_doctor_dues(text, date, date, uuid) to authenticated, service_role;
notify pgrst, 'reload schema';

commit;
