-- «🏠 مواصلات زيارة منزلية» (owner 2026-12-15 via main 9: «اعمل الحل الأول وخليه ضمن الخدمة كمصروف»; mockup approved «نفّذ مواصلات
-- الزيارة المنزلية» — docs/ui-references/mockups/home-visit-transport.html). Reception gives the nurse cash for a tuk-tuk / microbus to a
-- home visit: there is no receipt.
--   * a new shift-expense item 'home_transport' (account 5216 like «توصيل ومواصلات», no_receipt like «إكراميات», needs_visit). Same
--     spend path, limits (per-expense max, shift margin, drawer cash, over-threshold approval) and finance post-review — the existing
--     public.clinic_finance_shift_expense does all of it; this file only wraps it.
--   * 'spend' with that item REQUIRES p.visit_id: a home visit (appointment_extras.home or a home service on it) of a LIVE workspace the
--     caller is a member of, open (or finished within 12 h — the nurse may be paid on return), and a reason ≥ 5. The reason stored gets
--     « — زيارة <patient> (<file>)» so every existing screen (finance review, approvals, ledger memo) names the visit; the request
--     payload gets visit_id / appointment_id / workspace_id.
--   * 'home_visits': the picker list (open + finished ≤ 12 h home visits of the caller's live workspaces, last 2 days).
--   * 'list' (finance review): each expense row gains 'visit' {appointment_id, patient, file_no} when linked.
--   * public.clinic_reception_home_transport(ws, from, to): the transport paid per appointment for the card («🏠 مواصلات» line — a cost to
--     the centre, NOT charged to the patient) + the visit's invoiced total; amounts hidden when money_scope() = 'none'.
--   * public.report_service_profit wrapped: 'transport' per service (each linked transport split equally over the visit's executed
--     services, by the visit's day, keyed name + department like the base rows) and 'net_after_transport' = net_margin − transport;
--     totals.transport = every linked transport of the period (+ 'transport_unallocated' for visits with no executed service yet).
--     The GL posting stays overhead 5216 (dept_net_month unchanged — Finance 5).
-- In-place: shift_expense_items() replaced (old text saved). Wrapped: clinic_finance_shift_expense → clinic_finance.shift_expense_before_transport,
-- report_service_profit → clinic_finance.service_profit_before_transport. Nothing removed.
-- Rollback: supabase/rollbacks/20261215900000_home_visit_transport.rollback.sql (refused once a home_transport expense exists).
-- Live dry-run: tests/home-visit-transport-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_finance_shift_expense(text,jsonb)') is null or to_regprocedure('clinic_finance.shift_expense_items()') is null
     or to_regprocedure('public.report_service_profit(date,date,uuid)') is null then raise exception 'مصروفات الوردية / ربحية الخدمات مش موجودة'; end if;
  if to_regprocedure('clinic_finance.shift_expense_before_transport(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if position('"tips"' in pg_get_functiondef('clinic_finance.shift_expense_items()'::regprocedure)) = 0
     or position('{"key":"other"' in pg_get_functiondef('clinic_finance.shift_expense_items()'::regprocedure)) = 0 then
    raise exception 'قايمة بنود مصروفات الوردية اتغيّرت — راجعها قبل التطبيق'; end if;
end $$;

create table clinic_finance.home_transport_saved_defs(name text primary key, def text not null);
revoke all on clinic_finance.home_transport_saved_defs from public, anon, authenticated;
insert into clinic_finance.home_transport_saved_defs values ('shift_expense_items', pg_get_functiondef('clinic_finance.shift_expense_items()'::regprocedure));

do $$ begin
  execute replace(pg_get_functiondef('clinic_finance.shift_expense_items()'::regprocedure), '{"key":"other"',
    '{"key":"home_transport","label":"🏠 مواصلات زيارة منزلية","account":"5216","no_receipt":true,"needs_visit":true},
    {"key":"other"');
  if not exists (select 1 from jsonb_array_elements(clinic_finance.shift_expense_items()) e where e->>'key' = 'home_transport') then raise exception 'item patch failed'; end if;
end $$;

-- a home visit the caller may link a transport to (null when not)
create function clinic_finance.home_visit_for_transport(p_visit uuid, p_me uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('visit_id', v.id, 'appointment_id', v.appointment_id, 'workspace_id', v.workspace_id, 'status', v.status, 'opened_at', v.opened_at,
           'patient', pt.name, 'file_no', pt.file_no,
           'services', (select string_agg(coalesce(o.snapshot->>'name', s.name), '، ' order by o.created_at) from clinic_reception.orders o
                          left join clinic_reception.services s on s.id = o.service_id where o.visit_id = v.id and o.status <> 'cancelled'),
           'nurse', (select a2.name from public.admins a2 where a2.id = (to_jsonb(ap) ->> 'nurse_admin_id')::uuid))
    from clinic_reception.visits v
    join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live' and not coalesce((to_jsonb(w) ->> 'training')::boolean, false)
    join clinic_reception.appointments ap on ap.id = v.appointment_id
    join clinic_reception.patients pt on pt.id = v.patient_id
   where v.id = p_visit
     and (v.status = 'open' or (v.status = 'completed' and coalesce(v.closed_at, now()) > now() - interval '12 hours'))
     and (exists (select 1 from clinic_reception.appointment_extras x where x.appointment_id = v.appointment_id and x.home)
          or exists (select 1 from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id where o.visit_id = v.id and s.is_home))
     and (public.is_super() or exists (select 1 from clinic_reception.members m where m.workspace_id = v.workspace_id and m.admin_id = p_me))
$$;
revoke all on function clinic_finance.home_visit_for_transport(uuid, uuid) from public, anon, authenticated;

alter function public.clinic_finance_shift_expense(text, jsonb) rename to shift_expense_before_transport;
alter function public.shift_expense_before_transport(text, jsonb) set schema clinic_finance;
revoke all on function clinic_finance.shift_expense_before_transport(text, jsonb) from public, anon, authenticated;
create function public.clinic_finance_shift_expense(p_action text, p jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- home_visit_transport wrapper
declare q jsonb := coalesce(p, '{}'); me uuid := public.my_admin_id(); hv jsonb; why text; r jsonb; rid uuid;
begin
  if p_action = 'home_visits' then
    if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
    return coalesce((select jsonb_agg(x order by (x->>'status') = 'completed', x->>'opened_at' desc) from (
        select clinic_finance.home_visit_for_transport(v.id, me) x from clinic_reception.visits v
         where v.opened_at > now() - interval '2 days' and (v.status = 'open' or v.closed_at > now() - interval '12 hours')) y where x is not null), '[]'::jsonb);
  end if;
  if p_action = 'spend' and q->>'item' = 'home_transport' then
    hv := clinic_finance.home_visit_for_transport(nullif(q->>'visit_id', '')::uuid, me);
    if hv is null then raise exception 'اختار الزيارة المنزلية (مفتوحة أو خلصت من أقل من 12 ساعة)'; end if;
    why := btrim(coalesce(q->>'reason', ''));
    if length(why) < 5 then raise exception 'اكتب المشوار ومين أخده (5 حروف على الأقل)'; end if;
    r := clinic_finance.shift_expense_before_transport(p_action,
           q || jsonb_build_object('reason', left(why, 200) || ' — زيارة ' || coalesce(hv->>'patient', '') || coalesce(' (' || (hv->>'file_no') || ')', ''), 'receipt_path', ''));
    rid := nullif(r->>'id', '')::uuid;
    if rid is not null and not coalesce((r->>'duplicate')::boolean, false) then
      update clinic_finance.requests set payload = payload || jsonb_build_object('visit_id', hv->>'visit_id', 'appointment_id', hv->>'appointment_id',
             'workspace_id', hv->>'workspace_id', 'patient', hv->>'patient', 'file_no', hv->>'file_no') where id = rid;
      insert into clinic_finance.audit(actor, action, entity_id, detail)
        values (me, 'home_transport', rid, jsonb_build_object('visit', hv->>'visit_id', 'appointment', hv->>'appointment_id', 'amount', r->'amount'));
    end if;
    return r || jsonb_build_object('visit', hv);
  end if;
  r := clinic_finance.shift_expense_before_transport(p_action, p);
  if p_action = 'list' and jsonb_typeof(r->'expenses') = 'array' then
    r := jsonb_set(r, '{expenses}', coalesce((select jsonb_agg(case when q2.payload ? 'visit_id'
             then e || jsonb_build_object('visit', jsonb_build_object('appointment_id', q2.payload->>'appointment_id', 'patient', q2.payload->>'patient', 'file_no', q2.payload->>'file_no'))
             else e end order by ord)
      from jsonb_array_elements(r->'expenses') with ordinality t(e, ord) left join clinic_finance.requests q2 on q2.id = nullif(e->>'id', '')::uuid), '[]'::jsonb));
  end if;
  return r;
end $$;
revoke all on function public.clinic_finance_shift_expense(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_shift_expense(text, jsonb) to authenticated;

-- the card: transport paid per appointment (a cost to the centre, not the patient)
create function public.clinic_reception_home_transport(p_workspace uuid, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare hidden boolean;
begin
  perform clinic_reception.access(p_workspace, 'view');
  hidden := coalesce(public.money_scope(), 'none') = 'none';
  return jsonb_build_object('money_hidden', hidden, 'items', coalesce((select jsonb_agg(jsonb_build_object(
      'appointment_id', q.payload->>'appointment_id', 'visit_id', q.payload->>'visit_id', 'at', q.created_at, 'by', ad.name,
      'amount', case when hidden then null else q.amount end, 'status', q.status, 'post_review', q.post_review,
      'visit_total', case when hidden then null else (select coalesce(sum(i.amount), 0) from clinic_reception.invoices i
                        where i.visit_id = (q.payload->>'visit_id')::uuid and i.kind = 'service') end) order by q.created_at)
    from clinic_finance.requests q left join public.admins ad on ad.id = q.created_by
   where q.kind = 'expense' and q.payload->>'item' = 'home_transport' and q.payload->>'workspace_id' = p_workspace::text
     and q.status in ('approved', 'pending')
     and exists (select 1 from clinic_reception.appointments a where a.id = (q.payload->>'appointment_id')::uuid
                  and (a.starts_at at time zone 'Africa/Cairo')::date between p_from and p_to)), '[]'::jsonb));
end $$;
revoke all on function public.clinic_reception_home_transport(uuid, date, date) from public, anon;
grant execute on function public.clinic_reception_home_transport(uuid, date, date) to authenticated;

-- service profit: transport per service
alter function public.report_service_profit(date, date, uuid) rename to service_profit_before_transport;
alter function public.service_profit_before_transport(date, date, uuid) set schema clinic_finance;
revoke all on function clinic_finance.service_profit_before_transport(date, date, uuid) from public, anon, authenticated;
create function public.report_service_profit(p_from date, p_to date, p_branch uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- home_visit_transport wrapper
-- Finance 5 review: period by the VISIT's day (Cairo date of visits.opened_at), keyed like the base rows (services.name + services.department),
-- the total = every approved, non-rejected linked transport (rounded once), and what has no executed service yet = «غير موزّعة».
declare v jsonb := clinic_finance.service_profit_before_transport(p_from, p_to, p_branch); tr jsonb; tot numeric; un numeric;
begin
  with t as (
    select q.id, q.amount, vv.id vid from clinic_finance.requests q
      join clinic_reception.visits vv on vv.id = (q.payload->>'visit_id')::uuid
     where q.kind = 'expense' and q.payload->>'item' = 'home_transport' and q.status = 'approved' and coalesce(q.post_review, '') <> 'rejected'
       and (vv.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to
       and (p_branch is null or exists (select 1 from clinic_reception.workspaces w where w.id = vv.workspace_id and w.branch_id = p_branch))),
  o as (
    select t.id, t.amount / count(*) over (partition by t.id) share, s.name || '|' || coalesce(s.department, '') k
      from t join clinic_reception.orders ro on ro.visit_id = t.vid and ro.status = 'completed' join clinic_reception.services s on s.id = ro.service_id)
  select coalesce((select jsonb_object_agg(k, amt) from (select k, round(sum(share), 2) amt from o group by k) z), '{}'::jsonb),
         coalesce((select sum(amount) from t), 0),
         coalesce((select sum(amount) from t where not exists (select 1 from o where o.id = t.id)), 0)
    into tr, tot, un;
  v := jsonb_set(v, '{rows}', coalesce((select jsonb_agg(e || jsonb_build_object('transport', coalesce((tr->>((e->>'service') || '|' || coalesce(e->>'specialty', '')))::numeric, 0),
          'net_after_transport', coalesce((e->>'net_margin')::numeric, 0) - coalesce((tr->>((e->>'service') || '|' || coalesce(e->>'specialty', '')))::numeric, 0)) order by ord)
        from jsonb_array_elements(coalesce(v->'rows', '[]'::jsonb)) with ordinality x(e, ord)), '[]'::jsonb));
  v := jsonb_set(v, '{totals}', coalesce(v->'totals', '{}'::jsonb) || jsonb_build_object('transport', tot, 'transport_unallocated', un,
         'net_after_transport', coalesce((v->'totals'->>'net_margin')::numeric, 0) - tot));
  return v;
end $$;
revoke all on function public.report_service_profit(date, date, uuid) from public, anon;
grant execute on function public.report_service_profit(date, date, uuid) to authenticated;

commit;
