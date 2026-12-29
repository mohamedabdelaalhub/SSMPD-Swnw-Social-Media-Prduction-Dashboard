-- LIVE DRY-RUN of 20261229900000_contracting_bonus.sql and its rollback. ONE transaction that ends in ROLLBACK: nothing is kept. Under a minute.
-- Real money is only read. Four invented accounts, invented rates and invented targets exist inside this transaction only. The output is right / wrong and counts: no name, no amount.
-- When the entity level (20261229500000) is not applied yet, a small stand-in for its table and its function is created here, without touching branch_settings.
begin isolation level repeatable read;
set local lock_timeout = '5s';
set local statement_timeout = '55s';
create temp table _r(n serial, ok boolean, what text) on commit drop;
create temp table _t0 on commit drop as select clock_timestamp() t;
create function pg_temp.sign(x uuid) returns void language plpgsql as $$ begin
  perform set_config('request.jwt.claims', case when x is null then '' else jsonb_build_object('sub', x, 'role', 'authenticated')::text end, true), set_config('request.jwt.claim.sub', coalesce(x::text, ''), true); end $$;
create function pg_temp.state() returns table(k text, h text) language sql as $$
  select n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')', md5(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, '')) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance', 'clinic_reception', 'clinic_people') and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
  union all select table_schema || '.' || table_name || '.' || column_name, md5(concat_ws('|', data_type, column_default, is_nullable)) from information_schema.columns where table_schema in ('public', 'clinic_finance', 'clinic_reception', 'clinic_people') $$;
create function pg_temp.money_rows() returns text language sql as $$ select concat_ws('|', (select count(*) from clinic_finance.entries), (select count(*) from clinic_reception.journal), (select count(*) from clinic_reception.allocations),
  (select count(*) from clinic_reception.requests), (select count(*) from clinic_finance.insurance_claims), (select count(*) from clinic_finance.insurance_claim_receipts), (select count(*) from clinic_finance.insurance_actions), (select count(*) from public.contracting_entity_contracts)) $$;
create temp table _money on commit drop as select pg_temp.money_rows() v;
do $s$ begin
  if to_regclass('public.org_entities') is null then
    execute 'create table public.org_entities(id uuid primary key default gen_random_uuid(), name_ar text not null, kind text not null, sort integer not null default 50, created_at timestamptz not null default now())';
    execute $q$insert into public.org_entities(name_ar, kind, sort) values ('كيان تجربة 1', 'clinic', 1), ('كيان تجربة 2', 'hospital', 2)$q$;
    execute 'create table public.cb_dry_map(branch_id uuid primary key, entity_id uuid not null)';
    execute $q$insert into public.cb_dry_map select s.branch_id, e.id from public.branch_settings s join public.org_entities e on e.kind = case when s.branch_id = public.default_branch_id() then 'clinic' else 'hospital' end$q$;
    execute $q$create function public.entity_of(p_branch uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as 'select entity_id from public.cb_dry_map where branch_id = p_branch'$q$;
    execute 'revoke all on function public.entity_of(uuid) from public, anon, authenticated';
    insert into _r(ok, what) values (null, 'INFO the entity level is not applied: a stand-in is used');
  end if; end $s$;
create temp table _state on commit drop as select * from pg_temp.state();

-- >>> body 20261229900000_contracting_bonus >>>
set local lock_timeout = '5s';

do $$ declare f text; begin
  if to_regnamespace('contracting_bonus') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.org_entities') is null or to_regprocedure('public.entity_of(uuid)') is null then raise exception 'طبّق مستوى الكيان (20261229500000) أولًا'; end if;
  foreach f in array array['public.my_admin_id()', 'public.has_role(text)', 'public.can_see_branch(uuid)', 'public.default_branch_id()', 'public.active_branch_id()', 'public.report_target_is_approver()',
      'public.staff_bd_lo(date)', 'clinic_reception.business_day(timestamptz)', 'clinic_finance.order_direct_costs(uuid)', 'clinic_finance.claim_due(uuid)', 'clinic_finance.desk_claim_branch(uuid)'] loop
    if to_regprocedure(f) is null then raise exception 'ناقص: %', f; end if;
  end loop;
  if to_regclass('clinic_finance.insurance_claim_receipts') is null or not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'appointments' and column_name = 'payer_entity_id')
    then raise exception 'مكونات المطالبات أو أنواع الجهات غير موجودة'; end if;
end $$;

create schema contracting_bonus;
revoke all on schema contracting_bonus from public, anon, authenticated;

-- ───────────────────────── tables ─────────────────────────
create table contracting_bonus.settings (
  org_id uuid primary key references public.org_entities(id),
  enabled boolean not null default false,                                     -- THE switch
  changed_by uuid references public.admins(id), changed_at timestamptz not null default now()
);
create table contracting_bonus.versions (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.org_entities(id),
  starts_on date not null check (extract(day from starts_on) = 1),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'replaced')),
  deduct_fees boolean not null default true,                                  -- not decided: the careful reading is on
  deduct_supplies boolean not null default true,                              -- not decided: the careful reading is on
  clawback boolean not null default true,                                     -- not decided: the careful reading is on
  clawback_days integer check (clawback_days between 1 and 1000),              -- null = no limit
  activation_min numeric(12,2) not null check (activation_min >= 0),
  activation_max numeric(12,2) not null check (activation_max >= activation_min),
  activation_after numeric(14,2) not null check (activation_after > 0),
  activation_rule text not null default 'min' check (activation_rule in ('min', 'manager')),   -- not decided: the smaller amount
  proposed_by uuid not null references public.admins(id), proposed_at timestamptz not null default now(),
  decided_by uuid references public.admins(id), decided_at timestamptz, decision_note text not null default '' check (length(decision_note) <= 500),
  check ((status = 'pending') = (decided_at is null))
);
create unique index versions_one_approved on contracting_bonus.versions(org_id, starts_on) where status = 'approved';
create unique index versions_one_pending on contracting_bonus.versions(org_id) where status = 'pending';
create table contracting_bonus.steps (
  version_id uuid not null references contracting_bonus.versions(id),
  from_percent numeric(7,2) not null check (from_percent > 0 and from_percent <= 1000),
  cash_rate numeric(6,3) not null check (cash_rate between 0 and 20),
  credit_rate numeric(6,3) not null check (credit_rate between 0 and 20),
  primary key (version_id, from_percent)
);
create table contracting_bonus.members (
  org_id uuid not null references public.org_entities(id), admin_id uuid not null references public.admins(id),
  active boolean not null default true, changed_by uuid not null references public.admins(id), changed_at timestamptz not null default now(),
  primary key (org_id, admin_id)
);
create table contracting_bonus.targets (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null, admin_id uuid not null,
  month date not null check (extract(day from month) = 1),
  amount numeric(14,2) not null check (amount > 0),
  status text not null check (status in ('pending', 'approved', 'rejected', 'replaced')),
  proposed_by uuid not null references public.admins(id), proposed_at timestamptz not null default now(),
  decided_by uuid references public.admins(id), decided_at timestamptz,
  foreign key (org_id, admin_id) references contracting_bonus.members(org_id, admin_id)
);
create unique index targets_one_approved on contracting_bonus.targets(org_id, admin_id, month) where status = 'approved';
create unique index targets_one_pending on contracting_bonus.targets(org_id, admin_id, month) where status = 'pending';
-- which employee follows an entity, by day. cancelled_at = replaced before it was used; the row stays
create table contracting_bonus.assignments (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null, contracting_entity_id uuid not null references public.contracting_entities(id), admin_id uuid not null,
  from_day date not null, to_day date check (to_day >= from_day),
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(), cancelled_at timestamptz,
  foreign key (org_id, admin_id) references contracting_bonus.members(org_id, admin_id)
);
create unique index assignments_one_open on contracting_bonus.assignments(org_id, contracting_entity_id) where to_day is null and cancelled_at is null;
create unique index assignments_one_start on contracting_bonus.assignments(org_id, contracting_entity_id, from_day) where cancelled_at is null;
create table contracting_bonus.closes (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null, admin_id uuid not null, month date not null check (extract(day from month) = 1),
  version_id uuid not null references contracting_bonus.versions(id),
  status text not null default 'waiting' check (status in ('waiting', 'reopened')),               -- «waiting for approval»: there is no further state in this file
  total numeric(14,2) not null check (total >= 0), carry numeric(14,2) not null check (carry >= 0),
  cash_eff numeric(12,8) not null, credit_eff numeric(12,8) not null,                              -- bonus given per pound collected, for money returned later
  snapshot jsonb not null,
  closed_by uuid not null references public.admins(id), closed_at timestamptz not null default now(),
  reopened_by uuid references public.admins(id), reopened_at timestamptz, reopen_reason text not null default '' check (length(reopen_reason) <= 500),
  check ((status = 'reopened') = (reopened_at is not null)),
  foreign key (org_id, admin_id) references contracting_bonus.members(org_id, admin_id)
);
create unique index closes_one_live on contracting_bonus.closes(org_id, admin_id, month) where status = 'waiting';
-- a new contract is rewarded once
create table contracting_bonus.grants (
  id bigint generated always as identity primary key,
  org_id uuid not null references public.org_entities(id), contract_id uuid not null references public.contracting_entity_contracts(id),
  close_id uuid not null references contracting_bonus.closes(id), amount numeric(12,2) not null check (amount >= 0), released_at timestamptz
);
create unique index grants_once on contracting_bonus.grants(org_id, contract_id) where released_at is null;
create table contracting_bonus.activation_amounts (
  org_id uuid not null references public.org_entities(id), contract_id uuid not null references public.contracting_entity_contracts(id),
  amount numeric(12,2) not null check (amount >= 0), set_by uuid not null references public.admins(id), set_at timestamptz not null default now(),
  primary key (org_id, contract_id)
);
create table contracting_bonus.log (
  id bigint generated always as identity primary key,
  org_id uuid not null references public.org_entities(id), at timestamptz not null default now(), actor_id uuid not null references public.admins(id),
  action text not null, detail jsonb not null default '{}'
);
create index log_recent on contracting_bonus.log(org_id, id desc);

