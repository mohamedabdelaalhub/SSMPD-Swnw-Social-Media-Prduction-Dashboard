-- Live dry-run of 20261214170000_exceptional_discount_doctor_waiver — ONE transaction ending in ROLLBACK (nothing kept).
-- Isolated fixture made inside the transaction: ONE throwaway reception patient, TWO throwaway arrived appointments + open visits, and
-- five «ordered» service lines on them (no execution, no collection, no invoice, no ledger line). A real active doctor agreement (rate > 0,
-- linked to an active PERCENT finance contract), its doctor, its service and the live Sono workspace are only BORROWED (read); the
-- contract term created here references that contract and is rolled back. No real patient, visit, order, contract or payout is touched.
-- Roles (the real accounts, as the screens call the RPC): a plain reception member with «book» (maker), the financial manager
-- (≤ 50% approval, term request), the general manager (refused > 50% / refused to confirm a waiver / term approval), the super admin
-- (> 50% approval, records the doctor's confirmation with a reference), and the doctor himself when his account is linked
-- (clinic_people.people.admin_id → doctor_key); without a linked account that one check says so (the PGlite test proves it).
-- Output: one table + «999 all checks».
begin;
set local statement_timeout = '120s';
create temp table lr_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table lr_ctx(k text primary key, v uuid) on commit drop;
create temp table lr_num(k text primary key, v numeric) on commit drop;
create function pg_temp.lr_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.lr_call(ws uuid, a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_line_relief(ws, a, p, gen_random_uuid());
  perform set_config('role', 'postgres', true); return r;
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
create function pg_temp.lr_v(k text) returns uuid language sql as $f$ select v from lr_ctx where lr_ctx.k = $1 $f$;
do $pre$
declare ws uuid; ru uuid; ra uuid; fu uuid; gu uuid; su uuid; du uuid; ag record; v_pt uuid; ap1 uuid; ap2 uuid; v1 uuid; v2 uuid; v_o uuid; i int; err text; err2 text; v_snap jsonb;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select xr_a.id, xr_a.user_id into ra, ru from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.admin_id = xr_a.id and m.workspace_id = ws and 'book' = any(m.capabilities))
   order by xr_a.created_at limit 1;
  select user_id into fu from public.admins where active and user_id is not null and role = 'financial_manager' and id <> ra order by created_at limit 1;
  select user_id into gu from public.admins where active and user_id is not null and role = 'general_manager' and id <> ra order by created_at limit 1;
  select user_id into su from public.admins where active and user_id is not null and role = 'super_admin' and id <> ra order by created_at limit 1;
  -- a real agreement with a fee: active, rate > 0, linked to an active percent contract, its doctor has a doctor_key, its service is priced
  -- (prefer one whose doctor has a linked account)
  select a.provider_id, a.rate, a.finance_contract_id, a.service_code, s.id service_id, s.price, s.name, s.department, pr.doctor_key,
         (select pp.admin_id from clinic_people.people pp where pp.doctor_key = pr.doctor_key and pp.admin_id is not null limit 1) doc_admin
    into ag
    from clinic_reception.doctor_agreements a
    join clinic_reception.providers pr on pr.id = a.provider_id and pr.active and nullif(btrim(coalesce(pr.doctor_key, '')), '') is not null
    join clinic_finance.doctor_contracts c on c.id = a.finance_contract_id and c.status = 'active' and c.fee_kind = 'percent'
     and (now() at time zone 'Africa/Cairo')::date between c.valid_from and c.valid_to
    join clinic_reception.services s on s.workspace_id = a.workspace_id and s.code = a.service_code and s.active and s.price >= 100
   where a.workspace_id = ws and a.status = 'active' and a.rate > 0 and (now() at time zone 'Africa/Cairo')::date between a.valid_from and a.valid_to
     and coalesce(s.pricing_evidence->>'source', '') <> 'offer'
   order by (select pp.admin_id from clinic_people.people pp where pp.doctor_key = pr.doctor_key and pp.admin_id is not null limit 1) is null, a.rate desc, s.price desc
   limit 1;
  if ag.doc_admin is not null then select user_id into du from public.admins where id = ag.doc_admin and active; end if;
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DRY-LR-' || left(gen_random_uuid()::text, 6), 'مريض تجربة خصم استثنائي — يتلغي', '', ra) returning id into v_pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, v_pt, ag.provider_id, ag.service_id, now(), now() + interval '15 minutes', 'arrived', ra) returning id into ap1;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, v_pt, ag.provider_id, ag.service_id, now() + interval '20 minutes', now() + interval '35 minutes', 'arrived', ra) returning id into ap2;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, ap1, v_pt, 'open', ra, now()) returning id into v1;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, ap2, v_pt, 'open', ra, now()) returning id into v2;
    v_snap := jsonb_build_object('code', ag.service_code, 'name', ag.name || ' (تجربة)', 'department', ag.department, 'bom', '[]'::jsonb);
    for i in 1 .. 4 loop
      insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
        values (ws, v1, ag.service_id, ag.provider_id, ag.price, v_snap, 'ordered', ra) returning id into v_o;
      insert into lr_ctx values ('o' || i, v_o);
    end loop;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      values (ws, v2, ag.service_id, ag.provider_id, ag.price, v_snap, 'ordered', ra) returning id into v_o;
    insert into lr_ctx values ('o5', v_o);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  -- the insurance / entity payer line: flagged AFTER its order exists (the arrival quote trigger would need a live price list —
  -- payer_arrival only fires on the order insert), so no entity contract / price list is needed; own block so it cannot stop the rest
  begin
    update clinic_reception.appointments set payer_kind = 'contract' where id = ap2;
  exception when others then err2 := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into lr_res(chk, ok, detail) values ('00 fixture (1 throwaway patient, 2 open visits, 5 ordered lines; a real agreement with a fee; reception / FM / GM / SA)',
    err is null and ws is not null and ru is not null and fu is not null and gu is not null and su is not null and ag.provider_id is not null and (select count(*) = 5 from lr_ctx where k like 'o%'),
    coalesce(err, 'rate ' || coalesce(ag.rate::text, '-') || ' price ' || coalesce(ag.price::text, '-') || case when du is null then ' — doctor account NOT linked' else ' — doctor account linked' end || coalesce(' — payer flag: ' || err2, '')));
  insert into lr_ctx values ('ws', ws), ('ru', ru), ('fu', fu), ('gu', gu), ('su', su), ('du', du), ('contract', ag.finance_contract_id), ('v1', v1);
  insert into lr_num values ('rate', ag.rate), ('price', ag.price), ('cap', clinic_reception.booking_discount_max());
  insert into lr_ctx select 'code:' || ag.service_code, null;
  insert into lr_res(chk, ok, detail) values ('01 before: the RPC does not exist', to_regprocedure('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)') is null, 'to_regprocedure');
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.line_reliefs') is not null or to_regclass('clinic_reception.line_relief_saved_defs') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.fee_rate(uuid,uuid,numeric)') is null or to_regprocedure('clinic_reception.platform_cut(uuid,numeric)') is null
     or to_regprocedure('clinic_reception.referral_cut(uuid)') is null or to_regprocedure('clinic_reception.order_is_offer(uuid)') is null
     or to_regprocedure('clinic_reception.booking_discount_max()') is null or to_regprocedure('clinic_reception.access(uuid,text)') is null
     or to_regprocedure('public.report_my_doctor_keys()') is null or to_regprocedure('public.money_scope()') is null
     or to_regclass('clinic_reception.discount_requests') is null or to_regclass('clinic_finance.doctor_contracts') is null then
    raise exception 'المتطلبات ناقصة: fee_rate / platform_cut / referral_cut / order_is_offer / booking_discount_max / report_my_doctor_keys / money_scope / discount_requests / doctor_contracts'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'doctor_agreements' and column_name = 'finance_contract_id')
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'providers' and column_name = 'doctor_key')
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'doctor_contracts' and column_name = 'fee_kind') then
    raise exception 'المتطلبات ناقصة: doctor_agreements.finance_contract_id / providers.doctor_key / doctor_contracts.fee_kind'; end if;
