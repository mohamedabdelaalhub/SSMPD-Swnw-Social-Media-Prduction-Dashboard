-- Live dry-run for 20261210700000_reception_booking_details.sql («تفاصيل» الحجز). ONE transaction ending in ROLLBACK, run as postgres.
-- Nothing is kept. The migration body is copied verbatim between the markers.
-- Real accounts: a plain reception account, super_admin, general_manager, financial_manager, accountant, and one active member of the
-- live workspace with NO money role (customer service / nurse …) when one exists. Real data: on the live workspace, the latest
-- appointment that has an EXECUTED order with a payment, and the latest still-booked appointment.
-- Expected:
--   super / GM / FM / accountant: money + shares; executed order → doctor_amount = orders.doctor_fee, center_amount = net_revenue − fee.
--   reception: money (collected / receipts / refunds / insurance), NO share key at all (doctor_amount / doctor_percent / center_* / share_totals).
--   buttons: exec → actions.report true / edit false; book → report false, edit only for a 'book' member (reschedule gate).
--   every account: messages carry kind / status / times / error_code only (no body / last_error / phone).
--   no-money member: neither money nor share keys; patient name still there (same as the board).
--   an account that is not a member of the workspace: refused (42501). Every call: no other error.
begin;
create temp table bd_res(n serial, step text, who text, expected text, actual text, ok boolean);
create temp table bd_people(label text, admin_id uuid, user_id uuid, scope text);
-- >>> body >>>
do $$ begin
  if to_regprocedure('public.clinic_reception_booking_details(uuid,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق فصل الأرقام المالية (20261201140000) أولًا'; end if;
  if to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('clinic_reception.due(uuid)') is null then raise exception 'دوال الاستقبال الأساسية مش موجودة'; end if;
end $$;

create function public.clinic_reception_booking_details(p_workspace uuid, p_appointment uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare
  me uuid; ap clinic_reception.appointments%rowtype; scope text; v_money boolean; v_shares boolean;
  v_visit clinic_reception.visits%rowtype; v_services jsonb; day date; pv clinic_reception.providers%rowtype;
  v_times jsonb := '{}'; v_history jsonb := '[]'; v_room text; v_messages jsonb := '[]'; v_follow jsonb := '[]'; v_notes jsonb := '{}';
  v_refunds jsonb := '[]'; v_insurance jsonb := '[]'; v_inv uuid[]; can_book boolean := false; can_requests boolean := false;
begin
  me := clinic_reception.access(p_workspace, 'view');
  select * into ap from clinic_reception.appointments where id = p_appointment and workspace_id = p_workspace;
  if not found then raise exception 'الحجز مش موجود' using errcode = 'P0002'; end if;
  scope := public.money_scope(); v_money := scope <> 'none'; v_shares := scope = 'all';
  -- same gates the existing readers use: booking / patient notes need 'book' (clinic_reception_patient_extras 'get'); requests are
  -- listed to the manager, a 'review' member, their creator (clinic_reception_snapshot) and the finance side ('all')
  begin perform clinic_reception.access(p_workspace, 'book'); can_book := true; exception when others then can_book := false; end;
  can_requests := v_shares or exists (select 1 from clinic_reception.members m where m.workspace_id = p_workspace and m.admin_id = me and ('review' = any(m.capabilities) or 'manage' = any(m.capabilities)))
    or exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace and w.owner_id = me);
  day := (ap.starts_at at time zone 'Africa/Cairo')::date;
  select * into v_visit from clinic_reception.visits where appointment_id = ap.id;

  if v_visit.id is not null then
    select coalesce(jsonb_agg(x.j order by x.t_at), '[]') into v_services from (
      select o.created_at t_at, (jsonb_build_object(
        'name', coalesce(o.snapshot->>'name', s.name, 'خدمة'), 'provider', po.name, 'status', o.status, 'quantity', o.quantity,
        'gross', round(o.price * o.quantity, 2), 'discount_percent', o.discount,
        'discount', round(o.price * o.quantity * o.discount / 100, 2),
        'due', coalesce(i.amount, round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2)),
        'ordered_at', o.created_at, 'completed_at', o.completed_at,
        'ordered_by', (select coalesce(nullif(trim(to_jsonb(d)->>'name'), ''), 'موظف') from public.admins d where d.id = o.created_by),
        'executed_by', (select coalesce(nullif(trim(to_jsonb(d)->>'name'), ''), 'موظف') from public.admins d where d.id = o.executed_by),
        'discount_approved_by', (select coalesce(nullif(trim(to_jsonb(d)->>'name'), ''), 'موظف') from clinic_reception.discount_requests q join public.admins d on d.id = q.reviewed_by
                                 where q.order_id = o.id and q.status = 'approved' order by q.percent desc limit 1))
      || case when v_money and i.id is not null then jsonb_build_object(
        'collected', coalesce((select sum(a.amount) from clinic_reception.allocations a where a.invoice_id = i.id), 0),
        'remaining', clinic_reception.due(i.id),
        'payer_amount', i.payer_amount,
        'receipts', coalesce((select jsonb_agg(jsonb_build_object('source', a.source, 'method', p.method, 'amount', a.amount, 'at', a.created_at,
                       'receipt_no', p.receipt_no,
                       'register', (select g.name from clinic_reception.shifts sh join clinic_reception.registers g on g.id = sh.register_id where sh.id = p.shift_id),
                       'shift_opened_at', (select sh.opened_at from clinic_reception.shifts sh where sh.id = p.shift_id),
                       'by', (select coalesce(nullif(trim(to_jsonb(d)->>'name'), ''), 'موظف') from public.admins d where d.id = p.created_by))
                       order by a.created_at)
                     from clinic_reception.allocations a left join clinic_reception.payments p on p.id = a.payment_id where a.invoice_id = i.id), '[]'))
        when v_money then jsonb_build_object('collected', 0, 'remaining', null, 'receipts', '[]'::jsonb) else '{}'::jsonb end
      || case when not v_shares or o.status = 'cancelled' then '{}'::jsonb
        when o.status = 'completed' then jsonb_build_object('estimated', false,
          'doctor_percent', (select g.rate from clinic_reception.doctor_agreements g where g.id = o.agreement_id),
          'doctor_amount', o.doctor_fee, 'center_amount', o.net_revenue - o.doctor_fee,
          'center_percent', case when (select g.rate from clinic_reception.doctor_agreements g where g.id = o.agreement_id) is null then null
                                 else 100 - (select g.rate from clinic_reception.doctor_agreements g where g.id = o.agreement_id) end)
        else (select case when g.id is null then jsonb_build_object('estimated', true, 'no_agreement', true)
                else jsonb_build_object('estimated', true, 'doctor_percent', g.rate, 'center_percent', 100 - g.rate,
                  'doctor_amount', round((round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2)) * g.rate / 100, 2),
                  'center_amount', (round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2))
                                   - round((round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2)) * g.rate / 100, 2)) end
              from (select 1) one left join lateral (select g.* from clinic_reception.doctor_agreements g
                     where g.workspace_id = p_workspace and g.provider_id = o.provider_id and g.service_code = o.snapshot->>'code'
                       and g.status = 'active' and day between g.valid_from and g.valid_to order by g.valid_from desc limit 1) g on true) end
      ) j
        from clinic_reception.orders o
        join clinic_reception.providers po on po.id = o.provider_id
        left join clinic_reception.services s on s.id = o.service_id
        left join clinic_reception.invoices i on i.order_id = o.id
       where o.visit_id = v_visit.id) x;
  end if;

  if v_services is null or v_services = '[]'::jsonb then
    -- not arrived yet (or no service added): the booked service, nothing collected
    select jsonb_build_array(jsonb_build_object('name', s.name, 'provider', pr.name, 'status', 'booked', 'quantity', 1,
             'gross', s.price, 'discount_percent', 0, 'discount', 0, 'due', s.price)
      || case when v_money then jsonb_build_object('collected', 0, 'remaining', null, 'receipts', '[]'::jsonb) else '{}'::jsonb end
      || case when not v_shares then '{}'::jsonb
         else (select case when g.id is null then jsonb_build_object('estimated', true, 'no_agreement', true)
                 else jsonb_build_object('estimated', true, 'doctor_percent', g.rate, 'center_percent', 100 - g.rate,
                   'doctor_amount', round(s.price * g.rate / 100, 2), 'center_amount', s.price - round(s.price * g.rate / 100, 2)) end
               from (select 1) one left join lateral (select g.* from clinic_reception.doctor_agreements g
                      where g.workspace_id = p_workspace and g.provider_id = ap.provider_id and g.service_code = s.code
                        and g.status = 'active' and day between g.valid_from and g.valid_to order by g.valid_from desc limit 1) g on true) end)
      into v_services
      from clinic_reception.services s join clinic_reception.providers pr on pr.id = ap.provider_id where s.id = ap.service_id;
  end if;
  v_services := coalesce(v_services, '[]');
  select * into pv from clinic_reception.providers where id = ap.provider_id;

  -- ---- times + queue (journey tables: guarded, they live outside the base reception migrations) ----
  v_times := jsonb_build_object('booked_at', ap.created_at, 'arrived_at', ap.arrived_at, 'visit_opened_at', v_visit.opened_at, 'visit_closed_at', v_visit.closed_at);
  if to_regclass('clinic_reception.queue_entries') is not null then
    execute $q$select coalesce((select jsonb_build_object('queued_at', q.queued_at, 'called_at', q.called_at, 'started_at', q.service_started_at, 'ended_at', q.service_ended_at,
               'queue_status', q.status, 'priority', q.priority, 'priority_reason', q.priority_reason, 'checkin_method', to_jsonb(q)->>'checkin_method')
               from clinic_reception.queue_entries q where q.appointment_id = $1 limit 1), '{}')$q$ into v_notes using ap.id;
    v_times := v_times || v_notes; v_notes := '{}';
  end if;
  if to_regclass('clinic_reception.journey_events') is not null then
    execute $q$select coalesce(jsonb_agg(jsonb_build_object('type', e.event_type, 'at', e.event_at, 'source', e.source,
               'by', (select coalesce(nullif(trim(to_jsonb(d)->>'name'), ''), 'موظف') from public.admins d where d.id = e.actor_id),
               'mistaken', coalesce((e.metadata->>'mistaken')::boolean, false)) order by e.event_at), '[]')
               from (select * from clinic_reception.journey_events where appointment_id = $1 order by event_at limit 100) e$q$ into v_history using ap.id;
  end if;
  if to_regclass('clinic_reception.room_assignments') is not null and to_regclass('clinic_reception.rooms') is not null then
    execute $q$select r.label from clinic_reception.room_assignments a join clinic_reception.rooms r on r.id = a.room_id
               where a.provider_id = $1 and a.service_date = $2 order by a.ended_at is null desc limit 1$q$ into v_room using ap.provider_id, day;
  end if;
  -- ---- messages: kind / status / times / error CODE only (never the text or the number) ----
  select coalesce(jsonb_agg(jsonb_build_object('kind', o.kind, 'status', o.status, 'created_at', o.created_at,
           'approved_at', to_jsonb(o)->'approved_at', 'sent_at', to_jsonb(o)->'sent_at', 'delivered_at', to_jsonb(o)->'delivered_at',
           'error_code', nullif(substring(coalesce(to_jsonb(o)->>'last_error', '') from '([A-Za-z_]*[0-9]{2,}|[A-Z_]{4,})'), '')) order by o.created_at), '[]')
    into v_messages from clinic_reception.outbox o where o.appointment_id = ap.id;
  -- ---- follow-ups opened from this booking ----
  if to_regclass('clinic_reception.follow_ups') is not null then
    execute $q$select coalesce(jsonb_agg(jsonb_build_object('due_date', f.due_date, 'status', f.status, 'note', f.note, 'attempts', f.attempts,
               'service', (select s.name from clinic_reception.services s where s.id = f.service_id)) order by f.due_date), '[]')
               from clinic_reception.follow_ups f where f.source_appointment_id = $1$q$ into v_follow using ap.id;
  end if;
  -- ---- notes shown on the board card today ----
  v_notes := jsonb_build_object('cancel_reason', ap.cancel_reason, 'visit_close_note', to_jsonb(v_visit)->>'close_note');
  if can_book and to_regclass('clinic_reception.appointment_extras') is not null then
    execute $q$select jsonb_build_object('booking_note', (select x.note from clinic_reception.appointment_extras x where x.appointment_id = $1),
               'home_visit', coalesce((select x.home from clinic_reception.appointment_extras x where x.appointment_id = $1), false),
               'patient_note', (select pp.note from clinic_reception.patient_profile pp where pp.patient_id = $2))$q$ into v_refunds using ap.id, ap.patient_id;
    v_notes := v_notes || coalesce(v_refunds, '{}'); v_refunds := '[]';
  end if;
  -- ---- money roles: refunds / voids / credit notes and insurance / company share ----
  if v_money and v_visit.id is not null then
    select array_agg(i.id) into v_inv from clinic_reception.invoices i where i.visit_id = v_visit.id;
    select coalesce(jsonb_agg(jsonb_build_object('kind', q.kind, 'status', q.status, 'amount', q.amount, 'reason', q.reason, 'at', q.created_at,
             'by', (select coalesce(nullif(trim(to_jsonb(d)->>'name'), ''), 'موظف') from public.admins d where d.id = q.created_by),
             'reviewed_by', (select coalesce(nullif(trim(to_jsonb(d)->>'name'), ''), 'موظف') from public.admins d where d.id = q.reviewed_by)) order by q.created_at), '[]')
      into v_refunds from clinic_reception.requests q
     where q.workspace_id = p_workspace and q.kind in ('refund', 'credit_note', 'service_void') and (can_requests or q.created_by = me)
       and (q.subject_id = any(coalesce(v_inv, '{}')) or q.subject_id = v_visit.id or q.subject_id = ap.id
            or q.payload->>'invoice_id' = any(select x::text from unnest(coalesce(v_inv, '{}')) x) or q.payload->>'visit_id' = v_visit.id::text);
    select coalesce(jsonb_agg(jsonb_build_object('service', i.description, 'payer_amount', i.payer_amount, 'credit_amount', i.credit_amount,
             'claim_amount', c.amount, 'claim_paid', c.paid, 'claim_status', c.status, 'entity', e.name) order by i.created_at), '[]')
      into v_insurance from clinic_reception.invoices i left join clinic_reception.claims c on c.invoice_id = i.id left join clinic_reception.entities e on e.id = c.entity_id
     where i.visit_id = v_visit.id and (i.payer_amount > 0 or c.id is not null or i.credit_amount > 0);
  end if;

  return jsonb_build_object(
    'appointment_id', ap.id, 'visit_no', v_visit.visit_no, 'money_hidden', not v_money, 'shares_hidden', not v_shares,
    -- owner 2026-12-10: the window's two buttons, only when the server would accept them for this caller:
    --   edit   → «تغيير يوم وموعد الحجز» = public.clinic_reception_journey_reschedule (needs 'book'), booked and not arrived yet
    --   report → «في غلطة — بلّغ الحسابات» = public.clinic_finance_corrections('report') (needs 'view' + a visit, not cancelled / no-show)
    'actions', jsonb_build_object('edit', can_book and v_visit.id is null and ap.status = 'booked',
                                  'report', v_visit.id is not null and ap.status not in ('cancelled', 'no_show')),
    'booking', jsonb_build_object(
      'starts_at', ap.starts_at, 'status', ap.status, 'arrived_at', ap.arrived_at, 'cancel_reason', ap.cancel_reason,
      'source', ap.source, 'source_evidence', ap.source_evidence, 'attribution', ap.attribution,
      'booked_at', ap.created_at,
      'booked_by', (select coalesce(nullif(trim(to_jsonb(d)->>'name'), ''), 'موظف') from public.admins d where d.id = ap.created_by),
      'provider', (select pr.name from clinic_reception.providers pr where pr.id = ap.provider_id),
      'package', ap.package_id is not null,
      'discount_kind', to_jsonb(ap)->>'discount_kind',
      'referrer', case when to_jsonb(ap)->>'referrer_kind' is null then null else jsonb_build_object(
        'kind', to_jsonb(ap)->>'referrer_kind',
        'name', coalesce((select pr.name from clinic_reception.providers pr where pr.id = nullif(to_jsonb(ap)->>'referrer_provider_id', '')::uuid), to_jsonb(ap)->>'referrer_name'),
        'specialty', to_jsonb(ap)->>'referrer_specialty', 'clinic', to_jsonb(ap)->>'referrer_clinic') end),
    'patient', (select jsonb_build_object('name', p.name, 'file_no', p.file_no, 'phone', p.phone) from clinic_reception.patients p where p.id = ap.patient_id),
    'services', v_services,
    'place', jsonb_build_object('department', pv.department, 'branch', pv.branch, 'room', v_room),
    'times', v_times, 'history', v_history, 'messages', v_messages, 'follow_ups', v_follow, 'notes', v_notes,
    'linked', jsonb_build_object('package', ap.package_id is not null, 'package_visit_no', to_jsonb(ap)->'package_visit_no',
      'services_on_visit', jsonb_array_length(v_services)))
  || case when v_money then jsonb_build_object('refunds', v_refunds, 'insurance', v_insurance,
       'totals', jsonb_build_object(
         'due', (select coalesce(sum((x->>'due')::numeric), 0) from jsonb_array_elements(v_services) x where x->>'status' <> 'cancelled'),
         'collected', (select coalesce(sum((x->>'collected')::numeric), 0) from jsonb_array_elements(v_services) x),
         'remaining', (select coalesce(sum((x->>'remaining')::numeric), 0) from jsonb_array_elements(v_services) x where x->>'remaining' is not null)))
     else '{}'::jsonb end
  || case when v_shares then jsonb_build_object(
       'share_totals', jsonb_build_object(
         'doctor_amount', (select coalesce(sum((x->>'doctor_amount')::numeric), 0) from jsonb_array_elements(v_services) x),
         'center_amount', (select coalesce(sum((x->>'center_amount')::numeric), 0) from jsonb_array_elements(v_services) x),
         'estimated', exists (select 1 from jsonb_array_elements(v_services) x where (x->>'estimated')::boolean)))
     else '{}'::jsonb end;
