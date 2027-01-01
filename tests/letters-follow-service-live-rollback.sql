-- LIVE dry-run of 20261224100000_letters_follow_service — ONE transaction ending in ROLLBACK: nothing is kept, no message leaves.
-- THROWAWAY rows only: one patient without a phone, two services with test codes (never a real service), one entity with a contract, bookings in a free window,
-- visits and «ordered» lines (nothing executed or collected). Real rows are only read; one provider and one staff id are borrowed. The new version of a service
-- is a plain insert, so the live trigger does the moving; the line's insert runs the live payer_arrival → payer_quote. Counts and codes only, no names.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table lf_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table lf_ctx(k text primary key, v text) on commit drop;
create temp table lf_def on commit drop as select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) d, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a
  from pg_proc p where p.oid in ('clinic_reception.booking_follow_service(uuid,text,uuid)'::regprocedure, 'clinic_reception.payer_quote(uuid,uuid)'::regprocedure,
    'clinic_reception.approval_case_start(uuid,uuid,uuid,text)'::regprocedure, 'clinic_reception.approval_case_order(uuid)'::regprocedure);
create temp table lf_real on commit drop as select 'a' k, id, service_id, status s from clinic_reception.appointments where status = 'booked'
  union all select 'l', id, service_id, coalesce(dropped_reason, '') from clinic_reception.entity_letters union all select 'c', id, service_id, status from clinic_reception.approval_cases;
create function pg_temp.lf(k text) returns text language sql as $f$ select v from lf_ctx where lf_ctx.k = $1 $f$;
-- a new version of a throwaway service: the old one off, a copy on (version + 1)
create function pg_temp.lf_version(p_code text, p_price numeric) returns uuid language plpgsql as $f$
declare o clinic_reception.services%rowtype; v uuid := gen_random_uuid(); begin
  select * into o from clinic_reception.services where workspace_id = pg_temp.lf('ws')::uuid and code = p_code and active;
  update clinic_reception.services set active = false where id = o.id;
  o.id := v; o.version := o.version + 1; o.price := p_price; o.active := true; o.created_at := clock_timestamp();
  insert into clinic_reception.services select o.*; return v; end $f$;
create function pg_temp.lf_now(p_code text) returns uuid language sql as $f$ select id from clinic_reception.services where workspace_id = pg_temp.lf('ws')::uuid and code = p_code and active $f$;
-- a booking; p_mode: letter / coupon (with its row) or wait (insurance, approval waiting: the live approval_case_start makes the case)
create function pg_temp.lf_book(p_code text, p_mode text) returns uuid language plpgsql as $f$
declare a uuid; n int; t timestamptz; me uuid := pg_temp.lf('me')::uuid; begin
  update lf_ctx set v = (v::int + 1)::text where k = 'n' returning v::int into n; t := pg_temp.lf('t0')::timestamptz + n * interval '30 minutes';
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (pg_temp.lf('ws')::uuid, pg_temp.lf('pt')::uuid, pg_temp.lf('prov')::uuid, pg_temp.lf_now(p_code), t, t + interval '15 minutes', 'booked', me) returning id into a;
  update clinic_reception.appointments set payer_kind = 'contract', payer_contract_id = pg_temp.lf('con')::uuid, payer_by = me, payer_pending = (p_mode = 'wait'),
         payer_mode = nullif(p_mode, 'wait'), payer_entity_id = case when p_mode <> 'wait' then pg_temp.lf('ent')::uuid end where id = a;
  if p_mode = 'wait' then perform clinic_reception.approval_case_start(a, null, me, 'dry-run');
  else insert into clinic_reception.entity_letters(workspace_id, entity_id, contract_id, mode, doc_no, doc_key, valid_until, total, claim, patient_id, appointment_id, service_id, created_by)
    select ap.workspace_id, pg_temp.lf('ent')::uuid, pg_temp.lf('con')::uuid, p_mode, 'LF-' || n, 'LF' || n || a::text, current_date + 9, 360, 180, ap.patient_id, a, ap.service_id, me from clinic_reception.appointments ap where ap.id = a; end if;
  return a; end $f$;
-- the arrival: the line's insert calls the live payer trigger. Answers the line, or raises what the desk would see
create function pg_temp.lf_arrive(a uuid) returns uuid language plpgsql as $f$
declare v uuid; o uuid; begin
  update clinic_reception.appointments set status = 'arrived' where id = a;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) select workspace_id, id, patient_id, 'open', created_by from clinic_reception.appointments where id = a returning id into v;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
    select ap.workspace_id, v, s.id, ap.provider_id, s.price, jsonb_build_object('code', s.code, 'name', s.name, 'department', s.department, 'bom', '[]'::jsonb), 'ordered', ap.created_by
      from clinic_reception.appointments ap join clinic_reception.services s on s.id = ap.service_id where ap.id = a returning id into o;
  return o; end $f$;