end $$;

create table clinic_reception.line_relief_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.line_relief_saved_defs enable row level security;
revoke all on clinic_reception.line_relief_saved_defs from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ tables
create table clinic_reception.line_reliefs (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  order_id uuid not null references clinic_reception.orders(id),
  kind text not null check (kind in ('discount', 'waiver')),
  percent numeric(5,2) not null check (percent > 0 and percent <= 100),   -- discount: the requested %; waiver: the doctor share as % of the line
  amount numeric(14,2) not null check (amount >= 0),                     -- the money of this relief on the line (gross × percent)
  gross numeric(14,2) not null check (gross > 0),                         -- line price × quantity when filed
  provider_id uuid references clinic_reception.providers(id),            -- waiver: the doctor who gives up his share
  band text check (band in ('manager', 'owner')),                         -- discount: who may approve
  reason text not null check (length(btrim(reason)) between 5 and 300),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  confirm_mode text check (confirm_mode in ('doctor', 'recorded')),       -- waiver: confirmed by the doctor himself / recorded by the super admin
  confirm_ref text check (confirm_ref is null or length(confirm_ref) <= 300),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  decided_by uuid references public.admins(id),
  decided_at timestamptz,
  decision_note text check (decision_note is null or length(decision_note) <= 300),
  token uuid not null,
  unique (created_by, token),
  check ((kind = 'discount' and band is not null and provider_id is null) or (kind = 'waiver' and band is null and provider_id is not null)),
  check (decided_by is null or decided_by <> created_by or (kind = 'waiver' and confirm_mode = 'doctor')),
  check (status <> 'approved' or kind = 'discount' or confirm_mode is not null));
create unique index line_reliefs_one_live on clinic_reception.line_reliefs(order_id, kind) where status in ('pending', 'approved');
create index line_reliefs_ws_status on clinic_reception.line_reliefs(workspace_id, status);
alter table clinic_reception.line_reliefs enable row level security;
revoke all on clinic_reception.line_reliefs from public, anon, authenticated;

create table clinic_finance.doctor_fee_waiver_terms (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references clinic_finance.doctor_contracts(id),
  doctor_key text,
  service_code text not null check (length(btrim(service_code)) between 1 and 60),
  valid_from date not null,
  ended_on date,
  reason text not null check (length(btrim(reason)) between 5 and 300),
  status text not null default 'pending' check (status in ('pending', 'active', 'rejected', 'cancelled', 'ended')),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  decided_by uuid references public.admins(id),
  decided_at timestamptz,
  decision_note text check (decision_note is null or length(decision_note) <= 300),
  ended_by uuid references public.admins(id),
  token uuid not null,
  unique (created_by, token),
  check (decided_by is null or decided_by <> created_by),
  check (ended_on is null or ended_on >= valid_from));
create unique index doctor_fee_waiver_terms_one_live on clinic_finance.doctor_fee_waiver_terms(contract_id, service_code) where status in ('pending', 'active');
alter table clinic_finance.doctor_fee_waiver_terms enable row level security;
revoke all on clinic_finance.doctor_fee_waiver_terms from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ helpers
-- the owner's numbers in ONE place: the manager band ends at 50%; above it the super admin only
create function clinic_reception.line_relief_limits() returns jsonb language sql immutable as $$
  select jsonb_build_object('manager_max', 50) $$;
revoke all on function clinic_reception.line_relief_limits() from public, anon, authenticated;

create function clinic_reception.line_relief_can_approve(p_percent numeric) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('super_admin')
    or (p_percent <= (clinic_reception.line_relief_limits()->>'manager_max')::numeric and (public.has_role('general_manager') or public.has_role('financial_manager')))) $$;
revoke all on function clinic_reception.line_relief_can_approve(numeric) from public, anon, authenticated;

-- the caller is the doctor of this provider (his own account: clinic_people.people.admin_id → doctor_key)
create function clinic_reception.line_relief_is_doctor(p_provider uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and exists (select 1 from clinic_reception.providers pr
     where pr.id = p_provider and nullif(btrim(coalesce(pr.doctor_key, '')), '') is not null
       and pr.doctor_key in (select k from public.report_my_doctor_keys() k)) $$;
revoke all on function clinic_reception.line_relief_is_doctor(uuid) from public, anon, authenticated;

-- accounts roles for the contract terms
create function clinic_reception.line_relief_finance(p_decide boolean) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager')
    or (not p_decide and public.has_role('accountant'))) $$;
revoke all on function clinic_reception.line_relief_finance(boolean) from public, anon, authenticated;

-- why a line cannot take an exceptional discount / a waiver (null = it can)
create function clinic_reception.line_relief_block(p_order uuid) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; ap jsonb; mine numeric; quoted boolean := false;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found then return 'الخدمة مش موجودة'; end if;
  if o.status <> 'ordered' then return 'الخدمة اتنفذت أو اتلغت — الخصم والتنازل قبل التحصيل بس'; end if;
  if o.entitlement_id is not null then return 'خدمة باكج بسعرها المتعاقد عليه'; end if;
  if coalesce(o.price, 0) * coalesce(o.quantity, 1) <= 0 then return 'الخدمة مالهاش سعر'; end if;
  if clinic_reception.order_is_offer(o.id) then return 'السعر ده عرض — مفيش خصم تاني عليه'; end if;
  select to_jsonb(a) into ap from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = o.visit_id;
  if to_regclass('clinic_reception.order_quotes') is not null then
    execute 'select exists (select 1 from clinic_reception.order_quotes q where q.order_id = $1)' into quoted using o.id;
  end if;
  if quoted or coalesce(ap->>'payer_kind', '') = 'contract' then return 'خدمة على جهة تعاقد / تأمين — مفيش خصم استثنائي ولا تنازل عليها'; end if;
  select coalesce(sum(r.percent), 0) into mine from clinic_reception.line_reliefs r where r.order_id = o.id and r.status = 'approved';
  if coalesce(o.discount, 0) > mine or nullif(ap->>'discount_kind', '') is not null
     or exists (select 1 from clinic_reception.discount_requests dr where dr.order_id = o.id and dr.status in ('pending', 'approved') and dr.percent > 0) then
    return 'الخدمة عليها خصم تاني — مفيش خصمين على نفس الخدمة'; end if;
  return null;
end $$;
revoke all on function clinic_reception.line_relief_block(uuid) from public, anon, authenticated;