-- grant-decision: contracting_bonus.settings
-- grant-decision: contracting_bonus.versions
-- grant-decision: contracting_bonus.steps
-- grant-decision: contracting_bonus.members
-- grant-decision: contracting_bonus.targets
-- grant-decision: contracting_bonus.assignments
-- grant-decision: contracting_bonus.closes
-- grant-decision: contracting_bonus.grants
-- grant-decision: contracting_bonus.activation_amounts
-- grant-decision: contracting_bonus.log
do $$ declare t text; begin
  foreach t in array array['settings', 'versions', 'steps', 'members', 'targets', 'assignments', 'closes', 'grants', 'activation_amounts', 'log'] loop
    execute format('alter table contracting_bonus.%I enable row level security', t);
    execute format('revoke all on contracting_bonus.%I from public, anon, authenticated', t);
  end loop;
end $$;
insert into contracting_bonus.settings(org_id) select id from public.org_entities where kind <> 'management';

-- ───────────────────────── who ─────────────────────────
create function contracting_bonus.org_branches(p_org uuid) returns uuid[] language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(array_agg(b.id), '{}') from public.inventory_branches b where public.entity_of(b.id) = p_org $$;

-- 'manager' = a general manager or super admin who sees a branch of this entity; 'member' = in the team; null = nothing. OFF: a super admin only.
create function contracting_bonus.right_in(p_org uuid) returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); s contracting_bonus.settings%rowtype; b uuid;
begin
  if me is null then return null; end if;
  select * into s from contracting_bonus.settings where org_id = p_org; if not found then return null; end if;
  if public.has_role('super_admin') or (s.enabled and public.has_role('general_manager')) then
    foreach b in array contracting_bonus.org_branches(p_org) loop if public.can_see_branch(b) then return 'manager'; end if; end loop;
  end if;
  if s.enabled and exists (select 1 from contracting_bonus.members m where m.org_id = p_org and m.admin_id = me and m.active) then return 'member'; end if;
  return null;
end $$;

