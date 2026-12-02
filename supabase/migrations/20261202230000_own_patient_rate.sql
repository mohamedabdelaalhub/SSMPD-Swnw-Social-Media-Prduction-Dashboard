-- «مريض الدكتور نفسه» (owner 2026-12-02, example د. مريم القس: «لو الحالة بتاعة المركز 60% للدكتور و40% للمركز. لو الحالة من طرف
-- الدكتور 70% للدكتور و30% للمركز» → option أ: a second rate in the doctor's contract).
--   * clinic_finance.doctor_contracts.own_patient_rate numeric(8,4) (null = the normal rate; percent contracts only). It is part of the
--     contract REQUEST like every other term: the contract / batch / revise commands store the payload as sent and a BEFORE INSERT
--     trigger copies own_patient_rate from it (the fixed-fee pattern, 20261108290000) — so the contract is pending until the normal
--     review (maker ≠ checker) approves it. No command function is edited.
--   * clinic_reception.appointments.patient_owner_provider_id: «الدكتور صاحب المريض» (a reception provider).
--   * public.clinic_reception_command (rename-wrap; previous kept as clinic_reception.command_before_own_patient):
--       book / walk_in / reschedule with source 'own_patient' need patient_owner_provider_id (a provider of this workspace)
--       («اختار الدكتور صاحب المريض», hint owner_required); after the unchanged command succeeds the owner is stored on the booking
--       (book / walk_in: the returned id; reschedule: the payload id, while booked) — and cleared when another source is sent.
--   * the doctor fee (clinic_reception.service_operation 'execute', ONE line patched in place, exact anchor checked once, previous
--     definition saved): the agreement rate becomes clinic_reception.fee_rate(order, agreement.finance_contract_id, agreement.rate) =
--     the contract's own_patient_rate when the booking's source is 'own_patient' AND the order's doctor is the patient's owner AND the
--     executed service is a «كشف» (clinic_reception.consult_kind K — owner 2026-12-02: «زيادة مريض الدكتور نفسه على الكشف فقط»; a
--     session, استشارة, متابعة or any other service of the same patient keeps the normal rate) AND the contract has one; otherwise the
--     same rate as today. Everything else in the line (net − platform cut − referral − material) is
--     unchanged, so the usual deductions come off first.
-- Nothing existing is removed. Applies after 20261202220000 (it wraps the command as that file leaves it).
-- Rollback: supabase/rollbacks/20261202230000_own_patient_rate.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ declare d text; begin
  if not exists (select 1 from clinic_reception.auto_time_saved_defs where name = 'command_source_before_doctor_referral') then
    raise exception 'طبّق 20261202220000 (تحويل من دكتور) الأول'; end if;
  if to_regprocedure('clinic_reception.command_before_own_patient(uuid,text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'doctor_contracts' and column_name = 'fee_kind')
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'doctor_agreements' and column_name = 'finance_contract_id')
     or to_regprocedure('clinic_reception.consult_kind(text)') is null then
    raise exception 'عقود الأتعاب الثابتة / ربط العقد بالاتفاقية غير موجودة'; end if;
  d := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  if (length(d) - length(replace(d, '*agreement.rate/100,2);', ''))) / length('*agreement.rate/100,2);') <> 1
     or position('clinic_reception.platform_cut(o.id,net)' in d) = 0 then
    raise exception 'سطر أتعاب الطبيب في service_operation مش النسخة المتوقعة (md5 %)', md5(d); end if;
  insert into clinic_reception.auto_time_saved_defs values ('service_operation_before_own_patient', d);
end $$;

-- 1) the contract term
alter table clinic_finance.doctor_contracts add column if not exists own_patient_rate numeric(8,4)
  check (own_patient_rate is null or own_patient_rate between 0 and 100);
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'doctor_contracts_own_patient_percent_only') then
    alter table clinic_finance.doctor_contracts add constraint doctor_contracts_own_patient_percent_only check (own_patient_rate is null or fee_kind = 'percent');
  end if;
