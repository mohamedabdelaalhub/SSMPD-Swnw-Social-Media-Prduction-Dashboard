-- «خدمات الطوارئ بالتمريض» (owner / managers 2026-12-03: the centre has no ER doctor any more — the nurses do the ER procedures).
-- Before: an ER service (clinic_reception.services.department 'الطوارئ') could be booked / added / executed only by a provider of
-- «الطوارئ» (or the in-center «التمريض» unit for the few nurse codes listed in its scope rows, docs/ops/2026-11-21-lab-provider.sql —
-- e.g. «جلسة بخار نيبولايزر» 0000186 was NOT one of them), so reception got «الطبيب خارج تخصص الخدمة».
-- Now:
--   * clinic_reception.er_nursing_serves(provider, department, code): TRUE when the provider is an active provider of department
--     'التمريض' (exactly — not «التمريض المنزلي»), the code is an ACTIVE service of department 'الطوارئ', the department asked for is
--     «الطوارئ» (or not given), and management did not restrict that provider in «الطوارئ» (provider_restricted_departments).
--   * clinic_reception.provider_serves_code (THE booking / order_add / execution / arrival rule, 20261126050000) is rename-wrapped
--     (previous kept as clinic_reception.provider_serves_code_before_er_nursing): previous rule OR er_nursing_serves. Every gate that
--     calls it by name (book / walk_in / reschedule in clinic_reception.workspace_command on the live workspace, order_add + execute in
--     clinic_reception.service_operation, the «الخدمة تتحدد عند الحضور» arrival, has_provider_service_scope, scope_refusal) follows.
--     Every other pair is unchanged: an ER service with a doctor of another department is still refused; a real ER doctor still serves
--     every ER service; nothing changes for any other department. The auto (Masa) picker (serves_service = membership AND this rule,
--     20261127310000) is unchanged for the nursing unit (no membership in «الطوارئ»).
--   * clinic_reception.order_is_nursing (the «مين نفّذ الخدمة؟» rule, 20261202110000) is rename-wrapped (previous kept as
--     clinic_reception.order_is_nursing_before_er): previous rule OR (the order's service is of «الطوارئ» AND its provider is of
--     «التمريض»). So «تنفيذ» / «إنهاء الزيارة» of such an order asks for the nurse exactly like a nursing service (performer_required,
--     the booking nurse is used when the booking has one, 20261202260000). An ER order of a real ER doctor is unchanged.
--   * public.clinic_reception_snapshot is rename-wrapped (previous kept as clinic_reception.snapshot_before_er_nursing): on the LIVE
--     workspace the active ER codes are added to provider_service_scopes of every «التمريض» provider (same restriction check), so the
--     booking screen offers ER services under the «التمريض» department filter and offers «التمريض» as the provider of an ER service.
-- Fees: the in-center «التمريض» provider is a unit (doctor_key NULL) — clinic_reception.sync_doctor_contract (20261126160000) ensures an
-- active 0% agreement «وحدة بدون طبيب — بدون أتعاب» for (provider, code) at execution: doctor_fee 0, no doctor posting, the whole net
-- stays with the centre; the nurse is counted on performed_by (staff targets). No contract / finance function is changed.
-- Rollback: supabase/rollbacks/20261203010000_er_services_by_nursing.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.provider_serves_code(uuid,text,text,date)') is null
     or to_regprocedure('clinic_reception.provider_restricted_departments(uuid)') is null
     or to_regprocedure('clinic_reception.order_is_nursing(uuid)') is null
     or to_regprocedure('public.clinic_reception_snapshot(uuid,date,date)') is null then
    raise exception 'طبّق 20261126050000 و20261202110000 الأول'; end if;
  if to_regprocedure('clinic_reception.provider_serves_code_before_er_nursing(uuid,text,text,date)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the pair: in-center nursing provider × an active ER service
create function clinic_reception.er_nursing_serves(p_provider uuid, p_department text, p_code text) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(nullif(btrim(coalesce(p_department, '')), ''), 'الطوارئ') = 'الطوارئ'
     and exists (select 1 from clinic_reception.providers p
                   join clinic_reception.services s on s.workspace_id = p.workspace_id and s.code = p_code and s.active and s.department = 'الطوارئ'
                  where p.id = p_provider and p.active and p.department = 'التمريض')
     and not ('الطوارئ' = any(clinic_reception.provider_restricted_departments(p_provider)))
$$;

alter function clinic_reception.provider_serves_code(uuid, text, text, date) rename to provider_serves_code_before_er_nursing;
create function clinic_reception.provider_serves_code(p_provider uuid, p_department text, p_code text, p_day date default null)
returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_reception.provider_serves_code_before_er_nursing(p_provider, p_department, p_code, p_day)
      or clinic_reception.er_nursing_serves(p_provider, p_department, p_code)
$$;

-- «مين نفّذ الخدمة؟»: an ER order done by the nursing provider is a nursing order
alter function clinic_reception.order_is_nursing(uuid) rename to order_is_nursing_before_er;
create function clinic_reception.order_is_nursing(p_order uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_reception.order_is_nursing_before_er(p_order)
      or exists (select 1 from clinic_reception.orders o
                   join clinic_reception.services s on s.id = o.service_id and s.department = 'الطوارئ'
                   join clinic_reception.providers p on p.id = o.provider_id and p.department = 'التمريض'
                  where o.id = p_order)
$$;

revoke all on function clinic_reception.er_nursing_serves(uuid, text, text),
  clinic_reception.provider_serves_code(uuid, text, text, date), clinic_reception.provider_serves_code_before_er_nursing(uuid, text, text, date),
  clinic_reception.order_is_nursing(uuid), clinic_reception.order_is_nursing_before_er(uuid) from public, anon, authenticated;

-- the booking screen: ER codes are part of the «التمريض» provider's scope (live workspace only — the trial gate is department-only)
alter function public.clinic_reception_snapshot(uuid, date, date) rename to snapshot_before_er_nursing;
alter function public.snapshot_before_er_nursing(uuid, date, date) set schema clinic_reception;
create function public.clinic_reception_snapshot(p_workspace uuid, p_from date default current_date, p_to date default current_date)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare result jsonb; cur jsonb; codes jsonb; r record;
begin
  result := clinic_reception.snapshot_before_er_nursing(p_workspace, p_from, p_to);
  if not exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace and w.mode = 'live') then return result; end if;
  select coalesce(jsonb_agg(distinct s.code), '[]'::jsonb) into codes from clinic_reception.services s
   where s.workspace_id = p_workspace and s.active and s.department = 'الطوارئ' and not coalesce((to_jsonb(s)->>'placeholder')::boolean, false);
  if codes = '[]'::jsonb then return result; end if;
  cur := coalesce(result->'provider_service_scopes', '{}'::jsonb);
  for r in select p.id from clinic_reception.providers p
            where p.workspace_id = p_workspace and p.active and p.department = 'التمريض'
              and not ('الطوارئ' = any(clinic_reception.provider_restricted_departments(p.id))) loop
    cur := jsonb_set(cur, array[r.id::text], (select coalesce(jsonb_agg(distinct x), '[]'::jsonb) from (
             select jsonb_array_elements_text(case when jsonb_typeof(cur->(r.id::text)) = 'array' then cur->(r.id::text) else '[]'::jsonb end) x
             union select jsonb_array_elements_text(codes)) q));
  end loop;
  return result || jsonb_build_object('provider_service_scopes', cur);
end $$;

-- the wrapper gets exactly the privileges of the function it wraps
do $$ declare x record; begin
  execute 'revoke all on function public.clinic_reception_snapshot(uuid,date,date) from public, anon, authenticated';
  for x in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.snapshot_before_er_nursing(uuid,date,date)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_snapshot(uuid,date,date) to %s', x.privilege_type,
                   case when x.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(x.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.snapshot_before_er_nursing(uuid,date,date) from public, anon, authenticated';
end $$;
commit;