-- One entity at a time (medical director 2026-12-29): a right is used only while the person works in a branch of that entity (public.active_branch_id()). Every reading and
-- every change asks here, so a screen left open from another branch is refused. With «all branches» chosen there is no entity: the screen asks for a branch.
create function contracting_bonus.role_in(p_org uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.entity_of(public.active_branch_id()) = p_org then contracting_bonus.right_in(p_org) end $$;

create function contracting_bonus.need_manager(p_org uuid) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if contracting_bonus.role_in(p_org) is null and contracting_bonus.right_in(p_org) is not null then raise exception 'هذا الكيان ليس كيان الفرع الذي تعمل عليه الآن. اختر فرعه من «الفرع» أعلى الصفحة أولًا.' using errcode = '42501'; end if;
  if contracting_bonus.role_in(p_org) is distinct from 'manager' then raise exception 'هذه الشاشة لمدير الكيان فقط' using errcode = '42501'; end if;
  return public.my_admin_id();
end $$;

-- ───────────────────────── the rules of a month ─────────────────────────
create function contracting_bonus.this_month() returns date language sql stable security definer set search_path = pg_catalog, public as $$
  select date_trunc('month', clinic_reception.business_day(now()))::date $$;
create function contracting_bonus.first_month(p_org uuid) returns date language sql stable security definer set search_path = pg_catalog, public as $$
  select min(starts_on) from contracting_bonus.versions where org_id = p_org and status = 'approved' $$;
create function contracting_bonus.version_for(p_org uuid, p_month date) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select id from contracting_bonus.versions where org_id = p_org and status = 'approved' and starts_on <= p_month order by starts_on desc limit 1 $$;
create function contracting_bonus.target_for(p_org uuid, p_admin uuid, p_month date) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select amount from contracting_bonus.targets where org_id = p_org and admin_id = p_admin and status = 'approved' and month <= p_month order by month desc limit 1 $$;
create function contracting_bonus.follower(p_org uuid, p_entity uuid, p_day date) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select admin_id from contracting_bonus.assignments where org_id = p_org and contracting_entity_id = p_entity and cancelled_at is null
     and p_day >= from_day and (to_day is null or p_day <= to_day) order by from_day desc limit 1 $$;
create function contracting_bonus.last_closed(p_org uuid) returns date language sql stable security definer set search_path = pg_catalog, public as $$
  select max(month) from contracting_bonus.closes where org_id = p_org and status = 'waiting' $$;

-- ───────────────────────── the money, read only ─────────────────────────
-- one row per invoice or receipt. amount > 0 = collected in the period; amount < 0 = returned in the period, origin = the day it had been collected
create type contracting_bonus.money_row as (entity_id uuid, channel text, amount numeric, fees numeric, supplies numeric, day date, origin date);

create function contracting_bonus.money(p_org uuid, p_from date, p_to date) returns setof contracting_bonus.money_row
language sql stable security definer set search_path = pg_catalog, public as $$
  with t as materialized (select public.staff_bd_lo(p_from) lo, public.staff_bd_lo(p_to + 1) hi, contracting_bonus.org_branches(p_org) br),
  ws as materialized (select w.id from clinic_reception.workspaces w, t where w.mode = 'live' and coalesce(w.branch_id, public.default_branch_id()) = any(t.br)),
  -- credit notes and cancelled services: the day they were approved
  cn as materialized (
    select r.subject_id invoice_id, r.amount, coalesce((select min(j.created_at) from clinic_reception.journal j where j.workspace_id = r.workspace_id and j.source_id = r.id), r.created_at) at
      from clinic_reception.requests r join ws on ws.id = r.workspace_id where r.kind in ('credit_note', 'service_void') and r.status = 'approved'),
  touched as (
    select a.invoice_id from clinic_reception.allocations a join ws on ws.id = a.workspace_id, t where a.source in ('payment', 'credit') and a.created_at >= t.lo and a.created_at < t.hi
    union select cn.invoice_id from cn, t where cn.at >= t.lo and cn.at < t.hi),
  inv as (
    select i.id, i.order_id, i.amount, i.amount - coalesce(i.payer_amount, 0) due,
           coalesce(ap.payer_entity_id, (select k.entity_id from public.contracting_entity_contracts k where k.id = ap.payer_contract_id),
                    (select e.contracting_entity_id from clinic_reception.claims c join clinic_reception.entities e on e.id = c.entity_id where c.invoice_id = i.id)) entity
      from touched x join clinic_reception.invoices i on i.id = x.invoice_id
      join clinic_reception.visits v on v.id = i.visit_id join clinic_reception.appointments ap on ap.id = v.appointment_id),
  net as (
    select inv.*, least(p.before, greatest(inv.due - n.before, 0)) n0, least(p.after, greatest(inv.due - n.after, 0)) n1, p.last_before, p.last_in, n.last_in back_in
      from inv, t,
      lateral (select coalesce(sum(a.amount) filter (where a.created_at < t.lo), 0) before, coalesce(sum(a.amount) filter (where a.created_at < t.hi), 0) after,
                      max(a.created_at) filter (where a.created_at < t.lo) last_before, max(a.created_at) filter (where a.created_at >= t.lo and a.created_at < t.hi) last_in
                 from clinic_reception.allocations a where a.invoice_id = inv.id and a.source in ('payment', 'credit')) p,
      lateral (select coalesce(sum(cn.amount) filter (where cn.at < t.lo), 0) before, coalesce(sum(cn.amount) filter (where cn.at < t.hi), 0) after,
                      max(cn.at) filter (where cn.at >= t.lo and cn.at < t.hi) last_in from cn where cn.invoice_id = inv.id) n
     where inv.entity is not null),
  credit as (
    select k.id claim_id, r.amount, r.created_at at from clinic_finance.insurance_claim_receipts r join clinic_finance.insurance_claims k on k.id = r.claim_id, t where r.created_at >= t.lo and r.created_at < t.hi
    union all
    select k.id, x.amount, coalesce(x.reviewed_at, x.created_at) from clinic_finance.insurance_actions x join clinic_finance.insurance_claims k on k.id = x.claim_id, t
     where x.kind = 'payment' and x.status = 'approved' and coalesce(x.reviewed_at, x.created_at) >= t.lo and coalesce(x.reviewed_at, x.created_at) < t.hi),
  cr as (
    select z.amount, z.at, coalesce(ct.entity_id, de.contracting_entity_id, si.entity_id) entity, di.order_id, di.amount total
      from credit z join clinic_finance.insurance_claims k on k.id = z.claim_id
      left join public.contracting_entity_contracts ct on ct.id = k.contract_id
      left join clinic_reception.claims dc on dc.id = k.desk_claim_id left join clinic_reception.entities de on de.id = dc.entity_id left join clinic_reception.invoices di on di.id = dc.invoice_id
      left join clinic_finance.entity_service_invoices si on si.invoice_id = k.invoice_id left join clinic_finance.invoices fi on fi.id = k.invoice_id, t
     where coalesce(clinic_finance.desk_claim_branch(k.desk_claim_id), fi.branch_id, public.default_branch_id()) = any(t.br)
    union all  -- a claim paid at the desk before it was linked to the accounts
    select q.amount, q.at, e.contracting_entity_id, i.order_id, i.amount from (
        select r.subject_id, r.amount, coalesce((select min(j.created_at) from clinic_reception.journal j where j.workspace_id = r.workspace_id and j.source_id = r.id), r.created_at) at
          from clinic_reception.requests r join ws on ws.id = r.workspace_id where r.kind = 'claim_payment' and r.status = 'approved') q
      join clinic_reception.claims c on c.id = q.subject_id join clinic_reception.entities e on e.id = c.entity_id join clinic_reception.invoices i on i.id = c.invoice_id, t
     where q.at >= t.lo and q.at < t.hi),
  al as (
    select entity, 'cash' channel, n1 - n0 amount, order_id, amount total, case when n1 > n0 then last_in else back_in end at, last_before origin from net where n1 <> n0
    union all select entity, 'credit', amount, order_id, total, at, null from cr where entity is not null)
  select coalesce(e.merged_into, e.id), al.channel, round(al.amount, 2), round(coalesce(c.fees * s.share, 0), 2), round(coalesce(c.supplies * s.share, 0), 2),
         clinic_reception.business_day(coalesce(al.at, al.origin)), case when al.amount < 0 then clinic_reception.business_day(al.origin) end
    from al join public.contracting_entities e on e.id = al.entity
    cross join lateral (select greatest(least(al.amount / nullif(al.total, 0), 1), 0) share) s
    left join lateral clinic_finance.order_direct_costs(al.order_id) c on al.amount > 0 and al.order_id is not null
$$;

-- new contracts: the first contract of an entity, started on or after the first approved month
create function contracting_bonus.activations(p_org uuid, p_month date)
returns table(contract_id uuid, entity_id uuid, entity text, admin_id uuid, started date, collected numeric, need numeric, reached boolean, amount numeric, granted_month date)
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v contracting_bonus.versions%rowtype; f date := contracting_bonus.first_month(p_org); br uuid[] := contracting_bonus.org_branches(p_org);
  last_ date := least((p_month + interval '1 month - 1 day')::date, clinic_reception.business_day(now())); m contracting_bonus.money_row[];
begin
  select * into v from contracting_bonus.versions where id = contracting_bonus.version_for(p_org, p_month); if not found or last_ < f then return; end if;
  if not exists (select 1 from public.contracting_entity_contracts k join public.contracting_entities e on e.id = k.entity_id and e.branch_id = any(br) where k.start_date between f and last_) then return; end if;
  select array_agg(x) into m from contracting_bonus.money(p_org, f, last_) x;
  return query
  select k.id, e.id, e.name, contracting_bonus.follower(p_org, e.id, last_), k.start_date, c.got, v.activation_after, c.got >= v.activation_after,
         least(greatest(case when v.activation_rule = 'manager' then coalesce(aa.amount, v.activation_min) else v.activation_min end, v.activation_min), v.activation_max), g.month
    from public.contracting_entity_contracts k join public.contracting_entities e on e.id = k.entity_id and e.branch_id = any(br) and e.merged_into is null
    cross join lateral (select coalesce(sum(x.amount), 0) got from unnest(m) x where x.entity_id = e.id and x.day >= k.start_date) c
    left join contracting_bonus.activation_amounts aa on aa.org_id = p_org and aa.contract_id = k.id
    left join lateral (select cl.month from contracting_bonus.grants gr join contracting_bonus.closes cl on cl.id = gr.close_id where gr.org_id = p_org and gr.contract_id = k.id and gr.released_at is null) g on true
   where k.start_date between f and last_ and k.status in ('active', 'expired')
     and not exists (select 1 from public.contracting_entity_contracts o join public.contracting_entities oe on oe.id = o.entity_id
                      where coalesce(oe.merged_into, oe.id) = e.id and o.id <> k.id and o.status not in ('negotiating', 'rejected') and (o.start_date, o.id) < (k.start_date, k.id))
   order by k.start_date, e.name;
end $$;

-- ───────────────────────── the calculation, line by line ─────────────────────────
create function contracting_bonus.calc(p_org uuid, p_month date, p_only uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v contracting_bonus.versions%rowtype; last_ date := (p_month + interval '1 month - 1 day')::date; m contracting_bonus.money_row[]; act jsonb; p record; out_ jsonb := '[]';
  tg numeric; cash numeric; cred numeric; cb numeric; rb numeric; cv numeric; rv numeric; st contracting_bonus.steps%rowtype; nx contracting_bonus.steps%rowtype; ln jsonb; tot numeric; r record; w numeric; cl contracting_bonus.closes%rowtype; state text;
begin
  select * into v from contracting_bonus.versions where id = contracting_bonus.version_for(p_org, p_month); if not found then return null; end if;
  select coalesce(array_agg(x), '{}') into m from contracting_bonus.money(p_org, p_month, last_) x;
  select coalesce(jsonb_agg(to_jsonb(a)), '[]') into act from contracting_bonus.activations(p_org, p_month) a where a.reached and a.granted_month is null;
  for p in select mb.admin_id, a.name from contracting_bonus.members mb join public.admins a on a.id = mb.admin_id
            where mb.org_id = p_org and (p_only is null or mb.admin_id = p_only)
              and (mb.active or exists (select 1 from contracting_bonus.assignments s where s.org_id = p_org and s.admin_id = mb.admin_id and s.cancelled_at is null and s.from_day <= last_ and (s.to_day is null or s.to_day >= p_month)))
            order by a.name, mb.admin_id loop
    tg := contracting_bonus.target_for(p_org, p.admin_id, p_month); ln := '[]'; tot := 0; st := null; nx := null;
    select coalesce(sum(x.amount) filter (where x.channel = 'cash'), 0), coalesce(sum(x.amount) filter (where x.channel = 'credit'), 0),
           coalesce(sum(case when v.deduct_fees then x.fees else 0 end + case when v.deduct_supplies then x.supplies else 0 end) filter (where x.channel = 'cash'), 0),
           coalesce(sum(case when v.deduct_fees then x.fees else 0 end + case when v.deduct_supplies then x.supplies else 0 end) filter (where x.channel = 'credit'), 0)
      into cash, cred, cb, rb from unnest(m) x where x.amount > 0 and contracting_bonus.follower(p_org, x.entity_id, x.day) = p.admin_id;
    if tg is not null then
      -- compared as amounts, never as a rounded percent
      select * into st from contracting_bonus.steps s where s.version_id = v.id and (cash + cred) * 100 >= s.from_percent * tg order by s.from_percent desc limit 1;
      select * into nx from contracting_bonus.steps s where s.version_id = v.id and (cash + cred) * 100 < s.from_percent * tg order by s.from_percent limit 1;
    end if;
    cv := round(greatest(cash - cb, 0) * coalesce(st.cash_rate, 0) / 100, 2); rv := round(greatest(cred - rb, 0) * coalesce(st.credit_rate, 0) / 100, 2);
    ln := ln || jsonb_build_object('k', 'cash', 'collected', cash, 'costs', cb, 'base', greatest(cash - cb, 0), 'rate', coalesce(st.cash_rate, 0), 'value', cv)
             || jsonb_build_object('k', 'credit', 'collected', cred, 'costs', rb, 'base', greatest(cred - rb, 0), 'rate', coalesce(st.credit_rate, 0), 'value', rv);
    tot := cv + rv;
    -- returned after its month: at the rate the first month really gave
    for r in select x.channel, date_trunc('month', x.origin)::date om, (v.clawback_days is null or x.day - x.origin <= v.clawback_days) inside, sum(-x.amount) amount
               from unnest(m) x where x.amount < 0 and contracting_bonus.follower(p_org, x.entity_id, x.origin) = p.admin_id group by 1, 2, 3 order by 2, 1, 3 desc loop
      select * into cl from contracting_bonus.closes c where c.org_id = p_org and c.admin_id = p.admin_id and c.month = r.om and c.status = 'waiting';
      state := case when not v.clawback then 'off' when not r.inside then 'late' when cl.id is not null then 'deducted' when r.om < contracting_bonus.first_month(p_org) then 'before' else 'open' end;
      w := case when state = 'deducted' then round(r.amount * case r.channel when 'cash' then cl.cash_eff else cl.credit_eff end, 2) else 0 end;
      ln := ln || jsonb_build_object('k', 'clawback', 'channel', r.channel, 'month', r.om, 'amount', r.amount, 'state', state, 'value', -w); tot := tot - w;
    end loop;
    for r in select x->>'entity' entity, x->>'contract_id' cid, (x->>'amount')::numeric amount, (x->>'collected')::numeric got from jsonb_array_elements(act) x where (x->>'admin_id')::uuid = p.admin_id loop
      ln := ln || jsonb_build_object('k', 'activation', 'entity', r.entity, 'contract_id', r.cid, 'collected', r.got, 'value', r.amount); tot := tot + r.amount;
    end loop;
    select c.* into cl from contracting_bonus.closes c where c.org_id = p_org and c.admin_id = p.admin_id and c.status = 'waiting' and c.month < p_month order by c.month desc limit 1;
    if coalesce(cl.carry, 0) > 0 then ln := ln || jsonb_build_object('k', 'carry', 'month', cl.month, 'value', -cl.carry); tot := tot - cl.carry; end if;
    out_ := out_ || jsonb_build_object('admin_id', p.admin_id, 'name', p.name, 'target', tg, 'cash', cash, 'credit', cred, 'collected', cash + cred,
      'percent', case when tg is not null then trunc((cash + cred) * 100 / tg, 2) end,
      'step', case when st.version_id is not null then jsonb_build_object('from', st.from_percent, 'cash', st.cash_rate, 'credit', st.credit_rate) end,
      'next', case when nx.version_id is not null then jsonb_build_object('from', nx.from_percent, 'cash', nx.cash_rate, 'credit', nx.credit_rate, 'left', ceil((nx.from_percent * tg / 100 - cash - cred) * 100) / 100) end,
      'lines', ln, 'total', greatest(tot, 0), 'carry', greatest(-tot, 0),
      'cash_eff', case when cash > 0 then round(cv / cash, 8) else 0 end, 'credit_eff', case when cred > 0 then round(rv / cred, 8) else 0 end);
  end loop;
  return jsonb_build_object('version', contracting_bonus.version_json(v.id), 'people', out_,
    'unassigned', case when p_only is null then (select jsonb_build_object('amount', coalesce(sum(q.amount), 0), 'entities', coalesce(jsonb_agg(jsonb_build_object('id', q.entity_id, 'name', e.name, 'amount', q.amount) order by q.amount desc), '[]'))
       from (select x.entity_id, sum(x.amount) amount from unnest(m) x where x.amount > 0 and contracting_bonus.follower(p_org, x.entity_id, x.day) is null group by 1) q join public.contracting_entities e on e.id = q.entity_id) end);
end $$;

create function contracting_bonus.version_json(p_id uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select to_jsonb(v) - 'org_id' - 'proposed_by' - 'decided_by' || jsonb_build_object('proposed_by', a.name, 'decided_by', d.name,
    'steps', (select coalesce(jsonb_agg(jsonb_build_object('from', s.from_percent, 'cash', s.cash_rate, 'credit', s.credit_rate) order by s.from_percent), '[]') from contracting_bonus.steps s where s.version_id = v.id))
    from contracting_bonus.versions v join public.admins a on a.id = v.proposed_by left join public.admins d on d.id = v.decided_by where v.id = p_id $$;

-- claims sent and not paid yet: shown, never counted
create function contracting_bonus.open_claims(p_org uuid, p_admin uuid default null) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('entity', z.name, 'amount', z.due) order by z.due desc), '[]') from (
    select e.name, sum(clinic_finance.claim_due(k.id)) due
      from clinic_finance.insurance_claims k
      left join public.contracting_entity_contracts ct on ct.id = k.contract_id left join clinic_reception.claims dc on dc.id = k.desk_claim_id left join clinic_reception.entities de on de.id = dc.entity_id
      left join clinic_finance.entity_service_invoices si on si.invoice_id = k.invoice_id left join clinic_finance.invoices fi on fi.id = k.invoice_id
      join public.contracting_entities e0 on e0.id = coalesce(ct.entity_id, de.contracting_entity_id, si.entity_id) join public.contracting_entities e on e.id = coalesce(e0.merged_into, e0.id)
     where coalesce(k.status, '') <> 'cancelled' and coalesce(clinic_finance.desk_claim_branch(k.desk_claim_id), fi.branch_id, public.default_branch_id()) = any(contracting_bonus.org_branches(p_org))
       and (p_admin is null or contracting_bonus.follower(p_org, e.id, clinic_reception.business_day(now())) = p_admin)
     group by e.id, e.name) z where z.due > 0 $$;

create function contracting_bonus.month_arg(p_month date) returns date language sql stable security definer set search_path = pg_catalog, public as $$
  select least(coalesce(date_trunc('month', p_month)::date, contracting_bonus.this_month()), contracting_bonus.this_month()) $$;

-- the figures of a month: the kept ones when it is closed, else counted now
create function contracting_bonus.people(p_org uuid, p_month date, p_only uuid default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare k jsonb;
begin
  if exists (select 1 from contracting_bonus.closes c where c.org_id = p_org and c.month = p_month and c.status = 'waiting' and (p_only is null or c.admin_id = p_only)) then
    select jsonb_build_object('version', contracting_bonus.version_json((array_agg(c.version_id))[1]), 'closed_at', max(c.closed_at), 'people', jsonb_agg(c.snapshot || jsonb_build_object('status', c.status) order by c.snapshot->>'name', c.admin_id)) into k
      from contracting_bonus.closes c where c.org_id = p_org and c.month = p_month and c.status = 'waiting' and (p_only is null or c.admin_id = p_only);
    return k;
  end if;
  return contracting_bonus.calc(p_org, p_month, p_only);
end $$;

-- ───────────────────────── what the screens read ─────────────────────────
-- scope-decision: public.contracting_bonus_state = delegated
-- the entity of the branch he works in; «all branches» → only that a branch must be chosen, and nothing about any entity
create function public.contracting_bonus_state() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.active_branch_id() is null then (select coalesce(jsonb_agg(jsonb_build_object('pick', true)), '[]') from (select 1 from contracting_bonus.settings s where contracting_bonus.right_in(s.org_id) is not null limit 1) z)
  else (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', e.name_ar, 'kind', e.kind, 'enabled', s.enabled, 'role', r.role, 'member', exists (select 1 from contracting_bonus.members m where m.org_id = e.id and m.admin_id = public.my_admin_id() and m.active),
           'branches', contracting_bonus.org_branches(e.id)) order by e.sort, e.name_ar), '[]')
    from contracting_bonus.settings s join public.org_entities e on e.id = s.org_id cross join lateral (select contracting_bonus.role_in(e.id) role) r where r.role is not null) end $$;

