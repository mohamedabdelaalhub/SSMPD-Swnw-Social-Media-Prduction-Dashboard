-- Live dry-run of 20261214110000_prev_services_full — ONE transaction ending in ROLLBACK (nothing kept, nothing sent).
-- Fixture: a THROWAWAY reception patient + a past completed appointment / visit / order (price 250, doctor fee 50) with a real doctor and
-- service of the live Sono workspace (catalog read only) — created inside the transaction; no real patient, booking or shift is touched.
-- Calls run as a super admin, a financial manager (falls back to a general manager) and a plain reception member (own JWT, docs/LIVE-TESTS.md).
-- Output: one table + «999 all checks». Ids / counts only.
begin;
set local statement_timeout = '120s';
create temp table pf_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table pf_ctx(k text primary key, v uuid) on commit drop;
create function pg_temp.pf_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.pf_call(fn text, ws uuid, pt uuid) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  if fn = 'full' then r := public.clinic_reception_previous_services_full(ws, pt); else r := public.clinic_reception_previous_services(ws, pt); end if;
  perform set_config('role', 'postgres', true); return r;
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
do $pre$
declare ws uuid; ru uuid; ra uuid; su uuid; fu uuid; prov uuid; svc uuid; pt uuid; ap uuid; vi uuid; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', no privileged extra role
  select xr_a.id, xr_a.user_id into ra, ru from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.admin_id = xr_a.id and m.workspace_id = ws and 'view' = any(m.capabilities))
   order by xr_a.created_at limit 1;
  select a.user_id into su from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' order by a.created_at limit 1;
  select a.user_id into fu from public.admins a where a.active and a.user_id is not null and a.role in ('financial_manager', 'general_manager')
   order by a.role desc, a.created_at limit 1;
  select o.provider_id, o.service_id into prov, svc from clinic_reception.orders o where o.workspace_id = ws and o.status = 'completed' order by o.created_at desc limit 1;
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
      values (ws, 'ZZ-DRY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', ra) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, prov, svc, now() - interval '400 days', now() - interval '400 days' + interval '15 minutes', 'completed', ra) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at, closed_at)
      values (ws, ap, pt, 'completed', ra, now() - interval '400 days', now() - interval '400 days') returning id into vi;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by, doctor_fee)
      values (ws, vi, svc, prov, 250, jsonb_build_object('code', 'DRY', 'name', 'تجربة'), 'completed', ra, 50);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into pf_res(chk, ok, detail) values ('00 fixture (throwaway patient / visit / order 250, fee 50)', err is null and pt is not null and ru is not null and su is not null and fu is not null,
    coalesce(err, 'rx ' || left(coalesce(ru::text, '-'), 8) || ' su ' || left(coalesce(su::text, '-'), 8) || ' fm ' || left(coalesce(fu::text, '-'), 8)));
  if pt is null or ru is null or su is null or fu is null then return; end if;
  insert into pf_ctx values ('ws', ws), ('ru', ru), ('su', su), ('fu', fu), ('pt', pt);
  perform pg_temp.pf_as(su);
  insert into pf_res(chk, ok, detail) values ('01 before: the full function does not exist yet', to_regprocedure('public.clinic_reception_previous_services_full(uuid,uuid)') is null, 'absent');
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_previous_services(uuid,uuid)') is null then raise exception 'طبّق 20261213970000 الأول'; end if;
  if to_regprocedure('public.clinic_reception_previous_services_full(uuid,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.allowed(text)') is null or to_regprocedure('public.is_super()') is null or to_regprocedure('clinic_reception.due(uuid)') is null then
    raise exception 'clinic_finance.allowed / is_super / due غير موجودين'; end if;
end $$;

