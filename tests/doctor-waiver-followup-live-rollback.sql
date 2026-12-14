-- Live dry-run of 20261214220000_doctor_waiver_followup — ONE transaction ending in ROLLBACK (nothing kept).
-- Isolated fixture made inside the transaction: ONE throwaway reception patient with ONE open visit and its «ordered» lines (no execution,
-- no invoice, no ledger line). Only BORROWED (read): the live Sono workspace and one real doctor agreement valid today (rate > 0, linked to
-- an active PERCENT contract valid today, priced service, not an offer) whose doctor has NO real «ordered» line of that service on an open
-- visit and whose contract has no pending / active term on it — so the term approved here (rolled back) cannot touch any real line.
-- Roles (real accounts, the RPC as the screens call it): the financial manager (term request / end), the general manager (approval),
-- reception (the desk «حساب الطبيب» detail). Every expected value comes from the system's own functions (line_relief_term_share,
-- fee_rate, the previous desk / dues bodies). Output: one table + «999 all checks».
begin;
set local statement_timeout = '120s';
create temp table wf_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table wf_ctx(k text primary key, v uuid) on commit drop;
create temp table wf_txt(k text primary key, v text) on commit drop;
create function pg_temp.wf_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.wf_call(ws uuid, a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_line_relief(ws, a, p, gen_random_uuid());
  perform set_config('role', 'postgres', true); return r;
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
create function pg_temp.wf_desk(p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_doctor_payout('detail', p, null);
  perform set_config('role', 'postgres', true); return r;
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
create function pg_temp.wf_v(k text) returns uuid language sql as $f$ select wf_ctx.v from wf_ctx where wf_ctx.k = $1 $f$;
-- one throwaway «ordered» line on the fixture visit (explicit columns only)
create function pg_temp.wf_line(ws uuid, vi uuid, svc uuid, prov uuid, v_price numeric, v_code text, v_name text, v_dep text, by_id uuid, v_disc numeric) returns uuid language plpgsql as $f$
declare v_o uuid; begin
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, discount, snapshot, status, created_by)
    values (ws, vi, svc, prov, v_price, v_disc, jsonb_build_object('code', v_code, 'name', v_name || ' (تجربة)', 'department', v_dep, 'bom', '[]'::jsonb), 'ordered', by_id)
    returning id into v_o;
  return v_o; end $f$;
do $pre$
declare ws uuid; ra uuid; ru uuid; fu uuid; gu uuid; ag record; v_pt uuid; ap1 uuid; v1 uuid; err text;
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' and w.branch_id = public.default_branch_id() limit 1;
  select xr_a.id, xr_a.user_id into ra, ru from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.admin_id = xr_a.id and m.workspace_id = ws and 'book' = any(m.capabilities))
   order by xr_a.created_at limit 1;
  select a.user_id into fu from public.admins a where a.active and a.user_id is not null and a.role = 'financial_manager' order by a.created_at limit 1;
  select a.user_id into gu from public.admins a where a.active and a.user_id is not null and a.role = 'general_manager' order by a.created_at limit 1;
  select da.id agreement_id, da.provider_id, da.rate, da.finance_contract_id, da.service_code, s.id service_id, s.price, s.name, s.department, pr.doctor_key
    into ag
    from clinic_reception.doctor_agreements da
    join clinic_reception.providers pr on pr.id = da.provider_id and pr.active and nullif(btrim(coalesce(pr.doctor_key, '')), '') is not null
    join clinic_finance.doctor_contracts c on c.id = da.finance_contract_id and c.status = 'active' and c.fee_kind = 'percent'
     and (now() at time zone 'Africa/Cairo')::date between c.valid_from and c.valid_to
    join clinic_reception.services s on s.workspace_id = da.workspace_id and s.code = da.service_code and s.active and s.price >= 100
   where da.workspace_id = ws and da.status = 'active' and da.rate > 0 and (now() at time zone 'Africa/Cairo')::date between da.valid_from and da.valid_to
     and coalesce(s.pricing_evidence->>'source', '') <> 'offer'
     and not exists (select 1 from clinic_finance.doctor_fee_waiver_terms t where t.contract_id = da.finance_contract_id and t.service_code = da.service_code and t.status in ('pending', 'active'))
     and not exists (select 1 from clinic_reception.orders x join clinic_reception.visits xv on xv.id = x.visit_id
                      join clinic_reception.doctor_agreements xa on xa.provider_id = x.provider_id and xa.service_code = da.service_code and xa.finance_contract_id = da.finance_contract_id
                     where x.status = 'ordered' and xv.status = 'open' and x.snapshot->>'code' = da.service_code)
   order by da.rate desc, s.price desc limit 1;
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DRY-WF-' || left(gen_random_uuid()::text, 6), 'مريض تجربة تنازل دائم — يتلغي', '', ra) returning id into v_pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, v_pt, ag.provider_id, ag.service_id, now(), now() + interval '15 minutes', 'arrived', ra) returning id into ap1;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, ap1, v_pt, 'open', ra, now()) returning id into v1;
    insert into wf_ctx values ('o1', pg_temp.wf_line(ws, v1, ag.service_id, ag.provider_id, ag.price, ag.service_code, ag.name, ag.department, ra, 0));
    insert into wf_ctx values ('o3', pg_temp.wf_line(ws, v1, ag.service_id, ag.provider_id, ag.price, ag.service_code, ag.name, ag.department, ra, 10));
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into wf_res(chk, ok, detail) values ('00 fixture (1 throwaway patient, 1 open visit, 2 ordered lines; a real agreement valid today with no real open line; FM / GM / reception)',
    err is null and ws is not null and ru is not null and fu is not null and gu is not null and ag.provider_id is not null and pg_temp.wf_v('o1') is not null and pg_temp.wf_v('o3') is not null,
    coalesce(err, 'rate ' || coalesce(ag.rate::text, '-') || ' price ' || coalesce(ag.price::text, '-')));
  insert into wf_ctx values ('ws', ws), ('ra', ra), ('ru', ru), ('fu', fu), ('gu', gu), ('contract', ag.finance_contract_id), ('v1', v1), ('prov', ag.provider_id), ('svc', ag.service_id);
  insert into wf_txt values ('code', ag.service_code), ('name', ag.name), ('dep', ag.department), ('doctor_key', ag.doctor_key), ('price', ag.price::text), ('rate', ag.rate::text);
  insert into wf_res(chk, ok, detail) values ('01 before: fee_rate_base does not exist', to_regprocedure('clinic_reception.fee_rate_base(uuid,uuid,numeric)') is null, 'to_regprocedure');
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.waiver_followup_saved_defs') is not null or to_regprocedure('clinic_reception.fee_rate_base(uuid,uuid,numeric)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)') is null or to_regclass('clinic_reception.line_relief_saved_defs') is null
     or not exists (select 1 from clinic_reception.line_relief_saved_defs where name = 'fee_rate') then
    raise exception 'طبّق 20261214170000 (الخصم الاستثنائي وتنازل الطبيب) الأول'; end if;
  if to_regprocedure('public.clinic_reception_doctor_payout(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.doctor_dues(text,date,date)') is null then
    raise exception 'حساب الطبيب (clinic_reception_doctor_payout / doctor_dues) غير موجود'; end if;