create function pg_temp.lf_paid(n int, what text, a uuid) returns void language plpgsql as $f$
declare o uuid; r record; begin
  o := pg_temp.lf_arrive(a);
  select x.price, x.discount, l.order_id, (q.snapshot->>'letter_claim')::numeric claim into r from clinic_reception.orders x left join clinic_reception.entity_letters l on l.appointment_id = a and l.dropped_at is null
    left join clinic_reception.order_quotes q on q.order_id = x.id where x.id = o;
  insert into lf_out values (n, what, r.price = 360 and r.discount = 0 and r.order_id = o and r.claim = 180, 'price ' || r.price || ', claim ' || coalesce(r.claim::text, 'none'));
exception when others then insert into lf_out values (n, what, false, left(sqlerrm, 200)); end $f$;
create function pg_temp.lf_same(a uuid) returns boolean language sql as $f$
  select ap.service_id = coalesce((select l.service_id from clinic_reception.entity_letters l where l.appointment_id = a and l.dropped_at is null and l.order_id is null),
                                  (select c.service_id from clinic_reception.approval_cases c where c.appointment_id = a and c.status = 'cash_temporary' and c.order_id is null)) from clinic_reception.appointments ap where ap.id = a $f$;
do $pre$
declare w uuid; me uuid; pv uuid; pt uuid; e uuid; c uuid; t timestamptz; s clinic_reception.services%rowtype; sfx text := left(gen_random_uuid()::text, 6); k text;
begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select m.admin_id into me from clinic_reception.members m join public.admins a on a.id = m.admin_id and a.active where m.workspace_id = w order by (a.role = 'reception') desc, a.id limit 1;
  select id into pv from clinic_reception.providers where workspace_id = w and active order by id limit 1;
  select x into t from generate_series(date_trunc('hour', now()) + interval '1 hour', date_trunc('hour', now()) + interval '240 hours', interval '30 minutes') x
   where not exists (select 1 from clinic_reception.appointments a where a.provider_id = pv and a.starts_at < x + interval '9 hours' and a.ends_at > x - interval '30 minutes') order by x limit 1;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (w, 'ZZ-DRY-LF-' || sfx, 'تجربة — يتلغي', '', me) returning id into pt;
  insert into public.contracting_entities(name, entity_type, category, entity_kind) values ('جهة تجربة ' || sfx, 'other', 'insurance', 'contracted') returning id into e;
  insert into public.contracting_entity_contracts(entity_id, status, start_date) values (e, 'active', current_date - 6) returning id into c;
  select x.* into s from clinic_reception.services x where x.workspace_id = w and x.active and not coalesce(x.placeholder, false) and x.price >= 100 and not clinic_reception.is_consultation(x.id) order by x.price, x.id limit 1;
  foreach k in array array['ZZ-LF-A', 'ZZ-LF-B'] loop
    s.id := gen_random_uuid(); s.code := k; s.name := 'خدمة تجربة ' || k; s.version := 1; s.price := 500; s.pricing_service_id := null; s.pricing_evidence := '{}';
    insert into clinic_reception.services select s.*;
  end loop;
  insert into lf_ctx values ('ws', w), ('me', me), ('prov', pv), ('pt', pt), ('ent', e), ('con', c), ('t0', t), ('n', '-1');
  insert into lf_out values (0, 'fixture ready', w is not null and me is not null and pv is not null and t is not null, 'version now ' || (select count(*) from clinic_reception.services where code like 'ZZ-LF-%'));
end $pre$;
insert into lf_out select 0, 'INFO live: waiting letters / cases whose booking is on another version now', true,
  (select count(*) from clinic_reception.entity_letters l join clinic_reception.appointments a on a.id = l.appointment_id and a.status = 'booked' where l.order_id is null and l.dropped_at is null and l.service_id <> a.service_id) || ' letters, ' ||
  (select count(*) from clinic_reception.approval_cases c join clinic_reception.appointments a on a.id = c.appointment_id and a.status = 'booked' where c.order_id is null and c.status in ('cash_temporary', 'recorded', 'confirmed') and c.service_id <> a.service_id) || ' cases';
