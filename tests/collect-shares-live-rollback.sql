-- LIVE dry-run of 20261224200000_collect_shares («على المريض» / «على الجهة») — ONE transaction ending in ROLLBACK: nothing is kept, no message leaves.
-- THROWAWAY rows only: one reception user (@invalid.test), one patient without a phone, one entity with a contract, three visits. A service and its doctor
-- are only BORROWED (read) from a finished order. Nothing is executed or collected, no invoice, no ledger line. Output: one table + «999 all checks».
begin;
set local lock_timeout = '3s';
set local statement_timeout = '30s';
create temp table cs_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table cs_ctx(k text primary key, v text) on commit drop;
create temp table cs_def on commit drop as select md5(pg_get_functiondef(p.oid)) d, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a
  from pg_proc p where p.oid = 'public.clinic_reception_arrival(uuid,text,jsonb)'::regprocedure;
create function pg_temp.cs_v(k text) returns text language sql as $f$ select v from cs_ctx where cs_ctx.k = $1 $f$;
create function pg_temp.cs_u(k text) returns uuid language sql as $f$ select nullif(v, '')::uuid from cs_ctx where cs_ctx.k = $1 $f$;
-- one public RPC as the throwaway reception user, back to postgres before anything is written
create function pg_temp.cs_q(q text) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.cs_v('r_u'), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pg_temp.cs_v('r_u'), true);
  perform set_config('test.admin', pg_temp.cs_v('r_a'), true);
  perform set_config('role', 'authenticated', true);
  execute q into r;
  perform set_config('role', 'postgres', true); return coalesce(r, '{}'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 200)); end $f$;
create function pg_temp.cs_arrival(a text, p jsonb) returns jsonb language sql as $f$
  select pg_temp.cs_q(format('select public.clinic_reception_arrival(%L::uuid, %L, %L::jsonb)', pg_temp.cs_v('ws'), a, p::text)) $f$;
create function pg_temp.cs_letter(o jsonb, l jsonb, t uuid) returns jsonb language sql as $f$
  select pg_temp.cs_q(format('select public.clinic_reception_order_add_letter(%L::uuid, %L::jsonb, %L::jsonb, %L::uuid)', pg_temp.cs_v('ws'), o::text, l::text, t)) $f$;
-- an arrived visit with one waiting line at the price of the borrowed service
create function pg_temp.cs_visit(n int) returns uuid language plpgsql as $f$
declare a uuid; vis uuid; t timestamptz := pg_temp.cs_v('t0')::timestamptz + n * interval '30 minutes'; begin
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (pg_temp.cs_u('ws'), pg_temp.cs_u('pt'), pg_temp.cs_u('prov'), pg_temp.cs_u('svc'), t, t + interval '15 minutes', 'booked', pg_temp.cs_u('r_a')) returning id into a;
  update clinic_reception.appointments set status = 'arrived' where id = a;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at)
    values (pg_temp.cs_u('ws'), a, pg_temp.cs_u('pt'), 'open', pg_temp.cs_u('r_a'), now()) returning id into vis;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
    select pg_temp.cs_u('ws'), vis, s.id, pg_temp.cs_u('prov'), s.price, jsonb_build_object('code', s.code, 'name', 'خدمة تجربة', 'department', s.department, 'bom', '[]'::jsonb), 'ordered', pg_temp.cs_u('r_a')
      from clinic_reception.services s where s.id = pg_temp.cs_u('svc');
  return vis; end $f$;