-- the doctor's share of the line today: the execution formula on the net after the centre's exceptional discount (p_centre %)
create function clinic_reception.line_relief_share(p_order uuid, p_centre numeric) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; ag clinic_reception.doctor_agreements%rowtype; v_gross numeric; v_net numeric; v_rate numeric; v_share numeric;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found then return jsonb_build_object('gross', 0, 'share', 0); end if;
  v_gross := round(o.price * o.quantity, 2);
  select * into ag from clinic_reception.doctor_agreements x
   where x.workspace_id = o.workspace_id and x.provider_id = o.provider_id and x.service_code = o.snapshot->>'code' and x.status = 'active'
     and (now() at time zone 'Africa/Cairo')::date between x.valid_from and x.valid_to
   order by x.valid_from desc limit 1;
  if not found then return jsonb_build_object('gross', v_gross, 'share', 0, 'rate', null); end if;
  v_net := round(v_gross * (1 - coalesce(p_centre, 0) / 100), 2);
  v_rate := coalesce(clinic_reception.fee_rate(o.id, ag.finance_contract_id, ag.rate), 0);
  v_share := least(v_net, round(greatest(0, v_net - clinic_reception.platform_cut(o.id, v_net) - clinic_reception.referral_cut(o.id)) * v_rate / 100, 2));
  return jsonb_build_object('gross', v_gross, 'share', v_share, 'rate', v_rate, 'percent', case when v_gross > 0 then round(v_share * 100 / v_gross, 2) else 0 end);
end $$;
revoke all on function clinic_reception.line_relief_share(uuid, numeric) from public, anon, authenticated;

-- the line's discount = the approved reliefs (centre + doctor); nothing else may be on it (line_relief_block)
create function clinic_reception.line_relief_apply(p_order uuid) returns numeric
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v numeric;
begin
  select coalesce(sum(percent), 0) into v from clinic_reception.line_reliefs where order_id = p_order and status = 'approved';
  if v > 100 then raise exception 'الخصم الاستثنائي + تنازل الطبيب أكتر من سعر الخدمة'; end if;
  update clinic_reception.orders set discount = v where id = p_order and status = 'ordered';
  if not found then raise exception 'الخدمة اتنفذت أو اتلغت — الطلب ماينفعش يتطبق'; end if;
  return v;
end $$;
revoke all on function clinic_reception.line_relief_apply(uuid) from public, anon, authenticated;

-- the doctor fee is waived for this order (confirmed line waiver of the executing doctor, or an active contract term on the service)
create function clinic_reception.fee_waived(p_order uuid, p_contract uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.line_reliefs r join clinic_reception.orders o on o.id = r.order_id
                  where r.order_id = p_order and r.kind = 'waiver' and r.status = 'approved' and r.provider_id = o.provider_id)
      or (p_contract is not null and exists (
           select 1 from clinic_finance.doctor_fee_waiver_terms t join clinic_reception.orders o on o.id = p_order
            where t.contract_id = p_contract and t.service_code = o.snapshot->>'code' and t.status in ('active', 'ended')
              and t.valid_from <= (coalesce(o.completed_at, now()) at time zone 'Africa/Cairo')::date
              and (t.ended_on is null or (coalesce(o.completed_at, now()) at time zone 'Africa/Cairo')::date < t.ended_on))) $$;
revoke all on function clinic_reception.fee_waived(uuid, uuid) from public, anon, authenticated;

-- no other discount request on a line with a pending / approved relief
create function clinic_reception.line_relief_no_other_discount() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if coalesce(new.percent, 0) > 0 and exists (select 1 from clinic_reception.line_reliefs r where r.order_id = new.order_id and r.status in ('pending', 'approved')) then
    raise exception 'الخدمة دي عليها خصم استثنائي أو تنازل طبيب — مفيش خصم تاني عليها'; end if;
  return new;
end $$;
revoke all on function clinic_reception.line_relief_no_other_discount() from public, anon, authenticated;
create trigger line_relief_no_other_discount before insert on clinic_reception.discount_requests
  for each row execute function clinic_reception.line_relief_no_other_discount();

-- ------------------------------------------------------------------------------------------------ fee_rate (in place)
do $$
declare d text := pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure); p record; n int;
begin
  insert into clinic_reception.line_relief_saved_defs(name, def) values ('fee_rate', d);
  for p in select * from (values
      ('select coalesce((', 'select case when clinic_reception.fee_waived(p_order, p_contract) then 0::numeric else coalesce(('),
      ('), p_rate)', '), p_rate) end')) x(a, b) loop
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> 1 then raise exception 'fee_rate: السطر المتوقع موجود % مرة (لازم مرة واحدة): % (md5 %)', n, p.a, md5(d); end if;
    d := replace(d, p.a, p.b);
  end loop;
  execute d;
end $$;
revoke all on function clinic_reception.fee_rate(uuid, uuid, numeric) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ one relief as the screen shows it
create function clinic_reception.line_relief_json(r clinic_reception.line_reliefs, p_me uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', r.id, 'order_id', r.order_id, 'kind', r.kind, 'status', r.status, 'percent', r.percent, 'amount', r.amount, 'gross', r.gross,
    'band', r.band, 'reason', r.reason, 'confirm_mode', r.confirm_mode, 'confirm_ref', r.confirm_ref, 'decision_note', r.decision_note,
    'created_at', r.created_at, 'decided_at', r.decided_at, 'mine', r.created_by = p_me,
    'created_by_name', (select a.name from public.admins a where a.id = r.created_by), 'decided_by_name', (select a.name from public.admins a where a.id = r.decided_by),
    'doctor', (select pr.name from clinic_reception.providers pr where pr.id = r.provider_id)) $$;
