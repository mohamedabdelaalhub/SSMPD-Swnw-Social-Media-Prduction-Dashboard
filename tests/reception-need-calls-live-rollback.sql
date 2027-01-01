-- LIVE dry-run of 20270103450000_reception_need_calls (ends in ROLLBACK). It takes no lock on the workspace row: inside this transaction only, the read-time sync is an
-- empty function, for the snapshot and the new calls alike. One snapshot for reception and one for a role with no money. Counts, bytes and times only.
begin;
set transaction isolation level repeatable read;
-- throwaway staff (@invalid.test): every check signs in as one of them, never as a real person
do $pre$ declare r text; u uuid; w uuid; begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  foreach r in array array['reception:موظف تجربة أول', 'nursing:موظف تجربة تاني'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'light-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(id, user_id, email, name, role, active) values (u, u, 'light-' || left(u::text, 8) || '@invalid.test', split_part(r, ':', 2), split_part(r, ':', 1), true);
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (w, u, array['view', 'book', 'execute']);
  end loop;
end $pre$;
set local lock_timeout = '3s';
set local statement_timeout = '45s';
-- >>> body >>>
-- the rows leave exactly as the snapshot sends them: the same flags and the same removal of amounts (20261205210000) for a role with no money
create function clinic_reception.need_out(p_key text, p_rows jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := jsonb_build_object(p_key, coalesce(p_rows, '[]'::jsonb));
begin
  if public.money_scope() <> 'none' then return r; end if;
  if p_key = 'patients' then r := clinic_reception.money_flag(clinic_reception.money_flag(r, 'patients', 'due', 'has_due'), 'patients', 'credit', 'has_credit'); end if;
  return jsonb_build_object(p_key, clinic_reception.money_strip(r->p_key, case when p_key = 'services' and public.has_role('customer_service') then array['price', 'sale_price', 'unit_price'] else '{}'::text[] end, 8));
end $$;
revoke all on function clinic_reception.need_out(text, jsonb) from public, anon, authenticated;

-- the booking's own rule (provider_serves_code and everything under it), answered for ALL services of ONE doctor in one read: the doctor's departments,
-- limits, codes and contracts are read once instead of once per service (live: about 2 s → well under 0.3 s). It is a second copy of the rule, so it is used
-- only while the rule's functions are word for word the ones it was written from (gate_known); after any change to them the list asks the rule itself for
-- every service — slower, never different.
create function clinic_reception.gate_known() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  -- the rule as it is live · the same with 20261223310000 applied
  select md5(string_agg(p.proname || md5(p.prosrc), ',' order by p.proname, p.oid)) in ('0afe4177667009f3709ad23a35707551', '4fd4db3b901d5c0a0aca05873dce147e')
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('clinic_reception', 'clinic_finance') and p.proname in ('provider_serves_code', 'provider_serves_code_before_contract', 'provider_serves_code_before_er_nursing', 'er_nursing_serves', 'provider_restricted_departments',
     'has_provider_service_scope_before_restricted', 'has_provider_service_scope_before_later', 'has_provider_service_scope_base', 'has_provider_service_scope_contract', 'provider_serves', 'is_basic_service', 'norm_ar', 'pair_refused', 'pair_contract_problem', 'doctor_contract_for_service')
$$;
-- p_only: ask about these services alone (typing inside a department)
create function clinic_reception.doctor_service_ids(p_provider uuid, p_day date, p_only uuid[] default null) returns uuid[]
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare pr record; lim text[]; own text[]; extra text[]; codes text[]; signed text[]; later text[]; signed_only boolean; res uuid[];
begin
  select p.id, p.workspace_id, p.department, p.doctor_key, w.mode into pr from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id where p.id = p_provider and p.active;
  if not found then return '{}'; end if;
  lim := clinic_reception.provider_restricted_departments(p_provider);
  select coalesce(array_agg(pd.department), '{}') into extra from clinic_reception.provider_departments pd where pd.provider_id = p_provider;
  own := extra || pr.department;
  select coalesce(array_agg(sc.service_code), '{}') into codes from clinic_reception.provider_service_scopes sc where sc.provider_id = p_provider;
  -- his codes that have exactly one matching contract that day
  select coalesce(array_agg(x.service_scope), '{}') into signed from (select c.service_scope from clinic_finance.doctor_contracts c join clinic_reception.provider_service_scopes sc on sc.provider_id = p_provider and sc.service_code = c.service_scope
     where c.doctor_key = pr.doctor_key and c.status = 'active' and p_day between c.valid_from and c.valid_to and c.basis = 'performed' and c.base_scope = 'service' and c.deduction in ('none', 'cost') group by c.service_scope having count(*) = 1) x;
  -- «الخدمة تتحدد عند الحضور» of his departments
  select coalesce(array_agg(s.code), '{}') into later from clinic_reception.services s where s.workspace_id = pr.workspace_id and s.placeholder and s.department = any(own)
    and (p_only is null or s.code in (select z.code from clinic_reception.services z where z.id = any(p_only)));
  -- the contract rule of 20261223310000, when that file is applied and switched on
  select pr.mode = 'live' and nullif(btrim(coalesce(pr.doctor_key, '')), '') is not null and coalesce((select to_jsonb(t)->>'doctor_contract_rule' from clinic_reception.settings t where t.id), 'off') = 'refuse' into signed_only;
  with cand as materialized (
    select s.id, s.code, nullif(btrim(coalesce(s.department, '')), '') dep from clinic_reception.services s
     where s.workspace_id = pr.workspace_id and s.active and (p_only is null or s.id = any(p_only)) and (
       (s.department = 'الطوارئ' and pr.department = 'التمريض' and not ('الطوارئ' = any(lim)))
       or (nullif(btrim(coalesce(s.code, '')), '') is not null and (
         coalesce(case when coalesce(nullif(btrim(coalesce(s.department, '')), ''), s.department) = any(lim) then coalesce(s.placeholder, false) or s.code = any(codes)
           else coalesce(nullif(btrim(coalesce(s.department, '')), ''), s.department) = any(own) or s.department = any(extra) or s.code = any(signed) or (pr.doctor_key is null and s.code = any(codes)) or s.code = any(later) end, false)
         or clinic_reception.is_basic_service(s.department, s.name))))),
  days as (select distinct x.d from (values (p_day), (clinic_reception.today())) x(d) where signed_only),
  terms as materialized (
    select y.d, c.service_scope scope, count(*) n, bool_and(c.basis = 'performed' and c.base_scope = 'service' and c.deduction in ('none', 'cost')) good
      from days y join clinic_finance.doctor_contracts c on c.doctor_key = btrim(pr.doctor_key) and c.status = 'active' and y.d between c.valid_from and c.valid_to group by 1, 2)
  select coalesce(array_agg(k.id), '{}') into res from cand k
   where not signed_only or nullif(btrim(coalesce(k.code, '')), '') is null
      or exists (select 1 from days y left join terms e on e.d = y.d and e.scope = k.code left join terms g on g.d = y.d and g.scope = 'قسم:' || k.dep
                  where case when e.n is not null then e.n = 1 and e.good else g.n = 1 and g.good end);
  return res;
end $$;
revoke all on function clinic_reception.gate_known() from public, anon, authenticated;
revoke all on function clinic_reception.doctor_service_ids(uuid, date, uuid[]) from public, anon, authenticated;

create function public.clinic_reception_need(p_workspace uuid, p_what text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'); live boolean; doc_dept text; prov uuid := nullif(p->>'provider_id', '')::uuid; dept text := nullif(p->>'department', ''); d date := coalesce(nullif(p->>'day', '')::date, clinic_reception.today());
  words text[]; ids uuid[]; his uuid[]; inside text := nullif(p->>'in_department', ''); known boolean; theirs uuid[] := '{}'; doc uuid; lim int; res jsonb; n int; digits text; q text := btrim(coalesce(p->>'q', '')); arch boolean;
begin
  perform clinic_reception.access(p_workspace, 'view');   -- the same right as the snapshot
  select mode = 'live' into live from clinic_reception.workspaces where id = p_workspace;
  if length(q) > 100 then raise exception 'النص طويل'; end if;
  select array_agg(clinic_reception.name_key(x)) into words from regexp_split_to_table(q, '\s+') x where clinic_reception.name_key(x) <> '';
  if jsonb_typeof(p->'ids') = 'array' then
    if jsonb_array_length(p->'ids') > 1000 then raise exception 'العدد كبير'; end if;
    select coalesce(array_agg(x::uuid), '{}') into ids from jsonb_array_elements_text(p->'ids') x;
  end if;

  if p_what = 'departments' then
    perform clinic_reception.sync_catalog_for_read(p_workspace);
    return jsonb_build_object('departments', (select coalesce(jsonb_agg(jsonb_build_object('name', x.department, 'services', x.s, 'doctors', x.p) order by x.department), '[]') from (
        select department, count(*) filter (where k = 's') s, count(*) filter (where k = 'p') p from (
          select 's' k, department from clinic_reception.services where workspace_id = p_workspace and active
          union all select 'p', department from clinic_reception.providers where workspace_id = p_workspace and active) u where nullif(department, '') is not null group by department) x),
      'services', (select count(*) from clinic_reception.services where workspace_id = p_workspace and active),
      'no_department', (select count(*) from clinic_reception.services where workspace_id = p_workspace and active and nullif(department, '') is null));
  end if;

  if p_what = 'services' then
    if prov is null and dept is null and words is null and ids is null then raise exception 'اختار الطبيب أو القسم أو اكتب اسم الخدمة'; end if;
    if words is not null and length(clinic_reception.name_key(q)) < 2 then raise exception 'اكتب حرفين على الأقل'; end if;
    if inside is not null and words is null then raise exception 'اكتب اسم الخدمة'; end if;
    if prov is not null then
      select department into doc_dept from clinic_reception.providers where id = prov and workspace_id = p_workspace and active;
      if not found then return clinic_reception.need_out('services', '[]') || jsonb_build_object('total', 0, 'more', false); end if;
    end if;
    perform clinic_reception.sync_catalog_for_read(p_workspace);   -- the prices of today, exactly as the opening does it
    known := clinic_reception.gate_known();
    if inside is not null and live and known then
      -- the found services of other departments: does a doctor of this one do them? One read per doctor, about those services only, a «no» costs the same as a «yes»
      select coalesce(array_agg(x.id), '{}') into his from clinic_reception.services x where x.workspace_id = p_workspace and x.active and x.department is distinct from inside and not clinic_reception.is_basic_service(x.department, x.name)
        and (select bool_and(strpos(clinic_reception.name_key(x.name) || ' ' || clinic_reception.name_key(x.code), w) > 0) from unnest(words) w);
      for doc in select y.id from clinic_reception.providers y where y.workspace_id = p_workspace and y.active and y.department = inside
                   -- only the doctors something found is written for: a code, a department, the emergency services for nursing, or «تتحدد عند الحضور»
                   and (inside = 'التمريض' or exists (select 1 from clinic_reception.provider_departments pd where pd.provider_id = y.id)
                        or exists (select 1 from clinic_reception.services z join clinic_reception.provider_service_scopes sc on sc.provider_id = y.id and sc.service_code = z.code where z.id = any(his))
                        or exists (select 1 from clinic_reception.services z join clinic_reception.services ph on ph.workspace_id = z.workspace_id and ph.code = z.code and ph.placeholder where z.id = any(his))) loop
        exit when cardinality(his) = 0;
        theirs := theirs || clinic_reception.doctor_service_ids(doc, d, his);
        select coalesce(array_agg(z), '{}') into his from unnest(his) z where z <> all(theirs);   -- found once is enough
      end loop;
      his := null;
    end if;
    if prov is not null and live and known then his := clinic_reception.doctor_service_ids(prov, d); end if;   -- else: the rule itself, service by service
    -- a name search shows the best 20; a doctor's or a department's list comes whole
    -- (or its first rows when the screen asks for a limit: one doctor has 911 services; «total» and «more» say there is more, and typing searches inside his)
    lim := case when words is null then least(greatest(coalesce((p->>'limit')::int, 5000), 1), 5000) else least(greatest(coalesce((p->>'limit')::int, 20), 1), 100) end;
    with cand as (
      select x.*, case when words is null then 0 when strpos(clinic_reception.name_key(x.name), clinic_reception.name_key(q)) = 1 or clinic_reception.name_key(x.code) = clinic_reception.name_key(q) then 0
                       when strpos(clinic_reception.name_key(x.name), clinic_reception.name_key(q)) > 0 then 1 else 2 end rank
        from clinic_reception.services x
       where x.workspace_id = p_workspace and x.active and (dept is null or x.department = dept) and (ids is null or x.id = any(ids))
         and (words is null or (select bool_and(strpos(clinic_reception.name_key(x.name) || ' ' || clinic_reception.name_key(x.code), w) > 0) from unnest(words) w))
         and (his is null or x.id = any(his))),
    ok as (select c.id, c.rank, c.name, count(*) over () total from cand c
            where (prov is null or his is not null or (case when live then clinic_reception.provider_serves_code(prov, c.department, c.code, d) else c.department = doc_dept end))
              -- «القسم» in the booking window: its own services, the basic ones, and what one of its doctors does
              and (inside is null or c.department = inside or clinic_reception.is_basic_service(c.department, c.name)
                   or known and c.id = any(theirs)
                   or not known and live and exists (select 1 from clinic_reception.providers y where y.workspace_id = p_workspace and y.active and y.department = inside and clinic_reception.provider_serves_code(y.id, c.department, c.code, d)))),
    top as (select * from ok order by rank, length(name), name, id limit lim)
    select coalesce(jsonb_agg(clinic_reception.snapshot_light_service(to_jsonb(s)) order by t.rank, length(t.name), t.name, t.id), '[]'), coalesce(max(t.total), 0) into res, n from top t join clinic_reception.services s on s.id = t.id;
    return clinic_reception.need_out('services', res) || jsonb_build_object('total', n, 'more', n > jsonb_array_length(res),
      'basic', (select coalesce(jsonb_agg(s.id), '[]') from clinic_reception.services s where s.id in (select (e->>'id')::uuid from jsonb_array_elements(res) e) and clinic_reception.is_basic_service(s.department, s.name)));
  end if;

  -- the service was chosen first: which doctors do it (one question to the booking's rule per doctor)
  if p_what = 'doctors' then
    return jsonb_build_object('doctors', (select coalesce(jsonb_agg(x.id order by x.id), '[]') from clinic_reception.providers x join clinic_reception.services s on s.workspace_id = x.workspace_id and s.active and s.id = nullif(p->>'service_id', '')::uuid
      where x.workspace_id = p_workspace and x.active and case when live then clinic_reception.provider_serves_code(x.id, s.department, s.code, d) else x.department = s.department end));
  end if;

  if p_what = 'patients' then
    digits := regexp_replace(translate(coalesce(nullif(p->>'phone', ''), q), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g');
    if ids is null and words is null and length(digits) < 7 then raise exception 'اكتب حرفين على الأقل أو رقم الملف أو التليفون'; end if;
    if words is not null and length(clinic_reception.name_key(q)) < 2 then raise exception 'اكتب حرفين على الأقل أو رقم الملف أو التليفون'; end if;
    lim := case when ids is not null then 1000 else 20 end;
    arch := public.has_archive_access() or public.has_archive_review_access();
    with hit as (
      select x.id, x.name, count(*) over () total from clinic_reception.patients x
       where x.workspace_id = p_workspace and case when ids is not null then x.id = any(ids) else
           (words is not null and (select bool_and(strpos(clinic_reception.name_key(x.name), w) > 0) from unnest(words) w))
           or (words is not null and lower(coalesce(x.file_no, '')) = lower(q))
           or (length(digits) >= 7 and regexp_replace(coalesce(x.phone, ''), '\D', '', 'g') like '%' || right(digits, 10)) end),
    top as (select * from hit order by name, id limit lim)
    -- due / credit = clinic_reception.balance, the same two calls as the snapshot
    select coalesce(jsonb_agg(to_jsonb(x) - 'patient_id' || jsonb_build_object('due', clinic_reception.balance(p_workspace, '1122', 'patient_id', x.id::text), 'credit', -clinic_reception.balance(p_workspace, '2150', 'patient_id', x.id::text),
             'archive_patient_id', case when arch then x.patient_id end) order by t.name, t.id), '[]'), coalesce(max(t.total), 0) into res, n from top t join clinic_reception.patients x on x.id = t.id;
    return clinic_reception.need_out('patients', res) || jsonb_build_object('total', n, 'more', n > jsonb_array_length(res));
  end if;
  raise exception 'طلب غير معروف';
end $$;
revoke all on function public.clinic_reception_need(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_need(uuid, text, jsonb) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
create or replace function clinic_reception.sync_catalog_for_read(p_workspace uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $x$ begin return; end $x$;
create temp table nc_out(n int, chk text, ok boolean, detail text) on commit drop;
do $do$
declare pd jsonb; sc jsonb; pr jsonb; ws uuid := (select id from clinic_reception.workspaces where mode = 'live'); w record; r record; s jsonb; j jsonb; a jsonb; b jsonb; t0 timestamptz; ms numeric[] := '{}'; bytes numeric[] := '{}'; cnt numeric[] := '{}'; more_ int := 0; less_ int := 0; x int; day date := clinic_reception.today(); started timestamptz := clock_timestamp(); bad int;
begin
  for w in (select 'reception' who, a.id, a.user_id from public.admins a join clinic_reception.members m on m.admin_id = a.id and m.workspace_id = ws where a.active and a.email like 'light-%@invalid.test' and a.role = 'reception' and not exists (select 1 from public.admin_extra_roles xr where xr.admin_id = a.id and xr.role in ('super_admin', 'general_manager', 'financial_manager', 'accountant', 'reception_manager')) order by a.id limit 1)
    union all (select 'no money: ' || a.role, a.id, a.user_id from public.admins a join clinic_reception.members m on m.admin_id = a.id and m.workspace_id = ws where a.active and a.email like 'light-%@invalid.test' and a.role in ('customer_service', 'nursing', 'head_nursing', 'media_buyer') and not exists (select 1 from public.admin_extra_roles xr where xr.admin_id = a.id and xr.role in ('super_admin', 'general_manager', 'financial_manager', 'accountant', 'reception', 'reception_manager')) order by a.role, a.id limit 1) loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', w.user_id, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', w.user_id::text, true), set_config('test.admin', w.id::text, true);
    s := public.clinic_reception_snapshot(ws, day, day);
    select jsonb_object_agg(e->>'id', e) into a from jsonb_array_elements(s->'services') e;
    select coalesce(jsonb_object_agg(e->>'id', e), '{}') into b from (select distinct department from clinic_reception.services where workspace_id = ws and active and nullif(department, '') is not null) d, jsonb_array_elements(public.clinic_reception_need(ws, 'services', jsonb_build_object('department', d.department))->'services') e;
    select count(*) into x from jsonb_each(a) e where nullif(e.value->>'department', '') is not null;
    select count(*) into bad from jsonb_each(a) e where nullif(e.value->>'department', '') is not null and e.value is distinct from b->e.key;
    insert into nc_out values (1, 'services by department = the snapshot rows — ' || w.who, bad = 0 and x > 0 and x = (select count(*) from jsonb_each(b)), x || ' rows, different ' || bad);
    select jsonb_object_agg(e->>'id', e) into a from jsonb_array_elements(s->'patients') e;
    j := public.clinic_reception_need(ws, 'patients', jsonb_build_object('ids', (select jsonb_agg(k) from (select k from jsonb_object_keys(a) k limit 1000) q)));
    select count(*) into bad from jsonb_array_elements(j->'patients') e where e is distinct from a->(e->>'id');
    insert into nc_out values (2, 'patients = the snapshot rows, balances included — ' || w.who, bad = 0 and jsonb_array_length(j->'patients') = least(1000, (select count(*) from jsonb_each(a))), jsonb_array_length(j->'patients') || ' rows, different ' || bad);
    if w.who = 'reception' then
      create temp table nc_svc on commit drop as select v.id, v.code, v.department, coalesce(v.placeholder, false) placeholder, clinic_reception.is_basic_service(v.department, v.name) basic from clinic_reception.services v where v.workspace_id = ws and v.active;
      -- every doctor: the time, the size, and what the screen offers today against the booking's own rule
      for r in select id, department from clinic_reception.providers where workspace_id = ws and active order by id loop
        t0 := clock_timestamp(); j := public.clinic_reception_need(ws, 'services', jsonb_build_object('provider_id', r.id));
        ms := ms || (extract(epoch from clock_timestamp() - t0) * 1000)::numeric; bytes := bytes || octet_length(j::text)::numeric; cnt := cnt || (j->>'total')::numeric;
        pd := coalesce(s->'provider_departments'->(r.id::text), '[]'); sc := coalesce(s->'provider_service_scopes'->(r.id::text), '[]'); pr := coalesce(s->'provider_restricted'->(r.id::text), '{}');
        with scr as (select v.id::text id from nc_svc v where (v.department = r.department or pd ? v.department or v.code in (select jsonb_array_elements_text(sc)) or v.basic)
              and not (pr ? v.department and not v.basic and not v.placeholder and not (pr->v.department ? v.code))), srv as (select e->>'id' id from jsonb_array_elements(j->'services') e)
        select less_ + (select count(*) from scr where id not in (select id from srv)), more_ + (select count(*) from srv where id not in (select id from scr)) into less_, more_;
      end loop;
      insert into nc_out select 4, 'INFO a doctor''s list, ' || array_length(ms, 1) || ' doctors', true, 'ms median ' || round(percentile_cont(0.5) within group (order by u)::numeric) || ', slowest ' || round(max(u)) from unnest(ms) u;
      insert into nc_out select 4, 'INFO services per doctor', true, 'median ' || percentile_cont(0.5) within group (order by u) || ', most ' || max(u) from unnest(cnt) u;
      insert into nc_out select 4, 'INFO bytes per doctor', true, 'median ' || round(percentile_cont(0.5) within group (order by u)::numeric) || ', most ' || max(u) from unnest(bytes) u;
      insert into nc_out values (5, 'INFO the screen today against the booking rule, all doctors', true, 'offered by the screen but refused by booking ' || less_ || ' · allowed by booking but not offered ' || more_);
      t0 := clock_timestamp(); j := public.clinic_reception_need(ws, 'services', '{"q":"كشف"}'); insert into nc_out values (6, 'INFO search «كشف»', true, (j->>'total') || ' found, ' || jsonb_array_length(j->'services') || ' sent, ' || round((extract(epoch from clock_timestamp() - t0) * 1000)::numeric) || ' ms');
    end if;
  end loop;
  select id into r from clinic_reception.services where workspace_id = ws and active and department = 'خدمات الكشف' order by price desc, id limit 1; t0 := clock_timestamp(); j := public.clinic_reception_need(ws, 'doctors', jsonb_build_object('service_id', r.id));
  insert into nc_out values (6, 'INFO the doctors of one service', true, jsonb_array_length(j->'doctors') || ' doctors, ' || round((extract(epoch from clock_timestamp() - t0) * 1000)::numeric) || ' ms');
  -- the doctor with the most services, first 60 only (as the window will ask)
  select p.id into r from clinic_reception.providers p where p.workspace_id = ws and p.active order by cardinality(clinic_reception.doctor_service_ids(p.id, day)) desc, p.id limit 1; t0 := clock_timestamp(); j := public.clinic_reception_need(ws, 'services', jsonb_build_object('provider_id', r.id, 'limit', 60));
  insert into nc_out values (6, 'the doctor with the most services, first 60', jsonb_array_length(j->'services') = least(60, (j->>'total')::int), (j->>'total') || ' in all, ' || octet_length(j::text) || ' bytes, ' || round((extract(epoch from clock_timestamp() - t0) * 1000)::numeric) || ' ms');
  -- typing inside a department: every department with doctors, the first word of a service it really offers (its own, or one written for its doctors): time and count
  declare w2 record; times jsonb := '[]'; one numeric; brute int; empty_ boolean := false; some_ boolean := false; begin
    for w2 in select q.dep, q.docs, (select split_part(btrim(v.name), ' ', 1) from clinic_reception.services v where v.workspace_id = ws and v.active and not coalesce(v.placeholder, false) and length(clinic_reception.name_key(split_part(btrim(v.name), ' ', 1))) >= 2
          and (v.department = q.dep or exists (select 1 from clinic_reception.provider_service_scopes sc join clinic_reception.providers y on y.id = sc.provider_id and y.active and y.department = q.dep where sc.service_code = v.code)) group by 1 order by count(*) desc, 1 limit 1) word
        from (select department dep, count(*) docs from clinic_reception.providers where workspace_id = ws and active and nullif(btrim(department), '') is not null group by 1) q order by q.docs desc, q.dep loop
      continue when w2.word is null;
      t0 := clock_timestamp(); j := public.clinic_reception_need(ws, 'services', jsonb_build_object('q', w2.word, 'in_department', w2.dep, 'limit', 40)); one := extract(epoch from clock_timestamp() - t0) * 1000;
      times := times || jsonb_build_object('ms', round(one), 'what', w2.dep || ' «' || w2.word || '» ' || (j->>'total') || ' found');
      -- one department that finds something and one that finds nothing: the same answer as the rule asked for every service and every doctor of it
      if ((j->>'total')::int > 0 and not some_) or ((j->>'total')::int = 0 and not empty_) then
        if (j->>'total')::int > 0 then some_ := true; else empty_ := true; end if;
        select count(*) into brute from clinic_reception.services v where v.workspace_id = ws and v.active and strpos(clinic_reception.name_key(v.name) || ' ' || clinic_reception.name_key(v.code), clinic_reception.name_key(w2.word)) > 0
          and (v.department = w2.dep or clinic_reception.is_basic_service(v.department, v.name) or exists (select 1 from clinic_reception.providers y where y.workspace_id = ws and y.active and y.department = w2.dep and clinic_reception.provider_serves_code(y.id, v.department, v.code, day)));
        insert into nc_out values (3, 'typing inside a department = the booking rule — ' || case when brute > 0 then 'found' else 'nothing there' end, brute = (j->>'total')::int, w2.dep || ' «' || w2.word || '» ' || (j->>'total') || ' found, by the rule ' || brute);
      end if;
    end loop;
    insert into nc_out select 6, 'typing inside a department is fast enough, all departments', max((e->>'ms')::numeric) < 600 /* seen live: 338 and 404 ms at the slowest (Main, 2026-12-24, accepted): the time follows the server's load, and the window asks once, 250 ms after the last letter */, count(*) || ' departments; slowest three: ' || (select string_agg(z.e3->>'ms' || ' ms ' || (z.e3->>'what'), ' · ' order by (z.e3->>'ms')::numeric desc) from (select e2.value e3 from jsonb_array_elements(times) e2 order by (e2.value->>'ms')::numeric desc limit 3) z) from jsonb_array_elements(times) e;
  end;
  insert into nc_out values (3, 'the fast list knows the booking rule word for word', clinic_reception.gate_known(), null);
  -- 3. one doctor of each kind (most codes · limited in a department · extra departments · a unit without a doctor · nursing · department only): his list = the booking's rule
  --    asked for EVERY active service
  for r in select distinct on (k.kind) k.kind, k.id from (
      select 'most codes' kind, p.id, (select count(*) from clinic_reception.provider_service_scopes c where c.provider_id = p.id) n from clinic_reception.providers p where p.workspace_id = ws and p.active
      union all select 'limited', x.provider_id, 1 from clinic_reception.provider_restricted_departments_set x join clinic_reception.providers p on p.id = x.provider_id and p.active and p.workspace_id = ws
      union all select 'extra departments', x.provider_id, count(*) from clinic_reception.provider_departments x join clinic_reception.providers p on p.id = x.provider_id and p.active and p.workspace_id = ws group by x.provider_id
      union all select 'unit', p.id, (select count(*) from clinic_reception.provider_service_scopes c where c.provider_id = p.id) from clinic_reception.providers p where p.workspace_id = ws and p.active and p.doctor_key is null
      union all select 'nursing', p.id, 1 from clinic_reception.providers p where p.workspace_id = ws and p.active and p.department = 'التمريض') k order by k.kind, k.n desc, k.id loop
    select count(*), count(*) filter (where q.v is distinct from q.f) into x, bad from (
      select clinic_reception.provider_serves_code(r.id, v.department, v.code, day) v, v.id = any(l.ids) f from clinic_reception.services v, (select array_agg((e->>'id')::uuid) ids from jsonb_array_elements(public.clinic_reception_need(ws, 'services', jsonb_build_object('provider_id', r.id))->'services') e) l
       where v.workspace_id = ws and v.active) q;
    insert into nc_out values (3, 'a doctor''s list = the booking rule on every service — ' || r.kind, bad = 0, x || ' services, different ' || bad);
  end loop;
  insert into nc_out values (7, 'INFO whole run', true, round(extract(epoch from clock_timestamp() - started)::numeric, 1) || ' s');
end $do$;
select n, case when ok then 'PASS' else 'FAIL' end result, chk, ok, detail from nc_out order by n, chk;
rollback;
