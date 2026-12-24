-- LIVE dry-run of 20261224180000_contract_rules_after_list — ONE transaction ending in ROLLBACK: nothing is kept, no message leaves.
-- THROWAWAY rows only: four entities with contracts, lists, rules, one patient without a phone, bookings in a free window, visits and «ordered» lines (nothing
-- executed or collected). Real rows are only read: a consultation, another service, a provider, a receptionist, and the price of every active contract for every
-- consultation before / after. The figures 77.50, 111 and 80 are invented. Counts and service codes only: no entity, patient or staff name, no real price.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table cr_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table cr_ctx(k text primary key, v text) on commit drop;
create function pg_temp.cr(k text) returns uuid language sql as $f$ select v::uuid from cr_ctx where cr_ctx.k = $1 $f$;
create temp table cr_fn on commit drop as select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) d, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_reception', 'public', 'ro_inner')
   and p.proname in ('payer_price', 'clinic_reception_entity_services', 'clinic_reception_entity_options', 'website_payer_quote', 'entity_payer_check', 'payer_quote',
     'payer_contract_check', 'payer_contract_check_before_approval_cases', 'payer_contract_check_before_consult', 'approval_record', 'payer_quote_before_entity_names');
do $pre$
declare w uuid; me uuid; usr uuid; pv uuid; pt uuid; e uuid; c uuid; l uuid; x uuid; cons uuid; oth uuid; t timestamptz; k text; d date := (now() at time zone 'Africa/Cairo')::date; sfx text := left(gen_random_uuid()::text, 6);
begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select a.id, a.user_id into me, usr from clinic_reception.members m join public.admins a on a.id = m.admin_id and a.active and a.role = 'reception' and a.user_id is not null
   where m.workspace_id = w and 'view' = any(m.capabilities) order by a.id limit 1;
  select id into pv from clinic_reception.providers where workspace_id = w and active order by id limit 1;
  select s.id into cons from clinic_reception.services s where s.workspace_id = w and s.active and s.price > 0 and s.pricing_service_id is not null and clinic_reception.is_consultation(s.id)
     and clinic_prices.service_group(s.pricing_service_id) = 'consult' order by s.code limit 1;
  select s.id into oth from clinic_reception.services s where s.workspace_id = w and s.active and s.price > 0 and s.pricing_service_id is not null and not clinic_reception.is_consultation(s.id)
     and clinic_prices.service_group(s.pricing_service_id) is distinct from 'consult' and coalesce(s.pricing_evidence->>'source', '') <> 'offer' order by s.code limit 1;
  select g into t from generate_series(date_trunc('hour', now()) + interval '1 hour', date_trunc('hour', now()) + interval '240 hours', interval '30 minutes') g
   where not exists (select 1 from clinic_reception.appointments a where a.provider_id = pv and a.starts_at < g + interval '4 hours' and a.ends_at > g - interval '30 minutes') order by g limit 1;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (w, 'ZZ-DRY-CR-' || sfx, 'تجربة — يتلغي', '', me) returning id into pt;
  insert into cr_ctx values ('ws', w), ('me', me), ('usr', usr), ('prov', pv), ('pt', pt), ('cons', cons), ('oth', oth), ('t0', t), ('n', '-1');
  -- both: a short list + a rule · list: the same list, no rule · rules: a rule, no list · excl: as both, and its contract excludes the consultation
  foreach k in array array['both', 'list', 'rules', 'excl'] loop
    insert into public.contracting_entities(name, entity_type, category, entity_kind) values ('جهة تجربة ' || k || ' ' || sfx, 'other', 'insurance', 'contracted') returning id into e;
    insert into public.contracting_entity_contracts(entity_id, status, start_date) values (e, 'active', d - 6) returning id into c;
    insert into cr_ctx values ('e_' || k, e), ('c_' || k, c);
    if k <> 'rules' then
      insert into clinic_prices.lists(name, version, contract_id, mode, fallback, valid_from, valid_to, status, created_by) values ('لائحة تجربة ' || k || ' ' || sfx, 1, c, 'fixed', 'block', d - 6, d + 60, 'active', me) returning id into l;
      insert into clinic_prices.items(list_id, service_id, fixed_price) select l, s.pricing_service_id, 111 from clinic_reception.services s where s.id = oth;
    end if;
    if k = 'excl' then update public.contracting_entity_contracts set price_list_terms = (select jsonb_build_array(jsonb_build_object('service_id', s.pricing_service_id, 'excluded', true)) from clinic_reception.services s where s.id = cons) where id = c; end if;
    if k <> 'list' then insert into clinic_prices.contract_price_rules(contract_id, group_code, source, fixed_price, created_by) values (c, 'consult', 'fixed', 77.50, me); end if;
  end loop;
  insert into cr_out values (0, 'fixture ready', w is not null and me is not null and pv is not null and cons is not null and oth is not null and t is not null, null);
