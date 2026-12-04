-- «زراير الحجوزات» (owner 2026-12-02 «موافق على زراير الحجوزات»; mockup docs/ui-references/mockups/booking-actions.html).
-- Website / WhatsApp bookings (public.customer_bookings, mirror of Masa) get actions in «طلبات الحجز الآلية», and alerts open their item.
-- The actions themselves are the EXISTING ones (public.clinic_reception_auto_booking confirm / no_answer / cancel / reschedule, arrival through
-- clinic_reception_queue 'agent_booking_register'). This file adds ONE read-mostly RPC:
--   public.clinic_reception_booking_actions(workspace, action, payload)
--   'state'        {ids: [customer_booking uuid ≤ 200]}   access 'view' → per booking: the reception appointment it became (id + day),
--                  the last reception action on it (auto_booking_events: what / who / when = «اتعامل معاه»), approval number + who added it.
--   'approval'     {id, approval_no}                      access 'book' → reception types the insurance / entity approval number
--                  (the patient's own path, website_booking_attach_approval, is the agent's, service role only). Only for a live booking
--                  (not cancelled / arrived / completed) whose patient chose insurance / membership / entity; 2–60 chars [A-Za-z0-9 -/.].
--                  Logged in clinic_reception.auto_booking_events ('approval', old → new, who, when) + clinic_reception.audit.
--   'alert_target' {alert_id}                             access 'view' → the appointment a Masa comparison alert is about (its ref is a
--                  dash-less booking_request_id, a fallback booking_request_id, or 'masa:<official id>'), so «افتح الحجز» opens the card.
-- Nothing existing is changed or removed.
-- Rollback: supabase/rollbacks/20261202010000_booking_actions.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.auto_booking_events') is null or to_regclass('clinic_reception.external_bookings') is null
     or to_regclass('clinic_reception.fallback_alerts') is null or to_regprocedure('clinic_reception.access(uuid,text)') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'customer_bookings' and column_name = 'approval_no')
     or not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'customer_bookings' and column_name = 'payment_mode') then
    raise exception 'مكونات الحجوزات الآلية غير موجودة';
  end if;
  if to_regprocedure('public.clinic_reception_booking_actions(uuid,text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function public.clinic_reception_booking_actions(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; p jsonb := coalesce(p_payload, '{}'::jsonb); ids uuid[]; cb public.customer_bookings%rowtype; ap text; al record; r jsonb;
begin
  if jsonb_typeof(p) <> 'object' then raise exception 'بيانات غير صالحة'; end if;
  if p_action = 'state' then
    perform clinic_reception.access(p_workspace, 'view');
    if jsonb_typeof(p->'ids') <> 'array' or jsonb_array_length(p->'ids') > 200 then raise exception 'قايمة الحجوزات غير صالحة'; end if;
    select array_agg(x::uuid) into ids from jsonb_array_elements_text(p->'ids') x where x ~* '^[0-9a-f-]{36}$';
    return jsonb_build_object('rows', coalesce((select jsonb_agg(jsonb_build_object(
        'id', c.id,
        'appointment_id', ap1.id,
        'appointment_day', to_char(ap1.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD'),
        'approval_no', c.approval_no, 'approval_at', c.approval_at,
        'approval_by', (select a.name from clinic_reception.auto_booking_events v join public.admins a on a.id = v.actor_id
                         where v.customer_booking_id = c.id and v.action = 'approval' order by v.created_at desc limit 1),
        'last', (select jsonb_build_object('action', v.action, 'by', a.name, 'at', v.created_at)
                   from clinic_reception.auto_booking_events v left join public.admins a on a.id = v.actor_id
                  where v.customer_booking_id = c.id order by v.created_at desc limit 1)))
      from public.customer_bookings c
      left join lateral (select ap.id, ap.starts_at from clinic_reception.external_bookings e join clinic_reception.appointments ap on ap.id = e.appointment_id
                          where e.external_id = c.booking_request_id::text and e.appointment_id is not null and ap.workspace_id = p_workspace
                          order by e.updated_at desc nulls last limit 1) ap1 on true
      where c.id = any(coalesce(ids, '{}'))), '[]'::jsonb));
  elsif p_action = 'approval' then
    me := clinic_reception.access(p_workspace, 'book');
    ap := btrim(coalesce(p->>'approval_no', ''));
    if ap !~ '^[A-Za-z0-9][A-Za-z0-9 ./-]{1,59}$' then raise exception 'اكتب رقم الموافقة (حروف إنجليزي وأرقام، من 2 لـ 60)'; end if;
    select * into cb from public.customer_bookings where id = nullif(p->>'id', '')::uuid for update;
    if not found then raise exception 'الحجز غير موجود'; end if;
    if coalesce(cb.payment_mode, '') not in ('insurance', 'membership', 'entity') then raise exception 'الحجز ده مش تأمين ولا جهة — مالوش رقم موافقة'; end if;
    if cb.status in ('cancelled', 'arrived', 'completed', 'no_show') then raise exception 'الحجز ده مش مستني موافقة (حالته اتغيّرت)'; end if;
    if cb.approval_no is not distinct from ap then return jsonb_build_object('id', cb.id, 'approval_no', ap, 'unchanged', true); end if;
    update public.customer_bookings set approval_no = ap, approval_at = now(), updated_at = now() where id = cb.id;
    insert into clinic_reception.auto_booking_events(workspace_id, customer_booking_id, action, detail, actor_id)
      values (p_workspace, cb.id, 'approval', jsonb_build_object('old', cb.approval_no, 'new', ap), me);
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'booking_approval', cb.id, jsonb_build_object('old', cb.approval_no, 'new', ap));
    return jsonb_build_object('id', cb.id, 'approval_no', ap, 'approval_at', now());
  elsif p_action = 'alert_target' then
    perform clinic_reception.access(p_workspace, 'view');
    select * into al from clinic_reception.fallback_alerts where id = nullif(p->>'alert_id', '')::uuid and workspace_id = p_workspace;
    if not found then raise exception 'التنبيه غير موجود'; end if;
    select jsonb_build_object('appointment_id', ap.id, 'appointment_day', to_char(ap.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD')) into r
      from clinic_reception.external_bookings e join clinic_reception.appointments ap on ap.id = e.appointment_id
     where ap.workspace_id = p_workspace and e.appointment_id is not null
       and (e.external_id = al.ref or replace(e.external_id, '-', '') = al.ref or (e.source = 'masa' and 'masa:' || e.external_id = al.ref))
     order by e.updated_at desc nulls last limit 1;
    return coalesce(r, '{}'::jsonb);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_booking_actions(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_booking_actions(uuid, text, jsonb) to authenticated;
commit;