-- 1. the fault, on the functions as they are
do $do$ declare a uuid; c uuid; o uuid; k uuid; msg text; begin
  a := pg_temp.lf_book('ZZ-LF-A', 'letter'); c := pg_temp.lf_book('ZZ-LF-A', 'wait'); perform pg_temp.lf_version('ZZ-LF-A', 500);
  begin perform pg_temp.lf_arrive(a); exception when others then msg := sqlerrm; end;
  insert into lf_out values (1, 'the fault: the booking moved, its letter stayed, arrival refused', msg like '%متسجل على خدمة تانية%', coalesce(msg, 'accepted'));
  o := pg_temp.lf_arrive(c); select id into k from clinic_reception.approval_cases where appointment_id = c;
  insert into lf_out values (1, 'the fault: the waiting case does not find its line', clinic_reception.approval_case_order(k) is null, null);
  insert into lf_ctx values ('left_letter', a), ('left_case', k), ('left_order', o), ('left_ap', c);
end $do$;
-- migration body, verbatim: supabase/migrations/20261224100000_letters_follow_service.sql
-- >>> body >>>
create table clinic_reception.letters_follow_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.letters_follow_saved_defs enable row level security;
revoke all on clinic_reception.letters_follow_saved_defs from public, anon, authenticated;

-- the letter / coupon and the waiting case of one booking, from one version to another. It never waits for a row someone is editing (a price update calls it):
-- it raises, and the caller undoes this one step
create function clinic_reception.booking_papers_follow(p_appointment uuid, p_old uuid, p_new uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform 1 from clinic_reception.entity_letters l where l.appointment_id = p_appointment and l.service_id = p_old and l.order_id is null and l.dropped_at is null for update nowait;
  update clinic_reception.entity_letters l set service_id = p_new
   where l.appointment_id = p_appointment and l.service_id = p_old and l.order_id is null and l.dropped_at is null;
  perform 1 from clinic_reception.approval_cases c where c.appointment_id = p_appointment and c.service_id = p_old and c.order_id is null
     and c.status in ('cash_temporary', 'recorded', 'confirmed') for update nowait;
  update clinic_reception.approval_cases c set service_id = p_new
   where c.appointment_id = p_appointment and c.service_id = p_old and c.order_id is null and c.status in ('cash_temporary', 'recorded', 'confirmed');
end $$;
revoke all on function clinic_reception.booking_papers_follow(uuid, uuid, uuid) from public, anon, authenticated;

do $do$
declare i int; n int; d text; fn regprocedure;
  p constant text[] := array[
    -- 1. the move takes the letter and the case with it, inside the booking's own step
    'clinic_reception.booking_follow_service(uuid,text,uuid)',
    $a$for r in select a.id, v.id new_id from clinic_reception.services o$a$,
    $b$for r in select a.id, o.id old_id, v.id new_id from clinic_reception.services o$b$,
    'clinic_reception.booking_follow_service(uuid,text,uuid)',
    $a$      update clinic_reception.appointments set service_id = r.new_id where id = r.id;
$a$,
    $b$      update clinic_reception.appointments set service_id = r.new_id where id = r.id;
      perform clinic_reception.booking_papers_follow(r.id, r.old_id, r.new_id);   -- its letter / coupon and its waiting approval case: all or nothing
$b$,
    'clinic_reception.booking_follow_service(uuid,text,uuid)',
    $a$  update clinic_reception.appointment_extra_lines x set service_id = v.id
$a$,
    $b$  for r in update clinic_reception.appointment_extra_lines x set service_id = v.id
$b$,
    'clinic_reception.booking_follow_service(uuid,text,uuid)',
    $a$ else a.id = p_appointment end;
$a$,
    $b$ else a.id = p_appointment end
  returning a.id, a.service_id booked_id, o.id old_id, v.id new_id loop
    begin   -- what sits on this extra service goes with it; what belongs to the booked service stays with the booking
      if r.booked_id is distinct from r.old_id then perform clinic_reception.booking_papers_follow(r.id, r.old_id, r.new_id); end if;
    exception when others then null;   -- it stays on its version and is still found by code
    end;
  end loop;
$b$,
    -- 2. the letter of the line
    'clinic_reception.payer_quote(uuid,uuid)',
    $a$(x.order_id is null and x.service_id = o.service_id)) order by (x.order_id = p_order) desc nulls last limit 1;$a$,
    $b$(x.order_id is null and clinic_reception.same_service_code(x.service_id, o.service_id)))
     order by (x.order_id = p_order) desc nulls last, (x.service_id = o.service_id) desc limit 1;$b$,
    -- 3. the case waiting for this line …
    'clinic_reception.approval_case_start(uuid,uuid,uuid,text)',
    $a$where c2.appointment_id = ap.id and c2.service_id = svc and c2.order_id is null
                     and c2.status in ('cash_temporary', 'recorded', 'confirmed') limit 1)$a$,
    $b$where c2.appointment_id = ap.id and c2.order_id is null
                     and c2.status in ('cash_temporary', 'recorded', 'confirmed')
                     and (c2.service_id = svc or clinic_reception.same_service_code(c2.service_id, svc)
                          -- another version of the same code, unless the visit has the case's own line
                          and not exists (select 1 from clinic_reception.orders o2 where o2.visit_id = vid and o2.id <> p_order and o2.service_id = c2.service_id and o2.status <> 'cancelled'))
                   order by (c2.service_id = svc) desc limit 1)$b$,
    -- … or for this booking
    'clinic_reception.approval_case_start(uuid,uuid,uuid,text)',
    $a$where c.appointment_id = ap.id and c.service_id = svc and c.status in ('cash_temporary', 'recorded', 'confirmed') limit 1;$a$,
    $b$where c.appointment_id = ap.id and c.status in ('cash_temporary', 'recorded', 'confirmed')
       and (c.service_id = svc or clinic_reception.same_service_code(c.service_id, svc)
            and (c.order_id is null or exists (select 1 from clinic_reception.orders o2 where o2.id = c.order_id and o2.service_id = svc)))
     order by (c.service_id = svc) desc limit 1;$b$,
    -- 4. the line of a case that is not tied yet
    'clinic_reception.approval_case_order(uuid)',
    $a$ and o.service_id = c.service_id and o.status <> 'cancelled'$a$,
    $b$ and o.status <> 'cancelled'
       and (o.service_id = c.service_id or clinic_reception.same_service_code(o.service_id, c.service_id)
            -- another version of the same code, unless another case waits on this very version
            and not exists (select 1 from clinic_reception.approval_cases c3 where c3.appointment_id = c.appointment_id and c3.id <> c.id and c3.order_id is null
                              and c3.service_id = o.service_id and c3.status not in ('cancelled', 'rejected_cash')))$b$,
    'clinic_reception.approval_case_order(uuid)',
    $a$     order by o.created_at, o.id limit 1$a$,
    $b$     order by (o.service_id = c.service_id) desc, o.created_at, o.id limit 1$b$];