end $$;

create table clinic_reception.waiver_followup_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.waiver_followup_saved_defs enable row level security;
revoke all on clinic_reception.waiver_followup_saved_defs from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the doctor's normal rate (no waiver)
do $$
declare d text := (select def from clinic_reception.line_relief_saved_defs where name = 'fee_rate'); a text := 'FUNCTION clinic_reception.fee_rate('; n int;
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'fee_rate (saved): الاسم موجود % مرة (لازم مرة واحدة)', n; end if;
  execute replace(d, a, 'FUNCTION clinic_reception.fee_rate_base(');
end $$;
revoke all on function clinic_reception.fee_rate_base(uuid, uuid, numeric) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ confirm_mode 'term'
do $$
declare c text;
begin
  select conname into c from pg_constraint where conrelid = 'clinic_reception.line_reliefs'::regclass and contype = 'c'
     and pg_get_constraintdef(oid) like '%confirm_mode%' and pg_get_constraintdef(oid) like '%recorded%' and pg_get_constraintdef(oid) not like '%status%';
  if c is null then raise exception 'line_reliefs confirm_mode check not found'; end if;
  insert into clinic_reception.waiver_followup_saved_defs values ('constraint:' || c,
    pg_get_constraintdef((select oid from pg_constraint where conname = c and conrelid = 'clinic_reception.line_reliefs'::regclass)));
  execute format('alter table clinic_reception.line_reliefs drop constraint %I', c);