end $pre$;
-- every REAL active contract × every active linked consultation, and the same for a sample of other services
create temp table cr_real on commit drop as
  select c.id c, s.id s, s.code, clinic_reception.is_consultation(s.id) cons, exists (select 1 from clinic_prices.contract_price_rules r where r.contract_id = c.id) rules,
         exists (select 1 from jsonb_array_elements(c.price_list_terms) t join clinic_reception.services v on v.id = s.id where t->>'service_id' = v.pricing_service_id::text and t->>'excluded' = 'true') ex, null::jsonb b, null::jsonb a
    from public.contracting_entity_contracts c cross join (
      (select id, code from clinic_reception.services where workspace_id = pg_temp.cr('ws') and active and pricing_service_id is not null and clinic_reception.is_consultation(id))
      union all (select id, code from clinic_reception.services where workspace_id = pg_temp.cr('ws') and active and pricing_service_id is not null and not clinic_reception.is_consultation(id) order by md5(code) limit 40)) s
   where c.status = 'active' and c.id not in (select v::uuid from cr_ctx where k like 'c\_%');
update cr_real set b = coalesce(clinic_reception.payer_price(c, s, (now() at time zone 'Africa/Cairo')::date), '{}');
create function pg_temp.cr_opt(p_service uuid) returns jsonb language plpgsql as $f$ declare j jsonb; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.cr('usr'), 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', pg_temp.cr('usr')::text, true), set_config('test.admin', pg_temp.cr('me')::text, true);
  j := public.clinic_reception_entity_options(pg_temp.cr('ws'), p_service, null);
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true), set_config('test.admin', '', true); return j; end $f$;
create function pg_temp.cr_ent(j jsonb, k text) returns jsonb language sql as $f$ select e from jsonb_array_elements(j->'entities') e where e->>'id' = pg_temp.cr('e_' || k)::text $f$;
create temp table cr_ms(k text, ms numeric, ans jsonb) on commit drop;
do $do$ declare k text; t timestamptz; j jsonb; begin foreach k in array array['cons', 'oth'] loop t := clock_timestamp(); j := pg_temp.cr_opt(pg_temp.cr(k)); insert into cr_ms values (k, extract(epoch from clock_timestamp() - t) * 1000, j); end loop; end $do$;
-- a letter booking (p_total) or, without a total, the older «contract» booking; then the arrival: the line's insert runs the live payer trigger → payer_quote
create function pg_temp.cr_arrive(p_k text, p_service uuid, p_total numeric) returns uuid language plpgsql as $f$
declare a uuid; vi uuid; o uuid; n int; t timestamptz; me uuid := pg_temp.cr('me'); begin
  update cr_ctx set v = (cr_ctx.v::int + 1)::text where cr_ctx.k = 'n' returning cr_ctx.v::int into n; t := (select x.v from cr_ctx x where x.k = 't0')::timestamptz + n * interval '30 minutes';
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (pg_temp.cr('ws'), pg_temp.cr('pt'), pg_temp.cr('prov'), p_service, t, t + interval '15 minutes', 'booked', me) returning id into a;
  update clinic_reception.appointments set payer_kind = 'contract', payer_contract_id = pg_temp.cr('c_' || p_k), payer_by = me, payer_coverage_percent = 80, payer_coupon_no = 'CR-' || n, payer_auth_ref = '',
         payer_mode = case when p_total is not null then 'letter' end, payer_entity_id = case when p_total is not null then pg_temp.cr('e_' || p_k) end where id = a;
  if p_total is not null then insert into clinic_reception.entity_letters(workspace_id, entity_id, contract_id, mode, doc_no, doc_key, valid_until, total, claim, patient_id, appointment_id, service_id, created_by)
    values (pg_temp.cr('ws'), pg_temp.cr('e_' || p_k), pg_temp.cr('c_' || p_k), 'letter', 'CR-' || n, 'CR' || n || a::text, current_date + 9, p_total, 40, pg_temp.cr('pt'), a, p_service, me); end if;
  update clinic_reception.appointments set status = 'arrived' where id = a;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (pg_temp.cr('ws'), a, pg_temp.cr('pt'), 'open', me) returning id into vi;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
    select s.workspace_id, vi, s.id, pg_temp.cr('prov'), s.price, jsonb_build_object('code', s.code, 'name', s.name, 'department', s.department, 'bom', '[]'::jsonb), 'ordered', me from clinic_reception.services s where s.id = p_service returning id into o;
  return o; end $f$;
