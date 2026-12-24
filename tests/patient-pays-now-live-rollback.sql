-- LIVE dry-run of 20261224350000_patient_pays_now (needs 20261224220000 applied) — ONE transaction ending in ROLLBACK: nothing is kept, no message leaves.
-- THROWAWAY rows only (one reception user @invalid.test, one patient without a phone, one entity, visits). Nothing is executed or collected.
-- Row 02 also counts the covered services waiting on live (a number and a total, no names). Output: one table.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '30s';
create temp table cs_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table cs_ctx(k text primary key, v text) on commit drop;
create temp table cs_def on commit drop as select n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' f, md5(pg_get_functiondef(p.oid)) d, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'public', 'ro_inner') and p.prokind = 'f';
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
  insert into cs_res(chk, ok, detail) values ('00a before: not applied', to_regprocedure('clinic_reception.visit_pays_now(uuid)') is null and to_regprocedure('clinic_reception.order_share(uuid)') is not null, 'precheck: #1778 on, this file not');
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
-- >>> body >>>
create table clinic_reception.pays_now_saved_defs(name text primary key, def text not null, new_md5 text not null);
alter table clinic_reception.pays_now_saved_defs enable row level security;
revoke all on clinic_reception.pays_now_saved_defs from public, anon, authenticated;

