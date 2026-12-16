-- Live dry-run of 20261215900000_home_visit_transport («🏠 مواصلات زيارة منزلية») — ONE transaction ending in ROLLBACK (nothing kept,
-- nothing posted, nothing sent). Fixture inside the transaction only (like tests/shift-expense-items-live-rollback.sql): a THROWAWAY
-- collection register + shift for a real plain RECEPTION cashier (docs/LIVE-TESTS.md snippet) with 500 cash posted, limits 200 / 500;
-- a THROWAWAY patient with an OPEN home visit (booking flag) and an open NON-home visit in the live workspace. The two bookings are
-- 'completed' at 03:00 / 03:40 Cairo 30 days ago (separate slots): the same-patient guard, the nursing notifier and the follow-up link only act
-- on booked / arrived, and the provider gap / fallback guards see a night slot; the visits themselves are open now (what the feature checks). Calls run as that cashier
-- («authenticated», own JWT). Output: one table + «999 all checks» + timings; a failure prints its sub-condition first (≤ 150 chars).
begin;
set local statement_timeout = '120s';
create temp table hv_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table hv_ctx(k text primary key, v text) on commit drop;
create function pg_temp.hv_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.hv_se(a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_finance_shift_expense(a, p);
  perform set_config('role', 'postgres', true); return coalesce(r, 'null'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 140)); end $f$;
do $pre$
declare ws uuid; ca uuid; cu uuid; fm uuid; acct text; inc text; rg uuid; sid uuid; s1 uuid; prov uuid; pt uuid; ap uuid; vi uuid; ap2 uuid; vi2 uuid; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select xr_a.id, xr_a.user_id into ca, cu from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.workspace_id = ws and m.admin_id = xr_a.id and 'collect' = any(m.capabilities))
     and not exists (select 1 from clinic_finance.shifts x where x.cashier_id = xr_a.id and x.status = 'open' and x.ended_at is null and not x.is_main)
   order by xr_a.created_at limit 1;
  select a.id into fm from public.admins a where a.active and a.role in ('financial_manager', 'super_admin') order by a.role, a.id limit 1;
  select o.provider_id, o.service_id into prov, s1 from clinic_reception.orders o where o.workspace_id = ws and o.status = 'completed' and o.provider_id is not null order by o.created_at desc limit 1;
  begin
    acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0');
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'حساب تجربة مواصلات منزلية — يتلغي', 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id)
      values ('تجربة مواصلات — تتلغي ' || left(gen_random_uuid()::text, 8), 0, fm, 'collection', acct, ca, (select id from clinic_finance.registers where treasury_kind = 'main' limit 1))
      returning id into rg;
    update clinic_finance.registers set shift_expense_allowance = 500, shift_expense_max = 200 where id = rg;
    insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (rg, ca, gen_random_uuid(), 500) returning id into sid;
    inc := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0');
    insert into clinic_finance.accounts(code, name, kind) values (inc, 'إيراد تجربة مواصلات منزلية — يتلغي', 'income');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (inc, false, true);
    perform set_config('request.jwt.claim.sub', cu::text, true);
    perform clinic_finance.post('collection', gen_random_uuid(), 'تجربة — تحصيل كاش يتلغي', sid, '1111', inc, 500);
    perform set_config('request.jwt.claim.sub', '', true);
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
      values (ws, 'ZZ-DRY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', ca) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, prov, s1, ((current_date - 30)::timestamp + time '03:00') at time zone 'Africa/Cairo', ((current_date - 30)::timestamp + time '03:10') at time zone 'Africa/Cairo', 'completed', ca) returning id into ap;
    insert into clinic_reception.appointment_extras(appointment_id, workspace_id, home, created_by) values (ap, ws, true, ca);
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at)
      values (ws, ap, pt, 'open', ca, now() - interval '50 minutes') returning id into vi;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      values (ws, vi, s1, prov, 0, jsonb_build_object('code', 'DRY', 'name', 'تجربة'), 'completed', ca);
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, prov, s1, ((current_date - 30)::timestamp + time '03:40') at time zone 'Africa/Cairo', ((current_date - 30)::timestamp + time '03:50') at time zone 'Africa/Cairo', 'completed', ca) returning id into ap2;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at)
      values (ws, ap2, pt, 'open', ca, now() - interval '50 minutes') returning id into vi2;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 140); end;
  insert into hv_res(chk, ok, detail) values ('00 fixture (throwaway register + shift 500 cash; reception cashier; open home + open non-home visit)',
    err is null and vi2 is not null and ca is not null, coalesce(err, 'rx ' || left(coalesce(ca::text, '-'), 8) || ' cash ' || coalesce(clinic_finance.shift_cash(sid)::text, '-')));
  if vi2 is null or ca is null then return; end if;
  insert into hv_ctx values ('ws', ws), ('cu', cu), ('sid', sid), ('vi', vi), ('ap', ap), ('vi2', vi2), ('s1', s1);
  insert into hv_res(chk, ok, detail) values ('01 before: no home_transport item yet',
    not exists (select 1 from jsonb_array_elements(clinic_finance.shift_expense_items()) e where e->>'key' = 'home_transport'), 'absent');