-- scope-decision: public.contracting_bonus_my = own
create function public.contracting_bonus_my(p_org uuid, p_month date default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); mo date := contracting_bonus.month_arg(p_month); f date; k jsonb; b jsonb;
begin
  if contracting_bonus.role_in(p_org) is null and contracting_bonus.right_in(p_org) is not null then raise exception 'هذا الكيان ليس كيان الفرع الذي تعمل عليه الآن. اختر فرعه من «الفرع» أعلى الصفحة أولًا.' using errcode = '42501'; end if;
  if contracting_bonus.role_in(p_org) is null or not exists (select 1 from contracting_bonus.members where org_id = p_org and admin_id = me and active) then raise exception 'لست ضمن فريق تعاقدات هذا الكيان' using errcode = '42501'; end if;
  f := contracting_bonus.first_month(p_org);
  b := jsonb_build_object('month', mo, 'this_month', contracting_bonus.this_month(), 'first_month', f);
  if f is null or mo < f then return b || '{"before_start": true}'; end if;
  k := contracting_bonus.people(p_org, mo, me);
  return b || jsonb_build_object('me', k->'people'->0, 'version', k->'version', 'closed_at', k->'closed_at',
    'activations', (select coalesce(jsonb_agg(to_jsonb(a) - 'admin_id'), '[]') from contracting_bonus.activations(p_org, mo) a where a.admin_id = me),
    'open_claims', case when mo = contracting_bonus.this_month() then contracting_bonus.open_claims(p_org, me) else '[]' end);
end $$;

