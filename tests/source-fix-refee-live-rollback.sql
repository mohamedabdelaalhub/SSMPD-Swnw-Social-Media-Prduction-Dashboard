-- Live dry-run (rolled back) of 20261206560000_source_fix_any_visit_refee.sql: the migration body verbatim, then on the LIVE workspace:
--   1. a PLAIN reception account finds a real EXECUTED visit of a non-platform source with «أي زيارة» (scope 'all', by file number);
--   2. it requests «تصحيح المصدر» → فيزيتا; the same reception account cannot approve it;
--   3. a financial manager (another person) approves → the source is فيزيتا, the order's doctor fee is recalculated with the platform's
--      25% share off the كشف (old fee ÷ rate − share) × rate, a doctor_fee_source_fix journal entry with the original dimensions exists,
--      and a source_fix_fees row;
--   4. prints the order id + the old fee: after the ROLLBACK, read it again — it must be the old fee (nothing stays).
-- Nothing stays: ROLLBACK at the end.
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_source_fix(uuid,text,jsonb)') is null or to_regclass('clinic_reception.source_fixes') is null then
    raise exception 'طبّق «تصحيح المصدر» (20261202210000) الأول'; end if;
  if to_regprocedure('clinic_reception.platform_cut(uuid,numeric)') is null or to_regprocedure('clinic_reception.fee_rate(uuid,uuid,numeric)') is null
     or to_regprocedure('clinic_reception.event_post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null then
    raise exception 'طبّق نسبة المنصة (20261126200000) ومريض الدكتور نفسه (20261202230000) الأول'; end if;
  if to_regprocedure('clinic_reception.source_fix_before_refee(uuid,text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table if not exists clinic_reception.source_fix_fees (
  id uuid primary key default gen_random_uuid(),
  fix_id uuid not null references clinic_reception.source_fixes(id),
  order_id uuid not null,
  workspace_id uuid not null,
  old_source text not null, new_source text not null,
  net numeric(14,2) not null, old_cut numeric(14,2) not null, new_cut numeric(14,2) not null,
  old_rate numeric not null, new_rate numeric not null,
  old_fee numeric(14,2) not null, new_fee numeric(14,2) not null,
  receivable numeric(14,2) not null default 0,
  created_by uuid not null, created_at timestamptz not null default now(),
  unique (fix_id, order_id));
alter table clinic_reception.source_fix_fees enable row level security;
revoke all on clinic_reception.source_fix_fees from public, anon, authenticated;

alter function public.clinic_reception_source_fix(uuid, text, jsonb) rename to source_fix_before_refee;
alter function public.source_fix_before_refee(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.source_fix_before_refee(uuid, text, jsonb) from public, anon, authenticated;

-- 1) any visit (search required)
create function clinic_reception.source_fix_list_all(p_workspace uuid, p_payload jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view'); v_from date; v_to date; v_q text; flt text; v_rows jsonb; cnt jsonb; can_req boolean := false;
begin
  v_from := coalesce(nullif(p_payload->>'from', '')::date, date '2026-11-01');
  v_to := coalesce(nullif(p_payload->>'to', '')::date, clinic_reception.cairo_day(now()));
  if v_to < v_from or v_to - v_from > 400 then raise exception 'اختار فترة صح'; end if;
  v_q := nullif(btrim(coalesce(p_payload->>'q', '')), '');
  flt := coalesce(nullif(p_payload->>'filter', ''), 'all');
  begin perform clinic_reception.access(p_workspace, 'book'); can_req := true; exception when others then can_req := false; end;
  if v_q is null or length(v_q) < 2 then
    return jsonb_build_object('scope', 'all', 'need_q', true, 'from', v_from, 'to', v_to, 'counts', jsonb_build_object('total', 0, 'suggested', 0, 'pending', 0),
                              'rows', '[]'::jsonb, 'can_request', can_req, 'can_review', clinic_finance.allowed('review'));
  end if;
  with base as (
    select a.id, a.starts_at, a.status, coalesce(a.source, 'unknown') source, v.id visit_id, v.visit_no, p.name patient, p.file_no, pr.name doctor, s.name service,
           (select coalesce(sum(i.amount), 0) from clinic_reception.invoices i where i.visit_id = v.id) amount,
           clinic_reception.source_fix_suggest(a.id) suggestion,
           (select jsonb_build_object('id', x.id, 'source', x.new_source, 'label', clinic_reception.source_fix_label(x.new_source), 'mine', x.requested_by = me)
              from clinic_reception.source_fixes x where x.appointment_id = a.id and x.status = 'pending') pending,
           exists (select 1 from clinic_reception.requests r where r.workspace_id = p_workspace and r.kind = 'service_void' and r.status = 'pending'
                     and (r.payload->>'visit_id' = v.id::text or r.payload->>'appointment_id' = a.id::text)) void_pending
      from clinic_reception.appointments a
      join clinic_reception.visits v on v.appointment_id = a.id
      left join clinic_reception.patients p on p.id = a.patient_id
      left join clinic_reception.providers pr on pr.id = a.provider_id
      left join clinic_reception.services s on s.id = a.service_id
     where a.workspace_id = p_workspace and a.status not in ('cancelled', 'no_show')
       and clinic_reception.cairo_day(a.starts_at) between v_from and v_to
       and (p.name ilike '%' || v_q || '%' or p.file_no ilike '%' || v_q || '%' or p.phone ilike '%' || v_q || '%'
            or pr.name ilike '%' || v_q || '%' or v.visit_no::text = v_q))
  select jsonb_build_object('total', count(*), 'suggested', count(*) filter (where suggestion is not null and suggestion <> source),
                            'pending', count(*) filter (where pending is not null)),
         coalesce((select jsonb_agg(jsonb_build_object('appointment_id', b.id, 'visit_id', b.visit_id, 'visit_no', b.visit_no, 'starts_at', b.starts_at,
                     'status', b.status, 'patient', b.patient, 'file_no', b.file_no, 'doctor', b.doctor, 'service', b.service, 'amount', b.amount,
                     'source', b.source, 'source_label', clinic_reception.source_fix_label(b.source),
                     'suggestion', case when b.suggestion <> b.source then b.suggestion end,
                     'suggestion_label', case when b.suggestion <> b.source then clinic_reception.source_fix_label(b.suggestion) end,
                     'pending', b.pending, 'void_pending', b.void_pending) order by b.starts_at desc)
                     from (select * from base b2 where flt = 'all' or (flt = 'suggested' and b2.suggestion is not null and b2.suggestion <> b2.source)
                              or (flt = 'pending' and b2.pending is not null) order by b2.starts_at desc limit 200) b), '[]'::jsonb)
    into cnt, v_rows from base;
  return jsonb_build_object('scope', 'all', 'from', v_from, 'to', v_to, 'counts', cnt, 'rows', v_rows, 'can_request', can_req, 'can_review', clinic_finance.allowed('review'));
end $$;
revoke all on function clinic_reception.source_fix_list_all(uuid, jsonb) from public, anon, authenticated;

-- 2) the fee of the executed services follows the approved source
create function public.clinic_reception_source_fix(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare ws uuid := p_workspace; fx clinic_reception.source_fixes%rowtype; r jsonb; pre jsonb := '{}'::jsonb; o record; x jsonb; me uuid;
  cut_new numeric; rate_new numeric; base numeric; new_fee numeric; diff numeric; liab numeric; p1 numeric; p2 numeric; fid uuid; dims jsonb;
  changes jsonb := '[]'::jsonb; closed boolean := false; mo date;
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);
  if ws is null then
    select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
    if ws is null then raise exception 'مساحة الاستقبال الحية مش موجودة'; end if;
  end if;
  if p_action = 'list' and coalesce(p_payload->>'scope', 'unknown') = 'all' then return clinic_reception.source_fix_list_all(ws, p_payload); end if;
  if p_action is distinct from 'approve' then return clinic_reception.source_fix_before_refee(ws, p_action, p_payload); end if;

  select * into fx from clinic_reception.source_fixes where id = nullif(p_payload->>'id', '')::uuid and workspace_id = ws;
  if found and fx.status = 'pending' then
    -- a hand-typed referral already posted cannot stay on a platform visit: the accounts review it first
    if exists (select 1 from clinic_finance.month_end_parties q where q.key = fx.new_source and q.percent is not null)
       and exists (select 1 from clinic_reception.orders oo
                     join clinic_reception.journal rj on rj.workspace_id = oo.workspace_id and rj.source = 'referral_fee' and rj.source_id = oo.id
                     left join clinic_reception.order_ext e on e.order_id = oo.id
                    where oo.visit_id = fx.visit_id and coalesce((e.priced->>'referral_auto')::boolean, false) = false) then
      raise exception 'على الزيارة دي عمولة إحالة متسجلة — الحسابات تراجعها الأول، وبعدين اعتمد تصحيح المصدر' using errcode = 'P0001';
    end if;
    -- the platform share and the rate BEFORE the source changes
    for o in select oo.id, coalesce(oo.net_revenue, round(oo.price * oo.quantity * (1 - oo.discount / 100), 2)) net, ag.rate, ag.finance_contract_id
               from clinic_reception.orders oo join clinic_reception.doctor_agreements ag on ag.id = oo.agreement_id
              where oo.visit_id = fx.visit_id and oo.status = 'completed'
                and exists (select 1 from clinic_reception.journal j where j.workspace_id = oo.workspace_id and j.source = 'doctor_fee' and j.source_id = oo.id) loop
      pre := pre || jsonb_build_object(o.id::text, jsonb_build_object('net', o.net, 'cut', clinic_reception.platform_cut(o.id, o.net),
                                                                      'rate', clinic_reception.fee_rate(o.id, o.finance_contract_id, o.rate)));
    end loop;
  end if;

  r := clinic_reception.source_fix_before_refee(ws, p_action, p_payload);   -- the unchanged decision: role, maker ≠ checker, source update, audit
  if r->>'status' is distinct from 'approved' or pre = '{}'::jsonb then return r; end if;

  me := public.my_admin_id();
  for o in select oo.id, oo.workspace_id, oo.doctor_fee, ag.rate, ag.finance_contract_id
             from clinic_reception.orders oo join clinic_reception.doctor_agreements ag on ag.id = oo.agreement_id
            where oo.id::text in (select jsonb_object_keys(pre)) for update of oo loop
    x := pre->(o.id::text);
    cut_new := clinic_reception.platform_cut(o.id, (x->>'net')::numeric);
    rate_new := clinic_reception.fee_rate(o.id, o.finance_contract_id, o.rate);
    if coalesce((x->>'rate')::numeric, 0) <= 0 then continue; end if;
    base := coalesce(o.doctor_fee, 0) * 100 / (x->>'rate')::numeric;
    new_fee := round(greatest(0, base + (x->>'cut')::numeric - cut_new) * rate_new / 100, 2);
    diff := new_fee - coalesce(o.doctor_fee, 0);
    if diff = 0 then continue; end if;
    select j.dimensions into dims from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = 'doctor_fee' and j.source_id = o.id;
    insert into clinic_reception.source_fix_fees(fix_id, order_id, workspace_id, old_source, new_source, net, old_cut, new_cut, old_rate, new_rate, old_fee, new_fee, created_by)
      values (fx.id, o.id, o.workspace_id, fx.old_source, fx.new_source, (x->>'net')::numeric, (x->>'cut')::numeric, cut_new, (x->>'rate')::numeric, rate_new,
              coalesce(o.doctor_fee, 0), new_fee, me) returning id into fid;
    if diff < 0 then
      liab := -clinic_reception.balance(o.workspace_id, '2120', 'provider_id', dims->>'provider_id');
      p1 := least(-diff, greatest(coalesce(liab, 0), 0)); p2 := -diff - p1;
      if p1 > 0 then perform clinic_reception.event_post(o.workspace_id, 'doctor_fee_source_fix', fid, 'تصحيح أتعاب المنفّذ بعد تصحيح مصدر الحجز', '2120', '5111', p1, dims); end if;
      if p2 > 0 then perform clinic_reception.event_post(o.workspace_id, 'doctor_receivable_source_fix', fid, 'مبلغ مستحق من الطبيب بعد تصحيح أتعاب سبق صرفها', '1194', '5111', p2, dims);
        update clinic_reception.source_fix_fees set receivable = p2 where id = fid; end if;
    else
      perform clinic_reception.event_post(o.workspace_id, 'doctor_fee_source_fix', fid, 'تصحيح أتعاب المنفّذ بعد تصحيح مصدر الحجز', '5111', '2120', diff, dims);
    end if;
    update clinic_reception.orders set doctor_fee = new_fee where id = o.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (o.workspace_id, me, 'source_fix_fee', o.id, jsonb_build_object('request', fx.id, 'from', fx.old_source, 'to', fx.new_source, 'old_fee', o.doctor_fee,
              'new_fee', new_fee, 'old_cut', x->>'cut', 'new_cut', cut_new, 'old_rate', x->>'rate', 'new_rate', rate_new));
    changes := changes || jsonb_build_object('order_id', o.id, 'old_fee', coalesce(o.doctor_fee, 0), 'new_fee', new_fee, 'receivable', coalesce(p2, 0));
    p2 := 0;
  end loop;
  -- the platform's month-end audit already approved for that month: its figure is frozen
  select date_trunc('month', clinic_reception.cairo_day(a.starts_at))::date into mo from clinic_reception.appointments a where a.id = fx.appointment_id;
  if to_regclass('clinic_finance.platform_audits') is not null then
    execute 'select exists (select 1 from clinic_finance.platform_audits p where p.status = ''approved'' and p.party in ($1, $2) and $3 between p.from_month and p.to_month)'
      into closed using fx.old_source, fx.new_source, mo;
  end if;
  return r || jsonb_build_object('fees', changes, 'platform_audit_closed', coalesce(closed, false));
end $$;
revoke all on function public.clinic_reception_source_fix(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_source_fix(uuid, text, jsonb) to authenticated;

create temp table sfx(step text, ok boolean, detail text) on commit drop;
grant all on sfx to authenticated, service_role;
do $$
declare rec_admin uuid; rec_uid uuid; fin_admin uuid; fin_uid uuid; ws uuid; c record; l jsonb; r jsonb; req uuid; ok boolean; cut numeric; expect numeric; nf numeric; nsrc text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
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
  -- the reviewer: an active financial manager (an administrative role — no exclusion needed), not the requester
  select xr_f.id, xr_f.user_id into fin_admin, fin_uid from public.admins xr_f
   where xr_f.active and xr_f.role = 'financial_manager' and xr_f.user_id is not null and xr_f.id <> rec_admin order by xr_f.created_at, xr_f.id limit 1;
  if fin_admin is null then raise exception 'no financial manager to approve with'; end if;
  -- a real executed كشف of a non-platform source, fee posted, no referral, no pending fix
  select o.id oid, o.doctor_fee, ag.rate, a.id aid, a.source, p.file_no, coalesce(o.net_revenue, round(o.price * o.quantity * (1 - o.discount / 100), 2)) net into c
    from clinic_reception.orders o
    join clinic_reception.visits v on v.id = o.visit_id
    join clinic_reception.appointments a on a.id = v.appointment_id
    join clinic_reception.patients p on p.id = a.patient_id
    join clinic_reception.services s on s.id = o.service_id
    join clinic_reception.doctor_agreements ag on ag.id = o.agreement_id
   where o.workspace_id = ws and o.status = 'completed' and o.doctor_fee > 0 and ag.rate > 0 and o.service_id = a.service_id
     and clinic_reception.consult_kind(s.name) = 'K' and a.discount_kind is distinct from 'vezeeta'
     and coalesce(a.source, 'unknown') not in (select q.key from clinic_finance.month_end_parties q where q.percent is not null)
     and coalesce(a.source, 'unknown') <> 'own_patient' and nullif(btrim(coalesce(p.file_no, '')), '') is not null
     and exists (select 1 from clinic_reception.journal j where j.workspace_id = ws and j.source = 'doctor_fee' and j.source_id = o.id)
     and not exists (select 1 from clinic_reception.journal j where j.workspace_id = ws and j.source = 'referral_fee' and j.source_id = o.id)
     and not exists (select 1 from clinic_reception.source_fixes x where x.appointment_id = a.id and x.status = 'pending')
   order by o.completed_at desc nulls last limit 1;
  if c.oid is null then raise exception 'no executed non-platform كشف to test with'; end if;

  -- 1-2) reception: find it with «أي زيارة», request, cannot approve
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  execute 'set local role authenticated';
  l := public.clinic_reception_source_fix(ws, 'list', jsonb_build_object('scope', 'all', 'q', c.file_no, 'from', '2026-01-01'));
  r := public.clinic_reception_source_fix(ws, 'request', jsonb_build_object('appointment_id', c.aid, 'source', 'vezeeta', 'reason', 'اختبار حي — يتراجع'));
  req := (r->>'id')::uuid;
  begin
    perform public.clinic_reception_source_fix(ws, 'approve', jsonb_build_object('id', req)); ok := false;
  exception when others then ok := true;
  end;
  execute 'reset role';
  insert into sfx values ('1 reception finds any visit', exists (select 1 from jsonb_array_elements(l->'rows') e where e->>'appointment_id' = c.aid::text and e->>'source' = coalesce(c.source, 'unknown')),
    'source ' || coalesce(c.source, 'unknown') || ' · rows ' || jsonb_array_length(l->'rows'));
  insert into sfx values ('2 reception requests, cannot approve', req is not null and ok, coalesce(r::text, '-'));

  -- 3) the financial manager approves → fee recalculated
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fin_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fin_uid::text, true);
  execute 'set local role authenticated';
  r := public.clinic_reception_source_fix(ws, 'approve', jsonb_build_object('id', req));
  execute 'reset role';
  select a.source into nsrc from clinic_reception.appointments a where a.id = c.aid;
  cut := clinic_reception.platform_cut(c.oid, c.net);
  expect := round(greatest(0, c.doctor_fee * 100 / c.rate - cut) * c.rate / 100, 2);
  select o.doctor_fee into nf from clinic_reception.orders o where o.id = c.oid;
  insert into sfx values ('3 approve → fee recalculated', r->>'status' = 'approved' and nsrc = 'vezeeta' and cut > 0 and nf = expect and nf < c.doctor_fee
    and exists (select 1 from clinic_reception.source_fix_fees f join clinic_reception.journal j on j.source_id = f.id and j.source in ('doctor_fee_source_fix', 'doctor_receivable_source_fix')
                 where f.order_id = c.oid and f.old_fee = c.doctor_fee and f.new_fee = expect
                   and j.dimensions = (select j0.dimensions from clinic_reception.journal j0 where j0.workspace_id = ws and j0.source = 'doctor_fee' and j0.source_id = c.oid)),
    'net ' || c.net || ' · rate ' || c.rate || ' · platform share ' || cut || ' · fee ' || c.doctor_fee || ' → ' || coalesce(nf::text, '-') || ' (expected ' || expect || ') · ' || coalesce(r->>'fees', '-'));
  insert into sfx values ('4 after ROLLBACK read again', true, 'order ' || c.oid || ' must be back to fee ' || c.doctor_fee || ' and source ' || coalesce(c.source, 'unknown'));
end $$;
select step, ok, detail from sfx order by step;
do $$ begin if exists (select 1 from sfx where not ok) then raise exception 'source_fix_refee live check failed'; end if; end $$;
rollback;