begin
  -- the points of one function come together; it is written once, after its last point
  for i in 1 .. array_length(p, 1) / 3 loop
    if i = 1 or p[3 * i - 2] <> p[3 * i - 5] then
      fn := p[3 * i - 2]::regprocedure; d := pg_get_functiondef(fn);
      insert into clinic_reception.letters_follow_saved_defs(name, def) values (p[3 * i - 2], d);
    end if;
    n := (length(d) - length(replace(d, p[3 * i - 1], ''))) / length(p[3 * i - 1]);
    if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, p[3 * i - 2], n; end if;
    d := replace(d, p[3 * i - 1], p[3 * i]);
    if p[3 * i + 1] is distinct from p[3 * i - 2] then execute d; end if;
  end loop;
  update clinic_reception.letters_follow_saved_defs s set new_md5 = (select md5(prosrc) from pg_proc where oid = s.name::regprocedure);
end $do$;
-- <<< body <<<
-- 2. what was left behind before this file
do $do$ declare k uuid; begin
  perform pg_temp.lf_paid(2, 'left behind: arrival passes at the letter total', pg_temp.lf('left_letter')::uuid);
  k := clinic_reception.approval_case_start(pg_temp.lf('left_ap')::uuid, pg_temp.lf('left_order')::uuid, pg_temp.lf('me')::uuid, 'dry-run');
  insert into lf_out values (2, 'left behind: the same case takes the line, no second case', k = pg_temp.lf('left_case')::uuid and (select count(*) = 1 and bool_and(order_id = pg_temp.lf('left_order')::uuid) from clinic_reception.approval_cases where appointment_id = pg_temp.lf('left_ap')::uuid), null);