end $$;
revoke all on function public.clinic_reception_booking_details(uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_booking_details(uuid, uuid) to authenticated;
comment on function public.clinic_reception_booking_details(uuid, uuid) is '«تفاصيل» الحجز في تشغيل اليوم (2026-12-10): قراءة فقط؛ الفلوس لـ money_scope<>none، نصيب الطبيب/المركز لـ money_scope=all';
-- <<< body <<<
do $p$
declare fin text[] := array['super_admin','general_manager','financial_manager','accountant']; r record; ws uuid; a_exec uuid; a_book uuid;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select a.id into a_exec from clinic_reception.appointments a join clinic_reception.visits v on v.appointment_id = a.id
    join clinic_reception.orders o on o.visit_id = v.id and o.status = 'completed' join clinic_reception.invoices i on i.order_id = o.id
   where a.workspace_id = ws and exists (select 1 from clinic_reception.allocations al where al.invoice_id = i.id) order by a.starts_at desc limit 1;
  select a.id into a_book from clinic_reception.appointments a where a.workspace_id = ws and a.status = 'booked'
     and not exists (select 1 from clinic_reception.visits v where v.appointment_id = a.id) order by a.starts_at desc limit 1;
  insert into bd_people select 'reception', a.id, a.user_id, 'reception' from public.admins a
   where a.active and a.user_id is not null and (a.role = 'reception' or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = 'reception'))
     and a.role <> all(fin) and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin))
     and exists (select 1 from clinic_reception.members m where m.workspace_id = ws and m.admin_id = a.id) limit 1;
  for r in select unnest(fin) role loop
    insert into bd_people select r.role, a.id, a.user_id, 'all' from public.admins a
     where a.active and a.user_id is not null and (a.role = r.role or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = r.role))
     order by (a.role = r.role) desc, a.created_at limit 1;
  end loop;
  insert into bd_people select 'no money role (' || a.role || ')', a.id, a.user_id, 'none' from public.admins a join clinic_reception.members m on m.workspace_id = ws and m.admin_id = a.id
   where a.active and a.user_id is not null and a.role not in ('reception','super_admin','general_manager','financial_manager','accountant')
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('reception','super_admin','general_manager','financial_manager','accountant'))
     and ('view' = any(m.capabilities) or 'manage' = any(m.capabilities)) limit 1;
  perform set_config('bd.ws', coalesce(ws::text,''), true); perform set_config('bd.exec', coalesce(a_exec::text,''), true); perform set_config('bd.book', coalesce(a_book::text,''), true);
  insert into bd_res(step, who, expected, actual, ok) values ('fixture', coalesce(ws::text,'no ws'), 'live workspace + an executed+paid appointment + a booked one',
    coalesce(a_exec::text,'no executed') || ' / ' || coalesce(a_book::text,'no booked') || ' / people: ' || (select string_agg(label, ', ') from bd_people), ws is not null and a_exec is not null);
