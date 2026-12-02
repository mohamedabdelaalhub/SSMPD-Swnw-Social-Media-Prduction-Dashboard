-- Live dry-run for 20261202240000_internal_referral_commission.sql («التحويل داخل المركز» 10%). ONE transaction ending in ROLLBACK, run as
-- postgres, AFTER the 20261202220000 body (run that body first in the same transaction if it is not applied yet). No patient names.
--   fixture (postgres reads): doctor B = the doctor of the latest executed order with an agreement that does not deduct materials, his
--   active service without BOM; doctor A = another active centre doctor with a doctor key; a live patient; free time in B's hours.
--   R1 Mazen books B with «تحويل من دكتور» → من جوه المركز A (source doctor_referral)       (postgres fallback row if a slot gate refuses)
--   R2 arrive (visit + order as postgres) → Mazen executes → order_ext: A's key, 10%, commission = (net − platform − materials) × 10%
--   R3 B's doctor fee = (net − platform − commission) × agreement rate (materials not deducted for this agreement)
--   R4 referral_fee posted to A's provider (= commission, once)
--   R5 self-referral: B referred by B → no commission, fee = net × rate
begin;
set local lock_timeout = '5s';
create temp table rc_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on rc_live to authenticated; grant usage on sequence rc_live_n_seq to authenticated;
-- >>> BEGIN migration body <<<
-- «التحويل داخل المركز» = 10% (owner 2026-12-02: «لو دكتور حوّل مريض لتخصص تاني (مخ وأعصاب لعلاج طبيعي، معمل، أشعة، رسم مخ، قلب لرسم
-- قلب) بياخد من الخدمة دي 10%» + on the base: «من الصافي بعد الخامات والمنصة»). Answer to question 2 of
-- docs/ui-references/mockups/referral-own-patient.html.
-- BASE of the automatic commission: net after the patient discount − the platform share − the materials the service actually consumed
-- (the included_cost of the execution), × 10%. It is final only at execution, so the fee line of clinic_reception.service_operation
-- 'execute' is patched in ONE place (exact anchor 'clinic_reception.referral_cut(o.id)' checked once, previous definition saved):
-- clinic_reception.referral_cut_final(o.id, net, included_cost) recomputes the automatic commission on that base, stores it in
-- order_ext.priced, then returns referral_cut(o.id) exactly as before — so the performer's fee and the referral_fee posting (after the
-- order completes) both use the final amount. A hand-typed referral is never recomputed (its own rate × net, as today).
-- The existing referral machinery (20261119010000 + 20261126200000) is reused as is:
--   order_ext.referring_doctor_key + priced.referral_commission → clinic_reception.referral_cut takes it off the performing doctor's fee
--   FIRST, and clinic_reception.referral_try posts it to the referring doctor (referral_fee 5111 → 2120) when the order is executed;
--   self-referral and platform bookings earn nothing (both functions, unchanged).
-- This file only FILLS that row automatically:
--   * clinic_reception.auto_referral(order): when the booking has «الطبيب المحوِّل» من جوه المركز (appointments.referrer_kind 'internal',
--     set by «تحويل من دكتور» or the referrer box) and the order has NO referring doctor yet (reception did not type «الطبيب المُحيل» —
--     a hand-entered one always wins, so nothing is counted twice), it writes referring_doctor_key = that doctor's key and
--     priced.referral_rate 10 / a provisional referral_commission = round(net × 10%, 2) (net after the patient discount), made final at
--     execution on (net − platform − materials) × 10% by referral_cut_final.
--     Skipped: no doctor key, the same doctor as the order's doctor / performer, an order that is not 'ordered', a manual commission.
--     Every fill → clinic_reception.audit 'referral_auto' {order, doctor_key, net, rate, commission}.
--   * public.clinic_reception_command (rename-wrap; previous kept as clinic_reception.command_before_auto_referral): 'execute' /
--     'execute_many' call auto_referral for each order BEFORE the unchanged execute runs, so the fee line and the posting see it.
-- Money that was already executed is not touched. Also independent of 20261202230000's patch of the same fee line (another anchor). Applies after 20261202220000 (it wraps the command as that file leaves it; it is
-- independent of 20261202230000 «مريض الدكتور نفسه» — both are wrappers, either order).
-- Rollback: supabase/rollbacks/20261202240000_internal_referral_commission.rollback.sql
set local lock_timeout = '5s';