exception when others then insert into lf_out values (2, 'left behind', false, left(sqlerrm, 200)); end $do$;
-- 3. a new version, same price: everything moves together. 4. another price: everything stays. 5. another service: refused
do $do$ declare a uuid; b uuid; c uuid; d uuid; o uuid; k uuid; x uuid; old uuid := pg_temp.lf_now('ZZ-LF-A'); v uuid; msg text; t0 timestamptz; begin
  a := pg_temp.lf_book('ZZ-LF-A', 'letter'); b := pg_temp.lf_book('ZZ-LF-A', 'coupon'); c := pg_temp.lf_book('ZZ-LF-A', 'wait'); d := pg_temp.lf_book('ZZ-LF-A', 'letter');
  update clinic_reception.entity_letters set dropped_at = now(), dropped_reason = 'dry-run' where appointment_id = d;
  select id into k from clinic_reception.approval_cases where appointment_id = c;
  t0 := clock_timestamp(); v := pg_temp.lf_version('ZZ-LF-A', 500);
  insert into lf_out values (3, 'new version, same price: booking, letter, coupon and case are on it', (select bool_and(service_id = v) from clinic_reception.appointments where id in (a, b, c)) and pg_temp.lf_same(a) and pg_temp.lf_same(b) and pg_temp.lf_same(c), round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms');
  insert into lf_out values (3, 'a dropped letter stays where it was', (select service_id = old from clinic_reception.entity_letters where appointment_id = d), null);
  perform pg_temp.lf_paid(3, 'letter: arrival passes', a); perform pg_temp.lf_paid(3, 'coupon: arrival passes', b);
  o := pg_temp.lf_arrive(c); x := clinic_reception.approval_case_start(c, o, pg_temp.lf('me')::uuid, 'dry-run');
  insert into lf_out values (3, 'waiting case: the same case gets the line', x = k and (select count(*) = 1 and bool_and(order_id = o) from clinic_reception.approval_cases where appointment_id = c), null);
  a := pg_temp.lf_book('ZZ-LF-A', 'letter'); perform pg_temp.lf_version('ZZ-LF-A', 600);
  insert into lf_out values (4, 'another price: the booking and its letter stay on their version', pg_temp.lf_same(a) and (select service_id = v from clinic_reception.appointments where id = a), null);
  perform pg_temp.lf_paid(4, 'another price: arrival passes', a);
  a := pg_temp.lf_book('ZZ-LF-B', 'letter'); update clinic_reception.entity_letters set service_id = pg_temp.lf_now('ZZ-LF-A') where appointment_id = a;
  begin perform pg_temp.lf_arrive(a); exception when others then msg := sqlerrm; end;
  insert into lf_out values (5, 'a letter on another service: still refused, same message', msg like '%متسجل على خدمة تانية%', coalesce(msg, 'accepted'));
end $do$;
insert into lf_out select 6, 'no real booking, letter or case changed', not exists (select 1 from lf_real r left join (select 'a' k, id, service_id, status s from clinic_reception.appointments
  union all select 'l', id, service_id, coalesce(dropped_reason, '') from clinic_reception.entity_letters union all select 'c', id, service_id, status from clinic_reception.approval_cases) n on n.k = r.k and n.id = r.id
  where n.service_id is distinct from r.service_id or n.s is distinct from r.s), (select count(*) from lf_real) || ' rows';
insert into lf_out select 6, 'rights unchanged, the new objects are private', not exists (select 1 from lf_def x join pg_proc p on p.oid = x.f::regprocedure where x.a is distinct from (select string_agg(y::text, ' ' order by y::text) from unnest(p.proacl) y))
  and not has_function_privilege('authenticated', 'clinic_reception.booking_papers_follow(uuid,uuid,uuid)', 'execute') and not has_function_privilege('anon', 'clinic_reception.booking_papers_follow(uuid,uuid,uuid)', 'execute')
  and not has_table_privilege('authenticated', 'clinic_reception.letters_follow_saved_defs', 'select') and not has_table_privilege('anon', 'clinic_reception.letters_follow_saved_defs', 'select'), null;
-- >>> rollback >>>
do $$ declare r record; begin
  for r in select * from clinic_reception.letters_follow_saved_defs loop execute r.def; end loop;
end $$;
drop function clinic_reception.booking_papers_follow(uuid, uuid, uuid);
drop table clinic_reception.letters_follow_saved_defs;
-- <<< rollback <<<
insert into lf_out select 7, 'the rollback puts the four functions back: same text, same rights', count(*) = 4 and bool_and(x.d = md5(pg_get_functiondef(p.oid)) and x.a is not distinct from (select string_agg(y::text, ' ' order by y::text) from unnest(p.proacl) y)), count(*)::text
  from lf_def x join pg_proc p on p.oid = x.f::regprocedure;
insert into lf_out select 7, 'nothing of this file is left', to_regclass('clinic_reception.letters_follow_saved_defs') is null and to_regprocedure('clinic_reception.booking_papers_follow(uuid,uuid,uuid)') is null, null;
select * from lf_out order by n, chk;
rollback;