-- scope-decision: public.contracting_bonus_board = delegated
create function public.contracting_bonus_board(p_org uuid, p_month date default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare mo date := contracting_bonus.month_arg(p_month); f date; k jsonb; b jsonb; s contracting_bonus.settings%rowtype;
begin
  perform contracting_bonus.need_manager(p_org); f := contracting_bonus.first_month(p_org); select * into s from contracting_bonus.settings where org_id = p_org;
  b := jsonb_build_object('month', mo, 'this_month', contracting_bonus.this_month(), 'first_month', f, 'enabled', s.enabled, 'approver', public.report_target_is_approver(),
    'pending', jsonb_build_object('rates', exists (select 1 from contracting_bonus.versions where org_id = p_org and status = 'pending'), 'targets', (select count(*) from contracting_bonus.targets where org_id = p_org and status = 'pending')));
  if f is null or mo < f then return b || '{"before_start": true}'; end if;
  k := contracting_bonus.people(p_org, mo);
  return b || k || jsonb_build_object('last_closed', contracting_bonus.last_closed(p_org),
    'activations', (select coalesce(jsonb_agg(to_jsonb(a) || jsonb_build_object('admin', (select name from public.admins where id = a.admin_id))), '[]') from contracting_bonus.activations(p_org, mo) a),
    'open_claims', case when mo = contracting_bonus.this_month() then contracting_bonus.open_claims(p_org) else '[]' end);
end $$;

-- scope-decision: public.contracting_bonus_setup = delegated
create function public.contracting_bonus_setup(p_org uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare br uuid[]; s contracting_bonus.settings%rowtype;
begin
  perform contracting_bonus.need_manager(p_org); br := contracting_bonus.org_branches(p_org); select * into s from contracting_bonus.settings where org_id = p_org;
  return jsonb_build_object('enabled', s.enabled, 'approver', public.report_target_is_approver(), 'this_month', contracting_bonus.this_month(), 'last_closed', contracting_bonus.last_closed(p_org),
    'versions', (select coalesce(jsonb_agg(contracting_bonus.version_json(v.id) order by (v.status = 'pending') desc, v.starts_on desc, v.proposed_at desc), '[]') from contracting_bonus.versions v where v.org_id = p_org),
    'members', (select coalesce(jsonb_agg(jsonb_build_object('admin_id', m.admin_id, 'name', a.name, 'target', t.amount, 'target_month', t.month,
        'pending', (select jsonb_build_object('id', q.id, 'month', q.month, 'amount', q.amount) from contracting_bonus.targets q where q.org_id = p_org and q.admin_id = m.admin_id and q.status = 'pending' order by q.month limit 1),
        'history', (select coalesce(jsonb_agg(jsonb_build_object('month', h.month, 'amount', h.amount, 'status', h.status, 'at', h.proposed_at) order by h.proposed_at desc), '[]') from contracting_bonus.targets h where h.org_id = p_org and h.admin_id = m.admin_id)) order by a.name, m.admin_id), '[]')
      from contracting_bonus.members m join public.admins a on a.id = m.admin_id
      left join lateral (select x.amount, x.month from contracting_bonus.targets x where x.org_id = p_org and x.admin_id = m.admin_id and x.status = 'approved' order by (x.month <= contracting_bonus.this_month()) desc, abs(x.month - contracting_bonus.this_month()) limit 1) t on true
     where m.org_id = p_org and m.active),
    'candidates', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name) order by a.name), '[]') from public.admins a where contracting_bonus.may_join(br, a.id)
        and not exists (select 1 from contracting_bonus.members m where m.org_id = p_org and m.admin_id = a.id and m.active)),
    'entities', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', e.name, 'admin_id', x.admin_id, 'from', x.from_day) order by (x.admin_id is not null), e.name), '[]') from public.contracting_entities e
        left join contracting_bonus.assignments x on x.org_id = p_org and x.contracting_entity_id = e.id and x.to_day is null and x.cancelled_at is null
       where e.branch_id = any(br) and e.merged_into is null and coalesce(e.entity_kind, '') <> 'closed'));
end $$;

-- an active account with the contracting role that works in a branch of this entity. Another entity's person is refused.
create function contracting_bonus.may_join(p_branches uuid[], p_admin uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.admins a where a.id = p_admin and a.active
    and (a.role = 'contract_manager' or exists (select 1 from public.admin_extra_roles r where r.admin_id = a.id and r.role = 'contract_manager'))
    and (exists (select 1 from public.admin_branches ab where ab.admin_id = a.id and ab.branch_id = any(p_branches))
         or (public.default_branch_id() = any(p_branches) and not exists (select 1 from public.admin_branches ab where ab.admin_id = a.id)))) $$;

-- ───────────────────────── what the manager and the owner write ─────────────────────────
create function contracting_bonus.num(p jsonb, k text, p_label text, p_null boolean default false) returns numeric language plpgsql immutable set search_path = pg_catalog as $$
declare s text := replace(btrim(coalesce(p->>k, '')), ',', '');
begin
  if s = '' and p_null then return null; end if;
  if s !~ '^[0-9]{1,11}([.][0-9]{1,3})?$' then raise exception 'اكتب رقمًا صحيحًا في «%»', p_label; end if;
  return s::numeric;
end $$;

-- scope-decision: public.contracting_bonus_act = delegated
create function public.contracting_bonus_act(p_org uuid, p_action text, p jsonb default '{}') returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := contracting_bonus.need_manager(p_org); boss boolean := public.report_target_is_approver(); s contracting_bonus.settings%rowtype; v contracting_bonus.versions%rowtype; t contracting_bonus.targets%rowtype;
  br uuid[] := contracting_bonus.org_branches(p_org); mo date; f date := contracting_bonus.first_month(p_org); lc date := contracting_bonus.last_closed(p_org); a uuid; e uuid; d date; x record; k jsonb; q jsonb; n int; amt numeric; id_ uuid; tot numeric; pf numeric := 0; pc numeric := 0; pr numeric := 0;
