-- LIVE dry-run of 20261224210000_shift_replies («مرضى محتاجين رد») — everything ROLLS BACK. As postgres. No names, no amounts.
-- A throwaway cashier with a throwaway drawer and a throwaway doctor and patient (@invalid.test); every step through the RPC the screen calls.
-- No message is sent: nothing commits. It opens a throwaway shift, so run it at a quiet moment.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.fh(o oid) returns text language sql as $f$   -- the body and who may run it
  select md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(a.grantee::text || a.privilege_type, ',' order by a.grantee::text, a.privilege_type) from aclexplode(p.proacl) a), '') from pg_proc p where p.oid = o $f$;
create temp table _before on commit drop as select p.oid, pg_temp.fh(p.oid) h, p.oid::regprocedure::text sig
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_finance', 'clinic_reception', 'public', 'ro_inner') and p.prokind = 'f' and p.proname !~ '^ro_';
create function pg_temp.rpc(p_who uuid, p_sql text, p_action text, p jsonb, p_token uuid, p_ws uuid default null) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p_action, p, p_token, p_ws;
  exception when others then get stacked diagnostics m = message_text; v := jsonb_build_object('error', left(m, 300)); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;

-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.clinic_reception_shift_replies(uuid,text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_journey_command(uuid,text,jsonb,uuid)') is null or to_regprocedure('clinic_reception.access(uuid,text)') is null
     or to_regprocedure('clinic_reception.business_day(timestamptz)') is null then
    raise exception 'clinic_reception_journey_command / access / business_day غير موجودة'; end if;
end $$;

create function public.clinic_reception_shift_replies(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb, p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  me uuid := clinic_reception.access(p_workspace, 'view');
  sh clinic_reception.shifts%rowtype; a clinic_reception.appointments%rowtype; v_day date; v_rows jsonb; r jsonb;
  v_at timestamptz; v_key text; v_lead uuid; v_note record; v_held record;
begin
  if not (public.has_role('reception') or public.has_role('super_admin') or public.has_role('general_manager')) then
    raise exception 'القايمة دي لموظف الاستقبال' using errcode = '42501'; end if;
  if p_action not in ('list', 'came', 'undo') then raise exception 'إجراء غير معروف'; end if;
  select s.* into sh from clinic_reception.shifts s join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live'
   where s.workspace_id = p_workspace and s.cashier_id = me and s.status = 'open' order by s.opened_at desc limit 1;

  if p_action = 'list' then
    if sh.id is null then return jsonb_build_object('shift', null, 'rows', '[]'::jsonb); end if;
    v_day := clinic_reception.business_day(sh.opened_at);
    select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'service', x.service, 'provider', x.provider, 'starts_at', x.starts_at,
             'day', (x.starts_at at time zone 'Africa/Cairo')::date, 'needs_service', x.service_later, 'state', x.state) order by x.starts_at, x.id), '[]'::jsonb)
      into v_rows from (
        select b.id, p.name, coalesce(s.name, '') as service, coalesce(pr.name, '') as provider, b.starts_at, b.service_later, b.status as state
          from clinic_reception.appointments b
          join clinic_reception.patients p on p.id = b.patient_id
          left join clinic_reception.services s on s.id = b.service_id
          left join clinic_reception.providers pr on pr.id = b.provider_id
         where b.workspace_id = p_workspace and b.starts_at <= now() and b.starts_at > sh.opened_at - interval '24 hours'
           and clinic_reception.business_day(b.starts_at) >= v_day
           and (b.status = 'booked'
                or (b.status = 'no_show' and exists (select 1 from clinic_reception.audit u where u.workspace_id = p_workspace and u.entity_id = b.id
                      and u.action = 'no_show' and u.actor_id = me and u.created_at >= sh.opened_at)))) x;
    return jsonb_build_object('shift', sh.id, 'rows', v_rows);
  end if;

  if p_token is null or jsonb_typeof(p_payload) is distinct from 'object' then raise exception 'طلب غير صالح'; end if;
  v_key := case when p_action = 'undo' then 'no-show-undo:' || p_token::text else p_token::text end;
  select b.* into a from clinic_reception.appointments b where b.id = nullif(p_payload->>'id', '')::uuid and b.workspace_id = p_workspace for update;
  if not found then raise exception 'الحجز غير متاح'; end if;
  -- the same tap sent twice (lost connection): the first answer stands
  if exists (select 1 from clinic_reception.journey_events e where e.workspace_id = p_workspace and e.idempotency_key = v_key and e.appointment_id = a.id) then
    return jsonb_build_object('id', a.id, 'state', a.status, 'duplicate', true); end if;
  if sh.id is null then raise exception 'مفيش وردية مفتوحة باسمك'; end if;

  if p_action = 'came' then
    if a.status <> 'booked' then raise exception 'الحجز ده اتسجّل له رد خلاص. اقفل القايمة وافتحها تاني.'; end if;
    if a.starts_at > now() then raise exception 'ميعاد المريض لسه ما جاش'; end if;
    r := public.clinic_reception_journey_command(p_workspace, 'arrive', jsonb_build_object('appointment_id', a.id, 'method', 'reception',
           'metadata', jsonb_build_object('from', 'shift_replies')), p_token);
    if a.starts_at < now() - interval '1 hour' then
      update clinic_reception.outbox o set status = 'cancelled'
       where o.workspace_id = p_workspace and o.appointment_id = a.id and o.created_at = now() and o.status in ('draft', 'approved');
    end if;
    return jsonb_build_object('id', a.id, 'state', 'arrived', 'visit_id', r->>'visit_id');
  end if;

  -- undo
  select max(u.created_at) into v_at from clinic_reception.audit u
   where u.workspace_id = p_workspace and u.entity_id = a.id and u.action = 'no_show' and u.actor_id = me and u.created_at >= sh.opened_at;
  if a.status <> 'no_show' or v_at is null then raise exception 'ينفع ترجّع «ماجاش» اللي انت سجّلتها في ورديتك دي بس'; end if;
  begin
    update clinic_reception.appointments set status = 'booked', cancel_reason = null where id = a.id;
  exception when unique_violation or exclusion_violation then
    raise exception 'الميعاد ده اتحجز لمريض تاني. اعمل للمريض حجز جديد.';
  end;
  update clinic_reception.outbox o set status = 'cancelled'
   where o.workspace_id = p_workspace and o.appointment_id = a.id and o.created_at = now() and o.status in ('draft', 'approved');
  update clinic_reception.queue_entries q set status = 'expected', updated_by = me, updated_at = now()
   where q.appointment_id = a.id and q.status in ('no_show', 'expected');
  -- the follow-up this no-show released (same moment), unless another booking took it since
  for v_held in select f.follow_up_id from clinic_reception.follow_up_uses f where f.appointment_id = a.id and f.status = 'released' and f.updated_at = v_at loop
    if clinic_reception.follow_up_left(v_held.follow_up_id, a.id) < 1 then raise exception 'المتابعة دي اتحجزت في ميعاد تاني. اعمل للمريض حجز جديد.'; end if;
    update clinic_reception.follow_up_uses set status = 'held', updated_at = now() where appointment_id = a.id;
  end loop;
  -- the lead this no-show moved (its note was written at the same moment)
  select t.lead_id into v_lead from clinic_reception.attributions t where t.appointment_id = a.id;
  if v_lead is not null then
    select n.id, n.notes into v_note from public.lead_attempts n
     where n.lead_id = v_lead and n.attempt_date = v_at and n.notes like 'المريض ماجاش للحجز: %' limit 1;
    if found then
      update public.leads l set current_status = 'booked_on_system', booking_reference = 'RX-' || a.id::text,
             booking_date = (a.starts_at at time zone 'Africa/Cairo')::date
       where l.id = v_lead and l.current_status in ('in_progress', 'booked_on_system');
      update public.lead_attempts set notes = 'اترجعت (اتسجّلت بالغلط): ' || v_note.notes where id = v_note.id;
    end if;
  end if;
  update clinic_reception.journey_events e set metadata = e.metadata || jsonb_build_object('mistaken', true)
   where e.appointment_id = a.id and e.event_type = 'appointment.no_show' and e.event_at = v_at;
  insert into clinic_reception.journey_events(workspace_id, appointment_id, patient_id, provider_id, event_type, actor_id, source, idempotency_key, metadata)
    values (p_workspace, a.id, a.patient_id, a.provider_id, 'appointment.no_show_undone', me, 'dashboard', v_key, jsonb_build_object('mistaken', true));
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, me, 'no_show_undo', a.id, jsonb_build_object('shift_id', sh.id, 'reason_was', a.cancel_reason));
  return jsonb_build_object('id', a.id, 'state', 'booked');