-- 1. three server places that worked the amount out by themselves now ask the functions that already answer it. The estimate of a waiting service
--    (order_patient_estimate / order_share) stays as it is: since 2026-12-23 it equals the invoice to the piaster (the test compares them).
do $$
declare d text; hits int; fn regprocedure;
  -- function, anchor (regular expression, must be there once), replacement
  edits text[][] := array[
    ['public.clinic_reception_cross_shift(uuid,text,jsonb,uuid)',
     'owed := coalesce\(\(select sum\(greatest\(clinic_reception\.due\(i\.id\), 0\)\).*?o\.status = ''ordered''\), 0\);',
     'owed := clinic_reception.visit_to_collect(v.id);   -- the same amount every collection window asks for'],
    ['clinic_reception_collect_review(uuid,uuid)',
     '''payer_amount'', coalesce\(\(to_jsonb\(i\)->>''payer_amount''\)::numeric, 0\), ''payer'', en\.name,',
     '''payer_amount'', coalesce((to_jsonb(i)->>''payer_amount'')::numeric, (clinic_reception.order_share(o.id)->>''payer'')::numeric, 0),
          ''payer'', coalesce(en.name, clinic_reception.order_share(o.id)->>''payer_name''),
          ''patient_due'', case when i.id is null then (clinic_reception.order_share(o.id)->>''patient'')::numeric end,'],
    ['public.clinic_reception_custom_package(uuid,text,jsonb)',
     'begin\s+if p_action = ''request'' then',
     'begin
  if p_action = ''quote'' then   -- the total while the form is being filled
    perform clinic_reception.access(p_workspace, ''view'');
    return jsonb_build_object(''total'', clinic_reception.custom_package_total(nullif(p->>''price_per_visit'', '''')::numeric, nullif(p->>''visits'', '''')::int, nullif(p->>''upfront_discount'', '''')::numeric));
  end if;
  if p_action = ''request'' then'],
    ['public.clinic_reception_custom_package(uuid,text,jsonb)', 'round\(x\.price_per_visit \* x\.visits \* \(1 - x\.upfront_discount / 100\), 2\)',
     'clinic_reception.custom_package_total(x.price_per_visit, x.visits, x.upfront_discount)'],
    ['public.clinic_reception_custom_package(uuid,text,jsonb)', 'round\(r\.price_per_visit \* r\.visits \* \(1 - r\.upfront_discount / 100\), 2\)',
     'clinic_reception.custom_package_total(r.price_per_visit, r.visits, r.upfront_discount)']];
begin
  for i in 1 .. array_length(edits, 1) loop
    fn := case when edits[i][1] like 'public.%' then to_regprocedure(edits[i][1])
               else coalesce(to_regprocedure('ro_inner.' || edits[i][1]), to_regprocedure('public.' || edits[i][1])) end;
    if fn is null then raise exception 'دالة ناقصة: %', edits[i][1]; end if;
    d := pg_get_functiondef(fn);
    select count(*) into hits from regexp_matches(d, edits[i][2], 'g');
    if hits <> 1 then raise exception 'الدالة % شكلها اتغيّر (% مكان) — راجع الملف', fn, hits; end if;
    insert into clinic_reception.pays_now_saved_defs values ((select n.nspname || '.' || p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.oid = fn), d, '')
      on conflict (name) do nothing;
    execute regexp_replace(d, edits[i][2], replace(edits[i][3], '\', '\\'));
  end loop;
end $$;

-- 2. THE answer to «the patient pays now» for a visit; every collection window reads it
create function clinic_reception.visit_pays_now(p_visit uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('to_collect', t.amount, 'waiting', w.patient, 'invoices', d.due, 'payer', w.payer,
                            'advance', least(t.amount, w.patient))      -- the part that is taken before «تنفيذ»; the rest is on invoices
    from (select clinic_reception.visit_to_collect(p_visit) amount) t
    cross join (select coalesce(sum((s.x->>'patient')::numeric), 0) patient, coalesce(sum((s.x->>'payer')::numeric), 0) payer
                  from clinic_reception.orders o cross join lateral (select clinic_reception.order_share(o.id) x) s
                 where o.visit_id = p_visit and o.status = 'ordered') w
    cross join (select coalesce(sum(greatest(clinic_reception.due(i.id), 0)), 0) due from clinic_reception.invoices i where i.visit_id = p_visit) d
$$;
revoke all on function clinic_reception.visit_pays_now(uuid) from public, anon, authenticated;

-- 3. a package that is being asked for: its total, in one place (form, list, approved package)
create function clinic_reception.custom_package_total(p_price numeric, p_visits int, p_upfront numeric) returns numeric
language sql immutable set search_path = pg_catalog as $$ select round(round(p_price, 2) * p_visits * (1 - round(coalesce(p_upfront, 0), 2) / 100), 2) $$;
revoke all on function clinic_reception.custom_package_total(numeric, int, numeric) from public, anon, authenticated;

-- 4. the screens: 'due' (one visit) and 'shares' (the visits on the screen) carry that answer
alter function public.clinic_reception_arrival(uuid, text, jsonb) rename to arrival_before_pays_now;
alter function public.arrival_before_pays_now(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.arrival_before_pays_now(uuid, text, jsonb) from public, anon, authenticated;
create function public.clinic_reception_arrival(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- pays_now wrapper
declare r jsonb; ids uuid[];
begin
  r := clinic_reception.arrival_before_pays_now(p_workspace, p_action, p_payload);   -- access check first, unchanged
  if r ? 'money_hidden' then return r; end if;
  if p_action = 'due' and nullif(r->>'visit_id', '') is not null then
    return r || jsonb_build_object('pays_now', clinic_reception.visit_pays_now((r->>'visit_id')::uuid));
  elsif p_action = 'shares' then
    begin
      select array_agg(x::uuid) into ids from jsonb_array_elements_text(coalesce(p_payload->'visit_ids', '[]'::jsonb)) x;
    exception when others then ids := null; end;
    return r || jsonb_build_object('visits', coalesce((
      select jsonb_agg(jsonb_build_object('visit_id', v.id) || clinic_reception.visit_pays_now(v.id))
        from clinic_reception.visits v where v.workspace_id = p_workspace and v.id = any(ids[1:200])), '[]'::jsonb));
  end if;
  return r;
end $$;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;
do $$ declare x record; begin
  for x in select * from clinic_reception.pays_now_saved_defs loop
    update clinic_reception.pays_now_saved_defs s set new_md5 = (select md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname || '.' || p.proname = x.name) where s.name = x.name;
  end loop;
end $$;
-- <<< body <<<

do $post$
declare d jsonb; r jsonb; r2 jsonb; l jsonb; v1 uuid := pg_temp.cs_u('v1'); v2 uuid; pr numeric; o1 uuid; mx numeric; tot int;
begin
  select price into pr from clinic_reception.services where id = pg_temp.cs_u('svc');
  d := pg_temp.cs_arrival('due', jsonb_build_object('visit_id', v1));
  insert into cs_res(chk, ok, detail) values ('01 cash visit: one amount, the price', (d->>'to_collect')::numeric = pr and (d->'pays_now'->>'to_collect')::numeric = pr and (d->'pays_now'->>'advance')::numeric = pr and (d->'pays_now'->>'payer')::numeric = 0, coalesce(d->>'error', 'ok'));
  -- counts only: the covered services waiting on live, for which «وردية حد تاني» accepted the full price until now
  select count(*), coalesce(sum(o.price * o.quantity * (1 - o.discount / 100) - clinic_reception.order_patient_estimate(o.id)), 0) into tot, mx from clinic_reception.orders o
    join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live' join clinic_reception.visits v on v.id = o.visit_id and v.status = 'open'
    join clinic_reception.order_quotes q on q.order_id = o.id where o.status = 'ordered' and o.entitlement_id is null;
  r := pg_temp.cs_q(format('select public.clinic_reception_cross_shift(%L::uuid, %L, %L::jsonb, gen_random_uuid())', pg_temp.cs_v('ws'), 'shifts', '{}'));
  insert into cs_res(chk, ok, detail) values ('02 «وردية حد تاني» still answers', r->>'error' is null, coalesce(r->>'error', tot || ' covered services waiting on live, ' || mx || ' over the patients'' part'));
  l := jsonb_build_object('payer_entity_id', pg_temp.cs_v('ent'), 'payer_valid_until', (current_date + 9)::text, 'payer_proof_path', pg_temp.cs_v('proof'));
  v2 := pg_temp.cs_visit(2); select id into o1 from clinic_reception.orders where visit_id = v2;
  r := pg_temp.cs_q(format('select public.clinic_reception_command(%L::uuid, %L, %L::jsonb, gen_random_uuid())', pg_temp.cs_v('ws'), 'order_payer', (l || jsonb_build_object('payer_kind', 'contract', 'payer_mode', 'letter',
         'order_id', o1, 'payer_doc_no', 'PNC' || pg_temp.cs_v('sfx'), 'payer_total', '300', 'payer_claim', '240'))::text));
  d := pg_temp.cs_arrival('due', jsonb_build_object('visit_id', v2));
  insert into cs_res(chk, ok, detail) values ('03 letter 300: 60 on the patient, 240 on the entity', r->>'error' is null and (d->'pays_now'->>'waiting')::numeric = 60 and (d->'pays_now'->>'payer')::numeric = 240, coalesce(r->>'error', d->>'error', 'ok'));
  r2 := pg_temp.cs_arrival('shares', jsonb_build_object('visit_ids', jsonb_build_array(v1, v2)));
  insert into cs_res(chk, ok, detail) values ('04 the visit cards get the same amounts as the window', jsonb_array_length(r2->'visits') = 2
    and (select bool_and((x->>'to_collect')::numeric = (pg_temp.cs_arrival('due', jsonb_build_object('visit_id', x->>'visit_id'))->>'to_collect')::numeric) from jsonb_array_elements(r2->'visits') x), coalesce(r2->>'error', 'ok'));
  r := pg_temp.cs_q(format('select public.clinic_reception_collect_review(%L::uuid, %L::uuid)', pg_temp.cs_v('ws'), pg_temp.cs_v('pt')));
  insert into cs_res(chk, ok, detail) values ('05 the review window: the patient''s part of the covered service', exists (select 1 from jsonb_array_elements(r->'visits') v, jsonb_array_elements(v->'services') s
    where s->>'id' = o1::text and (s->>'patient_due')::numeric = 60 and (s->>'payer_amount')::numeric = 240), coalesce(r->>'error', 'ok'));
  r := pg_temp.cs_q(format('select public.clinic_reception_custom_package(%L::uuid, %L, %L::jsonb)', pg_temp.cs_v('ws'), 'quote', '{"price_per_visit":"167.55","visits":"7","upfront_discount":"12.5"}'));
  insert into cs_res(chk, ok, detail) values ('06 custom package: the total from the server', (r->>'total')::numeric = 1026.24, coalesce(r->>'error', 'ok'));
  insert into cs_res(chk, ok, detail) values ('07 grants', has_function_privilege('authenticated', 'public.clinic_reception_arrival(uuid,text,jsonb)', 'execute') and not has_function_privilege('anon', 'public.clinic_reception_arrival(uuid,text,jsonb)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_reception.visit_pays_now(uuid)', 'execute') and not has_function_privilege('authenticated', 'clinic_reception.order_share(uuid)', 'execute')
    and not has_table_privilege('authenticated', 'clinic_reception.pays_now_saved_defs', 'select'), 'authenticated only');
exception when others then perform set_config('role', 'postgres', true); insert into cs_res(chk, ok, detail) values ('xx unexpected', false, left(sqlstate || ' ' || sqlerrm, 200));
end $post$;

-- >>> rollback >>>
do $$ declare x record; begin
  for x in select * from clinic_reception.pays_now_saved_defs loop
    if x.new_md5 is distinct from (select md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname || '.' || p.proname = x.name) then raise exception 'الدالة % اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', x.name; end if;
  end loop;
  for x in select * from clinic_reception.pays_now_saved_defs loop execute x.def; end loop;
end $$;
drop function public.clinic_reception_arrival(uuid, text, jsonb);
alter function clinic_reception.arrival_before_pays_now(uuid, text, jsonb) rename to clinic_reception_arrival;
alter function clinic_reception.clinic_reception_arrival(uuid, text, jsonb) set schema public;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;
drop function clinic_reception.visit_pays_now(uuid);
drop function clinic_reception.custom_package_total(numeric, int, numeric);
drop table clinic_reception.pays_now_saved_defs;
-- <<< rollback <<<
insert into cs_res(chk, ok, detail) select '08 exact rollback', count(*) = 0, count(*) || ' functions differ' from (
  (select * from cs_def except (select n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' f, md5(pg_get_functiondef(p.oid)) d, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'public', 'ro_inner') and p.prokind = 'f')) union all ((select n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' f, md5(pg_get_functiondef(p.oid)) d, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'public', 'ro_inner') and p.prokind = 'f') except select * from cs_def)) z where z.f not like 'clinic_reception.shift_guard_check%';
insert into cs_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 9, count(*) || ' rows' from cs_res;
select n, chk, ok, detail from cs_res order by n;
rollback;