do $$ begin
  if not exists (select 1 from clinic_reception.auto_time_saved_defs where name = 'command_source_before_doctor_referral') then
    raise exception 'طبّق 20261202220000 (تحويل من دكتور) الأول'; end if;
  if to_regprocedure('clinic_reception.command_before_auto_referral(uuid,text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (select (length(d) - length(replace(d, 'clinic_reception.referral_cut(o.id)', ''))) / length('clinic_reception.referral_cut(o.id)')
        from (select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d) z) <> 1 then
    raise exception 'سطر أتعاب الطبيب في service_operation مش النسخة المتوقعة (referral_cut مش موجودة مرة واحدة)'; end if;
  insert into clinic_reception.auto_time_saved_defs values
    ('service_operation_before_auto_referral', pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure));
  if to_regclass('clinic_reception.order_ext') is null or to_regprocedure('clinic_reception.referral_try(uuid)') is null
     or to_regprocedure('clinic_reception.referral_cut(uuid)') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'appointments' and column_name = 'referrer_kind') then
    raise exception 'مكونات الإحالة غير موجودة (20261119010000 / 20261123120000 / 20261126200000)'; end if;
end $$;

-- the owner's rate for a referral inside the centre
create function clinic_reception.internal_referral_percent() returns numeric language sql immutable as $$ select 10::numeric $$;
revoke all on function clinic_reception.internal_referral_percent() from public, anon, authenticated;

create function clinic_reception.auto_referral(p_order uuid) returns text
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; a clinic_reception.appointments%rowtype; cur clinic_reception.order_ext%rowtype; has boolean;
  ref text; own text; net numeric; pct numeric := clinic_reception.internal_referral_percent(); com numeric; me uuid;
begin
  select * into o from clinic_reception.orders where id = p_order for update;
  if not found or o.status <> 'ordered' then return 'skip'; end if;
  select ap.* into a from clinic_reception.visits v join clinic_reception.appointments ap on ap.id = v.appointment_id where v.id = o.visit_id;
  if not found or a.referrer_kind is distinct from 'internal' or a.referrer_provider_id is null then return 'none'; end if;
  select * into cur from clinic_reception.order_ext where order_id = o.id for update;
  has := found;
  if has and (nullif(btrim(coalesce(cur.referring_doctor_key, '')), '') is not null
              or coalesce((cur.priced->>'referral_commission')::numeric, 0) > 0) then return 'manual'; end if;
  select nullif(btrim(coalesce(doctor_key, '')), '') into ref from clinic_reception.providers where id = a.referrer_provider_id;
  select nullif(btrim(coalesce(doctor_key, '')), '') into own from clinic_reception.providers where id = o.provider_id;
  if ref is null then return 'no_key'; end if;
  if ref = own or (has and ref = nullif(btrim(coalesce(cur.performing_doctor_key, '')), '')) then return 'self'; end if;
  net := round(o.quantity * o.price * (1 - o.discount / 100.0), 2);
  com := round(greatest(net, 0) * pct / 100, 2);
  if com <= 0 then return 'zero'; end if;
  if has then
    update clinic_reception.order_ext set referring_doctor_key = ref,
      priced = coalesce(priced, '{}'::jsonb) || jsonb_build_object('net', net, 'referral_rate', pct, 'referral_commission', com, 'referral_auto', true)
     where order_id = o.id;
  else
    insert into clinic_reception.order_ext(order_id, kind, mode, billing_party, referring_doctor_key, priced)
      values (o.id, 'service', 'internal', 'center', ref,
              jsonb_build_object('net', net, 'category', 'internal_referral', 'referral_rate', pct, 'referral_commission', com, 'referral_auto', true,
                                 'provider_payable', 0, 'center_receivable', 0));
  end if;
  me := coalesce(public.my_admin_id(), a.created_by);
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (o.workspace_id, me, 'referral_auto', o.id, jsonb_build_object('order', o.id, 'appointment', a.id, 'doctor_key', ref, 'net', net, 'rate', pct, 'commission', com));
  return 'filled';
