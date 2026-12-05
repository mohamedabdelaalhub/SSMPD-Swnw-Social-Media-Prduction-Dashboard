-- Live dry-run for 20261205370000_center_nurse_provider_guard.sql. ONE transaction ending in ROLLBACK, run as postgres; the command calls run
-- in an authenticated window as the REAL reception account. Fixtures are real completed orders, set back to 'ordered' inside the transaction
-- only so the guard looks at them (nothing is executed: every call is refused before the inner command). Expected VERDICT: PASS (10/10).
begin;
select set_config('gd_live.in_txn', 'yes', true);
create temp table gd_res(n serial, step text, ok boolean, detail text);
grant select, insert on gd_res to authenticated; grant usage on sequence gd_res_n_seq to authenticated;
do $p$ begin if current_setting('gd_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if; end $p$;

-- >>> migration body >>>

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

-- <<< migration body <<<

create temp table gd_fx as
select (select o.id from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id join clinic_reception.providers p on p.id = o.provider_id
         where o.status = 'completed' and s.nursing and p.doctor_key is null and p.department = 'التمريض' and o.snapshot->>'code' <> 'NUR-F61284' order by o.completed_at desc limit 1) unit_order,
       (select id from clinic_reception.providers where doctor_key = 'EMP-000003' and active limit 1) nurse_pv,
       (select id from clinic_reception.providers where doctor_key is null and department = 'التمريض' and active limit 1) unit_pv,
       (select o.id from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id join clinic_reception.providers p on p.id = o.provider_id
         where o.status = 'completed' and not s.nursing and p.doctor_key = 'EMP-000005' order by o.completed_at desc limit 1) tech_order,
       (select o.id from clinic_reception.orders o where o.status = 'completed' and o.snapshot->>'code' = 'NUR-F61284' order by o.completed_at desc limit 1) home_order;
alter table gd_fx add column er_order uuid; update gd_fx set er_order = (select o.id from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id
  where o.status = 'completed' and not s.nursing and s.department = 'الطوارئ' order by o.completed_at desc limit 1);
insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, payload, created_by, token, status, fee_kind)
select 'EMP-000003', 'تجربة', 'قسم:الطوارئ', date '2026-11-01', date '2027-12-31', 20, 'performed', 'service', 'none', 'proportional_revenue', 'تمريض منزلي — تجربة', '{}',
       'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', gen_random_uuid(), 'active', 'percent'
 where not exists (select 1 from clinic_finance.doctor_contracts where doctor_key = 'EMP-000003' and service_scope = 'قسم:الطوارئ' and status = 'active');
alter table gd_fx add column ws uuid; update gd_fx set ws = (select workspace_id from clinic_reception.orders where id = unit_order);
update clinic_reception.orders set status = 'ordered' where id in (select unit_order from gd_fx union all select tech_order from gd_fx union all select home_order from gd_fx union all select er_order from gd_fx);
grant select on gd_fx to authenticated;

