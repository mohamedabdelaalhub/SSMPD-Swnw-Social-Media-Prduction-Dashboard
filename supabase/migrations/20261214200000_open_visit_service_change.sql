-- «غيّر الخدمة / دكتور تاني» on an OPEN visit, one tap, no approval (owner 2026-12-14 via main chat 9: «ما ينفعش تحط لي قيود عليها
-- إطلاقا» — before «إنهاء» the reception changes / adds / removes / replaces a service or sends the patient to another doctor).
-- PR-1 of two: WAITING services only (status 'ordered' — no invoice, no journal, no fee, no stock yet; an advance payment stays the
-- patient's credit and is applied when a service is executed). Executed services before «إنهاء» = PR-2 (option Y, post at finish,
-- with Finance 4). After «إنهاء» nothing changes here: #1440 / #1441 approvals.
-- public.clinic_reception_command is wrapped (previous body → clinic_reception.command_before_open_visit_change) with two actions:
--   order_swap     {order_id, service_id, provider_id?, quantity?, confirm_duplicate?}
--                  = the EXISTING 'order_cancel' (reason «تغيير الخدمة إلى …») + the EXISTING 'order_add' on the same open visit, in
--                    ONE transaction (both or nothing), with every guard they already have (open visit, doctor scope, shift guard,
--                    duplicate-service confirm, price, discount / follow-up / payer triggers). provider_id defaults to the old one.
--   order_provider {order_id, provider_id}
--                  = the waiting service moves to another doctor in place (its price, discount and quote stay); the doctor must
--                    serve the service (clinic_reception.provider_serves_code, the same rule as «+ إضافة خدمة») — else the same
--                    refusal text. Access 'execute' (as order_add / order_cancel), idempotent by token, audited.
-- Both refuse a line with a pending / approved «خصم استثنائي / تنازل الطبيب» (clinic_reception.line_reliefs, #1443, when present);
-- a doctor change re-applies the doctor's permanent waiver terms (clinic_reception.line_relief_term_apply, #1447, when present).
-- Every other action goes to the previous body unchanged. Nothing removed.
-- Rollback: supabase/rollbacks/20261214200000_open_visit_service_change.rollback.sql — Live dry-run: tests/open-visit-service-change-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null then raise exception 'clinic_reception_command غير موجودة'; end if;
  if to_regprocedure('clinic_reception.command_before_open_visit_change(uuid,text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.provider_serves_code(uuid,text,text,date)') is null then raise exception 'provider_serves_code غير موجودة'; end if;
  if to_regprocedure('clinic_reception.scope_refusal(uuid,text,text,text)') is null then raise exception 'scope_refusal غير موجودة'; end if;
end $$;

do $$ begin
  alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_open_visit_change;
  alter function public.command_before_open_visit_change(uuid, text, jsonb, uuid) set schema clinic_reception;
end $$;
revoke all on function clinic_reception.command_before_open_visit_change(uuid, text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- open_visit_service_change wrapper
declare me uuid; o clinic_reception.orders%rowtype; vs clinic_reception.visits%rowtype; s clinic_reception.services%rowtype;
  prev clinic_reception.commands%rowtype; prov uuid; c jsonb; a jsonb; outcome jsonb; hit boolean;
begin
  if p_action is distinct from 'order_swap' and p_action is distinct from 'order_provider' then
    return clinic_reception.command_before_open_visit_change(p_workspace, p_action, p_payload, p_token);
  end if;
  if p_token is null or jsonb_typeof(p_payload) is distinct from 'object' then raise exception 'طلب غير صالح'; end if;
  me := clinic_reception.access(p_workspace, 'execute');
  select * into prev from clinic_reception.commands where workspace_id = p_workspace and actor_id = me and token = p_token;
  if found then
    if prev.action <> p_action or prev.payload is distinct from p_payload then raise exception 'مفتاح إعادة المحاولة مرتبط بطلب آخر'; end if;
    return prev.response;
  end if;
  begin
    select * into o from clinic_reception.orders where workspace_id = p_workspace and id = nullif(p_payload->>'order_id', '')::uuid for update;
  exception when invalid_text_representation then o := null; end;
  if o.id is null then raise exception 'الخدمة مش موجودة على الزيارة'; end if;
  select * into vs from clinic_reception.visits where id = o.visit_id;
  if vs.status is distinct from 'open' then raise exception 'الزيارة خلصت — التعديل بعد «إنهاء» بيعدّي على الموافقات'; end if;
  if o.status <> 'ordered' then raise exception 'الخدمة دي اتنفذت — التغيير هنا للخدمات اللي لسه ما اتنفذتش'; end if;
  -- a «خصم استثنائي / تنازل الطبيب» on this line (#1443, when present) stays tied to the old service / doctor: cancel it first
  if to_regclass('clinic_reception.line_reliefs') is not null then
    execute 'select exists (select 1 from clinic_reception.line_reliefs where order_id = $1 and status in (''pending'', ''approved''))' into hit using o.id;
    if hit then raise exception 'على الخدمة دي خصم استثنائي أو تنازل طبيب — ألغيه الأول وبعدين غيّر'; end if;
  end if;

  if p_action = 'order_provider' then
    begin prov := nullif(p_payload->>'provider_id', '')::uuid; exception when invalid_text_representation then prov := null; end;
    if prov is null then raise exception 'اختار الدكتور'; end if;
    if prov = o.provider_id then raise exception 'ده نفس الدكتور'; end if;
    if not exists (select 1 from clinic_reception.providers p where p.id = prov and p.workspace_id = p_workspace and p.active
                     and clinic_reception.provider_serves_code(p.id, o.snapshot->>'department', o.snapshot->>'code', clinic_reception.today())) then
      raise exception '%', clinic_reception.scope_refusal(prov, o.snapshot->>'department', o.snapshot->>'code', 'الدكتور ده مش بيعمل الخدمة دي');
    end if;
    update clinic_reception.orders set provider_id = prov where id = o.id;
    -- the doctor's permanent waiver terms are evaluated on order insert (#1447, when present): evaluate them for the new doctor too
    if to_regprocedure('clinic_reception.line_relief_term_apply(uuid)') is not null then
      execute 'select clinic_reception.line_relief_term_apply($1)' using o.id;
    end if;
    outcome := jsonb_build_object('id', o.id, 'order_id', o.id, 'from_provider', o.provider_id, 'provider_id', prov);
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'order_provider', o.id, jsonb_build_object('visit_id', o.visit_id, 'from', o.provider_id, 'to', prov, 'service', o.snapshot->>'name'));
  else
    select * into s from clinic_reception.services where workspace_id = p_workspace and id = nullif(p_payload->>'service_id', '')::uuid and active;
    if s.id is null then raise exception 'اختار الخدمة الجديدة'; end if;
    -- the two EXISTING actions, through the full command chain (shift guard, duplicate confirm, doctor scope, insert triggers)
    c := public.clinic_reception_command(p_workspace, 'order_cancel',
           jsonb_build_object('id', o.id, 'reason', 'تغيير الخدمة إلى «' || s.name || '»'), md5(p_token::text || ':swap-cancel')::uuid);
    a := public.clinic_reception_command(p_workspace, 'order_add',
           jsonb_strip_nulls(jsonb_build_object('visit_id', o.visit_id, 'service_id', s.id,
             'provider_id', coalesce(nullif(p_payload->>'provider_id', ''), o.provider_id::text),
             'quantity', coalesce(nullif(p_payload->>'quantity', ''), o.quantity::text),
             'confirm_duplicate', case when (p_payload->>'confirm_duplicate') = 'true' then true end)),
           md5(p_token::text || ':swap-add')::uuid);
    outcome := jsonb_build_object('id', a->>'id', 'order_id', a->>'id', 'cancelled_order_id', o.id, 'service', s.name);
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'order_swap', o.id, jsonb_build_object('visit_id', o.visit_id, 'from_service', o.snapshot->>'name', 'to_service', s.name,
              'new_order_id', a->>'id', 'from_provider', o.provider_id, 'to_provider', coalesce(nullif(p_payload->>'provider_id', ''), o.provider_id::text)));
  end if;
  insert into clinic_reception.commands values (p_workspace, me, p_token, p_action, p_payload, outcome);
  return outcome;
end $$;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
