-- LIVE dry-run of 20261231640000_claim_card_not_letter: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 8 rows, all ok.
-- the number of an approval letter is not printed as the card number
-- The body and the way back are the files themselves, word for word (tests/check-fix-finance-sql.cjs checks it).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table t_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table t_who(k text primary key, id uuid, u uuid) on commit drop;
create temp table t_v(k text primary key, v text) on commit drop;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into t_out values (n, what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.put(p_k text, p_v text) returns text language sql as $f$ insert into t_v values (p_k, p_v) on conflict (k) do update set v = excluded.v returning v $f$;
create function pg_temp.val(p_k text) returns text language sql stable as $f$ select v from t_v where k = p_k $f$;
create function pg_temp.act(p_k text) returns void language sql as $f$ select set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u::text, true) from t_who where k = p_k $f$;
-- runs one statement as that person: its value, or «no: » and the server's message
create function pg_temp.try(p_k text, p_sql text) returns text language plpgsql as $f$ declare r text; begin perform pg_temp.act(p_k); execute p_sql into r; return coalesce(r, '-'); exception when others then return 'no: ' || sqlerrm; end $f$;
create function pg_temp.sigs() returns table(sig text, d text) language sql as $f$ select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'clinic_prices') $f$;
create temp table t_defs on commit drop as select * from pg_temp.sigs();
create temp table t_ent on commit drop as select coalesce(max(event_no), 0) n from clinic_finance.entries;
do $pre$ declare x record; g uuid; b uuid := public.default_branch_id(); uu uuid; begin
  for x in select * from (values ('owner', 'super_admin'), ('gm', 'general_manager'), ('fm', 'financial_manager'), ('acc', 'accountant'), ('desk', 'reception'), ('desk2', 'reception')) t(k, r) loop
    uu := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (uu, 'authenticated', 'authenticated', 'cf-' || left(uu::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (uu, 'cf-' || left(uu::text, 8) || '@invalid.test', 'تجربة ' || x.k, x.r, true) returning id into g;
    insert into public.admin_branches(admin_id, branch_id) values (g, b) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (g, b) on conflict (admin_id) do update set branch_id = excluded.branch_id;
    if x.k in ('fm', 'acc') then insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (g, 'accounting', true, true, true, true); end if;
    insert into t_who values (x.k, g, uu);
  end loop;
end $pre$;
do $s$ declare w uuid; pp uuid; d uuid; s uuid; e uuid; kk uuid; ce uuid; o uuid := (select id from t_who where k = 'owner'); i int; begin
  select id into w from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() order by created_at limit 1;
  insert into public.contracting_entities(category, name, entity_type, owner_admin_id, created_by) values ('insurance', 'جهة تجربة cf', 'other', o, o) returning id into e;
  insert into public.contracting_entity_contracts(entity_id, start_date, end_date, status, created_by) values (e, current_date - 30, current_date + 300, 'negotiating', o) returning id into kk;
  insert into clinic_reception.entities(workspace_id, name, kind, contracting_entity_id) values (w, 'جهة تجربة cf', 'insurer', e) returning id into ce;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (w, 'طبيب تجربة cf', 'قسم', 'فرع') returning id into d;
  insert into clinic_reception.services(workspace_id, code, name, department, minutes, price) values (w, 'ZZ-CF', 'خدمة تجربة', 'قسم', 10, 500) returning id into s;
  perform pg_temp.put('w', w::text), pg_temp.put('d', d::text), pg_temp.put('s', s::text), pg_temp.put('e', e::text), pg_temp.put('k', kk::text), pg_temp.put('ce', ce::text);
  for i in 1..3 loop
    insert into public.patients(full_name, phone, age, created_by) values ('مريض تجربة ' || (array['اول', 'تاني', 'تالت'])[i], '0000000000' || i, 30, o) returning id into pp;
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by, patient_id) values (w, 'ZZ-CF' || i, 'مريض تجربة cf ' || i, '', o, pp) returning id into pp;
    perform pg_temp.put('p' || i, pp::text);
  end loop;
end $s$;
-- one booking with a letter / a coupon, its service, invoice and claim; the claim document as the accountant gets it
create function pg_temp.visit(p_pat text, p_mode text, p_no text) returns uuid language plpgsql as $f$ declare a uuid; v uuid; o uuid; i uuid; c uuid; w uuid := pg_temp.val('w')::uuid; who uuid := (select id from t_who where k = 'desk'); t timestamptz := now() + make_interval(mins => 30 * (select count(*)::int from clinic_reception.appointments where provider_id = pg_temp.val('d')::uuid)); begin
  perform pg_temp.act('desk');
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by) values (w, pg_temp.val(p_pat)::uuid, pg_temp.val('d')::uuid, pg_temp.val('s')::uuid, t, t + interval '10 min', 'completed', who) returning id into a;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, opened_by) values (w, a, pg_temp.val(p_pat)::uuid, who) returning id into v;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by) values (w, v, pg_temp.val('s')::uuid, pg_temp.val('d')::uuid, 500, '{"name":"خدمة تجربة","price":500}', 'completed', who) returning id into o;
  perform clinic_reception.entity_mark_appointment(a, jsonb_build_object('mode', p_mode, 'entity_id', pg_temp.val('e'), 'entity_name', 'جهة تجربة cf', 'contract_id', pg_temp.val('k'), 'card', p_no, 'claim', 400, 'total', 500, 'until', current_date + 30), who);
  insert into clinic_reception.invoices(workspace_id, patient_id, order_id, kind, amount, description) values (w, pg_temp.val(p_pat)::uuid, o, 'service', 500, 'خدمة تجربة') returning id into i;
  insert into clinic_reception.claims(workspace_id, invoice_id, entity_id, amount, authorization_ref, snapshot) values (w, i, pg_temp.val('ce')::uuid, 400, p_no, jsonb_build_object('coupon', p_no, 'coverage', 80, 'external_contract_id', pg_temp.val('k'))) returning id into c;
  return c; end $f$;
