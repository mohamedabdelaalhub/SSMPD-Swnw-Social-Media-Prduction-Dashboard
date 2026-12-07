-- «صلّح تصحيح المصدر» (owner 2026-12-06, via main chat 7; case: a visit booked as «كلينك» that was really فيزيتا, so the doctor's share
-- was wrong). Two changes to «تصحيح المصدر» (20261202210000), the request + المدير المالي approval stay exactly as they are:
-- 1. ANY visit, not only «غير معروف»: clinic_reception_source_fix 'list' with payload scope 'all' lists started visits of ANY source
--    (search by name / file / phone / visit no / doctor is required — at least 2 letters — so the list stays small), each with its
--    current source. The default list (scope 'unknown') is unchanged. 'request' already accepted any source (unchanged).
-- 2. On 'approve', when the visit's services were already EXECUTED, the performer's fee is recalculated on the new source, through the
--    reception journal (never a direct edit of a balance), one row per order in clinic_reception.source_fix_fees + audit:
--      the fee rule is the live one: (net − platform share − referral − materials) × rate. The platform share
--      (clinic_reception.platform_cut — only the platform's own booked «كشف») and the rate (clinic_reception.fee_rate — «مريض الدكتور
--      نفسه») are read BEFORE and AFTER the source changes; the rest of the base (referral, materials) is what the fee already used:
--        base = old fee ÷ old rate;  new fee = round((base + old platform share − new platform share) × new rate, 2).
--      Lower fee: Dr 2120 / Cr 5111 up to what is still owed to the performer, the rest Dr 1194 / Cr 5111 (already paid out → a debt
--      netted off the performer's next fee, the 20261126200000 pattern). Higher fee: Dr 5111 / Cr 2120. Same dimensions as the original
--      doctor_fee entry. orders.doctor_fee is set to the new fee.
--    The platform's own share (what the centre owes فيزيتا… 5233) is not posted per visit: «حسابات آخر الشهر» reads appointments.source,
--    so the corrected visit counts for the new platform — unless that month's platform audit is already approved (its figure is
--    frozen): then the result says so («platform_audit_closed») for the accountant.
--    Refused (nothing changes): a visit with a posted hand-typed referral commission moving TO a platform (a platform visit has no
--    referral — the accounts review the referral first); a closed accounting period (the journal refuses it).
-- Wraps public.clinic_reception_source_fix (previous kept as clinic_reception.source_fix_before_refee). Nothing existing is removed.
-- Rollback: supabase/rollbacks/20261206560000_source_fix_any_visit_refee.rollback.sql (posted corrections stay: they are normal entries)
-- Live dry-run (rolled back): tests/source-fix-refee-live-rollback.sql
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

commit;