create function pg_temp.cr_check(p_total text) returns text language plpgsql as $f$ begin
  perform clinic_reception.entity_payer_check(jsonb_build_object('payer_kind', 'contract', 'payer_mode', 'letter', 'payer_entity_id', pg_temp.cr('e_both'), 'payer_doc_no', 'CR-CHECK-' || p_total, 'payer_valid_until', current_date + 9, 'payer_total', p_total, 'payer_claim', '40'),
    pg_temp.cr('cons'), (now() at time zone 'Africa/Cairo')::date, null); return 'accepted'; exception when others then return sqlerrm; end $f$;
-- 1. the faults, on the functions as they are
do $do$ declare d date := (now() at time zone 'Africa/Cairo')::date; msg text := 'accepted'; begin
  insert into cr_out values (1, 'the fault: list + rule, the consultation has no price', (clinic_reception.payer_price(pg_temp.cr('c_both'), pg_temp.cr('cons'), d)->>'blocked')::boolean, null),
    (1, 'the resolver already has it', (clinic_prices.resolve_contract_rules((select pricing_service_id from clinic_reception.services where id = pg_temp.cr('cons')), 500, d, pg_temp.cr('c_both'))->>'price')::numeric = 77.50, null);
  begin perform pg_temp.cr_arrive('rules', pg_temp.cr('cons'), null); exception when others then msg := left(sqlerrm, 120); end;
  insert into cr_out values (1, 'the fault: a rule price is accepted at booking and fails at arrival', msg like '%valid_from%', msg);
end $do$;
-- migration body, verbatim: supabase/migrations/20261224180000_contract_rules_after_list.sql
-- >>> body >>>
create table clinic_reception.contract_rules_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.contract_rules_saved_defs enable row level security;
revoke all on clinic_reception.contract_rules_saved_defs from public, anon, authenticated;

-- THE SWITCH: a letter whose total differs from the contract price → 'block' (refused, owner 2026-12-24) | 'warn' (one line, saving goes on) | 'off'
create function clinic_reception.letter_total_check() returns text
language sql stable set search_path = pg_catalog as $$ select 'block'::text $$;
revoke all on function clinic_reception.letter_total_check() from public, anon, authenticated;

-- the contract's own price of a service, only to compare with a letter: null when there is none; it never raises, so it never stops a list, a booking or an arrival
create function clinic_reception.contract_price_of(p_contract uuid, p_service uuid, p_day date) returns numeric
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  return nullif((clinic_reception.payer_price(p_contract, p_service, p_day)->>'price')::numeric, 0);
exception when others then return null;
end $$;
revoke all on function clinic_reception.contract_price_of(uuid, uuid, date) from public, anon, authenticated;

-- the contract itself says this service is not contracted (price_list_terms, excluded = true)
create function clinic_reception.contract_excludes(p_contract uuid, p_service uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.contracting_entity_contracts c cross join lateral jsonb_array_elements(c.price_list_terms) t join clinic_reception.services s on s.id = p_service
                  where c.id = p_contract and t->>'service_id' = to_jsonb(s)->>'pricing_service_id' and t->>'excluded' = 'true')
$$;
revoke all on function clinic_reception.contract_excludes(uuid, uuid) from public, anon, authenticated;

