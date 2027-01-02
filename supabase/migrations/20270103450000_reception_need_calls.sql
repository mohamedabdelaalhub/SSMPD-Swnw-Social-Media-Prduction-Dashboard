-- «اختار طبيب ليه 10 خدمات، تتحدد 10 خدمات بتوعه بس يتحمله» (owner 2026-12-23) — step 1 of the light reception screen: the server calls. NOBODY USES
-- THEM YET: no screen, no existing function and no table changes.
--   clinic_reception_need(workspace, 'services',    provider_id / department / q (+ in_department) / ids, day) → that doctor's services only, or the best 20 for a name
--   clinic_reception_need(workspace, 'doctors',     service_id, day)                         → the doctors who do that service
--   clinic_reception_need(workspace, 'departments')                                          → the departments, without the price list
--   clinic_reception_need(workspace, 'patients',    q / phone / ids)                         → the best 20 patients, or the asked ones
-- One rule each, the existing ones: who does a service = provider_serves_code (the booking's own gate); price = the catalogue row the booking uses,
-- after the opening's own sync; due and credit = balance(); right to read = access('view'), as the snapshot; amounts hidden by money_strip.
-- Rollback: supabase/rollbacks/20270103450000_reception_need_calls.rollback.sql — live dry-run: tests/reception-need-calls-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ declare t text; begin
  if to_regprocedure('public.clinic_reception_need(uuid,text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach t in array array['clinic_reception.provider_serves_code(uuid,text,text,date)', 'clinic_reception.snapshot_light_service(jsonb)', 'clinic_reception.money_strip(jsonb,text[],integer)', 'clinic_reception.money_flag(jsonb,text,text,text)',
      'clinic_reception.name_key(text)', 'clinic_reception.balance(uuid,text,text,text)', 'clinic_reception.sync_catalog_for_read(uuid)', 'clinic_reception.is_basic_service(text,text)', 'public.money_scope()'] loop
    if to_regprocedure(t) is null then raise exception 'ناقص %', t; end if;
  end loop;
end $$;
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
commit;
