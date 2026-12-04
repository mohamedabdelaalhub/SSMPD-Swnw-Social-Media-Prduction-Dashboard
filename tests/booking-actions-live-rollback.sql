-- Live rollback check for 20261202010000_booking_actions.sql («زراير الحجوزات»). ONE transaction ending in ROLLBACK, run as postgres.
-- Nothing is kept: no function, no approval number, no event. Output is ONE table (step, expected, actual, ok), no patient data.
-- (a) the migration body (between the markers, without begin / commit);
-- (b) as Mazen (reception, live member): 'state' on today's / coming website + WhatsApp bookings (appointment found where auto-book made one,
--     last action), 'approval' on one live insurance/entity booking (TEST-AP-1 → stored + event + audit; same number again = unchanged;
--     a bad number and a direct booking refused), 'alert_target' on an open Masa alert; anon cannot call it.
begin;
set local lock_timeout = '5s';
select set_config('bac_live.in_txn', 'yes', true);
do $$ begin
  if current_setting('bac_live.in_txn', true) is distinct from 'yes' then
    raise exception 'NOT inside begin … rollback — nothing done; run the whole file as one transaction'; end if;
end $$;
create temp table bac_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on bac_live to authenticated; grant usage on sequence bac_live_n_seq to authenticated;
-- >>> BEGIN migration body: supabase/migrations/20261202010000_booking_actions.sql (without begin / commit) <<<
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
-- >>> END migration body <<<

do $$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; ws uuid; ids jsonb; st jsonb; ins uuid; dir uuid; al uuid; r jsonb; err text; n_ev int; n_au int; withap int;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select coalesce(jsonb_agg(c.id), '[]') into ids from (select id from public.customer_bookings where appointment_date >= (now() at time zone 'Africa/Cairo')::date - 1 order by appointment_date limit 60) c;
  select c.id into ins from public.customer_bookings c where c.payment_mode in ('insurance','membership','entity') and c.status not in ('cancelled','arrived','completed','no_show') order by c.appointment_date desc limit 1;
  select c.id into dir from public.customer_bookings c where coalesce(c.payment_mode, 'direct') = 'direct' order by c.appointment_date desc limit 1;
  select a.id into al from clinic_reception.fallback_alerts a where a.workspace_id = ws order by a.created_at desc limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  begin st := public.clinic_reception_booking_actions(ws, 'state', jsonb_build_object('ids', ids)); err := 'ok'; exception when others then err := 'ERROR ' || sqlerrm; end;
  select count(*) filter (where x->>'appointment_id' is not null) into withap from jsonb_array_elements(coalesce(st->'rows', '[]')) x;
  insert into bac_live(step, expected, actual, ok) values ('S1 Mazen: state on ' || jsonb_array_length(ids) || ' website/WhatsApp bookings', 'ok, one row each',
    err || ' · rows ' || coalesce(jsonb_array_length(st->'rows')::text, '?') || ' · with appointment ' || coalesce(withap, 0), err = 'ok' and jsonb_array_length(st->'rows') = jsonb_array_length(ids));
  if ins is null then insert into bac_live(step, expected, actual, ok) values ('A1 approval (insurance booking)', 'saved', 'skipped — no live insurance/entity booking', true);
  else
    begin r := public.clinic_reception_booking_actions(ws, 'approval', jsonb_build_object('id', ins, 'approval_no', 'TEST-AP-1')); err := 'saved ' || (r->>'approval_no'); exception when others then err := 'ERROR ' || sqlerrm; end;
    insert into bac_live(step, expected, actual, ok) values ('A1 Mazen saves an approval number (insurance booking)', 'saved TEST-AP-1', err, err = 'saved TEST-AP-1');
    begin r := public.clinic_reception_booking_actions(ws, 'approval', jsonb_build_object('id', ins, 'approval_no', 'TEST-AP-1')); err := coalesce(r->>'unchanged', 'false'); exception when others then err := 'ERROR ' || sqlerrm; end;
    insert into bac_live(step, expected, actual, ok) values ('A2 same number again', 'unchanged (no second log row)', err, err = 'true');
    begin r := public.clinic_reception_booking_actions(ws, 'approval', jsonb_build_object('id', ins, 'approval_no', '<b>')); err := 'accepted'; exception when others then err := sqlerrm; end;
    insert into bac_live(step, expected, actual, ok) values ('A3 bad number refused', 'refused', err, err <> 'accepted');
  end if;
  if dir is not null then
    begin r := public.clinic_reception_booking_actions(ws, 'approval', jsonb_build_object('id', dir, 'approval_no', 'TEST-AP-2')); err := 'accepted'; exception when others then err := sqlerrm; end;
    insert into bac_live(step, expected, actual, ok) values ('A4 direct booking: no approval', 'refused', err, err <> 'accepted');
  end if;
  if al is not null then
    begin r := public.clinic_reception_booking_actions(ws, 'alert_target', jsonb_build_object('alert_id', al)); err := 'ok ' || case when r ? 'appointment_id' then 'appointment found' else 'no appointment (name search)' end; exception when others then err := 'ERROR ' || sqlerrm; end;
    insert into bac_live(step, expected, actual, ok) values ('T1 Masa alert → appointment', 'ok', err, err like 'ok%');
  end if;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  if ins is not null then
    select count(*) into n_ev from clinic_reception.auto_booking_events where customer_booking_id = ins and action = 'approval' and actor_id = (select id from public.admins where user_id = mazen) and detail->>'new' = 'TEST-AP-1';
    select count(*) into n_au from clinic_reception.audit where entity_id = ins and action = 'booking_approval' and detail->>'new' = 'TEST-AP-1';
    insert into bac_live(step, expected, actual, ok) values ('A5 logged once with Mazen (event + audit)', '1 / 1', n_ev || ' / ' || n_au, n_ev = 1 and n_au = 1),
      ('A6 stored on the booking', 'TEST-AP-1', (select coalesce(approval_no, 'null') from public.customer_bookings where id = ins), (select approval_no = 'TEST-AP-1' from public.customer_bookings where id = ins));
  end if;
  insert into bac_live(step, expected, actual, ok) values ('P1 anon cannot call', 'f', has_function_privilege('anon', 'public.clinic_reception_booking_actions(uuid,text,jsonb)', 'execute')::text, not has_function_privilege('anon', 'public.clinic_reception_booking_actions(uuid,text,jsonb)', 'execute'));
end $$;
select step, expected, actual, ok from bac_live order by n;
rollback;