do $do$
declare i int; n int; d text; fn text; last_fn text;
  no_price constant text := $a$if (pr->>'blocked')::boolean then raise exception 'الخدمة دي مش في قايمة أسعار الجهة'; end if;$a$;
  say_why constant text := $b$if (pr->>'blocked')::boolean then raise exception '%', case when pr->>'excluded' = 'true' then 'الخدمة دي مش متعاقد عليها مع الجهة' else 'الخدمة دي مش في قايمة أسعار الجهة' end; end if;$b$;
  p constant text[] := array[
    -- 7. a service the contract excludes: before any price
    'clinic_reception.payer_price(uuid,uuid,date)',
    $a$  pr := clinic_reception.payer_price_before_rules(p_contract, p_service, p_day);$a$,
    $b$  if clinic_reception.contract_excludes(p_contract, p_service) then
    return jsonb_build_object('price', null, 'blocked', true, 'excluded', true, 'list_id', null, 'list_name', 'عقد الجهة', 'reason', 'الخدمة دي مش متعاقد عليها مع الجهة');
  end if;
  pr := clinic_reception.payer_price_before_rules(p_contract, p_service, p_day);$b$,
    -- 1. the own list, then the rules
    'clinic_reception.payer_price(uuid,uuid,date)',
    $a$  if pr is not null then return pr; end if;                     -- a contract with its own active list: unchanged$a$,
    $b$  if pr is not null and (not coalesce((pr->>'blocked')::boolean, false)      -- its own active list prices the service
     or not exists (select 1 from clinic_prices.contract_price_rules where contract_id = p_contract)) then return pr; end if;   -- or there are no rules to ask$b$,
    'clinic_reception.payer_price(uuid,uuid,date)',
    $a$    return jsonb_build_object('price', null, 'blocked', true, 'source', 'contract_rule', 'list_id', null, 'list_name', 'قواعد تسعير العقد', 'reason', sqlerrm);$a$,
    $b$    if pr is not null then return pr; end if;                   -- the rules have no price for it either: the list's own answer
    return jsonb_build_object('price', null, 'blocked', true, 'source', 'contract_rule', 'list_id', null, 'list_name', 'قواعد تسعير العقد', 'reason', sqlerrm);$b$,
    'clinic_reception.payer_price(uuid,uuid,date)',
    $a$    'valid_from', null, 'valid_to', null);$a$,
    $b$    'valid_from', (select c.start_date from public.contracting_entity_contracts c where c.id = p_contract),
    'valid_to', (select coalesce(c.end_date, date '9999-12-31') from public.contracting_entity_contracts c where c.id = p_contract));$b$,
    -- 2. the services of a contract that has rules and no list
    'clinic_reception_entity_services(uuid,uuid,date)',
    $a$  if lid is null then raise exception$a$,
    $b$  if lid is null and not exists (select 1 from clinic_prices.contract_price_rules r where r.contract_id = p_contract) then raise exception$b$,
    -- 3. the website
    'public.website_payer_quote(uuid,numeric,date)',
    $a$  return round(p_base * (1 - v_pct / 100));$a$,
    $b$  if exists (select 1 from clinic_prices.contract_price_rules r where r.contract_id = v_contract) then return null; end if;   -- its rules set the price, not the general percent
  return round(p_base * (1 - v_pct / 100));$b$,
    -- 4. the form: the contract price next to coupon_total, asked once per contract (a consultation: the very same answer coupon_total uses)
    'clinic_reception_entity_options(uuid,uuid,date)',
    $a$'coupon_total', case when cons and k.id is not null then coalesce((clinic_reception.payer_price(k.id, p_service, d)->>'price')::numeric, base) end) x$a$,
    $b$'coupon_total', case when cons and k.id is not null then coalesce(kp.price, base) end,
             'contract_price', case when (select public.money_scope()) <> 'none' then nullif(kp.price, 0) end,
             'contract_excluded', k.id is not null and p_service is not null and clinic_reception.contract_excludes(k.id, p_service)) x$b$,
    'clinic_reception_entity_options(uuid,uuid,date)',
    $a$ limit 1) k on true$a$,
    $b$ limit 1) k on true
      left join lateral (select case when cons then (clinic_reception.payer_price(k.id, p_service, d)->>'price')::numeric
                                     else clinic_reception.contract_price_of(k.id, p_service, d) end price
                          where k.id is not null and p_service is not null offset 0) kp on true$b$,
    'clinic_reception_entity_options(uuid,uuid,date)',
    $a$'consultation', cons, 'entities', rows)$a$,
    $b$'consultation', cons, 'letter_check', clinic_reception.letter_total_check(), 'entities', rows)$b$,
    -- 5. saving a letter (or a coupon) on an excluded service, or a total that differs while the switch says 'block'
    'clinic_reception.entity_payer_check(jsonb,uuid,date,uuid)',
    $a$  clm := clinic_reception.entity_money(p->>'payer_claim');$a$,
    $b$  if clinic_reception.contract_excludes(cid, p_service) then raise exception 'الخدمة دي مش متعاقد عليها مع الجهة'; end if;
  clm := clinic_reception.entity_money(p->>'payer_claim');$b$,
    'clinic_reception.entity_payer_check(jsonb,uuid,date,uuid)',
    $a$    if clm > tot then raise exception 'ما يتحمله المشروع أكبر من إجمالي الجواب'; end if;$a$,
    $b$    if clm > tot then raise exception 'ما يتحمله المشروع أكبر من إجمالي الجواب'; end if;
    if clinic_reception.letter_total_check() = 'block' and tot <> clinic_reception.contract_price_of(cid, p_service, p_day) then
      raise exception '%', case when public.money_scope() = 'none' then 'إجمالي الجواب مختلف عن سعر العقد'
          else 'سعر العقد ' || trim_scale(clinic_reception.contract_price_of(cid, p_service, p_day)) || ' ج.م وإجمالي الجواب ' || trim_scale(tot) || ' ج.م' end
        || ' — لو ده المكتوب في الجواب، صوّره وبلّغ مديرك'; end if;$b$,
    -- 6. the quote of the line remembers the contract price and the difference
    'clinic_reception.payer_quote(uuid,uuid)',
    $a$'letter_total', l.total, 'letter_claim', l.claim)$a$,
    $b$'letter_total', l.total, 'letter_claim', l.claim)
              || coalesce((select jsonb_build_object('letter_contract_price', x.price, 'letter_diff_amount', l.total - x.price)
                             from (select clinic_reception.contract_price_of(l.contract_id, o.service_id, d) price where l.mode = 'letter' offset 0) x where x.price is not null), '{}'::jsonb)$b$,
    -- 7. the other ways on the contract say why
    'clinic_reception.payer_contract_check(jsonb,uuid,date)', no_price, say_why,
    'clinic_reception.payer_contract_check_before_approval_cases(jsonb,uuid,date)', no_price, say_why,
    'clinic_reception.payer_contract_check_before_consult(jsonb,uuid,date)', no_price, say_why,
    'clinic_reception.approval_record(uuid,jsonb,uuid)',
    $a$  if pr is null or coalesce((pr->>'blocked')::boolean, true) or pr->>'price' is null then raise exception 'الخدمة دي مش في قايمة الجهة — راجع الحسابات'; end if;$a$,
    $b$  if pr->>'excluded' = 'true' then raise exception 'الخدمة دي مش متعاقد عليها مع الجهة — الغي الحالة وحاسب المريض كاش'; end if;
  if pr is null or coalesce((pr->>'blocked')::boolean, true) or pr->>'price' is null then raise exception 'الخدمة دي مش في قايمة الجهة — راجع الحسابات'; end if;$b$,
    'clinic_reception.payer_quote_before_entity_names(uuid,uuid)',
    $a$  if pr is null or (pr->>'blocked')::boolean then raise exception 'قايمة$a$,
    $b$  if pr->>'excluded' = 'true' then raise exception 'الخدمة دي مش متعاقد عليها مع الجهة — غيّر طريقة الدفع الأول'; end if;
  if pr is null or (pr->>'blocked')::boolean then raise exception 'قايمة$b$];