end $p$;

do $p$
declare p record; ap uuid; v jsonb; st text; ws uuid := nullif(current_setting('bd.ws', true),'')::uuid; k text; s_svc jsonb; xo record;
  share_keys text[] := array['doctor_amount','doctor_percent','center_amount','center_percent','share_totals'];
  money_keys text[] := array['collected','remaining','receipts','totals','refunds','insurance'];
  has_share boolean; has_money boolean;
begin
  for p in select * from bd_people loop
    foreach k in array array['exec','book'] loop
      ap := nullif(current_setting('bd.' || k, true),'')::uuid; if ap is null then continue; end if;
      st := 'ok'; v := null;
      begin
        perform set_config('request.jwt.claim.sub', p.user_id::text, true);
        perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        v := public.clinic_reception_booking_details(ws, ap);
        execute 'reset role';
      exception when others then st := 'error ' || sqlstate || ' ' || left(sqlerrm, 80); end;
      execute 'reset role';
      has_share := v is not null and exists (select 1 from jsonb_path_query(v, 'strict $.**') x, jsonb_object_keys(case when jsonb_typeof(x) = 'object' then x else '{}' end) kk where kk = any(share_keys));
      has_money := v is not null and exists (select 1 from jsonb_path_query(v, 'strict $.**') x, jsonb_object_keys(case when jsonb_typeof(x) = 'object' then x else '{}' end) kk where kk = any(money_keys));
      insert into bd_res(step, who, expected, actual, ok) values (k, p.label,
        case p.scope when 'all' then 'ok, money + shares' when 'reception' then 'ok, money, NO shares' else 'ok, no money, no shares' end,
        st || ' | money ' || has_money || ' | shares ' || has_share || ' | services ' || coalesce(jsonb_array_length(v->'services'),0),
        st = 'ok' and has_money = (p.scope <> 'none') and has_share = (p.scope = 'all') and v->'patient'->>'name' is not null);
      -- may this account 'book' (clinic_reception.access: a member with book / manage, or the owner who is super / GM)?
      select exists (select 1 from public.admins ad join clinic_reception.members m on m.admin_id = ad.id and m.workspace_id = ws
                      where ad.user_id = p.user_id and ('book' = any(m.capabilities) or 'manage' = any(m.capabilities)))
          or exists (select 1 from public.admins ad join clinic_reception.workspaces w2 on w2.owner_id = ad.id and w2.id = ws
                      where ad.user_id = p.user_id and (ad.role in ('super_admin','general_manager')
                        or exists (select 1 from public.admin_extra_roles x where x.admin_id = ad.id and x.role in ('super_admin','general_manager'))))
        into has_share;   -- reused as «can book» for the next row only
      insert into bd_res(step, who, expected, actual, ok) values (k || ' buttons', p.label,
        case k when 'exec' then 'report true, edit false' else 'report false, edit ' || has_share end,
        coalesce((v->'actions')::text, 'none'),
        st = 'ok' and case k when 'exec' then coalesce((v->'actions'->>'report')::boolean, false) and not coalesce((v->'actions'->>'edit')::boolean, true)
                             else not coalesce((v->'actions'->>'report')::boolean, true) and (v->'actions'->>'edit')::boolean = has_share end);
      insert into bd_res(step, who, expected, actual, ok) values (k || ' messages', p.label, 'no message text / number (body, last_error, phone keys) in messages',
        coalesce((select string_agg(distinct kk, ', ') from jsonb_array_elements(coalesce(v->'messages','[]')) m, jsonb_object_keys(m) kk where kk in ('body','last_error','phone','to')), 'none'),
        not exists (select 1 from jsonb_array_elements(coalesce(v->'messages','[]')) m, jsonb_object_keys(m) kk where kk in ('body','last_error','phone','to')));
      if st = 'ok' and k = 'exec' and p.scope = 'all' then
        for xo in select od.doctor_fee, od.net_revenue, coalesce(od.snapshot->>'name','خدمة') nm from clinic_reception.orders od join clinic_reception.visits vv on vv.id = od.visit_id
                  where vv.appointment_id = ap and od.status = 'completed' loop
          select x into s_svc from jsonb_array_elements(v->'services') x where x->>'name' = xo.nm and x->>'status' = 'completed' limit 1;
          insert into bd_res(step, who, expected, actual, ok) values ('stored share', p.label, 'doctor ' || xo.doctor_fee || ' / centre ' || (xo.net_revenue - xo.doctor_fee),
            'doctor ' || coalesce(s_svc->>'doctor_amount','—') || ' / centre ' || coalesce(s_svc->>'center_amount','—') || ' / ' || coalesce(s_svc->>'doctor_percent','—') || '%',
            (s_svc->>'doctor_amount')::numeric = xo.doctor_fee and (s_svc->>'center_amount')::numeric = xo.net_revenue - xo.doctor_fee);
        end loop;
      end if;
    end loop;
  end loop;
end $p$;
insert into bd_res(step, who, expected, actual, ok)
select 'VERDICT', count(*) || ' checks', 'all ok', count(*) filter (where not coalesce(ok, false)) || ' failed', bool_and(coalesce(ok, false)) from bd_res;
select n, step, who, expected, actual, ok from bd_res order by coalesce(ok, false), n;
rollback;