create function pg_temp.pr(p_claim uuid) returns text language sql as $f$ select concat_ws(' / ', coalesce(d->>'member_reference', '-'), d->>'authorization_ref', d->>'entity_total') from clinic_finance.desk_claim_doc(p_claim) d $f$;
select pg_temp.put('c1', pg_temp.visit('p1', 'letter', 'L-1')::text); select pg_temp.put('c2', pg_temp.visit('p1', 'letter', 'L-2')::text);
select pg_temp.say(1, 'before: the first letter is the card number on both claims', a = 'L-1 / L-1 / 400.00' and b = 'L-1 / L-2 / 400.00', a || ' , ' || b) from pg_temp.pr(pg_temp.val('c1')::uuid) a, pg_temp.pr(pg_temp.val('c2')::uuid) b;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.entity_mark_appointment(uuid,jsonb,uuid)', $q$(c->>'contract_id')::uuid, c->>'card', p_me);
  elsif$q$,
     $q$(c->>'contract_id')::uuid, case when c->>'mode' = 'letter' then null else c->>'card' end, p_me);   -- a letter's number is not a card
  elsif$q$),
    ('clinic_finance.desk_claim_doc(uuid)', $q$  select coalesce(sum(-m.quantity * m.sale_price), 0) into mat$q$,
     $q$  -- the number of an approval letter is not a card number (it is printed as authorization_ref)
  if exists (select 1 from clinic_reception.appointments a where a.patient_id = i.patient_id and a.payer_mode = 'letter' and a.payer_contract_id = k and btrim(a.payer_coupon_no) = btrim(member)) then member := null; end if;
  if exists (select 1 from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = o.visit_id and a.payer_mode = 'letter' and btrim(a.payer_coupon_no) = btrim(c.snapshot->>'coupon'))
    then c.snapshot := c.snapshot - 'coupon'; end if;
  select coalesce(sum(-m.quantity * m.sale_price), 0) into mat$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
select pg_temp.say(2, 'after: the same old claims have no card number, each its own approval number, the same money', a = '- / L-1 / 400.00' and b = '- / L-2 / 400.00', a || ' , ' || b) from pg_temp.pr(pg_temp.val('c1')::uuid) a, pg_temp.pr(pg_temp.val('c2')::uuid) b;
select pg_temp.put('c3', pg_temp.visit('p2', 'letter', 'L-3')::text);
select pg_temp.say(3, 'a new letter is linked to the contract with no card number', count(*) = 1 and bool_and(l.member_reference is null), null) from public.contract_patient_links l join clinic_reception.patients p on p.patient_id = l.patient_id where p.id = pg_temp.val('p2')::uuid;
select pg_temp.say(4, 'and its claim says none', x = '- / L-3 / 400.00', x) from pg_temp.pr(pg_temp.val('c3')::uuid) x;
update public.contract_patient_links set member_reference = 'CARD-9' where patient_id = (select patient_id from clinic_reception.patients where id = pg_temp.val('p2')::uuid);
select pg_temp.say(5, 'a card number written by hand is printed', x = 'CARD-9 / L-3 / 400.00', x) from pg_temp.pr(pg_temp.val('c3')::uuid) x;
select pg_temp.put('c4', pg_temp.visit('p3', 'coupon', 'CP-7')::text);
select pg_temp.say(6, 'a coupon / card booking is as before', x = 'CP-7 / CP-7 / 400.00', x) from pg_temp.pr(pg_temp.val('c4')::uuid) x;
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance.desk_claim_doc', 'clinic_reception.entity_mark_appointment']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.desk_claim_doc(uuid)', $q$  -- the number of an approval letter is not a card number (it is printed as authorization_ref)
  if exists (select 1 from clinic_reception.appointments a where a.patient_id = i.patient_id and a.payer_mode = 'letter' and a.payer_contract_id = k and btrim(a.payer_coupon_no) = btrim(member)) then member := null; end if;
  if exists (select 1 from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = o.visit_id and a.payer_mode = 'letter' and btrim(a.payer_coupon_no) = btrim(c.snapshot->>'coupon'))
    then c.snapshot := c.snapshot - 'coupon'; end if;
  select coalesce(sum(-m.quantity * m.sale_price), 0) into mat$q$,
     $q$  select coalesce(sum(-m.quantity * m.sale_price), 0) into mat$q$),
    ('clinic_reception.entity_mark_appointment(uuid,jsonb,uuid)', $q$(c->>'contract_id')::uuid, case when c->>'mode' = 'letter' then null else c->>'card' end, p_me);   -- a letter's number is not a card
  elsif$q$,
     $q$(c->>'contract_id')::uuid, c->>'card', p_me);
  elsif$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select n, chk, ok, detail from t_out order by n;
rollback;