begin
  -- the points of one function come together; it is written once, after its last point
  for i in 1 .. array_length(p, 1) / 3 loop
    if p[3 * i - 2] is distinct from last_fn then
      last_fn := p[3 * i - 2];
      -- a screen function without its schema: the body behind the read-only wall when it is behind it, else the public one
      fn := case when last_fn like '%.%(%' then last_fn when to_regprocedure('ro_inner.' || last_fn) is not null then 'ro_inner.' || last_fn else 'public.' || last_fn end;
      if to_regprocedure(fn) is null then raise exception 'الدالة % مش موجودة', fn; end if;
      d := pg_get_functiondef(fn::regprocedure);
      insert into clinic_reception.contract_rules_saved_defs(name, def) values (fn, d);
    end if;
    n := (length(d) - length(replace(d, p[3 * i - 1], ''))) / length(p[3 * i - 1]);
    if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, fn, n; end if;
    d := replace(d, p[3 * i - 1], p[3 * i]);
    if p[3 * i + 1] is distinct from last_fn then execute d; end if;
  end loop;
  update clinic_reception.contract_rules_saved_defs s set new_md5 = (select md5(prosrc) from pg_proc where oid = s.name::regprocedure);
end $do$;
-- <<< body <<<
create function pg_temp.cr_rule(p_service uuid, p_base numeric, p_contract uuid) returns numeric language plpgsql as $f$ begin
  return (clinic_prices.resolve(p_service, p_base, (now() at time zone 'Africa/Cairo')::date, p_contract)->>'price')::numeric; exception when others then return null; end $f$;
