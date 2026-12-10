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
  v_visit clinic_reception.visits%rowtype; v_services jsonb; day date;
begin
  me := clinic_reception.access(p_workspace, 'view');
  select * into ap from clinic_reception.appointments where id = p_appointment and workspace_id = p_workspace;
  if not found then raise exception 'الحجز مش موجود' using errcode = 'P0002'; end if;
  scope := public.money_scope(); v_money := scope <> 'none'; v_shares := scope = 'all';
  day := (ap.starts_at at time zone 'Africa/Cairo')::date;
  select * into v_visit from clinic_reception.visits where appointment_id = ap.id;

  if v_visit.id is not null then
    select coalesce(jsonb_agg(x.j order by x.t_at), '[]') into v_services from (
      select o.created_at t_at, (jsonb_build_object(
        'name', coalesce(o.snapshot->>'name', s.name, 'خدمة'), 'provider', po.name, 'status', o.status, 'quantity', o.quantity,
        'gross', round(o.price * o.quantity, 2), 'discount_percent', o.discount,
        'discount', round(o.price * o.quantity * o.discount / 100, 2),
        'due', coalesce(i.amount, round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2)))
      || case when v_money and i.id is not null then jsonb_build_object(
        'collected', coalesce((select sum(a.amount) from clinic_reception.allocations a where a.invoice_id = i.id), 0),
        'remaining', clinic_reception.due(i.id),
        'payer_amount', i.payer_amount,
        'receipts', coalesce((select jsonb_agg(jsonb_build_object('source', a.source, 'method', p.method, 'amount', a.amount, 'at', a.created_at,
                       'receipt_no', p.receipt_no,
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

  return jsonb_build_object(
    'appointment_id', ap.id, 'visit_no', v_visit.visit_no, 'money_hidden', not v_money, 'shares_hidden', not v_shares,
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
    'services', v_services)
  || case when v_money then jsonb_build_object(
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