begin
  p := coalesce(p, '{}');
  select * into s from contracting_bonus.settings where org_id = p_org for update;                   -- one change at a time in an entity
  if p_action in ('switch', 'rates_decide', 'target_decide') and not boss then raise exception 'هذا الإجراء للمالك فقط' using errcode = '42501'; end if;

  if p_action = 'switch' then
    if coalesce((p->>'on')::boolean, false) and f is null then raise exception 'اعتمد نسب البونص أولًا'; end if;
    update contracting_bonus.settings set enabled = coalesce((p->>'on')::boolean, false), changed_by = me, changed_at = now() where org_id = p_org;

  elsif p_action = 'rates_save' then
    d := date_trunc('month', (p->>'starts_on')::date)::date;
    if d is null then raise exception 'اختر شهر البداية'; end if;
    if lc is not null and d <= lc then raise exception 'الشهر مُغلق. اختر شهرًا بعد آخر شهر مُغلق'; end if;
    if jsonb_typeof(p->'steps') is distinct from 'array' or jsonb_array_length(p->'steps') not between 1 and 8 then raise exception 'أدخل شريحة واحدة على الأقل'; end if;
    if coalesce(p->>'activation_rule', 'min') not in ('min', 'manager') then raise exception 'اختر طريقة تحديد المكافأة'; end if;
    if contracting_bonus.num(p, 'activation_max', 'أعلى مكافأة') < contracting_bonus.num(p, 'activation_min', 'أقل مكافأة') then raise exception 'أعلى مكافأة أقل من أقل مكافأة'; end if;
    if contracting_bonus.num(p, 'activation_after', 'أقل تحصيل') <= 0 then raise exception 'أقل تحصيل يجب أن يكون أكبر من صفر'; end if;
    amt := contracting_bonus.num(p, 'clawback_days', 'مدة الاسترداد', true); if amt is not null and (amt <> trunc(amt) or amt not between 1 and 1000) then raise exception 'مدة الاسترداد بالأيام، من 1 إلى 1000'; end if;
    update contracting_bonus.versions set status = 'replaced', decided_by = me, decided_at = now() where org_id = p_org and status = 'pending';
    insert into contracting_bonus.versions(org_id, starts_on, deduct_fees, deduct_supplies, clawback, clawback_days, activation_min, activation_max, activation_after, activation_rule, proposed_by)
      values (p_org, d, coalesce((p->>'deduct_fees')::boolean, true), coalesce((p->>'deduct_supplies')::boolean, true), coalesce((p->>'clawback')::boolean, true), amt::int, contracting_bonus.num(p, 'activation_min', 'أقل مكافأة'),
              contracting_bonus.num(p, 'activation_max', 'أعلى مكافأة'), contracting_bonus.num(p, 'activation_after', 'أقل تحصيل'), coalesce(p->>'activation_rule', 'min'), me) returning * into v;

    for x in select contracting_bonus.num(j, 'from', 'المحقق من') f, contracting_bonus.num(j, 'cash', 'نسبة النقدي') c, contracting_bonus.num(j, 'credit', 'نسبة الآجل') r from jsonb_array_elements(p->'steps') with ordinality z(j, o) order by o loop
      if x.f <= 0 or x.f > 1000 or x.f <> round(x.f, 2) then raise exception 'بداية الشريحة نسبة مئوية من التارجت'; end if;
      if x.c > 20 or x.r > 20 then raise exception 'النسبة أعلى من المسموح. راجع الرقم'; end if;
      if x.f <= pf or x.c < pc or x.r < pr then raise exception 'رتّب الشرائح من الأقل إلى الأعلى'; end if;
      insert into contracting_bonus.steps values (v.id, x.f, x.c, x.r); pf := x.f; pc := x.c; pr := x.r;
    end loop;

  elsif p_action = 'rates_decide' then
    select * into v from contracting_bonus.versions where id = (p->>'id')::uuid and org_id = p_org and status = 'pending'; if not found then raise exception 'لا توجد نسب تنتظر الاعتماد'; end if;
    if coalesce((p->>'ok')::boolean, false) then
      if lc is not null and v.starts_on <= lc then raise exception 'الشهر مُغلق. اختر شهرًا بعد آخر شهر مُغلق'; end if;
      update contracting_bonus.versions set status = 'replaced', decision_note = 'استُبدلت بنسب جديدة لنفس الشهر' where org_id = p_org and starts_on = v.starts_on and status = 'approved';
      update contracting_bonus.versions set status = 'approved', decided_by = me, decided_at = now() where id = v.id;
    else
      if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update contracting_bonus.versions set status = 'rejected', decided_by = me, decided_at = now(), decision_note = left(btrim(p->>'reason'), 500) where id = v.id;
    end if;

  elsif p_action = 'member' then
    a := (p->>'admin_id')::uuid;
    if coalesce((p->>'on')::boolean, true) then
      if not contracting_bonus.may_join(br, a) then raise exception 'اختر موظف تعاقدات من نفس الكيان'; end if;
      insert into contracting_bonus.members(org_id, admin_id, changed_by) values (p_org, a, me) on conflict (org_id, admin_id) do update set active = true, changed_by = me, changed_at = now();
    else
      if exists (select 1 from contracting_bonus.assignments where org_id = p_org and admin_id = a and to_day is null and cancelled_at is null) then raise exception 'انقل جهات الموظف إلى زميل أولًا'; end if;
      update contracting_bonus.members set active = false, changed_by = me, changed_at = now() where org_id = p_org and admin_id = a;
    end if;

  elsif p_action = 'target' then
    a := (p->>'admin_id')::uuid; mo := date_trunc('month', (p->>'month')::date)::date; amt := contracting_bonus.num(p, 'amount', 'التارجت الشهري');
    if mo is null or amt <= 0 or amt <> round(amt, 2) then raise exception 'أدخل شهر البداية ومبلغ التارجت'; end if;
    if lc is not null and mo <= lc then raise exception 'الشهر مُغلق. اختر شهرًا بعد آخر شهر مُغلق'; end if;
    if not exists (select 1 from contracting_bonus.members where org_id = p_org and admin_id = a and active) then raise exception 'الموظف ليس ضمن الفريق'; end if;
    update contracting_bonus.targets set status = 'replaced', decided_by = me, decided_at = now() where org_id = p_org and admin_id = a and month = mo and (status = 'pending' or (boss and status = 'approved'));
    insert into contracting_bonus.targets(org_id, admin_id, month, amount, status, proposed_by, decided_by, decided_at)
      values (p_org, a, mo, amt, case when boss then 'approved' else 'pending' end, me, case when boss then me end, case when boss then now() end);

  elsif p_action = 'target_decide' then
    select * into t from contracting_bonus.targets where id = (p->>'id')::uuid and org_id = p_org and status = 'pending'; if not found then raise exception 'لا يوجد تارجت ينتظر الاعتماد'; end if;
    if lc is not null and t.month <= lc then raise exception 'الشهر مُغلق. اختر شهرًا بعد آخر شهر مُغلق'; end if;
    if coalesce((p->>'ok')::boolean, false) then
      update contracting_bonus.targets set status = 'replaced', decided_by = me, decided_at = now() where org_id = p_org and admin_id = t.admin_id and month = t.month and status = 'approved';
      update contracting_bonus.targets set status = 'approved', decided_by = me, decided_at = now() where id = t.id;
    else update contracting_bonus.targets set status = 'rejected', decided_by = me, decided_at = now() where id = t.id; end if;

  elsif p_action = 'assign' then
    e := (p->>'entity_id')::uuid; a := nullif(p->>'admin_id', '')::uuid; d := (p->>'from_day')::date;
    if d is null then raise exception 'اختر تاريخ البداية'; end if;
    if lc is not null and d <= (lc + interval '1 month - 1 day')::date then raise exception 'التاريخ داخل شهر مُغلق'; end if;
    if not exists (select 1 from public.contracting_entities c where c.id = e and c.branch_id = any(br) and c.merged_into is null) then raise exception 'الجهة ليست ضمن هذا الكيان'; end if;
    if a is not null and not exists (select 1 from contracting_bonus.members where org_id = p_org and admin_id = a and active) then raise exception 'الموظف ليس ضمن الفريق'; end if;
    update contracting_bonus.assignments set cancelled_at = now() where org_id = p_org and contracting_entity_id = e and cancelled_at is null and from_day >= d;
    update contracting_bonus.assignments set to_day = d - 1 where org_id = p_org and contracting_entity_id = e and cancelled_at is null and (to_day is null or to_day >= d);
    if a is not null then insert into contracting_bonus.assignments(org_id, contracting_entity_id, admin_id, from_day, created_by) values (p_org, e, a, d, me); end if;

  elsif p_action = 'activation_amount' then
    mo := contracting_bonus.month_arg((p->>'month')::date); select * into v from contracting_bonus.versions where id = contracting_bonus.version_for(p_org, mo);
    if v.activation_rule is distinct from 'manager' then raise exception 'المكافأة محددة في الإعداد ولا تُعدَّل لكل عقد'; end if;
    amt := contracting_bonus.num(p, 'amount', 'المكافأة'); id_ := (p->>'contract_id')::uuid;
    if amt not between v.activation_min and v.activation_max then raise exception 'المكافأة من % إلى %', v.activation_min, v.activation_max; end if;
    if not exists (select 1 from contracting_bonus.activations(p_org, mo) z where z.contract_id = id_ and z.granted_month is null) then raise exception 'العقد غير موجود أو احتُسبت مكافأته'; end if;
    insert into contracting_bonus.activation_amounts(org_id, contract_id, amount, set_by) values (p_org, id_, amt, me) on conflict (org_id, contract_id) do update set amount = excluded.amount, set_by = me, set_at = now();

  elsif p_action = 'close' then
    mo := date_trunc('month', (p->>'month')::date)::date;
    if not s.enabled then raise exception 'فعّل الشاشة أولًا'; end if;
    if f is null or mo is null or mo < f then raise exception 'الشهر قبل بداية العمل بالبونص'; end if;
    if mo >= contracting_bonus.this_month() then raise exception 'يُغلق الشهر بعد نهايته'; end if;
    if exists (select 1 from contracting_bonus.closes where org_id = p_org and month = mo and status = 'waiting') then raise exception 'الشهر مُغلق وينتظر الاعتماد'; end if;
    if exists (select 1 from contracting_bonus.targets where org_id = p_org and month <= mo and status = 'pending') then raise exception 'يوجد تارجت ينتظر الاعتماد'; end if;
    if exists (select 1 from contracting_bonus.versions where org_id = p_org and starts_on <= mo and status = 'pending') then raise exception 'توجد نسب تنتظر الاعتماد لهذا الشهر'; end if;
    if mo > f and exists (select 1 from contracting_bonus.targets where org_id = p_org and month < mo and status = 'approved')
       and not exists (select 1 from contracting_bonus.closes where org_id = p_org and month = (mo - interval '1 month')::date and status = 'waiting') then raise exception 'أغلق الشهر السابق أولًا'; end if;
    k := contracting_bonus.calc(p_org, mo);
    select coalesce(sum((j->>'total')::numeric), 0), count(*) into tot, n from jsonb_array_elements(k->'people') j where j->>'target' is not null;
    if n = 0 then raise exception 'لا يوجد موظف له تارجت معتمد في هذا الشهر'; end if;
    if tot is distinct from contracting_bonus.num(p, 'total', 'إجمالي البونص') then raise exception 'تغيّرت الأرقام أثناء المراجعة. حدّث الشاشة وراجعها'; end if;
    for q in select j from jsonb_array_elements(k->'people') j where j->>'target' is not null loop
      insert into contracting_bonus.closes(org_id, admin_id, month, version_id, total, carry, cash_eff, credit_eff, snapshot, closed_by)
        values (p_org, (q->>'admin_id')::uuid, mo, (k->'version'->>'id')::uuid, (q->>'total')::numeric, (q->>'carry')::numeric, (q->>'cash_eff')::numeric, (q->>'credit_eff')::numeric, q, me) returning id into id_;
      insert into contracting_bonus.grants(org_id, contract_id, close_id, amount) select p_org, (l->>'contract_id')::uuid, id_, (l->>'value')::numeric from jsonb_array_elements(q->'lines') l where l->>'k' = 'activation';
    end loop;

  elsif p_action = 'reopen' then
    mo := date_trunc('month', (p->>'month')::date)::date;
    if lc is null or mo is distinct from lc then raise exception 'يُعاد فتح آخر شهر مُغلق فقط'; end if;
    if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب إعادة الفتح'; end if;
    update contracting_bonus.grants g set released_at = now() from contracting_bonus.closes c where c.id = g.close_id and c.org_id = p_org and c.month = mo and c.status = 'waiting' and g.released_at is null;
    update contracting_bonus.closes set status = 'reopened', reopened_by = me, reopened_at = now(), reopen_reason = left(btrim(p->>'reason'), 500) where org_id = p_org and month = mo and status = 'waiting';

  else raise exception 'إجراء غير معروف'; end if;
  insert into contracting_bonus.log(org_id, actor_id, action, detail) values (p_org, me, p_action, p);
  return jsonb_build_object('ok', true);