do $t$
declare fx record; rc uuid := (select a.user_id from public.admins a where a.active and a.role = 'reception' and a.user_id is not null and not exists (select 1 from public.admin_extra_roles r where r.admin_id = a.id and r.role in ('super_admin', 'general_manager', 'financial_manager', 'head_nursing', 'accountant')) order by a.created_at limit 1); w text; e text; h text;
begin
  select * into fx from gd_fx;
  insert into gd_res(step, ok, detail) values ('fixtures found', fx.unit_order is not null and fx.nurse_pv is not null and fx.unit_pv is not null and fx.home_order is not null, coalesce(fx.tech_order::text, 'no tech order (step 4 skipped)'));
  w := clinic_reception.center_nurse_block(fx.ws, fx.unit_order, fx.nurse_pv);
  insert into gd_res(step, ok, detail) values ('in-centre nursing service on a nurse''s own provider: blocked', w like 'جوه المركز خدمة التمريض%', coalesce(w, 'NOT BLOCKED'));
  w := clinic_reception.center_nurse_block(fx.ws, fx.unit_order, fx.unit_pv);
  insert into gd_res(step, ok, detail) values ('same order on the unit «التمريض»: allowed', w is null, coalesce(w, ''));
  w := case when fx.tech_order is null then null else clinic_reception.center_nurse_block(fx.ws, fx.tech_order, null) end;
  insert into gd_res(step, ok, detail) values ('non-nursing service by a nurse-technician (EEG): allowed', w is null, coalesce(w, ''));
  w := case when fx.er_order is null then 'none' else clinic_reception.center_nurse_block(fx.ws, fx.er_order, fx.nurse_pv) end;
  insert into gd_res(step, ok, detail) values ('NON-nursing ER service on a nurse with a home ''قسم:الطوارئ'' contract: blocked', w like 'جوه المركز خدمة التمريض%', coalesce(w, 'NOT BLOCKED'));
  w := clinic_reception.center_nurse_block(fx.ws, fx.home_order, null);
  insert into gd_res(step, ok, detail) values ('home visit NUR-F61284 on the nurse''s own provider: allowed', w is null, coalesce(w, ''));
  -- wiring through the real command as reception
  perform set_config('request.jwt.claims', json_build_object('sub', rc, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rc::text, true);
  execute 'set local role authenticated'; e := null; h := null;
  begin perform public.clinic_reception_command(fx.ws, 'execute', jsonb_build_object('id', fx.unit_order, 'provider_id', fx.nurse_pv), gen_random_uuid());
  exception when others then e := sqlerrm; get stacked diagnostics h = pg_exception_hint; end;
  execute 'reset role';
  insert into gd_res(step, ok, detail) values ('execute with a nurse provider in the centre: refused (center_nurse_provider)', h = 'center_nurse_provider', coalesce(h, '') || ' ' || left(coalesce(e, 'ALLOWED'), 60));
  execute 'set local role authenticated'; e := null; h := null;
  begin perform public.clinic_reception_command(fx.ws, 'execute_many', jsonb_build_object('orders', jsonb_build_array(jsonb_build_object('id', fx.unit_order, 'provider_id', fx.nurse_pv))), gen_random_uuid());
  exception when others then e := sqlerrm; get stacked diagnostics h = pg_exception_hint; end;
  execute 'reset role';
  insert into gd_res(step, ok, detail) values ('«تنفيذ الكل» with a nurse provider in the centre: refused', h = 'center_nurse_provider', coalesce(h, '') || ' ' || left(coalesce(e, 'ALLOWED'), 60));
  -- the unit path goes past the guard to the existing rules (performer still required for nursing → refused there, before any posting)
  execute 'set local role authenticated'; e := null; h := null;
  begin perform public.clinic_reception_command(fx.ws, 'execute', jsonb_build_object('id', fx.unit_order, 'provider_id', fx.unit_pv), gen_random_uuid());
  exception when others then e := sqlerrm; get stacked diagnostics h = pg_exception_hint; end;
  execute 'reset role';
  -- (whatever the existing rules answer next — «مين نفّذ» required, shift, stock … — it is NOT this guard; all rolled back)
  insert into gd_res(step, ok, detail) values ('unit provider passes the guard (existing rules decide the rest)', coalesce(h, '') <> 'center_nurse_provider', coalesce(h, '') || ' ' || left(coalesce(e, 'EXECUTED (rolled back)'), 80));
end $t$;

-- >>> rollback body >>>

drop function public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_center_nurse(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_center_nurse(uuid, text, jsonb, uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
drop function clinic_reception.center_nurse_block(uuid, uuid, uuid);
drop function clinic_reception.provider_is_nurse(uuid);
do $$ begin
  if (select md5(prosrc) from pg_proc where oid = 'public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure) <> 'f6904f4fc78076b6d7a2de380d325b64' then
    raise exception 'الاسترجاع مش مطابق'; end if;
end $$;
-- <<< rollback body <<<
do $r$ declare fx record; begin
  select * into fx from gd_fx;
  insert into gd_res(step, ok, detail) values ('rollback body: guard gone (md5 of the original checked inside)', to_regprocedure('clinic_reception.center_nurse_block(uuid,uuid,uuid)') is null
    and to_regprocedure('clinic_reception.command_before_center_nurse(uuid,text,jsonb,uuid)') is null, '');
end $r$;

select n, step, ok, detail from gd_res order by n;
select case when bool_and(ok) and count(*) = 10 then 'VERDICT: PASS' else 'VERDICT: FAIL' end || ' (' || count(*) filter (where ok) || '/' || count(*) || ')' verdict from gd_res;
rollback;
