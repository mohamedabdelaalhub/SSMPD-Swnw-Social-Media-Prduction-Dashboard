-- Live dry-run for 20261210140000_doctor_balance_per_branch.sql (Zamzam step 1 / PR 5 — the owner's final «حساب كل فرع لوحده»: a doctor's
-- balance per branch, each branch's box pays only what the doctor earned there). ONE transaction ending in ROLLBACK, run as postgres BEFORE
-- the migration is live. Nothing is kept: the temporary Zamzam register / shift, the test payouts and the workspace branch switch all go
-- away with the ROLLBACK. The migration body is copied verbatim between the markers (tests/doctor-balance-per-branch-sql.cjs checks it).
-- Real accounts: the first active super_admin and financial_manager (primary role), the accountant (primary role, no owner / FM extra role)
-- and a plain reception account (docs/LIVE-TESTS.md snippet).
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   Sono identical — for EVERY doctor key (providers / payouts / contracts) the aggregate md5 of balance / held / payable now / desk held /
--   desk payable / debts is the same before and after, and equals the Sono-branch overloads; the statement / detail / dues of every doctor,
--   doctor_accounts, clinic_finance_doctor_payable and report_doctor_dues read as the super_admin, the FM, the accountant and reception, and
--   the desk detail (FM) / desk row of every live provider, hash the same before and after;
--   every existing payout and desk payout is Sono;
--   a Sono-earned fee can't be paid from a Zamzam register (shift and bank-with-branch, trigger and the accounting RPC);
--   a Zamzam-earned fee can't be paid from Sono (the live workspace switched to Zamzam inside the test) — and is payable from Zamzam;
--   the statement filter: FM Sono = unfiltered, FM Zamzam = nothing; the accountant is refused Zamzam (42501) and reads Sono by default;
--   report_doctor_dues for Zamzam refused for the accountant (no report permission or the branch) and — the guard itself — 42501 for a
--   branch-scoped person who can run the report (general manager); FM / super_admin still read everything;
--   the final settlement (offboarding, a case opened inside the test): Sono-only = the same single line as before; with Zamzam money = one
--   line per branch, no netting; the offboarding bypass doesn't lift the branch cap.
-- The «workspace on Zamzam» step switches the live reception workspace's branch INSIDE this transaction only; ROLLBACK restores it.
begin;
create temp table dbpb_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table dbpb_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table dbpb_keys(k text primary key) on commit drop;
create temp table dbpb_h(label text primary key, h text) on commit drop;
create function pg_temp.dbpb_as(p_user uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', case when p_user is null then '' else jsonb_build_object('sub', p_user, 'role', 'authenticated')::text end, true);
  perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
end $f$;
create function pg_temp.dbpb_try(p_sql text) returns text language plpgsql as $f$
declare v text;
begin execute p_sql into v; return coalesce(v, '<null>');
exception when others then return 'ERR:' || sqlstate;
end $f$;
-- every number of every doctor (as postgres = cron view); p_branches null = the 1-arg functions
create function pg_temp.dbpb_numbers(p_branches uuid[]) returns text language plpgsql as $f$
declare h text;
begin
  if p_branches is null then
    select md5(string_agg(x.k || '|' || clinic_finance.doctor_balance(x.k) || '|' || clinic_finance.doctor_held_fees(x.k) || '|' || clinic_finance.doctor_payable_now(x.k)
             || '|' || clinic_finance.desk_held(x.k) || '|' || (select coalesce(sum(y.fee), 0) from clinic_finance.desk_payable(x.k) y) || '|' || clinic_finance.doctor_debts(x.k)::text, ';' order by x.k)) into h
      from dbpb_keys x;
  else
    execute $q$select md5(string_agg(x.k || '|' || clinic_finance.doctor_balance(x.k, $1) || '|' || clinic_finance.doctor_held_fees(x.k, $1) || '|' || clinic_finance.doctor_payable_now(x.k, $1)
             || '|' || clinic_finance.desk_held(x.k, $1) || '|' || (select coalesce(sum(y.fee), 0) from clinic_finance.desk_payable(x.k, $1) y) || '|' || clinic_finance.doctor_debts(x.k, $1)::text, ';' order by x.k))
      from dbpb_keys x$q$ into h using p_branches;
  end if;
  return h;
end $f$;
-- what one person reads (errors count as a value: a refusal must stay a refusal)
create function pg_temp.dbpb_reads(p_user uuid) returns text language plpgsql as $f$
declare h text; f date := date '2026-01-01'; t date := (now() at time zone 'Africa/Cairo')::date;
begin
  perform pg_temp.dbpb_as(p_user);
  select md5(string_agg(x.k
           || '|' || pg_temp.dbpb_try(format('select public.clinic_finance_doctor_statement(%L, %L::date, %L::date)::text', x.k, f, t))
           || '|' || pg_temp.dbpb_try(format('select public.clinic_finance_doctor_statement_detail(%L, %L::date, %L::date)::text', x.k, f, t))
           || '|' || pg_temp.dbpb_try(format('select public.clinic_finance_doctor_dues(%L, %L::date, %L::date)::text', x.k, f, t)), ';' order by x.k)
           || '#' || pg_temp.dbpb_try('select (clinic_finance.doctor_accounts() - ''generated_at'')::text')
           || '#' || pg_temp.dbpb_try('select public.clinic_finance_doctor_payable(null)::text')
           || '#' || pg_temp.dbpb_try(format('select public.report_doctor_dues(%L::date, %L::date, null, null)::text', f, t))) into h
    from dbpb_keys x;
  perform pg_temp.dbpb_as(null);
  return h;
end $f$;
-- the reception desk: every live provider's row (postgres) and its detail as the FM (desk approver)
create function pg_temp.dbpb_desk(p_fm uuid) returns text language plpgsql as $f$
declare h text; day date := (now() at time zone 'Africa/Cairo')::date;
begin
  perform pg_temp.dbpb_as(p_fm);
  select md5(string_agg(xp.id::text || '|' || clinic_finance.desk_row(xp, day)::text
           || '|' || pg_temp.dbpb_try(format('select public.clinic_reception_doctor_payout(''detail'', jsonb_build_object(''workspace_id'', %L, ''provider_id'', %L), null)::text', xp.workspace_id, xp.id))
           || '|' || pg_temp.dbpb_try(format('select public.clinic_reception_doctor_debts(%L, %L)::text', xp.workspace_id, xp.id)), ';' order by xp.id)) into h
    from clinic_reception.providers xp join clinic_reception.workspaces xw on xw.id = xp.workspace_id and xw.mode = 'live' where xp.doctor_key is not null;
  perform pg_temp.dbpb_as(null);
  return h;
end $f$;
do $p$
declare rec_admin uuid; rec_uid uuid; r record;
begin
  insert into dbpb_people select 'super_admin', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  insert into dbpb_people select 'financial_manager', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'financial_manager' order by xa.created_at, xa.id limit 1;
  insert into dbpb_people select 'general_manager', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'general_manager'
     and not exists (select 1 from public.admin_extra_roles xe where xe.admin_id = xa.id and xe.role in ('super_admin','financial_manager','owner')) order by xa.created_at, xa.id limit 1;
  insert into dbpb_people select 'accountant', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'accountant'
     and not exists (select 1 from public.admin_extra_roles xe where xe.admin_id = xa.id and xe.role in ('super_admin','financial_manager','owner')) order by xa.created_at, xa.id limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  insert into dbpb_people values ('reception', rec_admin, rec_uid);
  if (select count(*) from dbpb_people where label <> 'general_manager') <> 4 then raise exception 'missing a test account (super_admin / financial_manager / accountant / reception)'; end if;
  insert into dbpb_keys select distinct x.k from (select doctor_key k from clinic_reception.providers union select doctor_key from clinic_finance.doctor_payouts
                                                 union select doctor_key from clinic_finance.doctor_contracts) x where x.k is not null;
  insert into dbpb_h values ('numbers', pg_temp.dbpb_numbers(null)), ('desk', pg_temp.dbpb_desk((select admin_id from dbpb_people where label = 'financial_manager')));
  for r in select * from dbpb_people loop insert into dbpb_h values ('reads:' || r.label, pg_temp.dbpb_reads(r.user_id)); end loop;
end $p$;
-- >>> body >>>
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
-- <<< body <<<
do $t$
declare r record; sono uuid := '00000000-0000-4000-8000-000000000002'; zm uuid := 'b0000000-0000-4000-8000-000000000002';
  fm uuid; fm_uid uuid; acc_uid uuid; sa_uid uuid; k0 text; zreg uuid; zshift uuid; sshift uuid; v_code text; msg text; ok boolean; h text; x jsonb; y jsonb; pid uuid; b uuid;
  f date := date '2026-01-01'; t date := (now() at time zone 'Africa/Cairo')::date; live_ws uuid; gm_uid uuid; p_person uuid; off_case uuid;
begin
  select admin_id, user_id into fm, fm_uid from dbpb_people where label = 'financial_manager';
  select user_id into acc_uid from dbpb_people where label = 'accountant';
  select user_id into sa_uid from dbpb_people where label = 'super_admin';
  -- 1) Sono identical
  h := pg_temp.dbpb_numbers(null);
  insert into dbpb_res(step, ok, detail) values ('Sono identical: every doctor''s balance / held / payable / desk held / desk payable / debts (1-arg)', h = (select dbpb_h.h from dbpb_h where label = 'numbers'), (select count(*) from dbpb_keys) || ' doctors ' || h);
  h := pg_temp.dbpb_numbers(array[sono]);
  insert into dbpb_res(step, ok, detail) values ('Sono identical: the Sono-branch overloads give the same numbers', h = (select dbpb_h.h from dbpb_h where label = 'numbers'), h);
  h := pg_temp.dbpb_numbers(array[zm]);
  insert into dbpb_res(step, ok, detail) values ('Zamzam has no doctor money yet', (select bool_and(clinic_finance.doctor_balance(x2.k, array[zm]) = 0) from dbpb_keys x2), h);
  for r in select * from dbpb_people order by label loop
    h := pg_temp.dbpb_reads(r.user_id);
    insert into dbpb_res(step, ok, detail) values ('Sono identical: statement / detail / dues / accounts / payable / report as ' || r.label, h = (select dbpb_h.h from dbpb_h where label = 'reads:' || r.label), h);
  end loop;
  h := pg_temp.dbpb_desk(fm);
  insert into dbpb_res(step, ok, detail) values ('Sono identical: desk row / detail / debts of every live provider', h = (select dbpb_h.h from dbpb_h where label = 'desk'), h);
  insert into dbpb_res(step, ok, detail) values ('every existing payout and desk payout is Sono',
    not exists (select 1 from clinic_finance.doctor_payouts where branch_id <> sono) and not exists (select 1 from clinic_finance.desk_payouts where branch_id <> sono),
    (select count(*) from clinic_finance.doctor_payouts) || ' payouts / ' || (select count(*) from clinic_finance.desk_payouts) || ' desk');
  -- FM / super_admin still read everything (no refusal on the doctor screens)
  for r in select * from dbpb_people where label in ('financial_manager', 'super_admin') loop
    perform pg_temp.dbpb_as(r.user_id);
    msg := pg_temp.dbpb_try('select (clinic_finance.doctor_accounts())::text') || pg_temp.dbpb_try('select public.clinic_finance_doctor_payable(null)::text')
        || pg_temp.dbpb_try(format('select public.clinic_finance_doctor_dues(%L, %L::date, %L::date)::text', (select min(x4.k) from dbpb_keys x4), f, t));
    insert into dbpb_res(step, ok, detail) values (r.label || ' still reads accounts / payable / dues', msg not like '%ERR:%', left(msg, 120));
    perform pg_temp.dbpb_as(null);
  end loop;
  -- the doctor with the most Sono money
  select xp.doctor_key into k0 from clinic_reception.providers xp join clinic_reception.workspaces xw on xw.id = xp.workspace_id and xw.mode = 'live'
   where xp.doctor_key is not null
   order by (exists (select 1 from clinic_people.people xh where xh.doctor_key = xp.doctor_key and xh.status <> 'ended'
                      and not exists (select 1 from clinic_people.offboarding_cases xc where xc.person_id = xh.id and xc.status not in ('completed', 'cancelled')))) desc,
            clinic_finance.doctor_payable_now(xp.doctor_key) desc, xp.doctor_key limit 1;
  insert into dbpb_res(step, ok, detail) values ('a doctor with Sono money to test with', clinic_finance.doctor_payable_now(k0, array[sono]) > 0, k0 || ' payable ' || clinic_finance.doctor_payable_now(k0, array[sono]));
  -- 2) a Zamzam register + shift (an existing one, else a temporary main created like scripts/sql/zamzam-main-treasury-2026-12-10.sql)
  select xr.id into zreg from clinic_finance.registers xr where xr.branch_id = zm order by (xr.treasury_kind = 'main') desc, xr.created_at limit 1;
  if zreg is null then
    select x3.code into v_code from (select '01020102' || lpad(n::text, 2, '0') as code from generate_series(1, 99) n) x3
     where not exists (select 1 from clinic_finance.accounts a where a.code = x3.code) order by x3.code limit 1;
    insert into clinic_finance.accounts(code, name, kind) values (v_code, 'الخزينة الرئيسية — زمزم (اختبار)', 'asset');
    insert into clinic_finance.account_config(code, parent_code, is_system) values (v_code, '01020102', false);
    insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, branch_id)
      values ('الخزينة الرئيسية — زمزم (اختبار)', 10000, fm, 'main', v_code, zm) returning id into zreg;
  end if;
  select xs.id into zshift from clinic_finance.shifts xs where xs.register_id = zreg order by xs.opened_at desc limit 1;
  if zshift is null then
    -- a treasury custodian (FM / owner / GM) with no open shift of their own (one open shift per person)
    for r in select xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role in ('financial_manager', 'super_admin', 'general_manager')
                and not exists (select 1 from clinic_finance.shifts xo where xo.cashier_id = xa.id and xo.status = 'open')
              order by (xa.role = 'financial_manager') desc, (xa.role = 'super_admin') desc, xa.created_at, xa.id loop
      begin
        perform pg_temp.dbpb_as(r.user_id);
        insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, note) values (zreg, r.id, gen_random_uuid(), 0, 'اختبار رصيد الطبيب لكل فرع') returning id into zshift;
        perform pg_temp.dbpb_as(null);
        exit;
      exception when others then msg := sqlerrm; perform pg_temp.dbpb_as(null);
      end;
    end loop;
  end if;
  insert into dbpb_res(step, ok, detail) values ('a Zamzam register + shift to pay from', zshift is not null and (select branch_id from clinic_finance.shifts where id = zshift) = zm, coalesce(zshift::text, msg));
  select xs.id into sshift from clinic_finance.shifts xs where xs.branch_id = sono order by xs.opened_at desc limit 1;
  -- 3) a Sono-earned fee can't be paid from Zamzam
  perform pg_temp.dbpb_as(fm_uid);
  if zshift is not null then
    begin
      insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, shift_id, reference, period_from, period_to, payload, created_by, token)
        values (k0, 1, 0, 'cash', zshift, 'اختبار فرع', t, t, '{}', fm, gen_random_uuid());
      insert into dbpb_res(step, ok, detail) values ('Sono fee from the Zamzam shift is refused', false, 'inserted');
    exception when others then insert into dbpb_res(step, ok, detail) values ('Sono fee from the Zamzam shift is refused', sqlerrm like '%رصيد الطبيب في الفرع ده%', sqlerrm); end;
  end if;
  begin
    insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, shift_id, reference, period_from, period_to, payload, created_by, token)
      values (k0, 1, 0, 'bank', null, 'اختبار فرع بنك', t, t, jsonb_build_object('branch_id', zm), fm, gen_random_uuid());
    insert into dbpb_res(step, ok, detail) values ('Sono fee by bank for Zamzam is refused', false, 'inserted');
  exception when others then insert into dbpb_res(step, ok, detail) values ('Sono fee by bank for Zamzam is refused', sqlerrm like '%رصيد الطبيب في الفرع ده%', sqlerrm); end;
  begin
    pid := public.clinic_finance_doctor_command('payout', jsonb_build_object('doctor_key', k0, 'gross', 1, 'tax_pct', 0, 'withholding_pct', 0, 'withheld', 0, 'net', 1,
      'method', 'bank', 'reference', 'اختبار فرع RPC', 'from', t, 'to', t, 'branch_id', zm), gen_random_uuid());
    insert into dbpb_res(step, ok, detail) values ('accounting payout RPC (FM) for Zamzam can''t take Sono money', false, 'created ' || pid);
  exception when others then insert into dbpb_res(step, ok, detail) values ('accounting payout RPC (FM) for Zamzam can''t take Sono money', sqlerrm like '%المتاح 0%' or sqlerrm like '%رصيد الطبيب في الفرع ده%', sqlerrm); end;
  begin
    insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, shift_id, reference, period_from, period_to, payload, created_by, token)
      values (k0, 1, 0, 'bank', null, 'اختبار فرع سونو', t, t, jsonb_build_object('branch_id', sono), fm, gen_random_uuid()) returning id, branch_id into pid, b;
    insert into dbpb_res(step, ok, detail) values ('control: the same 1 EGP from Sono is accepted and stamped Sono', b = sono, pid::text);
    delete from clinic_finance.doctor_payouts where id = pid;
  exception when others then insert into dbpb_res(step, ok, detail) values ('control: the same 1 EGP from Sono is accepted and stamped Sono', false, sqlerrm); end;
  -- 4) statement filter + can-see (as the FM, then the accountant)
  begin
    x := public.clinic_finance_doctor_statement(k0, f, t, sono); y := public.clinic_finance_doctor_statement(k0, f, t);
    insert into dbpb_res(step, ok, detail) values ('FM statement for Sono = the unfiltered statement', x = y, (x->'summary')::text);
    x := public.clinic_finance_doctor_statement(k0, f, t, zm);
    insert into dbpb_res(step, ok, detail) values ('FM statement for Zamzam: nothing earned / paid there', (x->'summary'->>'balance')::numeric = 0 and (x->'summary'->>'paid_out')::numeric = 0, (x->'summary')::text);
    x := public.clinic_finance_doctor_dues(k0, f, t, zm);
    insert into dbpb_res(step, ok, detail) values ('FM dues for Zamzam: nothing payable', coalesce((x->'dues'->>'payable_now')::numeric, 0) = 0, (x->'dues')::text);
    y := public.clinic_finance_doctor_statement(k0, f, t, sono);
  exception when others then insert into dbpb_res(step, ok, detail) values ('FM statement / dues with a branch filter', false, sqlerrm); end;
  msg := pg_temp.dbpb_try(format('select public.report_doctor_dues(%L::date, %L::date, %L::uuid, null)::text', f, t, zm));
  insert into dbpb_res(step, ok, detail) values ('FM report_doctor_dues for Zamzam: nothing there (or the same report permission answer as before)',
    (msg not like 'ERR:%' and coalesce((msg::jsonb->'totals'->>'balance')::numeric, 0) = 0)
    or (msg like 'ERR:%' and pg_temp.dbpb_try(format('select public.report_doctor_dues(%L::date, %L::date, null, null)::text', f, t)) = msg), left(msg, 160));
  perform pg_temp.dbpb_as(acc_uid);
  msg := pg_temp.dbpb_try(format('select public.clinic_finance_doctor_statement(%L, %L::date, %L::date, %L::uuid)::text', k0, f, t, zm));
  insert into dbpb_res(step, ok, detail) values ('accountant (Sono only) asking Zamzam is refused 42501', msg = 'ERR:42501', msg);
  msg := pg_temp.dbpb_try(format('select public.report_doctor_dues(%L::date, %L::date, %L::uuid, null)::text', f, t, zm));
  insert into dbpb_res(step, ok, detail) values ('accountant report_doctor_dues for Zamzam is refused (no report permission P0001, or the branch 42501)', msg in ('ERR:42501', 'ERR:P0001'), msg);
  msg := pg_temp.dbpb_try(format('select clinic_finance.doctor_report_branches(%L::uuid)::text', zm));
  insert into dbpb_res(step, ok, detail) values ('the report branch guard itself refuses the accountant Zamzam with 42501', msg = 'ERR:42501', msg);
  msg := pg_temp.dbpb_try(format('select public.clinic_finance_doctor_statement(%L, %L::date, %L::date)::text', k0, f, t));
  insert into dbpb_res(step, ok, detail) values ('accountant statement by default = Sono (same summary as the FM''s Sono statement)',
    msg not like 'ERR:%' and (msg::jsonb->'summary') = (y->'summary'), left(msg, 160));
  perform pg_temp.dbpb_as(null);
  -- the branch guard proven on the full report by a branch-scoped person who CAN run it (the general manager, scoped since 20261210120000)
  select user_id into gm_uid from dbpb_people where label = 'general_manager';
  if gm_uid is null then
    insert into dbpb_res(step, ok, detail) values ('general manager (branch-scoped): report_doctor_dues for Zamzam refused 42501', true, 'no general manager account — covered by the guard step above');
  else
    perform pg_temp.dbpb_as(gm_uid);
    h := pg_temp.dbpb_try(format('select public.report_doctor_dues(%L::date, %L::date, null, null)::text', f, t));
    msg := pg_temp.dbpb_try(format('select public.report_doctor_dues(%L::date, %L::date, %L::uuid, null)::text', f, t, zm));
    insert into dbpb_res(step, ok, detail) values ('general manager (branch-scoped): report_doctor_dues for Zamzam refused 42501 (own branch reads)',
      case when h like 'ERR:%' then msg = h and pg_temp.dbpb_try(format('select clinic_finance.doctor_report_branches(%L::uuid)::text', zm)) = 'ERR:42501'
           else msg = 'ERR:42501' end,
      'own: ' || left(h, 60) || ' / zamzam: ' || msg);
    perform pg_temp.dbpb_as(null);
  end if;
  -- 4b) the final settlement (offboarding) — per branch; a case is opened for k0 inside this transaction only
  select xh.id into p_person from clinic_people.people xh where xh.doctor_key = k0 and xh.status <> 'ended'
     and not exists (select 1 from clinic_people.offboarding_cases xc where xc.person_id = xh.id and xc.status not in ('completed', 'cancelled')) limit 1;
  if p_person is null then
    insert into dbpb_res(step, ok, detail) values ('offboarding: a doctor with an HR file to open a test case for', false, 'no clinic_people.people row for ' || k0);
  else
    begin
      perform pg_temp.dbpb_as(sa_uid);
      off_case := public.hr_offboarding_command('open', jsonb_build_object('person_id', p_person, 'reason', 'other', 'last_day', t, 'reason_note', 'اختبار رصيد الطبيب لكل فرع'));
      perform public.hr_offboarding_command('load_defaults', jsonb_build_object('id', off_case));
      select coalesce(jsonb_agg(jsonb_build_array(xl.label, xl.amount) order by xl.label), '[]') into x from clinic_people.offboarding_lines xl where xl.case_id = off_case and xl.source = 'doctor_balance';
      insert into dbpb_res(step, ok, detail) values ('offboarding Sono-only: the same single line as before (label + group balance)',
        x = case when clinic_finance.doctor_balance(k0) > 0 then jsonb_build_array(jsonb_build_array('رصيد الطبيب المستحق (حساب الطبيب)', clinic_finance.doctor_balance(k0))) else '[]'::jsonb end, x::text);
      perform pg_temp.dbpb_as(null);
    exception when others then insert into dbpb_res(step, ok, detail) values ('offboarding Sono-only: the same single line as before (label + group balance)', false, sqlerrm); perform pg_temp.dbpb_as(null);
    end;
  end if;
  -- 5) a Zamzam-earned fee can't be paid from Sono: the live reception workspace moves to Zamzam INSIDE THIS TRANSACTION ONLY — one UPDATE of
  --    clinic_reception.workspaces.branch_id (the table has no triggers, nothing else is written); the final ROLLBACK puts it back on Sono.
  select xw.id into live_ws from clinic_reception.workspaces xw where xw.mode = 'live' and coalesce(xw.branch_id, sono) = sono order by xw.created_at limit 1;
  update clinic_reception.workspaces set branch_id = zm where id = live_ws;
  insert into dbpb_res(step, ok, detail) values ('workspace on Zamzam: the reception fees are Zamzam money now',
    clinic_finance.doctor_balance(k0, array[zm]) > 0 and clinic_finance.doctor_balance(k0, array[sono]) <= 0
    and clinic_finance.doctor_balance(k0, array[zm]) + clinic_finance.doctor_balance(k0, array[sono]) = clinic_finance.doctor_balance(k0),
    'zm ' || clinic_finance.doctor_balance(k0, array[zm]) || ' / sono ' || clinic_finance.doctor_balance(k0, array[sono]) || ' / all ' || clinic_finance.doctor_balance(k0));
  perform pg_temp.dbpb_as(fm_uid);
  if sshift is not null then
    begin
      insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, shift_id, reference, period_from, period_to, payload, created_by, token)
        values (k0, 1, 0, 'cash', sshift, 'اختبار فرع', t, t, '{}', fm, gen_random_uuid());
      insert into dbpb_res(step, ok, detail) values ('Zamzam fee from a Sono shift is refused', false, 'inserted');
    exception when others then insert into dbpb_res(step, ok, detail) values ('Zamzam fee from a Sono shift is refused', sqlerrm like '%رصيد الطبيب في الفرع ده%', sqlerrm); end;
  end if;
  begin
    insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, shift_id, reference, period_from, period_to, payload, created_by, token)
      values (k0, 1, 0, 'bank', null, 'اختبار فرع بنك 2', t, t, jsonb_build_object('branch_id', sono), fm, gen_random_uuid());
    insert into dbpb_res(step, ok, detail) values ('Zamzam fee by bank for Sono is refused', false, 'inserted');
  exception when others then insert into dbpb_res(step, ok, detail) values ('Zamzam fee by bank for Sono is refused', sqlerrm like '%رصيد الطبيب في الفرع ده%', sqlerrm); end;
  -- the offboarding bypass no longer lifts the branch cap
  perform set_config('swnw.offboarding_bypass', 'on', true);
  begin
    insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, shift_id, reference, period_from, period_to, payload, created_by, token)
      values (k0, 1, 0, 'bank', null, 'اختبار فرع مخالصة', t, t, jsonb_build_object('branch_id', sono), fm, gen_random_uuid());
    insert into dbpb_res(step, ok, detail) values ('offboarding bypass on: Sono still can''t pay Zamzam money', false, 'inserted');
  exception when others then insert into dbpb_res(step, ok, detail) values ('offboarding bypass on: Sono still can''t pay Zamzam money', sqlerrm like '%رصيد الطبيب في الفرع ده%', sqlerrm); end;
  perform set_config('swnw.offboarding_bypass', '', true);
  if off_case is not null then
    begin
      perform pg_temp.dbpb_as(sa_uid);
      perform public.hr_offboarding_command('load_defaults', jsonb_build_object('id', off_case));
      select coalesce(jsonb_agg(jsonb_build_array(xl.label, xl.amount) order by xl.label), '[]') into x from clinic_people.offboarding_lines xl where xl.case_id = off_case and xl.source = 'doctor_balance';
      insert into dbpb_res(step, ok, detail) values ('offboarding per branch: one Zamzam line = the Zamzam balance, no netting with the Sono debt',
        x = jsonb_build_array(jsonb_build_array('رصيد الطبيب المستحق (حساب الطبيب) — ' || (select ib.name from public.inventory_branches ib where ib.id = zm), clinic_finance.doctor_balance(k0, array[zm])))
        and (clinic_finance.doctor_balance(k0, array[sono]) > 0 or jsonb_array_length(x) = 1), x::text || ' / group ' || clinic_finance.doctor_balance(k0));
      perform pg_temp.dbpb_as(fm_uid);
    exception when others then insert into dbpb_res(step, ok, detail) values ('offboarding per branch: one Zamzam line = the Zamzam balance, no netting with the Sono debt', false, sqlerrm); perform pg_temp.dbpb_as(fm_uid);
    end;
  end if;
  if zshift is not null then
    begin
      insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, shift_id, reference, period_from, period_to, payload, created_by, token)
        values (k0, 1, 0, 'cash', zshift, 'اختبار فرع زمزم', t, t, '{}', fm, gen_random_uuid()) returning branch_id into b;
      insert into dbpb_res(step, ok, detail) values ('control: the Zamzam shift pays Zamzam money', b = zm, b::text);
    exception when others then insert into dbpb_res(step, ok, detail) values ('control: the Zamzam shift pays Zamzam money', false, sqlerrm); end;
  end if;
  perform pg_temp.dbpb_as(null);
end $t$;
select n, step, ok, left(detail, 300) detail from dbpb_res order by n;
select bool_and(ok) as all_ok, count(*) as checks from dbpb_res;
rollback;