end $$;

-- the inner functions: for nobody but the five public ones
-- grant-decision: contracting_bonus.org_branches
-- grant-decision: contracting_bonus.right_in
-- grant-decision: contracting_bonus.role_in
-- grant-decision: contracting_bonus.need_manager
-- grant-decision: contracting_bonus.this_month
-- grant-decision: contracting_bonus.first_month
-- grant-decision: contracting_bonus.version_for
-- grant-decision: contracting_bonus.target_for
-- grant-decision: contracting_bonus.follower
-- grant-decision: contracting_bonus.last_closed
-- grant-decision: contracting_bonus.money
-- grant-decision: contracting_bonus.activations
-- grant-decision: contracting_bonus.calc
-- grant-decision: contracting_bonus.version_json
-- grant-decision: contracting_bonus.open_claims
-- grant-decision: contracting_bonus.month_arg
-- grant-decision: contracting_bonus.people
-- grant-decision: contracting_bonus.may_join
-- grant-decision: contracting_bonus.num
do $$ declare r record; begin
  for r in select p.oid::regprocedure f from pg_proc p where p.pronamespace = 'contracting_bonus'::regnamespace loop execute format('revoke all on function %s from public, anon, authenticated', r.f); end loop;
end $$;
revoke all on function public.contracting_bonus_state() from public, anon;
grant execute on function public.contracting_bonus_state() to authenticated;
revoke all on function public.contracting_bonus_my(uuid, date) from public, anon;
grant execute on function public.contracting_bonus_my(uuid, date) to authenticated;
revoke all on function public.contracting_bonus_board(uuid, date) from public, anon;
grant execute on function public.contracting_bonus_board(uuid, date) to authenticated;
revoke all on function public.contracting_bonus_setup(uuid) from public, anon;
grant execute on function public.contracting_bonus_setup(uuid) to authenticated;
revoke all on function public.contracting_bonus_act(uuid, text, jsonb) from public, anon;
grant execute on function public.contracting_bonus_act(uuid, text, jsonb) to authenticated;

-- each table says at which level it lives (20261229500000)
do $$ begin if to_regprocedure('public.branch_rule_set(text,text,text)') is not null then
  perform public.branch_rule_set('contracting_bonus.settings', 'entity'); perform public.branch_rule_set('contracting_bonus.versions', 'entity'); perform public.branch_rule_set('contracting_bonus.steps', 'parent');
  perform public.branch_rule_set('contracting_bonus.members', 'entity'); perform public.branch_rule_set('contracting_bonus.targets', 'entity'); perform public.branch_rule_set('contracting_bonus.assignments', 'entity');
  perform public.branch_rule_set('contracting_bonus.closes', 'entity'); perform public.branch_rule_set('contracting_bonus.grants', 'entity'); perform public.branch_rule_set('contracting_bonus.activation_amounts', 'entity');
  perform public.branch_rule_set('contracting_bonus.log', 'entity');
end if; end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body 20261229900000_contracting_bonus <<<