end $$;  -- (columns survive a rollback as data, so a re-apply keeps them)
create function clinic_finance.contract_own_patient_from_payload() returns trigger language plpgsql set search_path = pg_catalog, public as $$
declare v text := nullif(btrim(coalesce(new.payload->>'own_patient_rate', '')), '');
begin
  if new.own_patient_rate is null and v is not null and coalesce(new.fee_kind, 'percent') = 'percent' then
    if v !~ '^[0-9]+(\.[0-9]+)?$' or v::numeric > 100 then raise exception 'نسبة مريض الدكتور لازم تكون من 0 لـ 100'; end if;
    new.own_patient_rate := round(v::numeric, 4);
  end if;
  return new;
end $$;
revoke all on function clinic_finance.contract_own_patient_from_payload() from public, anon, authenticated;
-- named after doctor_contracts_fee_from_payload so fee_kind is already set when it runs
create trigger doctor_contracts_zz_own_patient_from_payload before insert on clinic_finance.doctor_contracts
  for each row execute function clinic_finance.contract_own_patient_from_payload();

-- 2) «الدكتور صاحب المريض» on the booking
alter table clinic_reception.appointments add column if not exists patient_owner_provider_id uuid references clinic_reception.providers(id);

-- 3) the rate used for the doctor fee
create function clinic_reception.fee_rate(p_order uuid, p_contract uuid, p_rate numeric) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((
    select c.own_patient_rate
      from clinic_reception.orders o
      join clinic_reception.visits v on v.id = o.visit_id
      join clinic_reception.appointments a on a.id = v.appointment_id
      join clinic_reception.services s on s.id = o.service_id
      join clinic_finance.doctor_contracts c on c.id = p_contract
     where o.id = p_order and a.source = 'own_patient' and a.patient_owner_provider_id = o.provider_id
       and clinic_reception.consult_kind(s.name) = 'K'
       and c.fee_kind = 'percent' and c.own_patient_rate is not null), p_rate) $$;
revoke all on function clinic_reception.fee_rate(uuid, uuid, numeric) from public, anon, authenticated;

do $$ declare d text := (select def from clinic_reception.auto_time_saved_defs where name = 'service_operation_before_own_patient'); begin
  execute replace(d, '*agreement.rate/100,2);', '*clinic_reception.fee_rate(o.id,agreement.finance_contract_id,agreement.rate)/100,2);');
end $$;

-- 4) the command: owner required for «مريض الدكتور نفسه», stored after the unchanged command
alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_own_patient;
alter function public.command_before_own_patient(uuid, text, jsonb, uuid) set schema clinic_reception;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare src text; own uuid; r jsonb; aid uuid;
begin
  if p_action not in ('book', 'walk_in', 'reschedule') or jsonb_typeof(p_payload) is distinct from 'object' then
    return clinic_reception.command_before_own_patient(p_workspace, p_action, p_payload, p_token);
  end if;
  src := nullif(btrim(coalesce(p_payload->>'source', '')), '');
  begin own := nullif(btrim(coalesce(p_payload->>'patient_owner_provider_id', '')), '')::uuid;
  exception when others then raise exception 'اختار الدكتور صاحب المريض من القايمة' using hint = 'owner_required'; end;
  if src = 'own_patient' then
    if own is null then raise exception 'اختار الدكتور صاحب المريض' using hint = 'owner_required'; end if;
    if not exists (select 1 from clinic_reception.providers p where p.id = own and p.workspace_id = p_workspace) then
      raise exception 'اختار الدكتور صاحب المريض من القايمة' using hint = 'owner_required'; end if;
  end if;
  r := clinic_reception.command_before_own_patient(p_workspace, p_action, p_payload, p_token);
  if src is not null and src <> 'unknown' then
    aid := case when p_action = 'reschedule' then nullif(p_payload->>'id', '')::uuid else nullif(r->>'id', '')::uuid end;
    if aid is not null then
      update clinic_reception.appointments set patient_owner_provider_id = case when src = 'own_patient' then own end
       where id = aid and workspace_id = p_workspace and (p_action <> 'reschedule' or status = 'booked')
         and patient_owner_provider_id is distinct from case when src = 'own_patient' then own end;
    end if;
  end if;
  return r;
end $$;

-- the wrapper gets exactly the privileges of the function it wraps
do $$ declare x record; begin
  execute 'revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public, anon, authenticated';
  for x in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.command_before_own_patient(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_command(uuid,text,jsonb,uuid) to %s', x.privilege_type,
                   case when x.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(x.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.command_before_own_patient(uuid,text,jsonb,uuid) from public, anon, authenticated';
end $$;
commit;
