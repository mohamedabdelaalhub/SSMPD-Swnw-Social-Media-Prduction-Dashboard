-- «التحويل داخل المركز» = 10% (owner 2026-12-02: «لو دكتور حوّل مريض لتخصص تاني (مخ وأعصاب لعلاج طبيعي، معمل، أشعة، رسم مخ، قلب لرسم
-- قلب) بياخد من الخدمة دي 10%» + on the base: «من الصافي بعد الخامات والمنصة»). Answer to question 2 of
-- docs/ui-references/mockups/referral-own-patient.html.
-- BASE of the automatic commission: net after the patient discount − the platform share − the materials the service actually consumed
-- (the included_cost of the execution), × 10%. It is final only at execution, so the fee line of clinic_reception.service_operation
-- 'execute' is patched in ONE place (exact anchor 'clinic_reception.referral_cut(o.id)' checked once, previous definition saved):
-- clinic_reception.referral_cut_final(o.id, net, included_cost) recomputes the automatic commission on that base, stores it in
-- order_ext.priced, then returns referral_cut(o.id) exactly as before — so the performer's fee and the referral_fee posting (after the
-- order completes) both use the final amount. A hand-typed referral is never recomputed (its own rate × net, as today).
-- PLATFORMS (owner 2026-12-02: «مريض جاي من منصة كشف عند طبيب: المنصة تاخد نسبتها … الدكتور ده حوّل المريض داخلياً … المنصة ماتاخدش
-- في التحويل الداخلي، دورها وقف عند الكشف الأولاني. الكشف التاني اللي الدكتور حوّله، الدكتور المحوِّل ياخد منه 10%»):
--   * the platform share stays on the platform's own كشف only (platform_cut: the appointment's BOOKED service with a platform source —
--     unchanged); a referred service (a new «تحويل من دكتور» booking, or another service) never has a platform share, so its base is
--     net − materials. auto_referral never fills the platform's own كشف (the order platform_cut takes a share of).
--   * the AUTOMATIC internal referral is now paid even when the visit's original booking came from a platform: the «platform visit →
--     no referral» exception in clinic_reception.referral_cut (deduction) and clinic_reception.referral_try (posting) is skipped for an
--     order whose order_ext.priced.referral_auto is true (both patched in ONE place, exact anchor checked once, definitions saved).
--     A hand-typed referral on a platform visit keeps today's rule (nothing).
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
begin;
set local lock_timeout = '5s';

do $$ begin
  if not exists (select 1 from clinic_reception.auto_time_saved_defs where name = 'command_source_before_doctor_referral') then
    raise exception 'طبّق 20261202220000 (تحويل من دكتور) الأول'; end if;
  if to_regprocedure('clinic_reception.command_before_auto_referral(uuid,text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (select (length(d) - length(replace(d, 'clinic_reception.referral_cut(o.id)', ''))) / length('clinic_reception.referral_cut(o.id)')
        from (select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d) z) <> 1 then
    raise exception 'سطر أتعاب الطبيب في service_operation مش النسخة المتوقعة (referral_cut مش موجودة مرة واحدة)'; end if;
  if (select (length(d) - length(replace(d, 'where v.id = o.visit_id) then return 0; end if;', ''))) / length('where v.id = o.visit_id) then return 0; end if;')
        from (select pg_get_functiondef('clinic_reception.referral_cut(uuid)'::regprocedure) d) z) <> 1
     or (select (length(d) - length(replace(d, $q$where v.id = o.visit_id) then return 'platform'; end if;$q$, ''))) / length($q$where v.id = o.visit_id) then return 'platform'; end if;$q$)
        from (select pg_get_functiondef('clinic_reception.referral_try(uuid)'::regprocedure) d) z) <> 1 then
    raise exception 'استثناء المنصة في referral_cut / referral_try مش النسخة المتوقعة'; end if;
  insert into clinic_reception.auto_time_saved_defs values
    ('service_operation_before_auto_referral', pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure)),
    ('referral_cut_before_auto_referral', pg_get_functiondef('clinic_reception.referral_cut(uuid)'::regprocedure)),
    ('referral_try_before_auto_referral', pg_get_functiondef('clinic_reception.referral_try(uuid)'::regprocedure));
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
  -- the platform's own كشف: the platform takes its share, no internal referral on it
  if coalesce(clinic_reception.platform_cut(o.id, net), 0) > 0 then return 'platform'; end if;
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

-- true for an order whose referral was filled automatically from «تحويل من دكتور» → من جوه المركز
create function clinic_reception.referral_is_auto(p_order uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select (e.priced->>'referral_auto')::boolean from clinic_reception.order_ext e where e.order_id = p_order), false) $$;
revoke all on function clinic_reception.referral_is_auto(uuid) from public, anon, authenticated;

do $$ declare d text := (select def from clinic_reception.auto_time_saved_defs where name = 'service_operation_before_auto_referral'); begin
  execute replace(d, 'clinic_reception.referral_cut(o.id)', 'clinic_reception.referral_cut_final(o.id,net,included_cost)');
  execute replace((select def from clinic_reception.auto_time_saved_defs where name = 'referral_cut_before_auto_referral'),
    'where v.id = o.visit_id) then return 0; end if;', 'where v.id = o.visit_id) and not clinic_reception.referral_is_auto(o.id) then return 0; end if;');
  execute replace((select def from clinic_reception.auto_time_saved_defs where name = 'referral_try_before_auto_referral'),
    $q$where v.id = o.visit_id) then return 'platform'; end if;$q$, $q$where v.id = o.visit_id) and not clinic_reception.referral_is_auto(o.id) then return 'platform'; end if;$q$);
end $$;
revoke all on function clinic_reception.referral_cut(uuid) from public, anon, authenticated;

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
commit;