insert into _r(ok, what) select not exists (select * from _state except select * from pg_temp.state()), 'no existing function, right or column changed';
insert into _r(ok, what) select count(*) > 0 and not bool_or(enabled), 'OFF for every entity: ' || count(*) from contracting_bonus.settings;
insert into _r(ok, what) select (select count(*) from contracting_bonus.steps) = 0 and (select count(*) from contracting_bonus.versions) = 0, 'no rate is written';
insert into _r(ok, what) select count(*) = 0, 'every new table has row security, the write wall, and no right for the app' from pg_class c where c.relnamespace = 'contracting_bonus'::regnamespace and c.relkind = 'r'
  and (not c.relrowsecurity or not exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall') or has_table_privilege('authenticated', c.oid, 'select, insert, update, delete') or has_table_privilege('anon', c.oid, 'select, insert, update, delete'));
insert into _r(ok, what) select bool_and(not has_function_privilege('anon', p.oid, 'execute')) and count(*) = 5, 'five functions, none for a visitor' from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname ~ '^contracting_bonus_';

-- ── the money read, against the same tables read simply ──
create temp table _v(k text primary key, v uuid) on commit drop;
insert into _v select 'org', public.entity_of(public.default_branch_id());
insert into _v select 'other', e.id from public.org_entities e where e.id <> (select v from _v where k = 'org') and exists (select 1 from contracting_bonus.settings s where s.org_id = e.id) order by e.sort limit 1;
create temp table _m on commit drop as select s.org_id, x.* from contracting_bonus.settings s, lateral contracting_bonus.money(s.org_id, contracting_bonus.this_month() - 40, contracting_bonus.this_month() + 40) x;
insert into _r(ok, what) select true, 'INFO collections read in about two months: cash ' || count(*) filter (where channel = 'cash') || ', credit ' || count(*) filter (where channel = 'credit') || ', entities ' || count(distinct entity_id) from _m;
insert into _r(ok, what) select coalesce((select sum(amount) from _m where org_id = (select v from _v where k = 'org')), 0)
  = coalesce((select sum(x.amount) from contracting_bonus.money((select v from _v where k = 'org'), contracting_bonus.this_month() - 40, contracting_bonus.this_month() + 9) x), 0) + coalesce((select sum(x.amount) from contracting_bonus.money((select v from _v where k = 'org'), contracting_bonus.this_month() + 10, contracting_bonus.this_month() + 40) x), 0),
  'two halves of a period make the whole';
insert into _r(ok, what) select coalesce((select sum(amount) from _m where channel = 'credit'), 0) <= coalesce((select sum(r.amount) from clinic_finance.insurance_claim_receipts r where r.created_at >= public.staff_bd_lo(contracting_bonus.this_month() - 40)), 0)
  + coalesce((select sum(a.amount) from clinic_finance.insurance_actions a where a.kind = 'payment' and a.status = 'approved' and coalesce(a.reviewed_at, a.created_at) >= public.staff_bd_lo(contracting_bonus.this_month() - 40)), 0)
  + coalesce((select sum(q.amount) from clinic_reception.requests q where q.kind = 'claim_payment' and q.status = 'approved'), 0), 'credit is never more than what the entities paid';
insert into _r(ok, what) select coalesce((select sum(amount) from _m where channel = 'cash'), 0) <= coalesce((select sum(a.amount) from clinic_reception.allocations a where a.source in ('payment', 'credit') and a.created_at >= public.staff_bd_lo(contracting_bonus.this_month() - 40)), 0), 'cash is never more than what the desk received';

-- ── invented people ──
do $p$ declare x record; a uuid; u uuid; other uuid; begin
  select b.id into other from public.inventory_branches b where public.entity_of(b.id) = (select v from _v where k = 'other') limit 1;
  for x in select * from (values ('boss', 'super_admin', public.default_branch_id()), ('one', 'contract_manager', public.default_branch_id()), ('two', 'contract_manager', public.default_branch_id()), ('far', 'contract_manager', other)) q(k, r, b) loop
    if x.b is null then continue; end if; a := gen_random_uuid(); u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'cbn-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(id, user_id, name, email, role, active) values (a, u, 'تجربة ' || x.k || ' (rollback)', 'cbn-' || left(u::text, 8) || '@invalid.test', x.r, true);
    insert into public.admin_branches(admin_id, branch_id) values (a, x.b); insert into public.admin_active_branch(admin_id, branch_id) values (a, x.b);   -- the branch he works in
    insert into _v values ('u.' || x.k, u), ('a.' || x.k, a);
  end loop; insert into public.report_target_approvers(admin_id) select v from _v where k = 'a.boss'; end $p$;
create function pg_temp.v(p text) returns uuid language sql as $$ select v from _v where k = p $$;
create function pg_temp.act(a text, p jsonb) returns text language plpgsql as $$ begin perform public.contracting_bonus_act(pg_temp.v('org'), a, p); return 'ok'; exception when raise_exception or insufficient_privilege then return sqlerrm; end $$;
create function pg_temp.board(m date) returns jsonb language sql as $$ select public.contracting_bonus_board(pg_temp.v('org'), m) $$;

do $x$ declare mo date := contracting_bonus.this_month(); pm date := (contracting_bonus.this_month() - interval '1 month')::date; b jsonb; r record; got numeric; t numeric; bad int := 0; done int := 0; e uuid; st text; tot numeric; s jsonb; t0 timestamptz; begin
  perform pg_temp.sign(pg_temp.v('u.one')); insert into _r(ok, what) values (public.contracting_bonus_state() = '[]', 'OFF: the team sees nothing');
  perform pg_temp.sign(pg_temp.v('u.boss')); insert into _r(ok, what) values (jsonb_array_length(public.contracting_bonus_state()) = 1 and public.contracting_bonus_state()->0->>'id' = pg_temp.v('org')::text, 'OFF: a super admin can prepare it, for the entity of his branch only');
  if pg_temp.v('other') is not null then begin perform public.contracting_bonus_setup(pg_temp.v('other')); st := 'opened'; exception when insufficient_privilege then st := 'refused'; end; insert into _r(ok, what) values (st = 'refused', 'the other entity is refused while he works in this one'); end if;
  update public.admin_active_branch set branch_id = null where admin_id = pg_temp.v('a.boss'); insert into _r(ok, what) values (public.contracting_bonus_state() = '[{"pick": true}]' and pg_temp.act('switch', '{"on": true}') <> 'ok', 'all branches: choose one first, nothing is saved');
  update public.admin_active_branch set branch_id = public.default_branch_id() where admin_id = pg_temp.v('a.boss');
  perform pg_temp.act('rates_save', jsonb_build_object('starts_on', pm, 'steps', '[{"from":75,"cash":1,"credit":0.5},{"from":90,"cash":2,"credit":1},{"from":100,"cash":3,"credit":1.5}]'::jsonb, 'deduct_fees', false, 'deduct_supplies', false, 'activation_min', 10, 'activation_max', 20, 'activation_after', 1000000000));
  st := pg_temp.act('rates_decide', jsonb_build_object('id', (select id from contracting_bonus.versions where status = 'pending'), 'ok', true)); insert into _r(ok, what) values (st = 'ok', 'rates proposed and approved');
  insert into _r(ok, what) values (pg_temp.act('member', jsonb_build_object('admin_id', pg_temp.v('a.one'))) = 'ok' and pg_temp.act('member', jsonb_build_object('admin_id', pg_temp.v('a.two'))) = 'ok', 'two members added');
  if pg_temp.v('a.far') is not null then insert into _r(ok, what) values (pg_temp.act('member', jsonb_build_object('admin_id', pg_temp.v('a.far'))) <> 'ok', 'a person of the other entity is refused'); end if;
  insert into _r(ok, what) values (pg_temp.act('switch', '{"on": true}') = 'ok', 'ON, inside this test only');
  for e in select distinct m.entity_id from _m m join public.contracting_entities c on c.id = m.entity_id and public.entity_of(c.branch_id) = pg_temp.v('org') where m.org_id = pg_temp.v('org') loop
    if pg_temp.act('assign', jsonb_build_object('entity_id', e, 'admin_id', pg_temp.v('a.one'), 'from_day', pm - 60)) <> 'ok' then bad := bad + 1; end if; done := done + 1; end loop;
  insert into _r(ok, what) values (bad = 0, 'entities given to the invented employee: ' || done);
  t0 := clock_timestamp(); b := pg_temp.board(mo); insert into _r(ok, what) values (extract(epoch from clock_timestamp() - t0) < 5, 'the month opens in ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms');
  -- the edges, on the real collections of the busier month
  select (p->>'collected')::numeric, z.m into got, mo from (values (contracting_bonus.this_month()), (pm)) z(m), lateral jsonb_array_elements(pg_temp.board(z.m)->'people') p where p->>'admin_id' = pg_temp.v('a.one')::text order by 1 desc limit 1;
  if coalesce(got, 0) < 100 then insert into _r(ok, what) values (null, 'INFO no collection to try the edges on'); else bad := 0;
    for r in select * from (values (74.99, null::numeric), (75, 75), (89.99, 75), (90, 90), (99.99, 90), (100, 100), (150, 100)) q(p, f) loop
      t := case when r.p in (75, 90, 100, 150) then floor(got * 10000 / r.p) / 100 else ceil(got * 10000 / r.p) / 100 end;
      perform pg_temp.act('target', jsonb_build_object('admin_id', pg_temp.v('a.one'), 'month', pm, 'amount', round(t, 2)::text));
      select p into s from jsonb_array_elements(pg_temp.board(mo)->'people') p where p->>'admin_id' = pg_temp.v('a.one')::text; if (s->'step'->>'from')::numeric is distinct from r.f then bad := bad + 1; end if; end loop;
    insert into _r(ok, what) values (bad = 0, 'seven step edges on real collections, wrong: ' || bad); end if;
  perform pg_temp.act('target', jsonb_build_object('admin_id', pg_temp.v('a.one'), 'month', pm, 'amount', '1000')); perform pg_temp.act('target', jsonb_build_object('admin_id', pg_temp.v('a.two'), 'month', pm, 'amount', '1000'));
  insert into _r(ok, what) values (pg_temp.act('close', jsonb_build_object('month', contracting_bonus.this_month(), 'total', '0')) <> 'ok', 'a running month cannot be closed');
  select coalesce(sum((p->>'total')::numeric), 0) into tot from jsonb_array_elements(pg_temp.board(pm)->'people') p where p->>'target' is not null; st := pg_temp.act('close', jsonb_build_object('month', pm, 'total', tot::text));
  insert into _r(ok, what) values (st = 'ok' and (select count(*) from contracting_bonus.closes where status = 'waiting') = 2, 'last month closed: waiting for approval');
  insert into _r(ok, what) values (pg_temp.act('pay', '{}') <> 'ok' and pg_temp.act('approve', '{}') <> 'ok', 'there is nothing that approves or pays');
  perform pg_temp.sign(pg_temp.v('u.two')); s := public.contracting_bonus_my(pg_temp.v('org'), pm); insert into _r(ok, what) values (s->'me'->>'admin_id' = pg_temp.v('a.two')::text and position(pg_temp.v('a.one')::text in s::text) = 0, 'an employee reads only his own month'); bad := 0;
  begin perform pg_temp.board(pm); exception when insufficient_privilege then bad := bad + 1; end; begin perform public.contracting_bonus_setup(pg_temp.v('org')); exception when insufficient_privilege then bad := bad + 1; end; if pg_temp.act('target', '{}') <> 'ok' then bad := bad + 1; end if;
  if pg_temp.v('u.far') is not null then perform pg_temp.sign(pg_temp.v('u.far')); end if; begin perform public.contracting_bonus_my(pg_temp.v('other'), pm); exception when insufficient_privilege then bad := bad + 1; end;
  insert into _r(ok, what) values (bad = 4, 'team, setup, change and another entity refused: ' || bad || ' of 4');
  perform pg_temp.sign(pg_temp.v('u.boss')); insert into _r(ok, what) values (pg_temp.act('reopen', jsonb_build_object('month', pm, 'reason', 'dry run')) = 'ok', 'opened again with a reason'); perform pg_temp.sign(null);
end $x$;
insert into _r(ok, what) select (select v from _money) = pg_temp.money_rows(), 'no entry, no payment, no claim, no contract was added or removed';

-- >>> rollback 20261229900000_contracting_bonus >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regnamespace('contracting_bonus') is null then raise exception 'الملف غير مطبق'; end if;
  if exists (select 1 from contracting_bonus.closes where status = 'waiting') then raise exception 'توجد شهور مُغلقة تنتظر الاعتماد. لا يمكن الرجوع تلقائيًا'; end if;
  if to_regclass('public.branch_rules') is not null then delete from public.branch_rules where table_name like 'contracting\_bonus.%'; end if;
end $$;
drop function public.contracting_bonus_state(), public.contracting_bonus_my(uuid, date), public.contracting_bonus_board(uuid, date), public.contracting_bonus_setup(uuid), public.contracting_bonus_act(uuid, text, jsonb);
drop schema contracting_bonus cascade;
notify pgrst, 'reload schema';
-- <<< rollback 20261229900000_contracting_bonus <<<
insert into _r(ok, what) select not exists ((select * from _state except select * from pg_temp.state()) union all (select * from pg_temp.state() except select * from _state)) and to_regnamespace('contracting_bonus') is null, 'the rollback puts everything back exactly';
insert into _r(ok, what) select clock_timestamp() - t < interval '60 seconds', 'seconds: ' || round(extract(epoch from clock_timestamp() - t)) from _t0;

select n, case when what like 'INFO%' then 'INFO' when ok then 'PASS' when ok is null then 'FAIL (null)' else 'FAIL' end result, what from _r order by 1;
rollback;
