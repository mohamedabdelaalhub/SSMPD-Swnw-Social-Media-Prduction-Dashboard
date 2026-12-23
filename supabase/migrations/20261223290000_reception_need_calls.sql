-- «اختار طبيب ليه 10 خدمات، تتحدد 10 خدمات بتوعه بس يتحمله» (owner 2026-12-23) — step 1 of the light reception screen: the server calls. NOBODY USES
-- THEM YET: no screen, no existing function and no table changes.
--   clinic_reception_need(workspace, 'services',    provider_id / department / q / ids, day) → that doctor's services only, or the best 20 for a name
--   clinic_reception_need(workspace, 'departments')                                          → the departments, without the price list
--   clinic_reception_need(workspace, 'patients',    q / phone / ids)                         → the best 20 patients, or the asked ones
-- One rule each, the existing ones: who does a service = provider_serves_code (the booking's own gate); price = the catalogue row the booking uses,
-- after the opening's own sync; due and credit = balance(); right to read = access('view'), as the snapshot; amounts hidden by money_strip.
-- Rollback: supabase/rollbacks/20261223290000_reception_need_calls.rollback.sql — live dry-run: tests/reception-need-calls-live-rollback.sql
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
commit;
