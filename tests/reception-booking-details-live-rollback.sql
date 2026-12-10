-- Live dry-run for 20261210700000_reception_booking_details.sql («تفاصيل» الحجز). ONE transaction ending in ROLLBACK, run as postgres.
-- Nothing is kept. The migration body is copied verbatim between the markers.
-- Real accounts: a plain reception account, super_admin, general_manager, financial_manager, accountant, and one active member of the
-- live workspace with NO money role (customer service / nurse …) when one exists. Real data: on the live workspace, the latest
-- appointment that has an EXECUTED order with a payment, and the latest still-booked appointment.
-- Expected:
--   super / GM / FM / accountant: money + shares; executed order → doctor_amount = orders.doctor_fee, center_amount = net_revenue − fee.
--   reception: money (collected / receipts), NO share key at all (doctor_amount / doctor_percent / center_* / share_totals).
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
-- <<< body <<<
do $p$
declare fin text[] := array['super_admin','general_manager','financial_manager','accountant']; r record; ws uuid; a_exec uuid; a_book uuid; o record;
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
declare p record; ap uuid; v jsonb; st text; ws uuid := nullif(current_setting('bd.ws', true),'')::uuid; k text; s jsonb; o record;
  share_keys text[] := array['doctor_amount','doctor_percent','center_amount','center_percent','share_totals'];
  money_keys text[] := array['collected','remaining','receipts','totals'];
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
      if st = 'ok' and k = 'exec' and p.scope = 'all' then
        for o in select o.doctor_fee, o.net_revenue, coalesce(o.snapshot->>'name','خدمة') nm from clinic_reception.orders o join clinic_reception.visits vv on vv.id = o.visit_id
                  where vv.appointment_id = ap and o.status = 'completed' loop
          select x into s from jsonb_array_elements(v->'services') x where x->>'name' = o.nm and x->>'status' = 'completed' limit 1;
          insert into bd_res(step, who, expected, actual, ok) values ('stored share', p.label, 'doctor ' || o.doctor_fee || ' / centre ' || (o.net_revenue - o.doctor_fee),
            'doctor ' || coalesce(s->>'doctor_amount','—') || ' / centre ' || coalesce(s->>'center_amount','—') || ' / ' || coalesce(s->>'doctor_percent','—') || '%',
            (s->>'doctor_amount')::numeric = o.doctor_fee and (s->>'center_amount')::numeric = o.net_revenue - o.doctor_fee);
        end loop;
      end if;
    end loop;
  end loop;
end $p$;
insert into bd_res(step, who, expected, actual, ok)
select 'VERDICT', count(*) || ' checks', 'all ok', count(*) filter (where not coalesce(ok, false)) || ' failed', bool_and(coalesce(ok, false)) from bd_res;
select n, step, who, expected, actual, ok from bd_res order by coalesce(ok, false), n;
rollback;