create function public.clinic_reception_previous_services_full(p_workspace uuid, p_patient uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform clinic_reception.access(p_workspace, 'view');
  if not (public.is_super() or clinic_finance.allowed('review')) then
    raise exception 'التفاصيل الكاملة للسوبر أدمن والمدير المالي بس' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'service', x.service, 'date', x.d, 'doctor', x.doctor,
      'list_price', x.list_price, 'discount_percent', x.discount, 'discount_amount', greatest(0, x.list_price - coalesce(x.amount, x.list_price)),
      'discount_kind', x.discount_kind, 'paid', x.paid, 'methods', x.methods, 'credit_used', x.credit_used,
      'payer', case when x.package_visit is not null or x.package_id is not null then 'package' when coalesce(x.payer_amount, 0) > 0 then 'entity' else 'cash' end,
      'payer_amount', coalesce(x.payer_amount, 0), 'package_visit_no', x.package_visit,
      'doctor_fee', x.doctor_fee, 'due', x.due, 'collected', coalesce(x.due, 0) <= 0) order by x.d desc, x.at desc)
    from (select s.name service, (v.opened_at at time zone 'Africa/Cairo')::date d, pr.name doctor, o.created_at at,
                 round(o.price * o.quantity, 2) list_price, o.discount, i.amount, i.payer_amount, i.package_id, o.doctor_fee,
                 to_jsonb(ap)->>'discount_kind' discount_kind,
                 (select e.visit_no from clinic_reception.entitlements e where e.id = o.entitlement_id) package_visit,
                 coalesce((select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = i.id and al.source = 'payment'), 0) paid,
                 coalesce((select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = i.id and al.source = 'credit'), 0) credit_used,
                 (select string_agg(distinct p.method, '، ') from clinic_reception.allocations al join clinic_reception.payments p on p.id = al.payment_id
                   where al.invoice_id = i.id and al.source = 'payment') methods,
                 case when i.id is null then null else clinic_reception.due(i.id) end due
            from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
            join clinic_reception.services s on s.id = o.service_id join clinic_reception.providers pr on pr.id = o.provider_id
            left join clinic_reception.appointments ap on ap.id = v.appointment_id
            left join clinic_reception.invoices i on i.order_id = o.id
           where o.workspace_id = p_workspace and v.patient_id = p_patient and o.status = 'completed' and not coalesce((to_jsonb(s)->>'placeholder')::boolean, false)
           order by v.opened_at desc, o.created_at desc limit 12) x), '[]'::jsonb);
end $$;
revoke all on function public.clinic_reception_previous_services_full(uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_previous_services_full(uuid, uuid) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare ws uuid; ru uuid; su uuid; fu uuid; pt uuid; r jsonb; x jsonb;
begin
  select v into ws from pf_ctx where k = 'ws'; select v into ru from pf_ctx where k = 'ru'; select v into su from pf_ctx where k = 'su';
  select v into fu from pf_ctx where k = 'fu'; select v into pt from pf_ctx where k = 'pt';
  if pt is null then return; end if;
  perform pg_temp.pf_as(su); r := pg_temp.pf_call('full', ws, pt); x := r->0;
  insert into pf_res(chk, ok, detail) values ('02 super admin: list price 250, doctor fee 50, payer cash',
    jsonb_typeof(r) = 'array' and jsonb_array_length(r) = 1 and (x->>'list_price')::numeric = 250 and (x->>'doctor_fee')::numeric = 50 and x->>'payer' = 'cash', left(coalesce(r::text, '-'), 200));
  insert into pf_res(chk, ok, detail) values ('03 no patient field in the answer',
    x is not null and not (x ?| array['patient', 'patient_id', 'name', 'phone', 'file_no', 'national_id']), 'keys ' || coalesce((select string_agg(k, ',') from jsonb_object_keys(x) k), '-'));
  perform pg_temp.pf_as(fu); r := pg_temp.pf_call('full', ws, pt);
  insert into pf_res(chk, ok, detail) values ('04 financial manager (or GM): same row', jsonb_typeof(r) = 'array' and jsonb_array_length(r) = 1 and (r->0->>'doctor_fee')::numeric = 50, left(coalesce(r::text, '-'), 160));
  perform pg_temp.pf_as(ru); r := pg_temp.pf_call('full', ws, pt);
  insert into pf_res(chk, ok, detail) values ('05 reception REFUSED on the server', r->>'error' like '%للسوبر أدمن والمدير المالي بس%', coalesce(r->>'error', 'answered?!'));
  r := pg_temp.pf_call('plain', ws, pt);
  insert into pf_res(chk, ok, detail) values ('06 reception strip unchanged: service · date · doctor only',
    jsonb_typeof(r) = 'array' and jsonb_array_length(r) = 1 and (select array_agg(k order by k) from jsonb_object_keys(r->0) k) = array['date', 'doctor', 'service'], left(coalesce(r::text, '-'), 160));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into pf_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 7, count(*) filter (where ok) || '/' || count(*) from pf_res;
select n, chk, ok, detail from pf_res order by n;
rollback;