update cr_real set a = coalesce(clinic_reception.payer_price(c, s, (now() at time zone 'Africa/Cairo')::date), '{}');
insert into cr_out select 2, 'REAL contracts without rules: every answer identical', count(*) filter (where a is distinct from b) = 0, count(distinct c) || ' contracts, ' || count(*) || ' prices' from cr_real where not rules and not ex;
insert into cr_out select 2, 'REAL contracts with rules: a price that existed is the same; only «blocked» got one', count(*) filter (where b->>'price' is not null and a->>'price' is distinct from b->>'price' or b->>'price' is null and a->>'price' is null and a is distinct from b) = 0, count(distinct c) || ' contracts, ' || count(*) || ' prices' from cr_real where rules and not ex;
insert into cr_out select 2, 'REAL services their contract excludes: blocked', coalesce(bool_and(a->>'blocked' = 'true' and a->>'excluded' = 'true'), true), count(*) || ' prices in ' || count(distinct c) || ' contracts, ' || count(*) filter (where b->>'price' is not null) || ' had a price before' from cr_real where ex;
insert into cr_out select 3, 'INFO REAL letters (not dropped) whose total differs from the contract price of their day', true, count(*) filter (where q.d) || ' of ' || count(*) || ': before arrival ' || count(*) filter (where q.d and q.st is null) || ', arrived and not executed ' || count(*) filter (where q.d and q.st = 'ordered') || ', executed ' || count(*) filter (where q.d and q.st not in ('ordered', 'cancelled')) || ' · on an excluded service ' || count(*) filter (where q.x) from (
  select l.total <> clinic_reception.contract_price_of(l.contract_id, l.service_id, (ap.starts_at at time zone 'Africa/Cairo')::date) d, o.status st, clinic_reception.contract_excludes(l.contract_id, l.service_id) x
    from clinic_reception.entity_letters l join clinic_reception.appointments ap on ap.id = l.appointment_id left join clinic_reception.orders o on o.id = l.order_id where l.mode = 'letter' and l.dropped_at is null and ap.status not in ('cancelled', 'no_show')) q;
insert into cr_out select 3, 'INFO REAL active contracts × consultations whose price changes', true, count(*) || ' of ' || (select count(*) from cr_real where cons) || ', in ' || count(distinct c) || ' contracts, services ' || coalesce(string_agg(distinct code, ' '), 'none') from cr_real where cons and a->>'price' is distinct from b->>'price';
insert into cr_out select 3, 'INFO REAL active contracts × 40 other services whose price changes', true, count(*) || ' of ' || (select count(*) from cr_real where not cons) || ', in ' || count(distinct c) || ' contracts' from cr_real where not cons and a->>'price' is distinct from b->>'price';
insert into cr_out select 3, 'INFO REAL contracts where the reception price and the resolver still differ (consultations)', true, count(*) || ' of ' || (select count(*) from cr_real where cons) from (
  select r.a, pg_temp.cr_rule(s.pricing_service_id, s.price, r.c) p from cr_real r join clinic_reception.services s on s.id = r.s
   where r.cons and r.rules and r.a->>'price' is not null) q where (q.a->>'price')::numeric is distinct from q.p;