end $$;
alter table clinic_reception.line_reliefs add constraint line_reliefs_confirm_mode_check check (confirm_mode in ('doctor', 'recorded', 'term'));

-- ------------------------------------------------------------------------------------------------ the term share of a line
create function clinic_reception.line_relief_term_share(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; ag clinic_reception.doctor_agreements%rowtype; tm clinic_finance.doctor_fee_waiver_terms%rowtype;
  v_today date := (now() at time zone 'Africa/Cairo')::date; v_gross numeric; v_net numeric; v_rate numeric; v_share numeric; v_centre numeric;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found then return null; end if;
  select * into ag from clinic_reception.doctor_agreements x
   where x.workspace_id = o.workspace_id and x.provider_id = o.provider_id and x.service_code = o.snapshot->>'code' and x.status = 'active'
     and v_today between x.valid_from and x.valid_to and x.finance_contract_id is not null
   order by x.valid_from desc limit 1;
  if not found then return null; end if;
  select * into tm from clinic_finance.doctor_fee_waiver_terms t
   where t.contract_id = ag.finance_contract_id and t.service_code = o.snapshot->>'code' and t.status = 'active'
     and t.valid_from <= v_today and (t.ended_on is null or v_today < t.ended_on)
   order by t.valid_from desc limit 1;
  if not found then return null; end if;
  v_gross := round(o.price * o.quantity, 2);
  if v_gross <= 0 then return null; end if;
  v_centre := coalesce((select rr.percent from clinic_reception.line_reliefs rr where rr.order_id = o.id and rr.kind = 'discount' and rr.status = 'approved'), 0);
  v_net := round(v_gross * (1 - v_centre / 100), 2);
  v_rate := coalesce(clinic_reception.fee_rate_base(o.id, ag.finance_contract_id, ag.rate), 0);
  v_share := least(v_net, round(greatest(0, v_net - clinic_reception.platform_cut(o.id, v_net) - clinic_reception.referral_cut(o.id)) * v_rate / 100, 2));
  return jsonb_build_object('term_id', tm.id, 'gross', v_gross, 'rate', v_rate, 'share', v_share,
    'percent', round(v_share * 100 / v_gross, 2));
end $$;
revoke all on function clinic_reception.line_relief_term_share(uuid) from public, anon, authenticated;

-- apply it to one clean line (returns the percent, or null); never raises
create function clinic_reception.line_relief_term_apply(p_order uuid) returns numeric
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; sh jsonb; pct numeric; r clinic_reception.line_reliefs%rowtype;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found or o.status <> 'ordered' or o.entitlement_id is not null then return null; end if;
  if exists (select 1 from clinic_reception.line_reliefs x where x.order_id = o.id and x.kind = 'waiver' and x.status in ('pending', 'approved')) then return null; end if;
  if clinic_reception.line_relief_block(o.id) is not null then return null; end if;
  sh := clinic_reception.line_relief_term_share(o.id);
  pct := (sh->>'percent')::numeric;
  if sh is null or coalesce(pct, 0) <= 0 then return null; end if;
  begin
    insert into clinic_reception.line_reliefs(workspace_id, order_id, kind, percent, amount, gross, provider_id, reason, status, confirm_mode, created_by, token, decided_at)
      values (o.workspace_id, o.id, 'waiver', pct, round(o.price * o.quantity * pct / 100, 2), round(o.price * o.quantity, 2), o.provider_id,
              'تنازل دائم في عقد الدكتور على الخدمة دي', 'approved', 'term', o.created_by, gen_random_uuid(), now())
      returning * into r;
    perform clinic_reception.line_relief_apply(o.id);
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (o.workspace_id, o.created_by, 'line_relief_waiver_term', r.id, (to_jsonb(r) - 'token') || jsonb_build_object('term_id', sh->>'term_id'));
  exception when others then return null;
  end;
  return pct;
end $$;
revoke all on function clinic_reception.line_relief_term_apply(uuid) from public, anon, authenticated;

create function clinic_reception.line_relief_term_on_order() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'ordered' and new.entitlement_id is null
     and exists (select 1 from clinic_finance.doctor_fee_waiver_terms t where t.status = 'active' and t.service_code = new.snapshot->>'code') then
    perform clinic_reception.line_relief_term_apply(new.id);
  end if;
  return null;
end $$;
revoke all on function clinic_reception.line_relief_term_on_order() from public, anon, authenticated;
create trigger line_relief_term_on_order after insert on clinic_reception.orders
  for each row execute function clinic_reception.line_relief_term_on_order();

-- ------------------------------------------------------------------------------------------------ the RPC (in place)
do $$
declare d text := pg_get_functiondef('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)'::regprocedure); p record; n int;
begin
  insert into clinic_reception.waiver_followup_saved_defs(name, def) values ('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)', d);
  for p in select * from (values
      ($a$decision_note = nullif(left(btrim(coalesce(p->>'note', '')), 300), '') where id = t.id returning * into t;$a$,
       $b$decision_note = nullif(left(btrim(coalesce(p->>'note', '')), 300), '') where id = t.id returning * into t;
        -- 20261214220000: the waiver goes to the patient — the still-«ordered» lines of open visits get it now
        perform clinic_reception.line_relief_term_apply(x.id) from clinic_reception.orders x join clinic_reception.visits v on v.id = x.visit_id
         where x.status = 'ordered' and v.status = 'open' and x.snapshot->>'code' = t.service_code;$b$),
      ($a$'flag', 'تنازل عن أتعاب الخدمة دي',$a$,
       $b$'flag', case when rr.confirm_mode = 'term' then 'تنازل دائم في العقد' else 'تنازل عن أتعاب الخدمة دي' end,$b$)) x(a, b) loop
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> 1 then raise exception 'clinic_reception_line_relief: السطر المتوقع موجود % مرة (لازم مرة واحدة): % (md5 %)', n, left(p.a, 60), md5(d); end if;
    d := replace(d, p.a, p.b);
  end loop;
  execute d;
end $$;
revoke all on function public.clinic_reception_line_relief(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_line_relief(uuid, text, jsonb, uuid) to authenticated;

-- ------------------------------------------------------------------------------------------------ waived cases of a doctor
create function clinic_reception.line_relief_waived_cases(p_doctor text, p_from date, p_to date) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(z.j order by z.at desc), '[]'::jsonb) from (
    select coalesce(oo.completed_at, rr.decided_at, rr.created_at) at, jsonb_build_object('order_id', oo.id, 'source', 'line',
      'invoice_id', (select i.id from clinic_reception.invoices i where i.order_id = oo.id order by i.created_at limit 1),
      'reference', (select 'RX-' || (to_jsonb(i)->>'invoice_no') from clinic_reception.invoices i where i.order_id = oo.id order by i.created_at limit 1),
      'created_at', coalesce(oo.completed_at, rr.decided_at, rr.created_at), 'executed', oo.status = 'completed',
      'case', pt.name || ' — ' || coalesce(pt.file_no, ''), 'service', coalesce(oo.snapshot->>'name', s.name), 'gross', rr.gross, 'waived', rr.amount,
      'doctor_fee', coalesce(oo.doctor_fee, 0), 'flag', 'اتنازل عن أتعابه',
      'how', case rr.confirm_mode when 'doctor' then 'الدكتور أكد التنازل من حسابه' when 'recorded' then 'السوبر أدمن سجّل تأكيد الدكتور: ' || coalesce(rr.confirm_ref, '')
                 else 'تنازل دائم في عقد الدكتور' end,
      'by', case when rr.confirm_mode = 'term'
                 then (select a.name from clinic_finance.doctor_fee_waiver_terms t join public.admins a on a.id = t.decided_by
                        join clinic_reception.doctor_agreements ag on ag.finance_contract_id = t.contract_id and ag.provider_id = oo.provider_id
                         and ag.service_code = oo.snapshot->>'code'
                       where t.service_code = oo.snapshot->>'code' and t.status in ('active', 'ended') order by t.decided_at desc limit 1)
                 else (select a.name from public.admins a where a.id = rr.decided_by) end,
      'at', coalesce(rr.decided_at, rr.created_at), 'reason', rr.reason) j
      from clinic_reception.line_reliefs rr join clinic_reception.orders oo on oo.id = rr.order_id
      join clinic_reception.visits v on v.id = oo.visit_id join clinic_reception.patients pt on pt.id = v.patient_id
      left join clinic_reception.services s on s.id = oo.service_id join clinic_reception.providers pr on pr.id = rr.provider_id
     where rr.kind = 'waiver' and rr.status = 'approved' and oo.status <> 'cancelled' and pr.doctor_key = p_doctor
       and (coalesce(oo.completed_at, rr.decided_at, rr.created_at) at time zone 'Africa/Cairo')::date between p_from and p_to
    union all
    select oo.completed_at, jsonb_build_object('order_id', oo.id, 'source', 'term',
      'invoice_id', (select i.id from clinic_reception.invoices i where i.order_id = oo.id order by i.created_at limit 1),
      'reference', (select 'RX-' || (to_jsonb(i)->>'invoice_no') from clinic_reception.invoices i where i.order_id = oo.id order by i.created_at limit 1),
      'created_at', oo.completed_at, 'executed', true, 'case', pt.name || ' — ' || coalesce(pt.file_no, ''), 'service', coalesce(oo.snapshot->>'name', s.name),
      'gross', round(oo.price * oo.quantity, 2), 'waived', 0, 'doctor_fee', coalesce(oo.doctor_fee, 0), 'flag', 'اتنازل عن أتعابه',
      'how', 'تنازل دائم في عقد الدكتور', 'by', (select a.name from public.admins a where a.id = tt.decided_by), 'at', tt.decided_at, 'reason', tt.reason)
      from clinic_reception.orders oo join clinic_reception.doctor_agreements ag on ag.id = oo.agreement_id
      join clinic_finance.doctor_fee_waiver_terms tt on tt.contract_id = ag.finance_contract_id and tt.service_code = oo.snapshot->>'code' and tt.status in ('active', 'ended')
       and tt.valid_from <= (oo.completed_at at time zone 'Africa/Cairo')::date and (tt.ended_on is null or (oo.completed_at at time zone 'Africa/Cairo')::date < tt.ended_on)
      join clinic_reception.visits v on v.id = oo.visit_id join clinic_reception.patients pt on pt.id = v.patient_id
      left join clinic_reception.services s on s.id = oo.service_id join clinic_reception.providers pr on pr.id = oo.provider_id
     where oo.status = 'completed' and pr.doctor_key = p_doctor and (oo.completed_at at time zone 'Africa/Cairo')::date between p_from and p_to
       and not exists (select 1 from clinic_reception.line_reliefs rr where rr.order_id = oo.id and rr.kind = 'waiver' and rr.status = 'approved')) z $$;
revoke all on function clinic_reception.line_relief_waived_cases(text, date, date) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the desk «حساب الطبيب» ('detail')
alter function public.clinic_reception_doctor_payout(text, jsonb, uuid) rename to doctor_payout_before_waivers;
alter function public.doctor_payout_before_waivers(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.doctor_payout_before_waivers(text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare out jsonb; k text; v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  out := clinic_finance.doctor_payout_before_waivers(p_action, p_payload, p_token);   -- every check and answer as before
  if p_action = 'detail' and jsonb_typeof(out) = 'object' then
    begin
      select pr.doctor_key into k from clinic_reception.providers pr where pr.id = nullif(p_payload->>'provider_id', '')::uuid;
    exception when others then k := null; end;
    out := out || jsonb_build_object('waived_cases', case when nullif(btrim(coalesce(k, '')), '') is null then '[]'::jsonb
                                                          else clinic_reception.line_relief_waived_cases(k, v_today - 60, v_today) end);
  end if;
  return out;
end $$;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;

-- ------------------------------------------------------------------------------------------------ the accounting dues
alter function clinic_finance.doctor_dues(text, date, date) rename to doctor_dues_before_waivers;
revoke all on function clinic_finance.doctor_dues_before_waivers(text, date, date) from public, anon, authenticated;
create function clinic_finance.doctor_dues(p_doctor text, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d jsonb; v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  d := clinic_finance.doctor_dues_before_waivers(p_doctor, p_from, p_to);   -- access check + every line and amount as before
  if jsonb_typeof(d) <> 'object' then return d; end if;
  return d || jsonb_build_object('waived_cases', clinic_reception.line_relief_waived_cases(p_doctor,
    coalesce(p_from, date_trunc('month', v_today)::date), coalesce(p_to, v_today)));
end $$;
revoke all on function clinic_finance.doctor_dues(text, date, date) from public, anon, authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare ws uuid := pg_temp.wf_v('ws'); ra uuid := pg_temp.wf_v('ra'); ru uuid := pg_temp.wf_v('ru'); fu uuid := pg_temp.wf_v('fu'); gu uuid := pg_temp.wf_v('gu');
  kc uuid := pg_temp.wf_v('contract'); o1 uuid := pg_temp.wf_v('o1'); o3 uuid := pg_temp.wf_v('o3'); v1 uuid := pg_temp.wf_v('v1');
  v_prov uuid := pg_temp.wf_v('prov'); v_svc uuid := pg_temp.wf_v('svc');
  v_code text := (select wf_txt.v from wf_txt where wf_txt.k = 'code'); v_dk text := (select wf_txt.v from wf_txt where wf_txt.k = 'doctor_key');
  v_price numeric := (select wf_txt.v from wf_txt where wf_txt.k = 'price')::numeric; v_rate numeric := (select wf_txt.v from wf_txt where wf_txt.k = 'rate')::numeric;
  r jsonb; inner_r jsonb; v_t1 uuid; o2 uuid; o4 uuid; w1 record; w2 record; sh jsonb; x numeric;
begin
  if o1 is null or ws is null then return; end if;
  -- the term: FM requests, GM approves
  perform pg_temp.wf_as(fu);
  r := pg_temp.wf_call(ws, 'term_request', jsonb_build_object('contract_id', kc, 'service_code', v_code, 'reason', 'تجربة تنازل دائم لصالح المريض — يتلغي'));
  v_t1 := nullif(r->>'id', '')::uuid;
  insert into wf_res(chk, ok, detail) values ('02 FM requests a permanent waiver → pending, nothing applied yet', r->>'status' = 'pending'
    and not exists (select 1 from clinic_reception.line_reliefs lr where lr.order_id = o1), coalesce(r->>'error', r->>'status'));
  perform pg_temp.wf_as(gu);
  r := pg_temp.wf_call(ws, 'term_decide', jsonb_build_object('id', v_t1, 'approve', true));
  insert into wf_res(chk, ok, detail) values ('03 GM approves → active', r->>'status' = 'active', coalesce(r->>'error', r->>'status'));
  sh := clinic_reception.line_relief_term_share(o1);
  select lr.* into w1 from clinic_reception.line_reliefs lr where lr.order_id = o1 and lr.kind = 'waiver' and lr.status = 'approved';
  insert into wf_res(chk, ok, detail) values ('04 the open line got the doctor share as the patient''s discount (confirm_mode term, = line_relief_term_share)',
    w1.id is not null and w1.confirm_mode = 'term' and w1.percent = (sh->>'percent')::numeric and (sh->>'percent')::numeric > 0
    and (select o.discount = w1.percent from clinic_reception.orders o where o.id = o1), 'share ' || coalesce(sh::text, '-'));
  insert into wf_res(chk, ok, detail) values ('05 doctor fee rate 0 on it; normal rate without the waiver = fee_rate_base',
    clinic_reception.fee_rate(o1, kc, v_rate) = 0 and clinic_reception.fee_rate_base(o1, kc, v_rate) = (sh->>'rate')::numeric, clinic_reception.fee_rate(o1, kc, v_rate)::text);
  insert into wf_res(chk, ok, detail) values ('06 a line with another discount: untouched (no stacking)',
    not exists (select 1 from clinic_reception.line_reliefs lr where lr.order_id = o3) and (select o.discount = 10 from clinic_reception.orders o where o.id = o3), 'o3');
  -- a NEW line of that doctor + service → automatic at order time
  o2 := pg_temp.wf_line(ws, v1, v_svc, v_prov, v_price, v_code, (select wf_txt.v from wf_txt where wf_txt.k = 'name'), (select wf_txt.v from wf_txt where wf_txt.k = 'dep'), ra, 0);
  select lr.* into w2 from clinic_reception.line_reliefs lr where lr.order_id = o2 and lr.kind = 'waiver' and lr.status = 'approved';
  insert into wf_res(chk, ok, detail) values ('07 a new line gets it at creation', w2.id is not null and w2.confirm_mode = 'term'
    and w2.percent = (clinic_reception.line_relief_term_share(o2)->>'percent')::numeric and (select o.discount = w2.percent from clinic_reception.orders o where o.id = o2), coalesce(w2.percent::text, '-'));
  -- the statement flag
  perform pg_temp.wf_as(fu);
  r := pg_temp.wf_call(ws, 'waived_lines', '{}'::jsonb);
  insert into wf_res(chk, ok, detail) values ('08 «كشف التنازلات»: «تنازل دائم في العقد», fee 0', exists (select 1 from jsonb_array_elements(r->'lines') l
    where l->>'order_id' = o1::text and l->>'flag' = 'تنازل دائم في العقد' and (l->>'doctor_fee')::numeric = 0), coalesce(r->>'error', 'list'));
  -- the desk «حساب الطبيب»: waived_cases added, every other key = the previous body's answer
  foreach x in array array[1, 2] loop
    perform pg_temp.wf_as(case when x = 1 then ru else fu end);
    -- the same payload «حساب الطبيب» (reception-doctor-payout.js) sends: workspace_id + provider_id + day
    r := pg_temp.wf_desk(jsonb_build_object('workspace_id', ws, 'provider_id', v_prov, 'day', (now() at time zone 'Africa/Cairo')::date));
    exit when r->>'error' is null;
  end loop;
  begin inner_r := clinic_finance.doctor_payout_before_waivers('detail', jsonb_build_object('workspace_id', ws, 'provider_id', v_prov, 'day', (now() at time zone 'Africa/Cairo')::date), null);
  exception when others then inner_r := jsonb_build_object('error', left(sqlerrm, 160)); end;
  insert into wf_res(chk, ok, detail) values ('09 desk detail (' || case when x = 1 then 'reception' else 'FM' end || '): waived cases with fee 0 + «اتنازل عن أتعابه» + how / who',
    r->>'error' is null and exists (select 1 from jsonb_array_elements(r->'waived_cases') c where c->>'order_id' = o1::text and c->>'flag' = 'اتنازل عن أتعابه'
      and (c->>'doctor_fee')::numeric = 0 and c->>'how' = 'تنازل دائم في عقد الدكتور' and nullif(c->>'by', '') is not null)
    and exists (select 1 from jsonb_array_elements(r->'waived_cases') c where c->>'order_id' = o2::text), coalesce(r->>'error', 'detail'));
  insert into wf_res(chk, ok, detail) values ('10 desk detail: a real answer, every other key unchanged', r->>'error' is null and inner_r->>'error' is null
    and inner_r ? 'invoices' and (r - 'waived_cases') = inner_r, coalesce(r->>'error', inner_r->>'error', 'same'));
  perform pg_temp.wf_as(fu);
  -- the period the accounting dues screen asks for (this month to today; the base refuses an empty / reversed period)
  begin r := clinic_finance.doctor_dues(v_dk, date_trunc('month', (now() at time zone 'Africa/Cairo'))::date, (now() at time zone 'Africa/Cairo')::date);
    inner_r := clinic_finance.doctor_dues_before_waivers(v_dk, date_trunc('month', (now() at time zone 'Africa/Cairo'))::date, (now() at time zone 'Africa/Cairo')::date);
  exception when others then r := jsonb_build_object('error', left(sqlerrm, 160)); inner_r := null; end;
  insert into wf_res(chk, ok, detail) values ('11 accounting dues: waived cases added, every amount unchanged', r->>'error' is null and inner_r is not null and (r - 'waived_cases') = inner_r
    and exists (select 1 from jsonb_array_elements(r->'waived_cases') c where c->>'order_id' = o1::text), coalesce(r->>'error', 'dues'));
  -- the term ends → a new line is normal
  r := pg_temp.wf_call(ws, 'term_end', jsonb_build_object('id', v_t1, 'note', 'تجربة'));
  o4 := pg_temp.wf_line(ws, v1, v_svc, v_prov, v_price, v_code, (select wf_txt.v from wf_txt where wf_txt.k = 'name'), (select wf_txt.v from wf_txt where wf_txt.k = 'dep'), ra, 0);
  insert into wf_res(chk, ok, detail) values ('12 FM ends it → a new line has no waiver and the normal rate', r->>'status' = 'ended'
    and not exists (select 1 from clinic_reception.line_reliefs lr where lr.order_id = o4) and clinic_reception.fee_rate(o4, kc, v_rate) = v_rate, coalesce(r->>'error', r->>'status'));
  insert into wf_res(chk, ok, detail) values ('13 audit: one «line_relief_waiver_term» per waived line', (select count(*) = 2 from clinic_reception.audit a
    where a.action = 'line_relief_waiver_term' and a.entity_id in (w1.id, w2.id)), 'audit');
  insert into wf_res(chk, ok, detail) values ('14 nothing outside the fixture', (select count(*) = 0 from clinic_reception.line_reliefs lr
    where lr.confirm_mode = 'term' and lr.order_id not in (o1, o2, o3, o4)), 'scope');
exception when others then insert into wf_res(chk, ok, detail) values ('xx unexpected', false, left(sqlstate || ' ' || sqlerrm, 200));
end $post$;

insert into wf_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 15, count(*) || ' rows' from wf_res;
select n, chk, ok, detail from wf_res order by n;
rollback;
