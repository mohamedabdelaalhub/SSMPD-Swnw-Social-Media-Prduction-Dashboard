-- «تفاصيل» on every appointment of «تشغيل اليوم» (owner 2026-12-10, main chat: one window with ALL the booking details, before
-- and after collection: where the booking came from, what was paid / collected and how, doctor share % + amount, centre share % +
-- amount). ONE new read-only RPC; nothing existing is changed.
--   public.clinic_reception_booking_details(p_workspace, p_appointment) → jsonb
--   * access: clinic_reception.access(p_workspace, 'view') — exactly who can open the day board today.
--   * booking  : time, status, source (+ evidence, attribution), booked by / at, arrived at, referring doctor, package, discount kind.
--   * patient  : name, file no, phone — the same fields the board already gives every member who can open it.
--   * services : one row per service (the order once the patient arrived, else the booked service): price × qty, discount, due.
--   * money    : ONLY when public.money_scope() <> 'none' (super / GM / financial manager / accountant / reception = the roles the board
--                already gives patient_due / patient_paid via can_view_finance): collected, remaining (clinic_reception.due), and every
--                receipt (method, amount, time, receipt no, by) + package / credit use. Others get money_hidden = true, no amounts.
--   * more     : place (department, branch, today's room), times (booked / arrived / queued / called / started / ended / visit),
--                status history (journey events: type, time, source, by), who ordered / executed / approved the discount, the
--                register + shift of each receipt, notes already on the board card (booking / patient note, cancel reason, close
--                note), follow-ups opened from this booking, package visit, WhatsApp / reminder rows (kind, status, times and an
--                error CODE only — never the text or the number). Journey / room / follow-up / notes tables are read only when present.
--   * money+   : refunds / voids / credit notes (only the ones clinic_reception_snapshot already lists to the caller: manager, 'review'
--                member, creator, finance 'all') and the insurance / company share — money roles only (keys not sent to others).
--                Booking / patient notes need the 'book' capability (same as clinic_reception_patient_extras 'get').
--   * actions  : edit (booked, not arrived, caller has 'book' — the reschedule RPC's own gate) / report (a visit exists and it is
--                not cancelled / no-show — clinic_finance_corrections 'report' gate). The window shows «تعديل» / «طلب إصلاح» from these.
--   * shares   : ONLY when public.money_scope() = 'all' (super / GM / financial manager / accountant — the roles that see doctor_fee
--                today; reception lost it in 20261205220500). Executed service: the stored orders.doctor_fee and its agreement rate,
--                centre = orders.net_revenue − doctor_fee. Not executed yet: estimate from the active reception agreement
--                (clinic_reception.doctor_agreements, same lookup the execution uses), estimated = true. Others: shares_hidden = true.
-- Rollback: supabase/rollbacks/20261210700000_reception_booking_details.rollback.sql
-- Live dry-run (rolled back): tests/reception-booking-details-live-rollback.sql
begin;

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

commit;