do $pre$
declare ws uuid; ru uuid := gen_random_uuid(); ra uuid; v_pt uuid; sv uuid; pv uuid; ent uuid; con uuid; slot timestamptz; g jsonb; sfx text := left(gen_random_uuid()::text, 6);
begin
  insert into cs_res(chk, ok, detail) values ('00a before: not applied', to_regprocedure('clinic_reception.arrival_before_collect_share(uuid,text,jsonb)') is null, 'precheck');
  select o.workspace_id, o.service_id, o.provider_id into ws, sv, pv from clinic_reception.orders o join clinic_reception.workspaces w on w.id = o.workspace_id
    join clinic_reception.services s on s.id = o.service_id and s.active and s.price >= 100 join clinic_reception.providers p on p.id = o.provider_id and p.active
    where o.status = 'completed' and w.mode = coalesce(nullif(current_setting('test.ws_mode', true), ''), 'live') order by o.created_at desc limit 1;
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (ru, 'authenticated', 'authenticated', 'cs-dryrun-' || left(ru::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (ru, 'cs-dryrun-' || left(ru::text, 8) || '@invalid.test', 'تجربة التحصيل — استقبال (rollback)', 'reception', true);
  select id into ra from public.admins where user_id = ru;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, ra, array['view', 'book', 'execute', 'collect']);
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DRY-CS-' || sfx, 'مريض تجربة التحصيل — يتلغي', '', ra) returning id into v_pt;
  insert into public.contracting_entities(name, entity_type, category, entity_kind) values ('شركة تأمين تجربة ' || sfx, 'other', 'insurance', 'contracted') returning id into ent;
  insert into public.contracting_entity_contracts(entity_id, status, start_date) values (ent, 'active', current_date - 5) returning id into con;
  insert into storage.objects(bucket_id, name) values ('booking-discount-cards', 'cs-dryrun/' || sfx || '.jpg');
  select x into slot from generate_series(date_trunc('hour', now()) + interval '1 hour', date_trunc('hour', now()) + interval '240 hours', interval '30 minutes') x
   where not exists (select 1 from clinic_reception.appointments a where a.provider_id = pv and a.starts_at < x + interval '3 hours' and a.ends_at > x - interval '30 minutes') order by x limit 1;
  insert into cs_ctx values ('ws', ws), ('r_u', ru), ('r_a', ra), ('pt', v_pt), ('prov', pv), ('svc', sv), ('ent', ent), ('t0', slot), ('proof', 'cs-dryrun/' || sfx || '.jpg'), ('sfx', sfx);
  if to_regprocedure('clinic_reception.shift_guard_check(uuid)') is not null then
    execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $s$ begin return; end $s$';
    insert into cs_res(chk, ok, detail) values ('00b shift guard (unrelated)', true, 'stubbed in this txn: the throwaway user has no open shift');
  end if;
end $pre$;
insert into cs_ctx select 'v1', pg_temp.cs_visit(0);
insert into cs_ctx select 'due0', pg_temp.cs_arrival('due', jsonb_build_object('visit_id', pg_temp.cs_v('v1')))::text;

-- >>> body >>>
create function clinic_reception.order_share(p_order uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object(
      'patient', case when o.status = 'ordered' then clinic_reception.order_patient_estimate(o.id) else coalesce(i.amount - i.payer_amount, 0) end,
      'payer', case when o.entitlement_id is not null then 0
                    when o.status = 'ordered' then coalesce(round(n.net * (q.snapshot->>'coverage')::numeric / 100, 2), 0)
                    else coalesce(i.payer_amount, 0) end,
      'payer_mode', case when q.order_id is not null and o.entitlement_id is null then coalesce(q.snapshot->>'payer_mode', 'contract') end,
      'payer_name', case when q.order_id is not null and o.entitlement_id is null then q.snapshot->>'entity_name' end,
      'package', o.entitlement_id is not null)
    from clinic_reception.orders o
    cross join lateral (select round(o.price * o.quantity, 2) - round(round(o.price * o.quantity, 2) * coalesce(o.discount, 0) / 100, 2) net) n
    left join clinic_reception.order_quotes q on q.order_id = o.id
    left join lateral (select x.amount, x.payer_amount from clinic_reception.invoices x where x.order_id = o.id order by x.created_at limit 1) i on true
   where o.id = p_order
$$;
revoke all on function clinic_reception.order_share(uuid) from public, anon, authenticated;

alter function public.clinic_reception_arrival(uuid, text, jsonb) rename to arrival_before_collect_share;
alter function public.arrival_before_collect_share(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.arrival_before_collect_share(uuid, text, jsonb) from public, anon, authenticated;

create function public.clinic_reception_arrival(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- collect_shares wrapper
declare r jsonb; ls jsonb; ids uuid[];
begin
  if p_action = 'shares' then
    perform clinic_reception.access(p_workspace, 'view');
    if public.money_scope() = 'none' then return jsonb_build_object('rows', '[]'::jsonb, 'money_hidden', true); end if;
    begin
      select array_agg(x::uuid) into ids from jsonb_array_elements_text(coalesce(p_payload->'visit_ids', '[]'::jsonb)) x;
    exception when others then ids := null; end;
    return jsonb_build_object('rows', coalesce((
      select jsonb_agg(jsonb_build_object('order_id', o.id, 'visit_id', o.visit_id) || clinic_reception.order_share(o.id))
        from clinic_reception.orders o where o.workspace_id = p_workspace and o.status = 'ordered' and o.visit_id = any(ids[1:200])), '[]'::jsonb));
  end if;
  r := clinic_reception.arrival_before_collect_share(p_workspace, p_action, p_payload);   -- access check first, unchanged
  if p_action <> 'due' or jsonb_typeof(r->'lines') is distinct from 'array' or r ? 'money_hidden' then return r; end if;
  select coalesce(jsonb_agg(x || coalesce(clinic_reception.order_share((x->>'order_id')::uuid), '{}'::jsonb) order by n), '[]'::jsonb) into ls
    from jsonb_array_elements(r->'lines') with ordinality t(x, n);
  return r || jsonb_build_object('lines', ls,
    'patient_total', coalesce((select sum((x->>'patient')::numeric) from jsonb_array_elements(ls) x), 0),
    'payer_total', coalesce((select sum((x->>'payer')::numeric) from jsonb_array_elements(ls) x), 0));
end $$;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;

create function public.clinic_reception_order_add_letter(p_workspace uuid, p_order jsonb, p_letter jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare a jsonb; b jsonb; proof text; has_file boolean; oid uuid;
begin
  perform clinic_reception.access(p_workspace, 'book');
  if p_token is null then raise exception 'طلب غير صالح'; end if;
  proof := btrim(coalesce(p_letter->>'payer_proof_path', ''));
  if length(proof) < 4 then raise exception 'ارفع صورة الجواب'; end if;
  if to_regclass('storage.objects') is not null then
    execute 'select exists (select 1 from storage.objects o where o.bucket_id = ''booking-discount-cards'' and o.name = $1)' into has_file using proof;
    if not has_file then raise exception 'ارفع صورة الجواب'; end if;
  end if;
  a := public.clinic_reception_command(p_workspace, 'order_add', p_order, md5(p_token::text || ':order')::uuid);
  oid := (a->>'id')::uuid;
  if oid is null then raise exception 'الخدمة ما اتضافتش — جرّب تاني'; end if;
  b := public.clinic_reception_command(p_workspace, 'order_payer',
         p_letter || jsonb_build_object('order_id', oid, 'payer_kind', 'contract', 'payer_mode', 'letter'), md5(p_token::text || ':letter')::uuid);
  -- one letter is for one service; the shared check lets a visit repeat its OWN number (to correct it), which here would cover a second service
  if exists (select 1 from clinic_reception.entity_letters l join clinic_reception.entity_letters x on x.appointment_id = l.appointment_id
       and x.entity_id = l.entity_id and x.mode = l.mode and x.doc_key = l.doc_key and x.id <> l.id and x.dropped_at is null
      where l.order_id = oid and l.dropped_at is null) then raise exception 'رقم الجواب ده مستخدم لخدمة تانية في نفس الزيارة'; end if;
  update clinic_reception.order_quotes q set snapshot = q.snapshot || jsonb_build_object('proof_path', proof)
   where q.order_id = oid and q.snapshot->>'proof_path' is distinct from proof;
  return a || b;
end $$;
revoke all on function public.clinic_reception_order_add_letter(uuid, jsonb, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_order_add_letter(uuid, jsonb, jsonb, uuid) to authenticated;
-- <<< body <<<

do $post$
declare d jsonb; r jsonb; r2 jsonb; l jsonb; v1 uuid := pg_temp.cs_u('v1'); v2 uuid; v3 uuid; pr numeric; tk uuid := gen_random_uuid(); n int; ord jsonb;
begin
  select price into pr from clinic_reception.services where id = pg_temp.cs_u('svc');
  -- a cash visit: the old answer, plus the two totals
  d := pg_temp.cs_arrival('due', jsonb_build_object('visit_id', v1));
  insert into cs_res(chk, ok, detail) values ('01 cash visit: the same answer as before, all on the patient', d->'to_collect' = (pg_temp.cs_v('due0')::jsonb)->'to_collect' and d->'credit' = (pg_temp.cs_v('due0')::jsonb)->'credit'
    and (d->>'patient_total')::numeric = pr and (d->>'payer_total')::numeric = 0, coalesce(d->>'error', 'ok'));
  l := jsonb_build_object('payer_entity_id', pg_temp.cs_v('ent'), 'payer_valid_until', (current_date + 9)::text, 'payer_proof_path', pg_temp.cs_v('proof'));
  ord := jsonb_build_object('service_id', pg_temp.cs_v('svc'), 'provider_id', pg_temp.cs_v('prov'), 'quantity', '1', 'confirm_duplicate', true);
  -- the added service has a letter: 300 = 240 + 60
  r := pg_temp.cs_letter(ord || jsonb_build_object('visit_id', v1), l || jsonb_build_object('payer_doc_no', 'CSA' || pg_temp.cs_v('sfx'), 'payer_total', '300', 'payer_claim', '240'), tk);
  d := pg_temp.cs_arrival('due', jsonb_build_object('visit_id', v1));
  insert into cs_res(chk, ok, detail) values ('02 «أيوه، ليها جواب»: patient 60, entity 240, the first service stays on the patient', r->>'error' is null and (d->>'payer_total')::numeric = 240 and (d->>'patient_total')::numeric = pr + 60
    and (select count(*) = 1 from jsonb_array_elements(d->'lines') x where x->>'payer_mode' = 'letter' and (x->>'patient')::numeric = 60 and (x->>'payer')::numeric = 240), coalesce(r->>'error', d->>'error', 'ok'));
  r2 := pg_temp.cs_letter(ord || jsonb_build_object('visit_id', v1), l || jsonb_build_object('payer_doc_no', 'CSA' || pg_temp.cs_v('sfx'), 'payer_total', '300', 'payer_claim', '240'), tk);
  select count(*) into n from clinic_reception.orders where visit_id = v1;
  insert into cs_res(chk, ok, detail) values ('03 the same press twice adds it once; the photo is on its quote', n = 2 and r2->>'error' is null
    and exists (select 1 from clinic_reception.order_quotes q where q.order_id = (r->>'id')::uuid and q.snapshot->>'proof_path' = pg_temp.cs_v('proof')), n || ' lines');
  -- a refused letter leaves no service; no photo is refused
  v2 := pg_temp.cs_visit(2);
  r := pg_temp.cs_letter(ord || jsonb_build_object('visit_id', v2), l || jsonb_build_object('payer_doc_no', 'CSA' || pg_temp.cs_v('sfx'), 'payer_total', '300', 'payer_claim', '240'), gen_random_uuid());
  r2 := pg_temp.cs_letter(ord || jsonb_build_object('visit_id', v2), (l - 'payer_proof_path') || jsonb_build_object('payer_doc_no', 'CSB' || pg_temp.cs_v('sfx'), 'payer_total', '300', 'payer_claim', '240'), gen_random_uuid());
  select count(*) into n from clinic_reception.orders where visit_id = v2;
  insert into cs_res(chk, ok, detail) values ('04 a used letter / no photo: refused, no service left behind', r->>'error' like '%اتستخدم%' and r2->>'error' like '%صورة الجواب%' and n = 1, coalesce(r->>'error', '?') || ' / ' || coalesce(r2->>'error', '?'));
  -- the patient pays nothing
  v3 := pg_temp.cs_visit(4);
  r := pg_temp.cs_q(format('select public.clinic_reception_command(%L::uuid, %L, %L::jsonb, gen_random_uuid())', pg_temp.cs_v('ws'), 'order_payer', (l || jsonb_build_object('payer_kind', 'contract', 'payer_mode', 'letter',
         'order_id', (select id from clinic_reception.orders where visit_id = v3), 'payer_doc_no', 'CSC' || pg_temp.cs_v('sfx'), 'payer_total', '300', 'payer_claim', '300'))::text));
  d := pg_temp.cs_arrival('due', jsonb_build_object('visit_id', v3));
  insert into cs_res(chk, ok, detail) values ('05 all on the entity: nothing to collect', r->>'error' is null and (d->>'to_collect')::numeric = 0 and (d->>'patient_total')::numeric = 0 and (d->>'payer_total')::numeric = 300, coalesce(r->>'error', d->>'error', 'ok'));
  d := pg_temp.cs_arrival('shares', jsonb_build_object('visit_ids', jsonb_build_array(v1, v3)));
  insert into cs_res(chk, ok, detail) values ('06 shares: the same amounts for the visit cards', jsonb_array_length(d->'rows') = 3 and (select sum((x->>'patient')::numeric) = pr + 60 and sum((x->>'payer')::numeric) = 540 from jsonb_array_elements(d->'rows') x), coalesce(d->>'error', 'ok'));
  insert into cs_res(chk, ok, detail) values ('07 grants', has_function_privilege('authenticated', 'public.clinic_reception_arrival(uuid,text,jsonb)', 'execute') and has_function_privilege('authenticated', 'public.clinic_reception_order_add_letter(uuid,jsonb,jsonb,uuid)', 'execute')
    and not has_function_privilege('anon', 'public.clinic_reception_arrival(uuid,text,jsonb)', 'execute') and not has_function_privilege('anon', 'public.clinic_reception_order_add_letter(uuid,jsonb,jsonb,uuid)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_reception.order_share(uuid)', 'execute') and not has_function_privilege('authenticated', 'clinic_reception.arrival_before_collect_share(uuid,text,jsonb)', 'execute'), 'authenticated only');
exception when others then perform set_config('role', 'postgres', true); insert into cs_res(chk, ok, detail) values ('xx unexpected', false, left(sqlstate || ' ' || sqlerrm, 200));
end $post$;

-- >>> rollback >>>
drop function public.clinic_reception_order_add_letter(uuid, jsonb, jsonb, uuid);
drop function public.clinic_reception_arrival(uuid, text, jsonb);
alter function clinic_reception.arrival_before_collect_share(uuid, text, jsonb) rename to clinic_reception_arrival;
alter function clinic_reception.clinic_reception_arrival(uuid, text, jsonb) set schema public;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;
drop function clinic_reception.order_share(uuid);
-- <<< rollback <<<
insert into cs_res(chk, ok, detail) select '08 exact rollback', md5(pg_get_functiondef(p.oid)) = c.d and (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) is not distinct from c.a, 'body and rights'
  from cs_def c, pg_proc p where p.oid = 'public.clinic_reception_arrival(uuid,text,jsonb)'::regprocedure;
insert into cs_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 9, count(*) || ' rows' from cs_res;
select n, chk, ok, detail from cs_res order by n;
rollback;