revoke all on function clinic_reception.line_relief_json(clinic_reception.line_reliefs, uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the RPC
create function public.clinic_reception_line_relief(p_workspace uuid, p_action text, p_payload jsonb default '{}', p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'); me uuid := public.my_admin_id(); can_book boolean := false; o clinic_reception.orders%rowtype;
  r clinic_reception.line_reliefs%rowtype; t clinic_finance.doctor_fee_waiver_terms%rowtype; c clinic_finance.doctor_contracts%rowtype;
  why text; blk text; pct numeric; cap numeric := clinic_reception.booking_discount_max(); sh jsonb; centre numeric; tok uuid; ok boolean;
  v_from date; v_to date; today date := (now() at time zone 'Africa/Cairo')::date; money_all boolean := public.money_scope() = 'all'; out jsonb;
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if not exists (select 1 from clinic_reception.workspaces where id = p_workspace) then raise exception 'مساحة العمل مش موجودة'; end if;
  begin perform clinic_reception.access(p_workspace, 'book'); can_book := true; exception when others then can_book := false; end;
  tok := coalesce(p_token, nullif(p->>'token', '')::uuid);

  -- ---------------------------------------------------------------- reads
  if p_action = 'lines' then
    if not can_book and not money_all and not exists (select 1 from public.report_my_doctor_keys()) then
      raise exception 'الشاشة دي للاستقبال والإدارة والدكاترة' using errcode = '42501'; end if;
    return jsonb_build_object('cap', cap, 'limits', clinic_reception.line_relief_limits(), 'can_request', can_book, 'money', money_all,
      'approver', case when clinic_reception.line_relief_can_approve(100) then 'owner' when clinic_reception.line_relief_can_approve(1) then 'manager' end,
      'finance', clinic_reception.line_relief_finance(false), 'doctor', exists (select 1 from public.report_my_doctor_keys()),
      'lines', coalesce((select jsonb_agg(x.j order by x.opened_at desc, x.patient, x.created_at) from (
        select v.opened_at, pt.name patient, oo.created_at,
          jsonb_build_object('order_id', oo.id, 'visit_id', v.id, 'visit_no', v.visit_no, 'status', oo.status, 'patient', pt.name, 'file_no', pt.file_no,
            'service', coalesce(oo.snapshot->>'name', s.name), 'doctor', pr.name, 'provider_id', oo.provider_id, 'gross', round(oo.price * oo.quantity, 2), 'discount', oo.discount,
            'block', clinic_reception.line_relief_block(oo.id),
            'is_doctor', clinic_reception.line_relief_is_doctor(oo.provider_id),
            'waivable', oo.status = 'ordered' and coalesce((clinic_reception.line_relief_share(oo.id, coalesce((select rr.percent from clinic_reception.line_reliefs rr where rr.order_id = oo.id and rr.kind = 'discount' and rr.status = 'approved'), 0))->>'share')::numeric, 0) > 0,
            'share', case when (money_all or clinic_reception.line_relief_is_doctor(oo.provider_id)) and oo.status = 'ordered'
                          then clinic_reception.line_relief_share(oo.id, coalesce((select rr.percent from clinic_reception.line_reliefs rr where rr.order_id = oo.id and rr.kind = 'discount' and rr.status = 'approved'), 0)) end,
            'reliefs', coalesce((select jsonb_agg(clinic_reception.line_relief_json(rr, me) order by rr.created_at desc) from clinic_reception.line_reliefs rr where rr.order_id = oo.id), '[]'::jsonb)) j
          from clinic_reception.orders oo join clinic_reception.visits v on v.id = oo.visit_id
          join clinic_reception.patients pt on pt.id = v.patient_id left join clinic_reception.services s on s.id = oo.service_id
          left join clinic_reception.providers pr on pr.id = oo.provider_id
         where oo.workspace_id = p_workspace and oo.status <> 'cancelled'
           and ((v.status = 'open' and oo.status = 'ordered') or exists (select 1 from clinic_reception.line_reliefs rr where rr.order_id = oo.id and rr.created_at > now() - interval '3 days'))
           and (can_book or money_all or clinic_reception.line_relief_is_doctor(oo.provider_id))
         order by v.opened_at desc limit 300) x), '[]'::jsonb));
  end if;

  if p_action = 'pending' then
    return jsonb_build_object('items', coalesce((select jsonb_agg(clinic_reception.line_relief_json(rr, me) || jsonb_build_object(
          'patient', pt.name, 'file_no', pt.file_no, 'service', coalesce(oo.snapshot->>'name', s.name),
          'can_decide', rr.created_by <> me and ((rr.kind = 'discount' and clinic_reception.line_relief_can_approve(rr.percent))
                                                 or (rr.kind = 'waiver' and (clinic_reception.line_relief_is_doctor(rr.provider_id) or public.has_role('super_admin')))),
          'as_doctor', rr.kind = 'waiver' and clinic_reception.line_relief_is_doctor(rr.provider_id)) order by rr.created_at)
        from clinic_reception.line_reliefs rr join clinic_reception.orders oo on oo.id = rr.order_id join clinic_reception.visits v on v.id = oo.visit_id
        join clinic_reception.patients pt on pt.id = v.patient_id left join clinic_reception.services s on s.id = oo.service_id
       where rr.workspace_id = p_workspace and rr.status = 'pending'
         and (rr.created_by = me or (rr.kind = 'discount' and clinic_reception.line_relief_can_approve(rr.percent))
              or (rr.kind = 'waiver' and (clinic_reception.line_relief_is_doctor(rr.provider_id) or public.has_role('super_admin'))))), '[]'::jsonb),
      'terms', case when clinic_reception.line_relief_finance(false) then coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'contract_id', x.contract_id, 'doctor_key', x.doctor_key,
          'doctor', (select pr.name from clinic_reception.providers pr where pr.doctor_key = x.doctor_key order by pr.active desc limit 1),
          'service_code', x.service_code, 'valid_from', x.valid_from, 'reason', x.reason, 'mine', x.created_by = me,
          'can_decide', x.created_by <> me and clinic_reception.line_relief_finance(true)) order by x.created_at)
        from clinic_finance.doctor_fee_waiver_terms x where x.status = 'pending'), '[]'::jsonb) else '[]'::jsonb end);
  end if;

  if p_action = 'visit_split' then
    if not can_book and not money_all then raise exception 'مش متاح' using errcode = '42501'; end if;
    return (select jsonb_build_object('centre', coalesce(sum(rr.amount) filter (where rr.kind = 'discount'), 0), 'waiver', coalesce(sum(rr.amount) filter (where rr.kind = 'waiver'), 0),
              'lines', coalesce(jsonb_agg(jsonb_build_object('order_id', rr.order_id, 'kind', rr.kind, 'amount', rr.amount, 'percent', rr.percent)), '[]'::jsonb))
      from clinic_reception.line_reliefs rr join clinic_reception.orders oo on oo.id = rr.order_id
     where rr.workspace_id = p_workspace and rr.status = 'approved' and oo.status <> 'cancelled' and oo.visit_id = nullif(p->>'visit_id', '')::uuid);
  end if;

  if p_action = 'waived_lines' then
    v_from := coalesce(nullif(p->>'from', '')::date, date_trunc('month', today)::date); v_to := coalesce(nullif(p->>'to', '')::date, today);
    if v_to < v_from or v_to - v_from > 366 then raise exception 'الفترة من تاريخ لتاريخ (سنة بالكتير)'; end if;
    if not money_all and not exists (select 1 from public.report_my_doctor_keys()) then raise exception 'الكشف للحسابات والدكتور نفسه' using errcode = '42501'; end if;
    return jsonb_build_object('from', v_from, 'to', v_to, 'lines', coalesce((select jsonb_agg(z.j order by z.at desc) from (
        select coalesce(oo.completed_at, rr.decided_at) at, jsonb_build_object('order_id', oo.id, 'source', 'line', 'flag', 'تنازل عن أتعاب الخدمة دي',
          'executed', oo.status = 'completed', 'at', coalesce(oo.completed_at, rr.decided_at), 'patient', pt.name, 'file_no', pt.file_no,
          'service', coalesce(oo.snapshot->>'name', s.name), 'doctor', pr.name, 'doctor_key', pr.doctor_key, 'gross', rr.gross, 'waived', rr.amount,
          'doctor_fee', coalesce(oo.doctor_fee, 0), 'reason', rr.reason, 'confirm_mode', rr.confirm_mode, 'confirm_ref', rr.confirm_ref) j
          from clinic_reception.line_reliefs rr join clinic_reception.orders oo on oo.id = rr.order_id join clinic_reception.visits v on v.id = oo.visit_id
          join clinic_reception.patients pt on pt.id = v.patient_id left join clinic_reception.services s on s.id = oo.service_id
          join clinic_reception.providers pr on pr.id = rr.provider_id
         where rr.workspace_id = p_workspace and rr.kind = 'waiver' and rr.status = 'approved' and oo.status <> 'cancelled'
           and (coalesce(oo.completed_at, rr.decided_at) at time zone 'Africa/Cairo')::date between v_from and v_to
           and (money_all or pr.doctor_key in (select k from public.report_my_doctor_keys() k))
        union all
        select oo.completed_at, jsonb_build_object('order_id', oo.id, 'source', 'term', 'flag', 'تنازل دائم في العقد', 'executed', true, 'at', oo.completed_at,
          'patient', pt.name, 'file_no', pt.file_no, 'service', coalesce(oo.snapshot->>'name', s.name), 'doctor', pr.name, 'doctor_key', pr.doctor_key,
          'gross', round(oo.price * oo.quantity, 2), 'waived', null, 'doctor_fee', coalesce(oo.doctor_fee, 0), 'reason', tt.reason)
          from clinic_reception.orders oo join clinic_reception.doctor_agreements ag on ag.id = oo.agreement_id
          join clinic_finance.doctor_fee_waiver_terms tt on tt.contract_id = ag.finance_contract_id and tt.service_code = oo.snapshot->>'code' and tt.status in ('active', 'ended')
           and tt.valid_from <= (oo.completed_at at time zone 'Africa/Cairo')::date and (tt.ended_on is null or (oo.completed_at at time zone 'Africa/Cairo')::date < tt.ended_on)
          join clinic_reception.visits v on v.id = oo.visit_id join clinic_reception.patients pt on pt.id = v.patient_id
          left join clinic_reception.services s on s.id = oo.service_id join clinic_reception.providers pr on pr.id = oo.provider_id
         where oo.workspace_id = p_workspace and oo.status = 'completed' and (oo.completed_at at time zone 'Africa/Cairo')::date between v_from and v_to
           and not exists (select 1 from clinic_reception.line_reliefs rr where rr.order_id = oo.id and rr.kind = 'waiver' and rr.status = 'approved')
           and (money_all or pr.doctor_key in (select k from public.report_my_doctor_keys() k))) z), '[]'::jsonb));
  end if;

  if p_action = 'terms' then
    if not clinic_reception.line_relief_finance(false) then raise exception 'التنازل الدائم للحسابات بس' using errcode = '42501'; end if;
    return jsonb_build_object('can_decide', clinic_reception.line_relief_finance(true),
      'terms', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'contract_id', x.contract_id, 'doctor_key', x.doctor_key,
          'doctor', (select pr.name from clinic_reception.providers pr where pr.doctor_key = x.doctor_key order by pr.active desc limit 1),
          'service_code', x.service_code, 'service', (select sv.name from clinic_reception.services sv where sv.code = x.service_code order by sv.active desc limit 1),
          'valid_from', x.valid_from, 'ended_on', x.ended_on, 'status', x.status, 'reason', x.reason, 'decision_note', x.decision_note, 'mine', x.created_by = me,
          'created_by_name', (select a.name from public.admins a where a.id = x.created_by), 'decided_by_name', (select a.name from public.admins a where a.id = x.decided_by))
          order by (x.status = 'pending') desc, (x.status = 'active') desc, x.created_at desc) from clinic_finance.doctor_fee_waiver_terms x), '[]'::jsonb),
      'contracts', coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'doctor_key', k.doctor_key, 'rate', k.rate,
          'doctor', (select pr.name from clinic_reception.providers pr where pr.doctor_key = k.doctor_key order by pr.active desc limit 1),
          'scope', to_jsonb(k)->>'service_scope') order by k.doctor_key)
        from clinic_finance.doctor_contracts k where k.status = 'active' and k.fee_kind = 'percent' and today between k.valid_from and k.valid_to), '[]'::jsonb),
      'services', coalesce((select jsonb_agg(distinct jsonb_build_object('code', sv.code, 'name', sv.name)) from clinic_reception.services sv where sv.workspace_id = p_workspace and sv.active), '[]'::jsonb));
  end if;

  -- ---------------------------------------------------------------- line requests
  if p_action in ('discount_request', 'waiver_request') then
    if tok is null then raise exception 'مفتاح الطلب مطلوب'; end if;
    select * into r from clinic_reception.line_reliefs x where x.created_by = me and x.token = tok;
    if found then return clinic_reception.line_relief_json(r, me); end if;
    select * into o from clinic_reception.orders where id = nullif(p->>'order_id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'اختار الخدمة'; end if;
    why := btrim(coalesce(p->>'reason', ''));
    if length(why) < 5 then raise exception 'اكتب السبب (5 حروف على الأقل)'; end if;
    if length(why) > 300 then raise exception 'السبب طويل — 300 حرف بالكتير'; end if;
    blk := clinic_reception.line_relief_block(o.id);
    if blk is not null then raise exception '%', blk; end if;
    if p_action = 'discount_request' then
      if not can_book then raise exception 'طلب الخصم الاستثنائي من الاستقبال' using errcode = '42501'; end if;
      if exists (select 1 from clinic_reception.line_reliefs x where x.order_id = o.id and x.kind = 'discount' and x.status in ('pending', 'approved')) then
        raise exception 'الخدمة دي عليها طلب خصم استثنائي بالفعل'; end if;
      begin pct := round(nullif(btrim(coalesce(p->>'percent', '')), '')::numeric, 2); exception when others then pct := null; end;
      if pct is null or pct <= cap or pct > 100 then
        raise exception 'الخصم الاستثنائي فوق % ٪ لحد 100 ٪ — لحد % ٪ استخدم «خصم» العادي', trim_scale(cap), trim_scale(cap); end if;
      if pct + coalesce((select x.percent from clinic_reception.line_reliefs x where x.order_id = o.id and x.kind = 'waiver' and x.status = 'approved'), 0) > 100 then
        raise exception 'الخصم ده + تنازل الطبيب أكتر من سعر الخدمة'; end if;
      insert into clinic_reception.line_reliefs(workspace_id, order_id, kind, percent, amount, gross, band, reason, created_by, token)
        values (p_workspace, o.id, 'discount', pct, round(o.price * o.quantity * pct / 100, 2), round(o.price * o.quantity, 2),
                case when pct <= (clinic_reception.line_relief_limits()->>'manager_max')::numeric then 'manager' else 'owner' end, why, me, tok)
        returning * into r;
    else
      ok := clinic_reception.line_relief_is_doctor(o.provider_id);
      if not can_book and not ok then raise exception 'التنازل بيطلبه الاستقبال أو الدكتور نفسه' using errcode = '42501'; end if;
      if exists (select 1 from clinic_reception.line_reliefs x where x.order_id = o.id and x.kind = 'waiver' and x.status in ('pending', 'approved')) then
        raise exception 'الخدمة دي عليها تنازل بالفعل'; end if;
      centre := coalesce((select x.percent from clinic_reception.line_reliefs x where x.order_id = o.id and x.kind = 'discount' and x.status = 'approved'), 0);
      sh := clinic_reception.line_relief_share(o.id, centre);
      if coalesce((sh->>'share')::numeric, 0) <= 0 or coalesce((sh->>'percent')::numeric, 0) <= 0 then
        raise exception 'مفيش أتعاب للدكتور على الخدمة دي يتنازل عنها (مفيش عقد بنسبة، أو تنازل دائم في عقده)'; end if;
      insert into clinic_reception.line_reliefs(workspace_id, order_id, kind, percent, amount, gross, provider_id, reason, created_by, token,
                                                status, confirm_mode, decided_by, decided_at)
        values (p_workspace, o.id, 'waiver', (sh->>'percent')::numeric, round(o.price * o.quantity * (sh->>'percent')::numeric / 100, 2), round(o.price * o.quantity, 2),
                o.provider_id, why, me, tok, case when ok then 'approved' else 'pending' end, case when ok then 'doctor' end, case when ok then me end, case when ok then now() end)
        returning * into r;
      if ok then perform clinic_reception.line_relief_apply(o.id); end if;
    end if;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'line_relief_' || r.kind || '_request', r.id, to_jsonb(r) - 'token');
    out := clinic_reception.line_relief_json(r, me);
    return case when money_all or r.kind = 'discount' or clinic_reception.line_relief_is_doctor(r.provider_id) then out else out - 'amount' - 'percent' end;
  end if;

  if p_action in ('decide', 'cancel') then
    select * into r from clinic_reception.line_reliefs where id = nullif(p->>'id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'الطلب مش موجود'; end if;
    if r.status <> 'pending' then return clinic_reception.line_relief_json(r, me); end if;
    if p_action = 'cancel' then
      if r.created_by <> me then raise exception 'اللي طلب بس يقدر يسحب الطلب'; end if;
      update clinic_reception.line_reliefs set status = 'cancelled', decided_at = now() where id = r.id returning * into r;
    else
      ok := coalesce((p->>'approve')::boolean, false);
      if r.created_by = me then raise exception 'مينفعش تقرر في طلب إنت اللي عامله'; end if;
      if r.kind = 'discount' then
        if not clinic_reception.line_relief_can_approve(r.percent) then
          raise exception '%', case when r.band = 'owner' then 'الخصم فوق 50٪ موافقته للسوبر أدمن بس' else 'الموافقة للسوبر أدمن أو المدير العام أو المدير المالي' end using errcode = '42501'; end if;
        if ok then
          select * into o from clinic_reception.orders where id = r.order_id for update;
          -- the line itself must still be clean (its own approved waiver aside)
          blk := clinic_reception.line_relief_block(r.order_id);
          if blk is not null then raise exception '%', blk; end if;
          update clinic_reception.line_reliefs set status = 'approved', decided_by = me, decided_at = now(), decision_note = nullif(left(btrim(coalesce(p->>'note', '')), 300), '')
           where id = r.id returning * into r;
          perform clinic_reception.line_relief_apply(r.order_id);
        end if;
      else
        if clinic_reception.line_relief_is_doctor(r.provider_id) then
          if ok then
            select * into o from clinic_reception.orders where id = r.order_id for update;
            blk := clinic_reception.line_relief_block(r.order_id);
            if blk is not null then raise exception '%', blk; end if;
            centre := coalesce((select x.percent from clinic_reception.line_reliefs x where x.order_id = r.order_id and x.kind = 'discount' and x.status = 'approved'), 0);
            sh := clinic_reception.line_relief_share(r.order_id, centre);
            if coalesce((sh->>'percent')::numeric, 0) <= 0 then raise exception 'مفيش أتعاب للدكتور على الخدمة دي يتنازل عنها'; end if;
            update clinic_reception.line_reliefs set status = 'approved', confirm_mode = 'doctor', decided_by = me, decided_at = now(),
                   percent = (sh->>'percent')::numeric, amount = round(gross * (sh->>'percent')::numeric / 100, 2), decision_note = nullif(left(btrim(coalesce(p->>'note', '')), 300), '')
             where id = r.id returning * into r;
            perform clinic_reception.line_relief_apply(r.order_id);
          end if;
        elsif public.has_role('super_admin') then
          if ok then
            if length(btrim(coalesce(p->>'confirm_ref', ''))) < 5 then raise exception 'اكتب مرجع تأكيد الدكتور (مكالمة / رسالة — 5 حروف على الأقل)'; end if;
            select * into o from clinic_reception.orders where id = r.order_id for update;
            blk := clinic_reception.line_relief_block(r.order_id);
            if blk is not null then raise exception '%', blk; end if;
            centre := coalesce((select x.percent from clinic_reception.line_reliefs x where x.order_id = r.order_id and x.kind = 'discount' and x.status = 'approved'), 0);
            sh := clinic_reception.line_relief_share(r.order_id, centre);
            if coalesce((sh->>'percent')::numeric, 0) <= 0 then raise exception 'مفيش أتعاب للدكتور على الخدمة دي يتنازل عنها'; end if;
            update clinic_reception.line_reliefs set status = 'approved', confirm_mode = 'recorded', confirm_ref = left(btrim(p->>'confirm_ref'), 300), decided_by = me, decided_at = now(),
                   percent = (sh->>'percent')::numeric, amount = round(gross * (sh->>'percent')::numeric / 100, 2)
             where id = r.id returning * into r;
            perform clinic_reception.line_relief_apply(r.order_id);
          end if;
        else
          raise exception 'التنازل بيأكده الدكتور نفسه من حسابه، أو السوبر أدمن بمرجع تأكيد الدكتور' using errcode = '42501';
        end if;
      end if;
      if not ok then
        if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
        update clinic_reception.line_reliefs set status = 'rejected', decided_by = me, decided_at = now(), decision_note = left(btrim(p->>'note'), 300)
         where id = r.id returning * into r;
      end if;
    end if;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'line_relief_' || r.kind || '_' || r.status, r.id, to_jsonb(r) - 'token');
    return clinic_reception.line_relief_json(r, me);
  end if;

  -- ---------------------------------------------------------------- contract terms
  if p_action = 'term_request' then
    if not clinic_reception.line_relief_finance(false) then raise exception 'التنازل الدائم بتطلبه الحسابات' using errcode = '42501'; end if;
    if tok is null then raise exception 'مفتاح الطلب مطلوب'; end if;
    select * into t from clinic_finance.doctor_fee_waiver_terms x where x.created_by = me and x.token = tok;
    if found then return to_jsonb(t) - 'token'; end if;
    select * into c from clinic_finance.doctor_contracts k where k.id = nullif(p->>'contract_id', '')::uuid;
    if not found or c.status <> 'active' or today > c.valid_to then raise exception 'اختار عقد ساري'; end if;
    if c.fee_kind <> 'percent' then raise exception 'التنازل الدائم على عقود النسبة بس'; end if;
    if not exists (select 1 from clinic_reception.services sv where sv.code = btrim(coalesce(p->>'service_code', ''))) then raise exception 'اختار الخدمة'; end if;
    why := btrim(coalesce(p->>'reason', ''));
    if length(why) < 5 or length(why) > 300 then raise exception 'اكتب السبب (من 5 لـ 300 حرف)'; end if;
    begin v_from := coalesce(nullif(p->>'valid_from', '')::date, today); exception when others then v_from := null; end;
    if v_from is null or v_from < today then raise exception 'تاريخ البداية من النهارده أو بعده'; end if;
    if exists (select 1 from clinic_finance.doctor_fee_waiver_terms x where x.contract_id = c.id and x.service_code = btrim(p->>'service_code') and x.status in ('pending', 'active')) then
      raise exception 'فيه تنازل دائم على نفس العقد والخدمة بالفعل'; end if;
    insert into clinic_finance.doctor_fee_waiver_terms(contract_id, doctor_key, service_code, valid_from, reason, created_by, token)
      values (c.id, c.doctor_key, btrim(p->>'service_code'), greatest(v_from, c.valid_from), why, me, tok) returning * into t;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'doctor_fee_waiver_term_request', t.id, to_jsonb(t) - 'token');
    return to_jsonb(t) - 'token';
  end if;

  if p_action in ('term_decide', 'term_cancel', 'term_end') then
    select * into t from clinic_finance.doctor_fee_waiver_terms where id = nullif(p->>'id', '')::uuid for update;
    if not found then raise exception 'الطلب مش موجود'; end if;
    if p_action = 'term_cancel' then
      if t.created_by <> me then raise exception 'اللي طلب بس يقدر يسحب الطلب'; end if;
      if t.status <> 'pending' then return to_jsonb(t) - 'token'; end if;
      update clinic_finance.doctor_fee_waiver_terms set status = 'cancelled', decided_at = now() where id = t.id returning * into t;
    elsif p_action = 'term_end' then
      if not clinic_reception.line_relief_finance(true) then raise exception 'إنهاء التنازل الدائم للسوبر أدمن أو المدير العام أو المدير المالي' using errcode = '42501'; end if;
      if t.status <> 'active' then raise exception 'التنازل ده مش ساري'; end if;
      if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الإنهاء'; end if;
      update clinic_finance.doctor_fee_waiver_terms set status = 'ended', ended_on = greatest(today, valid_from), ended_by = me,
             decision_note = left(btrim(p->>'note'), 300) where id = t.id returning * into t;
    else
      if not clinic_reception.line_relief_finance(true) then raise exception 'الموافقة للسوبر أدمن أو المدير العام أو المدير المالي' using errcode = '42501'; end if;
      if t.created_by = me then raise exception 'مينفعش تقرر في طلب إنت اللي عامله'; end if;
      if t.status <> 'pending' then return to_jsonb(t) - 'token'; end if;
      if coalesce((p->>'approve')::boolean, false) then
        update clinic_finance.doctor_fee_waiver_terms set status = 'active', valid_from = greatest(valid_from, today), decided_by = me, decided_at = now(),
               decision_note = nullif(left(btrim(coalesce(p->>'note', '')), 300), '') where id = t.id returning * into t;
      else
        if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
        update clinic_finance.doctor_fee_waiver_terms set status = 'rejected', decided_by = me, decided_at = now(), decision_note = left(btrim(p->>'note'), 300)
         where id = t.id returning * into t;
      end if;
    end if;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'doctor_fee_waiver_term_' || t.status, t.id, to_jsonb(t) - 'token');
    return to_jsonb(t) - 'token';
  end if;

  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_line_relief(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_line_relief(uuid, text, jsonb, uuid) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare ws uuid := pg_temp.lr_v('ws'); ru uuid := pg_temp.lr_v('ru'); fu uuid := pg_temp.lr_v('fu'); gu uuid := pg_temp.lr_v('gu'); su uuid := pg_temp.lr_v('su');
  du uuid := pg_temp.lr_v('du'); kc uuid := pg_temp.lr_v('contract'); o1 uuid := pg_temp.lr_v('o1'); o2 uuid := pg_temp.lr_v('o2'); o3 uuid := pg_temp.lr_v('o3');
  o4 uuid := pg_temp.lr_v('o4'); o5 uuid := pg_temp.lr_v('o5'); rt numeric := (select lr_num.v from lr_num where lr_num.k = 'rate'); pr numeric := (select lr_num.v from lr_num where lr_num.k = 'price');
  cap numeric := (select lr_num.v from lr_num where lr_num.k = 'cap'); v_code text := (select substr(lr_ctx.k, 6) from lr_ctx where lr_ctx.k like 'code:%'); r jsonb; d1 uuid; d2 uuid; w1 uuid; t1 uuid; x numeric; err text;
begin
  if o1 is null or ws is null then return; end if;
  -- exceptional discount
  perform pg_temp.lr_as(ru);
  r := pg_temp.lr_call(ws, 'discount_request', jsonb_build_object('order_id', o1, 'percent', cap, 'reason', 'تجربة — يتلغي'));
  insert into lr_res(chk, ok, detail) values ('02 reception: the normal ceiling (' || cap || '%) refused as exceptional', r->>'error' like '%فوق%', coalesce(r->>'error', 'accepted?!'));
  r := pg_temp.lr_call(ws, 'discount_request', jsonb_build_object('order_id', o1, 'percent', 45, 'reason', 'تجربة خصم استثنائي — يتلغي'));
  d1 := nullif(r->>'id', '')::uuid;
  insert into lr_res(chk, ok, detail) values ('03 reception requests 45% → pending, band manager', r->>'status' = 'pending' and r->>'band' = 'manager', coalesce(r->>'error', r->>'status'));
  r := pg_temp.lr_call(ws, 'decide', jsonb_build_object('id', d1, 'approve', true));
  insert into lr_res(chk, ok, detail) values ('04 the maker cannot approve', r->>'error' like '%إنت اللي عامله%', coalesce(r->>'error', 'approved?!'));
  begin insert into clinic_reception.discount_requests(workspace_id, order_id, percent, reason, created_by, status) values (ws, o1, 5, 'x', (select id from public.admins where user_id = ru), 'approved');
    insert into lr_res(chk, ok, detail) values ('05 no other discount on a line with a pending relief', false, 'inserted?!');
  exception when others then insert into lr_res(chk, ok, detail) values ('05 no other discount on a line with a pending relief', sqlerrm like '%خصم استثنائي أو تنازل طبيب%', left(sqlerrm, 120)); end;
  perform pg_temp.lr_as(fu);
  r := pg_temp.lr_call(ws, 'decide', jsonb_build_object('id', d1, 'approve', true, 'note', 'تجربة'));
  insert into lr_res(chk, ok, detail) values ('06 financial manager approves ≤ 50% → line discount 45', r->>'status' = 'approved' and (select discount = 45 from clinic_reception.orders where id = o1), coalesce(r->>'error', r->>'status'));
  perform pg_temp.lr_as(ru);
  r := pg_temp.lr_call(ws, 'discount_request', jsonb_build_object('order_id', o2, 'percent', 60, 'reason', 'تجربة فوق 50 — يتلغي'));
  d2 := nullif(r->>'id', '')::uuid;
  perform pg_temp.lr_as(gu);
  r := pg_temp.lr_call(ws, 'decide', jsonb_build_object('id', d2, 'approve', true));
  insert into lr_res(chk, ok, detail) values ('07 general manager refused above 50%', r->>'error' like '%فوق 50٪%', coalesce(r->>'error', 'approved?!'));
  perform pg_temp.lr_as(su);
  r := pg_temp.lr_call(ws, 'decide', jsonb_build_object('id', d2, 'approve', true));
  insert into lr_res(chk, ok, detail) values ('08 super admin approves 60% → line discount 60', r->>'status' = 'approved' and (select discount = 60 from clinic_reception.orders where id = o2), coalesce(r->>'error', r->>'status'));
  -- doctor waiver on o1 (after the centre's 45%)
  perform pg_temp.lr_as(ru);
  r := pg_temp.lr_call(ws, 'waiver_request', jsonb_build_object('order_id', o1, 'reason', 'تجربة تنازل طبيب — يتلغي'));
  w1 := nullif(r->>'id', '')::uuid;
  insert into lr_res(chk, ok, detail) values ('09 reception files a waiver → pending, no doctor share shown', r->>'status' = 'pending' and not (r ? 'amount'), coalesce(r->>'error', r->>'status'));
  perform pg_temp.lr_as(gu);
  r := pg_temp.lr_call(ws, 'decide', jsonb_build_object('id', w1, 'approve', true));
  insert into lr_res(chk, ok, detail) values ('10 general manager cannot confirm a waiver', r->>'error' like '%الدكتور نفسه%', coalesce(r->>'error', 'confirmed?!'));
  select clinic_reception.fee_rate(o1, kc, rt) into x;
  insert into lr_res(chk, ok, detail) values ('11 fee rate unchanged before the confirmation', x = rt, x::text);
  insert into lr_num values ('share_pct', (clinic_reception.line_relief_share(o1, 45)->>'percent')::numeric);
  if du is not null then
    perform pg_temp.lr_as(du);
    r := pg_temp.lr_call(ws, 'decide', jsonb_build_object('id', w1, 'approve', true));
    insert into lr_res(chk, ok, detail) values ('12 the doctor confirms from his own account', r->>'status' = 'approved' and r->>'confirm_mode' = 'doctor', coalesce(r->>'error', r->>'status'));
  else
    perform pg_temp.lr_as(su);
    r := pg_temp.lr_call(ws, 'decide', jsonb_build_object('id', w1, 'approve', true));
    insert into lr_res(chk, ok, detail) values ('12a super admin without a reference refused (doctor account not linked)', r->>'error' like '%مرجع تأكيد الدكتور%', coalesce(r->>'error', 'confirmed?!'));
    r := pg_temp.lr_call(ws, 'decide', jsonb_build_object('id', w1, 'approve', true, 'confirm_ref', 'تجربة — مكالمة مع الدكتور'));
    insert into lr_res(chk, ok, detail) values ('12 super admin records the doctor confirmation', r->>'status' = 'approved' and r->>'confirm_mode' = 'recorded', coalesce(r->>'error', r->>'status'));
  end if;
  insert into lr_res(chk, ok, detail) values ('13 waiver % = the line share the system computes on the 55% net; line discount = 45 + it',
    (r->>'percent')::numeric = (select lr_num.v from lr_num where lr_num.k = 'share_pct') and (r->>'percent')::numeric > 0
    and (select o.discount = 45 + (r->>'percent')::numeric from clinic_reception.orders o where o.id = o1),
    'expected ' || coalesce((select lr_num.v from lr_num where lr_num.k = 'share_pct')::text, '-') || ' got ' || coalesce(r->>'percent', '-'));
  select clinic_reception.fee_rate(o1, kc, rt) into x;
  insert into lr_res(chk, ok, detail) values ('14 fee_rate 0 on the waived line; another line unchanged', x = 0 and clinic_reception.fee_rate(o3, kc, rt) = rt, x::text);
  -- exclusions
  perform pg_temp.lr_as(ru);
  r := pg_temp.lr_call(ws, 'discount_request', jsonb_build_object('order_id', o5, 'percent', 40, 'reason', 'تجربة تأمين — يتلغي'));
  insert into lr_res(chk, ok, detail) values ('15 insurance / contract payer line refused', r->>'error' like '%جهة تعاقد%', coalesce(r->>'error', 'accepted?!'));
  r := pg_temp.lr_call(ws, 'lines', '{}'::jsonb);
  insert into lr_res(chk, ok, detail) values ('16 reception lines: the fixture lines, no doctor share', jsonb_typeof(r->'lines') = 'array'
    and exists (select 1 from jsonb_array_elements(r->'lines') l where l->>'order_id' = o3::text and l->'share' = 'null'::jsonb), coalesce(r->>'error', 'lines'));
  r := pg_temp.lr_call(ws, 'visit_split', jsonb_build_object('visit_id', pg_temp.lr_v('v1')));
  insert into lr_res(chk, ok, detail) values ('17 invoice split of the visit: centre 45% + 60% (two lines) + the doctor part', (r->>'centre')::numeric = (select sum(lr.amount) from clinic_reception.line_reliefs lr where lr.order_id in (o1, o2) and lr.kind = 'discount' and lr.status = 'approved')
    and (r->>'waiver')::numeric = (select sum(lr.amount) from clinic_reception.line_reliefs lr where lr.order_id in (o1, o2) and lr.kind = 'waiver' and lr.status = 'approved')
    and (r->>'centre')::numeric = round(pr * 0.45, 2) + round(pr * 0.60, 2) and (r->>'waiver')::numeric > 0, coalesce(r->>'error', r::text));
  perform pg_temp.lr_as(fu);
  r := pg_temp.lr_call(ws, 'waived_lines', '{}'::jsonb);
  insert into lr_res(chk, ok, detail) values ('18 FM statement of waived lines: the line, fee 0 + flag', exists (select 1 from jsonb_array_elements(r->'lines') l where l->>'order_id' = o1::text and l->>'flag' is not null and (l->>'doctor_fee')::numeric = 0), coalesce(r->>'error', 'list'));
  -- contract term (FM requests, GM approves, FM ends)
  r := pg_temp.lr_call(ws, 'term_request', jsonb_build_object('contract_id', kc, 'service_code', v_code, 'reason', 'تجربة تنازل دائم — يتلغي'));
  t1 := nullif(r->>'id', '')::uuid;
  insert into lr_res(chk, ok, detail) values ('19 FM requests a permanent waiver term → pending', r->>'status' = 'pending', coalesce(r->>'error', r->>'status'));
  r := pg_temp.lr_call(ws, 'term_decide', jsonb_build_object('id', t1, 'approve', true));
  insert into lr_res(chk, ok, detail) values ('20 the requester cannot approve the term', r->>'error' like '%إنت اللي عامله%', coalesce(r->>'error', 'approved?!'));
  perform pg_temp.lr_as(gu);
  r := pg_temp.lr_call(ws, 'term_decide', jsonb_build_object('id', t1, 'approve', true));
  insert into lr_res(chk, ok, detail) values ('21 GM approves → fee_rate 0 on the contract''s lines of that service', r->>'status' = 'active' and clinic_reception.fee_rate(o3, kc, rt) = 0, coalesce(r->>'error', r->>'status'));
  perform pg_temp.lr_as(ru);
  r := pg_temp.lr_call(ws, 'waiver_request', jsonb_build_object('order_id', o4, 'reason', 'تجربة تنازل على عقد متنازل — يتلغي'));
  insert into lr_res(chk, ok, detail) values ('22 per-line waiver refused when the term already waives it', r->>'error' like '%مفيش أتعاب%', coalesce(r->>'error', 'accepted?!'));
  perform pg_temp.lr_as(fu);
  r := pg_temp.lr_call(ws, 'term_end', jsonb_build_object('id', t1, 'note', 'تجربة'));
  insert into lr_res(chk, ok, detail) values ('23 FM ends the term (from today) → fee back for new lines', r->>'status' = 'ended' and clinic_reception.fee_rate(o3, kc, rt) = rt, coalesce(r->>'error', r->>'status'));
  insert into lr_res(chk, ok, detail) values ('24 audit rows', (select count(*) >= 9 from clinic_reception.audit where entity_id in (d1, d2, w1, t1)), 'audit');
  insert into lr_res(chk, ok, detail) values ('25 nothing outside the fixture: reliefs only on the 5 throwaway lines',
    (select count(*) = 0 from clinic_reception.line_reliefs where order_id not in (o1, o2, o3, o4, o5)), 'scope');
exception when others then insert into lr_res(chk, ok, detail) values ('xx unexpected', false, left(sqlstate || ' ' || sqlerrm, 200));
end $post$;

insert into lr_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 26, count(*) || ' rows' from lr_res;
select n, chk, ok, detail from lr_res order by n;
rollback;
