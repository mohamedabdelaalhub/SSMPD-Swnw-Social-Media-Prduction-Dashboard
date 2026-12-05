-- Owner 2026-12-04 (via main chat 7), verbatim: «موافق، لكن عايز الممرض اللي يشتغل علي الحالة يبقي معروف علشان المؤشرات تبقي دقيقة بعدين».
-- Rule (same day): «التمريض مش بياخذ اي نسب علي خدمات تحدث داخل المركز ولكن بياخد من خدمات تحدث منزلية».
-- GUARD: a NURSING service (services.nursing) — or ANY service that would be paid from the nurse's HOME contract — executed in the centre
-- must be on the unit provider «التمريض» (0%) / its doctor, never on a nurse's own provider. A nurse's OWN provider
-- (provider.doctor_key = an HR nurse — role nursing / head_nursing, primary or extra) is accepted only when the order belongs to her home-nursing
-- booking: the visit's appointment has performer_mode 'nurse_alone', or the visit carries the home-visit fee NUR-F61284.
-- Otherwise 'execute' / 'execute_many' is refused (hint 'center_nurse_provider') with: «جوه المركز خدمة التمريض بتتسجل على «التمريض» (الوحدة)…».
-- The provider checked is the one the call will use: payload provider_id (per line for execute_many) or else the order's own provider.
-- «مين نفّذ الخدمة؟» stays REQUIRED for nursing services (20261202110000, unchanged), so the real nurse is still counted in KPIs / targets.
-- Doctors, technicians (e.g. a nurse-technician on a NON-nursing service like EEG) and home visits are untouched.
-- public.clinic_reception_command is moved to clinic_reception.command_before_center_nurse (md5-guarded) and wrapped.
-- Rollback: supabase/rollbacks/20261205370000_center_nurse_provider_guard.rollback.sql. Live dry-run: tests/center-nurse-provider-guard-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null then raise exception 'clinic_reception_command مش موجودة'; end if;
  if to_regprocedure('clinic_reception.command_before_center_nurse(uuid,text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure) <> 'f6904f4fc78076b6d7a2de380d325b64' then
    raise exception 'clinic_reception_command اتغيرت على السيرفر — راجع قبل التطبيق'; end if;
end $$;

-- is this reception provider an HR nurse's own provider?
create function clinic_reception.provider_is_nurse(p_provider uuid) returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.providers pr join clinic_people.people p on pr.doctor_key in (p.code, p.doctor_key)
                   join public.admins a on a.id = p.admin_id
                  where pr.id = p_provider and pr.doctor_key is not null
                    and (a.role in ('nursing', 'head_nursing') or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('nursing', 'head_nursing'))))
$$;
revoke all on function clinic_reception.provider_is_nurse(uuid) from public, anon, authenticated;

-- why this order may not run on this provider (null = fine)
create function clinic_reception.center_nurse_block(p_workspace uuid, p_order uuid, p_provider uuid) returns text language sql stable security definer
set search_path = pg_catalog, public as $$
  select 'جوه المركز خدمة التمريض بتتسجل على «التمريض» (الوحدة) من غير نسبة — اختار «التمريض» كمقدّم الخدمة، واختار الممرض/ة اللي نفّذ في «مين نفّذ الخدمة؟». الممرضة تبقى مقدّمة الخدمة بنفسها في الزيارة المنزلية بس.'
   where exists (select 1 from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id
                  where o.id = p_order and o.workspace_id = p_workspace and o.status = 'ordered'
                    and (s.nursing
                         -- main chat 7 2026-12-05: ANY service whose fee would come from the nurse's HOME contract (e.g. 'قسم:الطوارئ' 20%):
                         -- a non-nursing ER service in the centre must not pay her either. Her own non-home contracts (e.g. EEG 10%) keep working.
                         or exists (select 1 from clinic_reception.providers pr,
                                      lateral clinic_finance.doctor_contract_for_service(pr.doctor_key, o.snapshot->>'code', nullif(btrim(coalesce(o.snapshot->>'name', '')), ''),
                                                                                    s.department, clinic_reception.business_day(now())) c
                                     where pr.id = coalesce(p_provider, o.provider_id) and pr.doctor_key is not null and c.reference like 'تمريض منزلي%')))
     and clinic_reception.provider_is_nurse(coalesce(p_provider, (select provider_id from clinic_reception.orders where id = p_order)))
     and not exists (select 1 from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
                       join clinic_reception.appointments a on a.id = v.appointment_id
                      where o.id = p_order and a.performer_mode = 'nurse_alone')
     and not exists (select 1 from clinic_reception.orders o join clinic_reception.orders h on h.visit_id = o.visit_id and h.status <> 'cancelled'
                      where o.id = p_order and o.visit_id is not null and h.snapshot->>'code' = 'NUR-F61284')
$$;
revoke all on function clinic_reception.center_nurse_block(uuid, uuid, uuid) from public, anon, authenticated;

alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_center_nurse;
alter function public.command_before_center_nurse(uuid, text, jsonb, uuid) set schema clinic_reception;
revoke all on function clinic_reception.command_before_center_nurse(uuid, text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare it jsonb; oid uuid; pv uuid; why text;
begin
  if p_action in ('execute', 'execute_many') and jsonb_typeof(p_payload) = 'object' then
    if p_action = 'execute' then
      begin oid := nullif(p_payload->>'id', '')::uuid; pv := nullif(p_payload->>'provider_id', '')::uuid; exception when others then oid := null; end;
      if oid is not null then why := clinic_reception.center_nurse_block(p_workspace, oid, pv); end if;
    elsif jsonb_typeof(p_payload->'orders') = 'array' then
      for it in select x from jsonb_array_elements(p_payload->'orders') x loop
        exit when why is not null;
        begin oid := nullif(it->>'id', '')::uuid; pv := coalesce(nullif(it->>'provider_id', ''), nullif(p_payload->>'provider_id', ''))::uuid; exception when others then oid := null; end;
        if oid is not null then why := clinic_reception.center_nurse_block(p_workspace, oid, pv); end if;
      end loop;
    end if;
    if why is not null then raise exception '%', why using hint = 'center_nurse_provider'; end if;
  end if;
  return clinic_reception.command_before_center_nurse(p_workspace, p_action, p_payload, p_token);
end $$;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;

commit;