end $$;
revoke all on function public.clinic_reception_shift_replies(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_shift_replies(uuid, text, jsonb, uuid) to authenticated;
-- <<< body <<<

insert into _r(step, ok, detail) select '1 no existing function changed; the new one is for signed-in staff only',
    not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h)
    and has_function_privilege('authenticated', 'public.clinic_reception_shift_replies(uuid,text,jsonb,uuid)', 'execute')
    and not has_function_privilege('anon', 'public.clinic_reception_shift_replies(uuid,text,jsonb,uuid)', 'execute'),
    (select string_agg(b.sig, ', ') from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h);

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; ws uuid; br uuid; main uuid; who uuid[] := '{}'; reg uuid := gen_random_uuid(); u uuid; g uuid; i int; acct text; r1 uuid;
  svc uuid; prov uuid; pt uuid; ap uuid[] := '{}'; v jsonb; w jsonb; x jsonb; y jsonb; tk uuid := gen_random_uuid(); n int; m int; ut uuid := gen_random_uuid();
  shift_ constant text := 'select to_jsonb(public.clinic_booking_shift($1, $2, $3)) where $4 is null';
  rep_ constant text := 'select public.clinic_reception_shift_replies($4, $1, $2, $3)';
  jou_ constant text := 'select public.clinic_reception_journey_command($4, $1, $2, $3)';