do $do$ declare d date := (now() at time zone 'Africa/Cairo')::date; con uuid := pg_temp.cr('cons'); oth uuid := pg_temp.cr('oth'); j jsonb; kk text; t timestamptz; o uuid; s jsonb; m1 text; m2 text; m3 text; msg text := 'accepted'; begin
  insert into cr_out values (4, 'list + rule: the consultation takes the rule price', (clinic_reception.payer_price(pg_temp.cr('c_both'), con, d)->>'price')::numeric = 77.50, null),
    (4, 'an item on the own list keeps winning', (clinic_reception.payer_price(pg_temp.cr('c_both'), oth, d)->>'price')::numeric = 111, null),
    (4, 'a list without rules still blocks', (clinic_reception.payer_price(pg_temp.cr('c_list'), con, d)->>'blocked')::boolean, null);
  foreach kk in array array['cons', 'oth'] loop
    t := clock_timestamp(); j := pg_temp.cr_opt(pg_temp.cr(kk));
    insert into cr_out select 5, 'the form, ' || kk || ': the same rows, three new keys only', (select jsonb_agg(e - 'contract_price' - 'contract_excluded' - 'coupon_total' order by e->>'id') from jsonb_array_elements(j->'entities') e) = (select jsonb_agg(e - 'coupon_total' order by e->>'id') from jsonb_array_elements(m.ans->'entities') e)
        and j->>'letter_check' = 'block', jsonb_array_length(j->'entities') || ' entities, ' || round(m.ms) || ' ms before, ' || round(extract(epoch from clock_timestamp() - t) * 1000) || ' ms after' from cr_ms m where m.k = kk;
    if kk = 'cons' then insert into cr_out values (5, 'the form: the contract price, and the coupon on it', (pg_temp.cr_ent(j, 'both')->>'contract_price')::numeric = 77.50 and (pg_temp.cr_ent(j, 'both')->>'coupon_total')::numeric = 77.50 and pg_temp.cr_ent(j, 'list')->>'contract_price' is null, case when pg_temp.cr_ent(j, 'both') is null then 'this receptionist does not see the branch of the throwaway entity' end);
    else insert into cr_out values (5, 'the form: another service, the price of the list', (pg_temp.cr_ent(j, 'both')->>'contract_price')::numeric = 111 and pg_temp.cr_ent(j, 'both')->>'coupon_total' is null, case when pg_temp.cr_ent(j, 'both') is null then 'this receptionist does not see the branch of the throwaway entity' end); end if;
  end loop;
  o := pg_temp.cr_arrive('both', con, 80); select snapshot into s from clinic_reception.order_quotes where order_id = o;
  insert into cr_out values (6, 'a letter saved before, another total: arrives at its own total; the contract price and the difference are kept', (select price = 80 from clinic_reception.orders where id = o) and (s->>'letter_contract_price')::numeric = 77.50 and (s->>'letter_diff_amount')::numeric = 2.50, null);
  o := pg_temp.cr_arrive('list', con, 80); select snapshot into s from clinic_reception.order_quotes where order_id = o;
  insert into cr_out values (6, 'a letter without a contract price: nothing extra', s->>'letter_total' = '80.00' and not s ? 'letter_contract_price', s->>'letter_total');
  begin o := pg_temp.cr_arrive('both', con, null); select price::text into msg from clinic_reception.orders where id = o; exception when others then msg := left(sqlerrm, 120); end;
  insert into cr_out values (6, 'a rule price passes the arrival', msg = '77.50', msg);
  -- the way out of an old letter: correcting its total on the arrived line
  o := pg_temp.cr_arrive('both', con, 80); s := jsonb_build_object('order_id', o, 'payer_kind', 'contract', 'payer_mode', 'letter', 'payer_entity_id', pg_temp.cr('e_both'), 'payer_doc_no', 'CR-FIX', 'payer_valid_until', current_date + 9, 'payer_total', '80', 'payer_claim', '40');
  begin perform clinic_reception.entity_order_payer(pg_temp.cr('ws'), s, pg_temp.cr('me')); m1 := 'accepted'; exception when others then m1 := sqlerrm; end;
  begin perform clinic_reception.entity_order_payer(pg_temp.cr('ws'), s || '{"payer_total": "77.50"}', pg_temp.cr('me')); select price::text into m2 from clinic_reception.orders where id = o; exception when others then m2 := sqlerrm; end;
  insert into cr_out values (7, 'an old letter edited after arrival: a wrong total is refused, the right one is taken', m1 like '%صوّره وبلّغ مديرك%' and m2 = '77.50', m1 || ' / ' || m2);
  m1 := pg_temp.cr_check('80'); m2 := pg_temp.cr_check('77.50'); create or replace function clinic_reception.letter_total_check() returns text language sql stable set search_path = pg_catalog as $x$ select 'warn'::text $x$;
  m3 := pg_temp.cr_check('80');
  insert into cr_out values (7, 'the switch: block refuses a different total only, warn accepts', m1 like '%صوّره وبلّغ مديرك%' and m2 = 'accepted' and m3 = 'accepted', m1 || ' / ' || m2 || ' / ' || m3);
  -- a service the contract excludes
  insert into cr_out values (7, 'excluded in the contract: no price, the list item of another service stays', clinic_reception.payer_price(pg_temp.cr('c_excl'), con, d)->>'excluded' = 'true' and (clinic_reception.payer_price(pg_temp.cr('c_excl'), oth, d)->>'price')::numeric = 111, null),
    (7, 'excluded: the form knows, for this entity only', (pg_temp.cr_ent(pg_temp.cr_opt(con), 'excl')->>'contract_excluded')::boolean and not (pg_temp.cr_ent(pg_temp.cr_opt(con), 'both')->>'contract_excluded')::boolean, null);
  foreach kk in array array['letter', 'coupon', 'older', 'waiting'] loop
    begin
      if kk in ('letter', 'coupon') then perform clinic_reception.entity_payer_check(jsonb_build_object('payer_kind', 'contract', 'payer_mode', kk, 'payer_entity_id', pg_temp.cr('e_excl'), 'payer_doc_no', 'CR-X', 'payer_valid_until', current_date + 9, 'payer_total', '80', 'payer_claim', '40'), con, d, null);
      else perform clinic_reception.payer_contract_check(jsonb_build_object('payer_contract_id', pg_temp.cr('c_excl'), 'payer_coupon_no', 'CR-X', 'payer_coverage_percent', '80', 'payer_pending', kk = 'waiting'), con, d); end if;
      msg := 'accepted'; exception when others then msg := sqlerrm; end;
    insert into cr_out values (7, 'excluded: refused, ' || kk, msg = 'الخدمة دي مش متعاقد عليها مع الجهة', msg);
  end loop;