end $$;
revoke all on function clinic_reception.auto_referral(uuid) from public, anon, authenticated;

-- final automatic commission at execution: (net − platform − materials) × 10%; then the unchanged referral_cut
create function clinic_reception.referral_cut_final(p_order uuid, p_net numeric, p_material numeric) returns numeric
language plpgsql security definer set search_path = pg_catalog, public as $$
declare pct numeric := clinic_reception.internal_referral_percent(); base numeric; com numeric; plat numeric;
begin
  if exists (select 1 from clinic_reception.order_ext e where e.order_id = p_order and coalesce((e.priced->>'referral_auto')::boolean, false)
               and nullif(btrim(coalesce(e.referring_doctor_key, '')), '') is not null) then
    plat := coalesce(clinic_reception.platform_cut(p_order, p_net), 0);
    base := greatest(0, coalesce(p_net, 0) - plat - coalesce(p_material, 0));
    com := round(base * pct / 100, 2);
    update clinic_reception.order_ext set priced = priced || jsonb_build_object('net', p_net, 'platform', plat, 'material', coalesce(p_material, 0),
        'referral_base', base, 'referral_rate', pct, 'referral_commission', com) where order_id = p_order;
  end if;
  return clinic_reception.referral_cut(p_order);
end $$;
revoke all on function clinic_reception.referral_cut_final(uuid, numeric, numeric) from public, anon, authenticated;

do $$ declare d text := (select def from clinic_reception.auto_time_saved_defs where name = 'service_operation_before_auto_referral'); begin
  execute replace(d, 'clinic_reception.referral_cut(o.id)', 'clinic_reception.referral_cut_final(o.id,net,included_cost)');
end $$;

alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_auto_referral;
alter function public.command_before_auto_referral(uuid, text, jsonb, uuid) set schema clinic_reception;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare it jsonb; oid uuid;
begin
  if p_action in ('execute', 'execute_many') and jsonb_typeof(p_payload) = 'object' then
    if p_action = 'execute' then
      begin oid := nullif(p_payload->>'id', '')::uuid; exception when others then oid := null; end;
      if oid is not null and exists (select 1 from clinic_reception.orders where id = oid and workspace_id = p_workspace) then
        perform clinic_reception.auto_referral(oid); end if;
    elsif jsonb_typeof(p_payload->'orders') = 'array' then
      for it in select x from jsonb_array_elements(p_payload->'orders') x loop
        begin oid := nullif(it->>'id', '')::uuid; exception when others then oid := null; end;
        if oid is not null and exists (select 1 from clinic_reception.orders where id = oid and workspace_id = p_workspace) then
          perform clinic_reception.auto_referral(oid); end if;
      end loop;
    end if;
  end if;
  return clinic_reception.command_before_auto_referral(p_workspace, p_action, p_payload, p_token);
end $$;

