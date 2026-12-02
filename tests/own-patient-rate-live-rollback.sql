-- Live dry-run for 20261202230000_own_patient_rate.sql («مريض الدكتور نفسه»). ONE transaction ending in ROLLBACK, run as postgres.
-- Needs 20261202220000 applied (else the guard stops it — run after #1078). Output: ONE table (step, expected, actual, ok), no patient names.
--   C1 د. مريم القس's active contract(s): rate / fee kind / scope (read only)
--   C0 the services in each of her contracts' scopes with consult_kind (K = كشف)
--   C2 SUGGESTED setting, in this transaction only: own_patient_rate = rate + 10 on her active percent contract that covers a كشف
--      (60% first → 70) (the real change goes
--      through the normal contract request + review)
--   B1 Mazen books «مريض الدكتور نفسه» with no owner → refused · B2 with her as owner → stored
--   F1 center case (source phone), a «كشف», executed by Mazen → fee = net × 60%
--   F2 her own patient, a «كشف», executed by Mazen → fee = net × 70%
--   F3 the same own patient, another service of her contract that is NOT a كشف (جلسة / استشارة / متابعة …) → normal rate net × 60%
--      (owner 2026-12-02: «زيادة مريض الدكتور نفسه على الكشف فقط»)
begin;
set local lock_timeout = '5s';
create temp table op_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on op_live to authenticated; grant usage on sequence op_live_n_seq to authenticated;
-- >>> BEGIN migration body <<<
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
-- >>> END migration body <<<
do $$ declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; me uuid; ws uuid; c record; prov uuid; svc record; svc2 record; pat uuid; slot timestamptz;
  err text; r jsonb; ap_c uuid; ap_o uuid; dur interval; c_at timestamptz; x record; v uuid; o uuid; g jsonb; fee numeric; net numeric; rate numeric; exp numeric;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select id into me from public.admins where user_id = mazen;
  insert into op_live(step, expected, actual, ok)
    select 'C1 contract د. مريم القس', 'active', k.doctor_name || ' · ' || k.fee_kind || ' · ' || k.rate || '% · ' || k.service_scope || ' · ' || k.valid_from || '→' || k.valid_to, true
      from clinic_finance.doctor_contracts k where k.doctor_name like '%مريم%' and k.doctor_name like '%القس%' and k.status = 'active' and current_date between k.valid_from and k.valid_to;
  -- C0 diagnostic: every active service in her contracts' scopes with its consult_kind (K = كشف — the own-patient bump and the
  -- platform share apply to K only)
  insert into op_live(step, expected, actual, ok)
    select 'C0 services in ' || k.service_scope || ' (' || k.rate || '%)', 'consult_kind per service',
           coalesce(string_agg(s.code || ' ' || s.name || ' → ' || coalesce(clinic_reception.consult_kind(s.name), '-'), ' | ' order by s.name), 'no active service'), true
      from clinic_finance.doctor_contracts k
      left join clinic_reception.services s on s.workspace_id = ws and s.active and (s.code = k.service_scope or s.name = k.service_scope or 'قسم:' || btrim(s.department) = btrim(k.service_scope))
     where k.doctor_name like '%مريم%' and k.doctor_name like '%القس%' and k.status = 'active' and current_date between k.valid_from and k.valid_to
     group by k.id, k.service_scope, k.rate;
  -- her active percent contract that covers a كشف (60% first — the owner's psychiatry rule; else whichever she has)
  select k.* into c from clinic_finance.doctor_contracts k where k.doctor_name like '%مريم%' and k.doctor_name like '%القس%' and k.status = 'active'
     and current_date between k.valid_from and k.valid_to and k.fee_kind = 'percent'
     and exists (select 1 from clinic_reception.services s where s.workspace_id = ws and s.active and clinic_reception.consult_kind(s.name) = 'K'
                  and (s.code = k.service_scope or s.name = k.service_scope or 'قسم:' || btrim(s.department) = btrim(k.service_scope)))
   order by (k.rate = 60) desc, k.created_at desc limit 1;
  if c.id is null then insert into op_live(step, expected, actual, ok) values ('C2 suggested own rate', 'an active percent contract that covers a كشف', 'none — see C0; F1/F2/F3 skipped', false); return; end if;
  update clinic_finance.doctor_contracts set own_patient_rate = c.rate + 10 where id = c.id;
  insert into op_live(step, expected, actual, ok) values ('C2 suggested own_patient_rate (this transaction only)', (c.rate + 10)::text, (c.rate + 10) || ' on ' || c.service_scope || ' (center ' || c.rate || '%)', true);
  select p.id into prov from clinic_reception.providers p where p.workspace_id = ws and p.doctor_key = c.doctor_key and p.active limit 1;
  select s.id, s.price, s.minutes into svc from clinic_reception.services s
   where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false) and jsonb_array_length(coalesce(to_jsonb(s)->'bom', '[]'::jsonb)) = 0
     and (s.code = c.service_scope or s.name = c.service_scope or 'قسم:' || btrim(s.department) = btrim(c.service_scope)) and clinic_reception.consult_kind(s.name) = 'K'
   order by (s.code = c.service_scope) desc, s.price desc limit 1;
  select s.id, s.name into svc2 from clinic_reception.services s
   where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false) and jsonb_array_length(coalesce(to_jsonb(s)->'bom', '[]'::jsonb)) = 0
     and (s.code = c.service_scope or s.name = c.service_scope or 'قسم:' || btrim(s.department) = btrim(c.service_scope)) and coalesce(clinic_reception.consult_kind(s.name), '') <> 'K'
   order by s.price desc limit 1;
  select id into pat from clinic_reception.patients where workspace_id = ws order by created_at desc limit 1;
  dur := make_interval(mins => greatest(coalesce(svc.minutes, 15), 5));   -- the service length (a 60-minute service needs a 60-minute room)
  if prov is null or svc.id is null or pat is null then
    insert into op_live(step, expected, actual, ok) values ('fixture', 'her provider + a كشف of the contract + a patient', 'missing: ' ||
      case when prov is null then 'provider ' else '' end || case when svc.id is null then 'service ' else '' end || case when pat is null then 'patient' else '' end, false); return; end if;
  select t into slot from clinic_reception.availability av
   cross join lateral generate_series(greatest(av.starts_at, date_trunc('hour', now()) + interval '1 hour'), av.ends_at - (2 * dur + interval '25 minutes'), interval '5 minutes') t
   where av.provider_id = prov and av.ends_at > now() + interval '2 hours' and av.starts_at < now() + interval '14 days'
     and not exists (select 1 from clinic_reception.appointments a where a.provider_id = prov and a.status not in ('cancelled', 'no_show')
                      and a.starts_at < t + 2 * dur + interval '25 minutes' and a.ends_at > t - interval '10 minutes')
   order by t limit 1;
  -- no free time in her hours: any time in the next 30 days with nothing of hers from 10 minutes before to 80 minutes after
  -- (room for both fixture bookings: the service length twice + the 5-minute gap guard); used only by the postgres fallback rows below
  if slot is null then
    select t into slot from generate_series(date_trunc('hour', now()) + interval '1 day', date_trunc('hour', now()) + interval '30 days', interval '30 minutes') t
     where extract(hour from t at time zone 'Africa/Cairo') between 10 and 20
       and not exists (select 1 from clinic_reception.appointments a where a.provider_id = prov and a.status not in ('cancelled', 'no_show')
                        and a.starts_at < t + 2 * dur + interval '25 minutes' and a.ends_at > t - interval '10 minutes')
     order by t limit 1;
  end if;
  -- as Mazen: RPCs only
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  err := 'no error';
  begin perform public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', prov, 'service_id', svc.id,
      'starts_at', coalesce(slot, now() + interval '3 days'), 'source', 'own_patient'), gen_random_uuid());
  exception when others then err := sqlerrm; end;
  insert into op_live(step, expected, actual, ok) values ('B1 Mazen books «مريض الدكتور نفسه» with no owner', 'refused: اختار الدكتور صاحب المريض', err, err like 'اختار الدكتور صاحب المريض%');
  err := 'ok';
  begin r := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', prov, 'service_id', svc.id,
      'starts_at', slot, 'source', 'own_patient', 'patient_owner_provider_id', prov, 'payer_kind', 'cash', 'same_day_ok', true), gen_random_uuid()); ap_o := (r->>'id')::uuid;
  exception when others then err := sqlerrm; end;
  begin r := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', prov, 'service_id', svc.id,
      'starts_at', slot + dur + interval '10 minutes', 'source', 'phone', 'payer_kind', 'cash', 'same_day_ok', true), gen_random_uuid()); ap_c := (r->>'id')::uuid;
  exception when others then null; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into op_live(step, expected, actual, ok) values ('B2 Mazen books «مريض الدكتور نفسه» + owner د. مريم', 'ok · owner stored',
    err || ' · owner ' || coalesce((select (patient_owner_provider_id = prov)::text from clinic_reception.appointments where id = ap_o), 'n/a'),
    err = 'ok' and (select patient_owner_provider_id = prov from clinic_reception.appointments where id = ap_o));
  -- a booking gate unrelated to this change (slot / Masa grid): the same rows as postgres so the fee part still runs
  -- the center booking goes after the own-patient one as it really ended (+ 10 minutes > the 5-minute gap guard)
  c_at := coalesce((select ends_at from clinic_reception.appointments where id = ap_o), slot + dur) + interval '10 minutes';
  begin
    if ap_o is null then insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, source, patient_owner_provider_id, created_by)
      values (ws, pat, prov, svc.id, slot, slot + dur, 'booked', 'own_patient', prov, me) returning id into ap_o; end if;
    if ap_c is null then insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, source, created_by)
      values (ws, pat, prov, svc.id, c_at, c_at + dur, 'booked', 'phone', me) returning id into ap_c; end if;
  exception when others then
    insert into op_live(step, expected, actual, ok) values ('fixture bookings (postgres fallback)', 'two rows', 'error: ' || sqlerrm || ' · slot ' || coalesce(slot::text, 'none'), false);
    return;
  end;
  g := clinic_reception.shift_guard_state();
  if coalesce((g->>'locked')::boolean, false) then
    execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $f$ begin return; end $f$';
  end if;
  if svc2.id is null then
    insert into op_live(step, expected, actual, ok) values ('F3 own patient, not a كشف', 'normal rate', 'skipped: her contract (' || c.service_scope || ') has no other service', true); end if;
  for x in select * from (values (ap_c, 'F1 center case (source phone) · كشف', c.rate, svc.id), (ap_o, 'F2 her own patient · كشف', c.rate + 10, svc.id),
                                 (ap_o, 'F3 her own patient · ' || coalesce(svc2.name, '-') || ' (not a كشف)', null::numeric, svc2.id)) t(ap, label, pct, sid) where sid is not null loop
    select id into v from clinic_reception.visits where appointment_id = x.ap;
    if v is null then
      update clinic_reception.appointments set status = 'arrived', arrived_at = now() where id = x.ap;
      insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, opened_by) values (ws, x.ap, pat, me) returning id into v;
    end if;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, snapshot, created_by)
      select ws, v, s.id, prov, 1, s.price, to_jsonb(s), me from clinic_reception.services s where s.id = x.sid returning id into o;
    perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', mazen::text, true);
    err := 'ok';
    begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', o, 'provider_id', prov), gen_random_uuid());
    exception when others then err := sqlerrm; end;
    perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    select z.doctor_fee, round(z.price * z.quantity, 2) - round(z.price * z.quantity * z.discount / 100, 2) into fee, net from clinic_reception.orders z where z.id = o;
    -- F3: the normal rate of the agreement the order really got (no own-patient bump)
    rate := coalesce(x.pct, (select g0.rate from clinic_reception.orders z join clinic_reception.doctor_agreements g0 on g0.id = z.agreement_id where z.id = o));
    exp := round(net * rate / 100, 2);
    insert into op_live(step, expected, actual, ok) values (x.label || ' executed by Mazen', 'net × ' || coalesce(rate::text, '?') || '% = ' || coalesce(exp::text, '?'),
      err || ' · net ' || coalesce(net::text, '?') || ' · fee ' || coalesce(fee::text, 'null'), err = 'ok' and fee = exp and (x.pct is not null or rate <> c.rate + 10));
    v := null;
  end loop;
end $$;
select step, expected, actual, ok from op_live order by n;
rollback;