end $do$;
insert into cr_out select 8, 'rights unchanged, the new objects are private', not exists (select 1 from cr_fn x join pg_proc p on p.oid = x.f::regprocedure where x.a is distinct from (select string_agg(y::text, ' ' order by y::text) from unnest(p.proacl) y))
  and not has_function_privilege('authenticated', 'clinic_reception.contract_price_of(uuid,uuid,date)', 'execute') and not has_function_privilege('authenticated', 'clinic_reception.letter_total_check()', 'execute') and not has_function_privilege('authenticated', 'clinic_reception.contract_excludes(uuid,uuid)', 'execute')
  and not has_table_privilege('authenticated', 'clinic_reception.contract_rules_saved_defs', 'select') and not has_table_privilege('anon', 'clinic_reception.contract_rules_saved_defs', 'select'), null;
-- >>> rollback >>>
do $$ declare r record; begin
  for r in select * from clinic_reception.contract_rules_saved_defs loop execute r.def; end loop;
end $$;
drop function clinic_reception.contract_price_of(uuid, uuid, date);
drop function clinic_reception.letter_total_check();
drop function clinic_reception.contract_excludes(uuid, uuid);
drop table clinic_reception.contract_rules_saved_defs;
-- <<< rollback <<<
insert into cr_out select 9, 'the rollback puts every function back: same text, same rights', count(*) >= 11 and bool_and(x.d = md5(pg_get_functiondef(p.oid)) and x.a is not distinct from (select string_agg(y::text, ' ' order by y::text) from unnest(p.proacl) y)), count(*)::text
  from cr_fn x join pg_proc p on p.oid = x.f::regprocedure;
insert into cr_out select 9, 'nothing of this file is left', to_regclass('clinic_reception.contract_rules_saved_defs') is null and to_regprocedure('clinic_reception.contract_price_of(uuid,uuid,date)') is null and to_regprocedure('clinic_reception.letter_total_check()') is null and to_regprocedure('clinic_reception.contract_excludes(uuid,uuid)') is null, null;
select n, chk, ok, detail from cr_out order by n, chk;
rollback;