end $pre$;

-- >>> body >>>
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

-- <<< body <<<

do $post$
declare ws uuid; cu uuid; sid uuid; vi uuid; ap uuid; vi2 uuid; s1 uuid; r jsonb; rid uuid; dx text; t0 timestamptz; tm text := ''; c0 numeric;
begin
  select v::uuid into ws from hv_ctx where k = 'ws'; select v::uuid into cu from hv_ctx where k = 'cu'; select v::uuid into sid from hv_ctx where k = 'sid';
  select v::uuid into vi from hv_ctx where k = 'vi'; select v::uuid into ap from hv_ctx where k = 'ap'; select v::uuid into vi2 from hv_ctx where k = 'vi2'; select v::uuid into s1 from hv_ctx where k = 's1';
  if vi is null then return; end if;
  perform pg_temp.hv_as(cu);
  r := pg_temp.hv_se('status', '{}');
  insert into hv_res(chk, ok, detail) values ('02 status lists the item (no receipt, needs visit), tips kept, 13 items',
    coalesce((r->'items') @> '[{"key":"home_transport","no_receipt":true,"needs_visit":true}]'::jsonb and (r->'items') @> '[{"key":"tips","no_receipt":true}]'::jsonb
             and jsonb_array_length(r->'items') = 13, false), left(coalesce(r->>'error', 'items ' || coalesce(jsonb_array_length(r->'items')::text, '-')), 150));
  t0 := clock_timestamp(); r := pg_temp.hv_se('home_visits', '{}'); tm := tm || 'home_visits ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  insert into hv_res(chk, ok, detail) values ('03 the picker lists the open home visit, not the non-home one',
    coalesce(r @> jsonb_build_array(jsonb_build_object('visit_id', vi)), false) and not coalesce(r @> jsonb_build_array(jsonb_build_object('visit_id', vi2)), false),
    left(coalesce(r->>'error', 'n=' || coalesce(jsonb_array_length(r)::text, '-')), 150));
  r := pg_temp.hv_se('spend', jsonb_build_object('shift_id', sid, 'item', 'home_transport', 'amount', '60', 'reason', 'تجربة توكتوك', 'visit_id', vi2, 'token', gen_random_uuid()));
  insert into hv_res(chk, ok, detail) values ('04 a non-home visit is refused', r->>'error' like '%اختار الزيارة المنزلية%', left(coalesce(r->>'error', 'spent?!'), 150));
  r := pg_temp.hv_se('spend', jsonb_build_object('shift_id', sid, 'item', 'home_transport', 'amount', '60', 'reason', 'تك', 'visit_id', vi, 'token', gen_random_uuid()));
  insert into hv_res(chk, ok, detail) values ('05 a short reason is refused', r->>'error' like '%المشوار%', left(coalesce(r->>'error', 'spent?!'), 150));
  r := pg_temp.hv_se('spend', jsonb_build_object('shift_id', sid, 'item', 'home_transport', 'amount', '250', 'reason', 'تجربة توكتوك رايح وجاي', 'visit_id', vi, 'token', gen_random_uuid()));
  insert into hv_res(chk, ok, detail) values ('06 the existing per-expense max (200) still applies', r ? 'error', left(coalesce(r->>'error', 'spent?!'), 150));
  c0 := clinic_finance.shift_cash(sid);
  t0 := clock_timestamp();
  r := pg_temp.hv_se('spend', jsonb_build_object('shift_id', sid, 'item', 'home_transport', 'amount', '60', 'reason', 'تجربة توكتوك رايح وجاي', 'visit_id', vi, 'receipt_path', '', 'token', gen_random_uuid()));
  tm := tm || 'spend ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  rid := nullif(r->>'id', '')::uuid;
  select concat_ws('; ', case when rid is null then 'fail: ' || left(coalesce(r->>'error', r::text), 120) end,
           case when q.evidence is distinct from 'no-receipt' then 'fail: evidence=' || coalesce(q.evidence, '-') end,
           case when q.payload->>'visit_id' is distinct from vi::text or q.payload->>'appointment_id' is distinct from ap::text then 'fail: not linked' end,
           case when coalesce(q.reason, '') not like '%زيارة مريض تجربة%' then 'fail: reason=' || left(coalesce(q.reason, '-'), 60) end,
           case when q.payload->>'account' is distinct from '5216' then 'fail: account=' || coalesce(q.payload->>'account', '-') end,
           case when not exists (select 1 from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.source = 'shift_expense' and e.source_id = rid and l.account = '5216' and l.debit = 60)
                then 'fail: not posted Dr 5216 60' end,
           case when clinic_finance.shift_cash(sid) <> c0 - 60 then 'fail: cash ' || c0 || ' → ' || clinic_finance.shift_cash(sid) end)
    into dx from (select 1) z left join clinic_finance.requests q on q.id = rid;
  insert into hv_res(chk, ok, detail) values ('07 spend: no receipt, linked to the visit, reason names it, posted Dr 5216, cash −60', coalesce(dx, '') = '', left(coalesce(nullif(dx, ''), 'ok'), 150));
  t0 := clock_timestamp();
  perform set_config('role', 'authenticated', true);
  begin r := public.clinic_reception_home_transport(ws, current_date - 31, (now() at time zone 'Africa/Cairo')::date);
  exception when others then r := jsonb_build_object('error', left(sqlerrm, 140)); end;
  perform set_config('role', 'postgres', true);
  tm := tm || 'card ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  insert into hv_res(chk, ok, detail) values ('08 the card read shows 60 on that appointment (reception sees amounts)',
    coalesce(r->'items' @> jsonb_build_array(jsonb_build_object('appointment_id', ap::text, 'amount', 60)), false), left(coalesce(r->>'error', (r->'items')::text), 150));
  insert into hv_res(chk, ok, detail) values ('09 the patient is not charged (no invoice / order added)',
    (select count(*) from clinic_reception.orders where visit_id = vi) = 1 and not exists (select 1 from clinic_reception.invoices where visit_id = vi), 'orders/invoices');
  perform pg_temp.hv_as((select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1));
  perform set_config('role', 'authenticated', true);
  begin r := public.report_service_profit((now() at time zone 'Africa/Cairo')::date, (now() at time zone 'Africa/Cairo')::date, null);
  exception when others then r := jsonb_build_object('error', left(sqlerrm, 140)); end;
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into hv_res(chk, ok, detail) values ('10 service profit (super admin) carries the transport in its totals',
    coalesce((r->'totals'->>'transport')::numeric >= 60 and r->'totals' ? 'net_after_transport', false), left(coalesce(r->>'error', (r->'totals')::text), 150));
  insert into hv_res(chk, ok, detail) values ('11 timings', true, tm);
end $post$;

insert into hv_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 12, count(*) filter (where ok) || '/' || count(*) from hv_res;
select n, chk, ok, detail from hv_res order by n;
rollback;