-- the wrapper gets exactly the privileges of the function it wraps
do $$ declare x record; begin
  execute 'revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public, anon, authenticated';
  for x in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.command_before_auto_referral(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_command(uuid,text,jsonb,uuid) to %s', x.privilege_type,
                   case when x.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(x.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.command_before_auto_referral(uuid,text,jsonb,uuid) from public, anon, authenticated';
end $$;
-- >>> END migration body <<<
do $$ declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; me uuid; ws uuid; b record; a_prov uuid; a_key text; pat uuid; slot timestamptz; dur interval;
  r jsonb; err text; berr text; ap uuid; ap2 uuid; v uuid; o uuid; g jsonb; e record; fee numeric; rate numeric; net numeric; com numeric; posted numeric; x record;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select id into me from public.admins where user_id = mazen;
  select o0.provider_id, o0.service_id, s.minutes, p.doctor_key into b
    from clinic_reception.orders o0 join clinic_reception.doctor_agreements g0 on g0.id = o0.agreement_id and not g0.deduct_material_cost
    join clinic_reception.services s on s.id = o0.service_id and s.active and not coalesce(s.placeholder, false) and jsonb_array_length(coalesce(to_jsonb(s)->'bom', '[]'::jsonb)) = 0
    join clinic_reception.providers p on p.id = o0.provider_id and p.active and nullif(btrim(coalesce(p.doctor_key, '')), '') is not null
   where o0.workspace_id = ws and o0.status = 'completed' order by o0.completed_at desc nulls last limit 1;
  select p.id, p.doctor_key into a_prov, a_key from clinic_reception.providers p where p.workspace_id = ws and p.active
     and nullif(btrim(coalesce(p.doctor_key, '')), '') is not null and p.doctor_key <> coalesce(b.doctor_key, '') order by p.name limit 1;
  select id into pat from clinic_reception.patients where workspace_id = ws order by created_at desc limit 1;
  if b.provider_id is null or a_prov is null or pat is null then
    insert into rc_live(step, expected, actual, ok) values ('fixture', 'doctor B + doctor A + patient', 'missing', false); return; end if;
  dur := make_interval(mins => greatest(coalesce(b.minutes, 15), 5));
  select t into slot from generate_series(date_trunc('hour', now()) + interval '1 day', date_trunc('hour', now()) + interval '30 days', interval '30 minutes') t
   where extract(hour from t at time zone 'Africa/Cairo') between 10 and 20
     and not exists (select 1 from clinic_reception.appointments a where a.provider_id = b.provider_id and a.status not in ('cancelled', 'no_show')
                      and a.starts_at < t + 2 * dur + interval '25 minutes' and a.ends_at > t - interval '10 minutes')
   order by (exists (select 1 from clinic_reception.availability av where av.provider_id = b.provider_id and av.starts_at <= t and av.ends_at >= t + 2 * dur + interval '25 minutes')) desc, t limit 1;
  insert into rc_live(step, expected, actual, ok) values ('fixture', 'B · A · slot', 'B ' || b.doctor_key || ' · A ' || a_key || ' · ' || coalesce(to_char(slot at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), 'none'), slot is not null);
  -- R1 as Mazen (RPC only)
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  berr := 'ok';
  begin r := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', b.provider_id, 'service_id', b.service_id, 'starts_at', slot,
      'source', 'doctor_referral', 'referrer_kind', 'internal', 'referrer_provider_id', a_prov, 'payer_kind', 'cash', 'same_day_ok', true), gen_random_uuid()); ap := (r->>'id')::uuid;
  exception when others then berr := sqlerrm; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  begin
    if ap is null then insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, source, referrer_kind, referrer_provider_id, created_by)
      values (ws, pat, b.provider_id, b.service_id, slot, slot + dur, 'booked', 'doctor_referral', 'internal', a_prov, me) returning id into ap; end if;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, source, referrer_kind, referrer_provider_id, created_by)
      values (ws, pat, b.provider_id, b.service_id, (select ends_at from clinic_reception.appointments where id = ap) + interval '10 minutes',
              (select ends_at from clinic_reception.appointments where id = ap) + interval '10 minutes' + dur, 'booked', 'doctor_referral', 'internal', b.provider_id, me) returning id into ap2;
  exception when others then
    insert into rc_live(step, expected, actual, ok) values ('fixture bookings', 'rows', 'error: ' || sqlerrm, false); return;
  end;
  insert into rc_live(step, expected, actual, ok) values ('R1 Mazen books «تحويل من دكتور» → A', 'ok (or fallback)', berr || ' · referrer ' ||
    coalesce((select referrer_kind || '/' || (referrer_provider_id = a_prov)::text from clinic_reception.appointments where id = ap), '?'), true);
  g := clinic_reception.shift_guard_state();
  if coalesce((g->>'locked')::boolean, false) then
    execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $f$ begin return; end $f$';
  end if;
  for x in select * from (values (ap, 'A → B', true), (ap2, 'R5 self-referral B → B', false)) t(ap, label, expect_com) loop
    update clinic_reception.appointments set status = 'arrived', arrived_at = now() where id = x.ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, opened_by) values (ws, x.ap, pat, me) returning id into v;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, snapshot, created_by)
      select ws, v, s.id, b.provider_id, 1, s.price, to_jsonb(s), me from clinic_reception.services s where s.id = b.service_id returning id into o;
    perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', mazen::text, true);
    execute 'set local role authenticated';
    err := 'ok';
    begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', o, 'provider_id', b.provider_id), gen_random_uuid());
    exception when others then err := sqlerrm; end;
    execute 'reset role';
    perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    select z.doctor_fee, g0.rate, round(z.price * z.quantity, 2) - round(z.price * z.quantity * z.discount / 100, 2) into fee, rate, net
      from clinic_reception.orders z left join clinic_reception.doctor_agreements g0 on g0.id = z.agreement_id where z.id = o;
    select referring_doctor_key k, coalesce((priced->>'referral_commission')::numeric, 0) c, coalesce((priced->>'platform')::numeric, 0) pl,
           coalesce((priced->>'material')::numeric, 0) mt, priced->>'referral_base' bs into e from clinic_reception.order_ext where order_id = o;
    com := coalesce(e.c, 0);
    select coalesce(sum(l.debit), 0) into posted from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
     where j.workspace_id = ws and j.source = 'referral_fee' and j.source_id = o;
    if x.expect_com then
      insert into rc_live(step, expected, actual, ok) values ('R2 executed (' || x.label || ') → order_ext',
        'A · (' || net || ' − platform ' || coalesce(e.pl, 0) || ' − materials ' || coalesce(e.mt, 0) || ') × 10% = ' || round(greatest(0, net - coalesce(e.pl, 0) - coalesce(e.mt, 0)) * 10 / 100, 2),
        err || ' · ' || coalesce(e.k, 'null') || ' · base ' || coalesce(e.bs, 'null') || ' · ' || com,
        err = 'ok' and e.k = a_key and e.bs is not null and com = round(greatest(0, net - coalesce(e.pl, 0) - coalesce(e.mt, 0)) * 10 / 100, 2));
      insert into rc_live(step, expected, actual, ok) values ('R3 B''s fee = (net − platform − commission) × rate', round((net - coalesce(e.pl, 0) - com) * rate / 100, 2)::text,
        coalesce(fee::text, 'null') || ' (net ' || net || ', rate ' || rate || '%)', fee = round((net - coalesce(e.pl, 0) - com) * rate / 100, 2));
      insert into rc_live(step, expected, actual, ok) values ('R4 referral_fee posted for A', com::text, posted::text, posted = com);
    else
      insert into rc_live(step, expected, actual, ok) values (x.label, 'no commission · fee = net × rate = ' || round(net * coalesce(rate, 0) / 100, 2),
        err || ' · commission ' || com || ' · fee ' || coalesce(fee::text, 'null'), err = 'ok' and com = 0 and fee = round(net * rate / 100, 2));
    end if;
  end loop;
end $$;
select step, expected, actual, ok from rc_live order by n;
rollback;
