-- LIVE dry-run of 20261223290000_reception_need_calls (ends in ROLLBACK). It takes no lock on the workspace row: inside this transaction only, the read-time sync is an
-- empty function, for the snapshot and the new calls alike. One snapshot for reception and one for a role with no money. Counts, bytes and times only.
begin;
set transaction isolation level repeatable read;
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

create function public.clinic_reception_need(p_workspace uuid, p_what text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'); live boolean; doc_dept text; prov uuid := nullif(p->>'provider_id', '')::uuid; dept text := nullif(p->>'department', ''); d date := coalesce(nullif(p->>'day', '')::date, clinic_reception.today());
  words text[]; ids uuid[]; lim int; res jsonb; n int; digits text; q text := btrim(coalesce(p->>'q', '')); arch boolean;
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
    if prov is not null then
      select department into doc_dept from clinic_reception.providers where id = prov and workspace_id = p_workspace and active;
      if not found then return clinic_reception.need_out('services', '[]') || jsonb_build_object('total', 0, 'more', false); end if;
    end if;
    perform clinic_reception.sync_catalog_for_read(p_workspace);   -- the prices of today, exactly as the opening does it
    -- a name search shows the best 20; a doctor's or a department's list comes whole
    lim := case when words is null then 5000 else least(greatest(coalesce((p->>'limit')::int, 20), 1), 100) end;
    with cand as (
      select x.*, case when words is null then 0 when strpos(clinic_reception.name_key(x.name), clinic_reception.name_key(q)) = 1 or clinic_reception.name_key(x.code) = clinic_reception.name_key(q) then 0
                       when strpos(clinic_reception.name_key(x.name), clinic_reception.name_key(q)) > 0 then 1 else 2 end rank
        from clinic_reception.services x
       where x.workspace_id = p_workspace and x.active and (dept is null or x.department = dept) and (ids is null or x.id = any(ids))
         and (words is null or (select bool_and(strpos(clinic_reception.name_key(x.name) || ' ' || clinic_reception.name_key(x.code), w) > 0) from unnest(words) w))
         -- only rows that can pass; whether one does pass is decided by the booking's own rule below
         and (prov is null or x.department = doc_dept or x.code in (select ph.code from clinic_reception.services ph where ph.workspace_id = p_workspace and ph.placeholder) or (x.department = 'الطوارئ' and doc_dept = 'التمريض') or clinic_reception.is_basic_service(x.department, x.name)
              or exists (select 1 from clinic_reception.provider_departments pd where pd.provider_id = prov and pd.department = x.department)
              or exists (select 1 from clinic_reception.provider_service_scopes sc where sc.provider_id = prov and sc.service_code = x.code))),
    ok as (select c.id, c.rank, c.name, count(*) over () total from cand c where prov is null or (case when live then clinic_reception.provider_serves_code(prov, c.department, c.code, d) else c.department = doc_dept end)),
    top as (select * from ok order by rank, length(name), name, id limit lim)
    select coalesce(jsonb_agg(clinic_reception.snapshot_light_service(to_jsonb(s)) order by t.rank, length(t.name), t.name, t.id), '[]'), coalesce(max(t.total), 0) into res, n from top t join clinic_reception.services s on s.id = t.id;
    return clinic_reception.need_out('services', res) || jsonb_build_object('total', n, 'more', n > jsonb_array_length(res));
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
-- <<< body <<<
create or replace function clinic_reception.sync_catalog_for_read(p_workspace uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $x$ begin return; end $x$;
create temp table nc_out(n int, chk text, ok boolean, detail text) on commit drop;
do $do$
declare pd jsonb; sc jsonb; pr jsonb; ws uuid := (select id from clinic_reception.workspaces where mode = 'live'); w record; r record; s jsonb; j jsonb; a jsonb; b jsonb; t0 timestamptz; ms numeric[] := '{}'; bytes numeric[] := '{}'; cnt numeric[] := '{}'; more_ int := 0; less_ int := 0; x int; day date := clinic_reception.today(); started timestamptz := clock_timestamp(); bad int;
begin
  for w in (select 'reception' who, a.id, a.user_id from public.admins a join clinic_reception.members m on m.admin_id = a.id and m.workspace_id = ws where a.active and a.user_id is not null and a.role = 'reception' and not exists (select 1 from public.admin_extra_roles xr where xr.admin_id = a.id and xr.role in ('super_admin', 'general_manager', 'financial_manager', 'accountant', 'reception_manager')) order by a.id limit 1)
    union all (select 'no money: ' || a.role, a.id, a.user_id from public.admins a join clinic_reception.members m on m.admin_id = a.id and m.workspace_id = ws where a.active and a.user_id is not null and a.role in ('customer_service', 'nursing', 'head_nursing', 'media_buyer') and not exists (select 1 from public.admin_extra_roles xr where xr.admin_id = a.id and xr.role in ('super_admin', 'general_manager', 'financial_manager', 'accountant', 'reception', 'reception_manager')) order by a.role, a.id limit 1) loop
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
  -- 3. the doctor with the most scope rows: the list = the booking's rule asked for EVERY active service (nothing lost by the first filter)
  select p.id into r from clinic_reception.providers p left join clinic_reception.provider_service_scopes c on c.provider_id = p.id where p.workspace_id = ws and p.active group by p.id order by count(c.*) desc, p.id limit 1;
  select count(*) into x from clinic_reception.services v where v.workspace_id = ws and v.active and clinic_reception.provider_serves_code(r.id, v.department, v.code, day);
  insert into nc_out values (3, 'one doctor''s list = the booking rule on every service', x = (public.clinic_reception_need(ws, 'services', jsonb_build_object('provider_id', r.id))->>'total')::int, x::text);
  insert into nc_out values (7, 'INFO whole run', true, round(extract(epoch from clock_timestamp() - started)::numeric, 1) || ' s');
end $do$;
select n, chk, ok, detail from nc_out order by n, chk;
rollback;