begin
begin
  select id, clinic_finance.ws_branch(id) into ws, br from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into main from clinic_finance.registers where treasury_kind = 'main' and branch_id = br order by created_at limit 1;
  for i in 1..2 loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'eos-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'eos-' || left(u::text, 8) || '@invalid.test', 'تجربة قايمة ' || i || ' (rollback)', 'reception', true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, array['view', 'book', 'execute', 'collect']) on conflict do nothing;
  end loop;
  at := 'drawer';
  loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts z where z.code = acct); end loop;
  insert into clinic_finance.accounts(code, name, kind) values (acct, 'EOS dry-run (rollback)', 'asset');
  insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
    values (reg, 'EOS dry-run (rollback) ' || reg, 0, who[2], 'collection', acct, who[1], main, br);
  at := 'bookings';
  select s.id into svc from clinic_reception.services s where s.workspace_id = ws and s.active order by (clinic_reception.consult_kind(s.name) = 'K') desc nulls last, s.id limit 1;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws, 'تجربة (rollback)', 'تجربة', 'تجربة') returning id into prov;
  insert into public.patients(full_name, phone, age, branch_id, created_by) values ('تجربة القايمة', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, br, who[1]) returning id into g;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by, patient_id) values (ws, 'ZZ-EOS-' || left(gen_random_uuid()::text, 8), 'تجربة القايمة', '', who[1], g) returning id into pt;
  for i in 1..3 loop
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, source, created_by)
      values (ws, pt, prov, svc, now() - interval '5 hours' + i * interval '1 hour', now() - interval '5 hours' + i * interval '1 hour' + interval '10 minutes', 'booked', 'phone', who[1]) returning id into g;
    ap := ap || g;
  end loop;

  at := '2 no shift';
  v := pg_temp.rpc(who[1], rep_, 'list', '{}', null, ws); w := pg_temp.rpc(who[1], rep_, 'came', jsonb_build_object('id', ap[1]), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('2 without an open shift: no rows, and nothing can be recorded', v->'shift' = 'null'::jsonb and jsonb_array_length(v->'rows') = 0 and w ? 'error', concat_ws(' / ', v->>'error', w->>'error')));
  at := 'open shift';
  v := pg_temp.rpc(who[1], shift_, 'open', jsonb_build_object('register_id', reg), gen_random_uuid()); if v ? 'error' then raise exception 'open: %', v->>'error'; end if;
  perform clinic_reception.sync_native_links(ws);
  select r.id into r1 from clinic_reception.shifts r join clinic_finance.shifts f on f.id = r.finance_shift_id where f.register_id = reg;

  at := '3 list';
  v := pg_temp.rpc(who[1], rep_, 'list', '{}', null, ws);
  -- between 00:00 and 09:00 Cairo a booking of a few hours ago can belong to yesterday's working day; only today's are expected
  select count(*) into n from clinic_reception.appointments a where a.id = any(ap) and clinic_reception.business_day(a.starts_at) >= clinic_reception.business_day(now());
  select count(*) into m from jsonb_array_elements(v->'rows') e where (e->>'id')::uuid = any(ap) and e->>'state' = 'booked';
  res := res || jsonb_build_array(jsonb_build_array('3 the bookings of this working day that passed without an answer are listed', v->>'shift' = r1::text and m = n, concat_ws(' / ', v->>'error', m || ' of ' || n, jsonb_array_length(v->'rows') || ' rows')));

  at := '4 came';
  w := pg_temp.rpc(who[1], rep_, 'came', jsonb_build_object('id', ap[1]), tk, ws); x := pg_temp.rpc(who[1], rep_, 'came', jsonb_build_object('id', ap[1]), tk, ws);
  res := res || jsonb_build_array(jsonb_build_array('4 «جه»: arrived once, one visit, and no late message is left to send', w->>'state' = 'arrived' and coalesce((x->>'duplicate')::boolean, false)
    and (select status from clinic_reception.appointments where id = ap[1]) = 'arrived' and (select count(*) from clinic_reception.visits where appointment_id = ap[1]) = 1
    and not exists (select 1 from clinic_reception.outbox o where o.appointment_id = ap[1] and o.kind in ('journey_arrived', 'doctor_arrival') and o.status in ('draft', 'approved')), concat_ws(' / ', w->>'error', x->>'error')));

  at := '5 did not come';
  v := pg_temp.rpc(who[1], jou_, 'no_show', jsonb_build_object('appointment_id', ap[2], 'reason', 'المريض ماجاش'), gen_random_uuid(), ws);
  w := pg_temp.rpc(who[2], rep_, 'undo', jsonb_build_object('id', ap[2]), gen_random_uuid(), ws);
  n := (select count(*) from clinic_reception.appointments where id = ap[2] and status = 'no_show');
  x := pg_temp.rpc(who[1], rep_, 'undo', jsonb_build_object('id', ap[2]), ut, ws); y := pg_temp.rpc(who[1], rep_, 'undo', jsonb_build_object('id', ap[2]), ut, ws);
  res := res || jsonb_build_array(jsonb_build_array('5 «ماجاش» then «رجّعها»: a colleague is refused, the same cashier gets the booking back, no message goes out', n = 1 and w ? 'error' and x->>'state' = 'booked' and coalesce((y->>'duplicate')::boolean, false)
    and exists (select 1 from clinic_reception.appointments where id = ap[2] and status = 'booked' and cancel_reason is null)
    and (select status from clinic_reception.queue_entries where appointment_id = ap[2]) = 'expected'
    and not exists (select 1 from clinic_reception.outbox o where o.appointment_id = ap[2] and o.status in ('draft', 'approved'))
    and (select count(*) from clinic_reception.audit where entity_id = ap[2] and action = 'no_show_undo' and actor_id = who[1]) = 1, concat_ws(' / ', v->>'error', w->>'error', x->>'error', y->>'error')));

  at := '6 slots';
  v := pg_temp.rpc(who[1], 'select public.clinic_reception_journey_reschedule_slots($4, ($2->>''id'')::uuid, ($2->>''day'')::date) where $1 is null and $3 is null', null, jsonb_build_object('id', ap[3], 'day', (now() at time zone 'Africa/Cairo')::date + 1), null, ws);
  res := res || jsonb_build_array(jsonb_build_array('6 «اتأجل»: the free times of a day are readable to the cashier', jsonb_typeof(v->'slots') = 'array', v->>'error'));
  v := pg_temp.rpc(who[1], 'select public.clinic_reception_arrival($4, $1, $2) where $3 is null', 'due', jsonb_build_object('appointment_id', ap[1]), null, ws);
  res := res || jsonb_build_array(jsonb_build_array('7 after «جه» the cashier reads what is still to collect', v ? 'to_collect' and v->>'visit_id' is not null, concat_ws(' / ', v->>'error', 'took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s')));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z.x->>0, coalesce((z.x->>1)::boolean, false), z.x->>2 from jsonb_array_elements(res) with ordinality z(x, o) order by o;
end $$;

-- >>> rollback >>>
set local lock_timeout = '5s';
drop function if exists public.clinic_reception_shift_replies(uuid, text, jsonb, uuid);
-- <<< rollback <<<
insert into _r(step, ok, detail) select '8 the rollback file puts everything back',
  not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h) and to_regprocedure('public.clinic_reception_shift_replies(uuid,text,jsonb,uuid)') is null, null;
insert into _r(step, ok, detail) select '999 all checks', bool_and(ok) and count(*) = 8, count(*) filter (where not ok) || ' failed of ' || count(*) from _r;
select n, step, ok, detail from _r order by n;
rollback;
