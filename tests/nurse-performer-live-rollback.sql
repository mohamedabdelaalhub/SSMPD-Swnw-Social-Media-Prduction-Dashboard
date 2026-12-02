-- Live rollback check for 20261202110000_nurse_performer.sql («مين نفّذ الخدمة؟»). ONE transaction ending in ROLLBACK, as postgres.
-- Applies the migration body, then on the LIVE workspace:
--   N1 Mazen (reception) walk-in + arrive on a NURSING service (department «تمريض»), «تنفيذ» WITHOUT a performer → refused (performer_required)
--   N2 same with a non-nurse as performer → refused (performer_invalid)
--   N3 same with a live nurse → executed; performed_by = nurse, executed_by = Mazen; the nurse's nursing_services target +1
--   N4 the nurse executes a second nursing service herself → performed_by = herself
--   N5 a NON-nursing service by Mazen without a performer → executed, performed_by empty
--   N6 performer list for Mazen = nurses only; «تعديل المنفّذ» by Mazen refused (42501)
-- Nothing is kept. Output: ONE table (step, expected, actual, ok). No patient data.
begin;
set local lock_timeout = '5s';
select set_config('np_live.in_txn', 'yes', true);
do $$ begin
  if current_setting('np_live.in_txn', true) is distinct from 'yes' then
    raise exception 'NOT inside begin … rollback — nothing done; run the whole file as one transaction'; end if;
end $$;
-- >>> BEGIN migration body: supabase/migrations/20261202110000_nurse_performer.sql (without begin / commit) <<<
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('public.has_role_for(uuid,text)') is null then
    raise exception 'clinic_reception_command / has_role_for غير موجودة'; end if;
  if to_regprocedure('clinic_reception.command_before_performer(uuid,text,jsonb,uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table clinic_reception.orders
  add column performed_by uuid references public.admins(id),
  add column performed_set_by uuid references public.admins(id),
  add column performed_set_at timestamptz;
create index orders_performed_by_idx on clinic_reception.orders(performed_by, completed_at) where performed_by is not null;

create function clinic_reception.performer_ok(p_admin uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select p_admin is not null and exists (select 1 from public.admins a where a.id = p_admin and a.active)
     and (public.has_role_for(p_admin, 'nursing') or public.has_role_for(p_admin, 'head_nursing') or public.has_role_for(p_admin, 'doctor_assistant'))
$$;

-- which services are «nursing»: a flag on the service (live 2026-12-02: «تعليق محلول» / «تركيب كانيولا» / حقن sit under «الطوارئ»,
-- next to doctor services, so the department alone is not enough). Seeded once: every service of a department with «تمريض», plus
-- «الطوارئ» services whose name is a nursing procedure; never a name with «طبيب» (done by the doctor) or «خياطة». Active services only. Head nursing / management can switch it per service later.
alter table clinic_reception.services add column nursing boolean not null default false;
update clinic_reception.services s set nursing = true
 where s.active
   and translate(coalesce(s.name, ''), 'أإآةى', 'اااهي') !~ '(طبيب|خياطه)'   -- done by the doctor / suturing: not nursing (hub review 2026-12-02)
   and (translate(coalesce(s.department, ''), 'أإآ', 'ااا') like '%تمريض%'
        or (translate(coalesce(s.department, ''), 'أإآ', 'ااا') like '%طوارئ%'
            and translate(coalesce(s.name, ''), 'أإآةى', 'اااهي') ~ '(محلول|كانيولا|كانيوله|حقن|حقنه|غيار|قسطره|نيبولايزر|جلسه بخار|بخار|قياس|تعليق)'));

-- new services: same rule at creation (head nursing / management can still switch it)
create function clinic_reception.service_nursing_default() returns trigger
language plpgsql set search_path = pg_catalog, public as $$
begin
  if tg_op = 'INSERT' and not new.nursing then
    new.nursing := translate(coalesce(new.name, ''), 'أإآةى', 'اااهي') !~ '(طبيب|خياطه)' and (translate(coalesce(new.department, ''), 'أإآ', 'ااا') like '%تمريض%'
      or (translate(coalesce(new.department, ''), 'أإآ', 'ااا') like '%طوارئ%'
          and translate(coalesce(new.name, ''), 'أإآةى', 'اااهي') ~ '(محلول|كانيولا|كانيوله|حقن|حقنه|غيار|قسطره|نيبولايزر|جلسه بخار|بخار|قياس|تعليق)'));
  end if;
  return new;
end $$;
create trigger services_nursing_default before insert on clinic_reception.services for each row execute function clinic_reception.service_nursing_default();

create function clinic_reception.order_is_nursing(p_order uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select s.nursing from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id where o.id = p_order), false)
$$;

create function public.clinic_reception_set_service_nursing(p_workspace uuid, p_service uuid, p_nursing boolean)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); s clinic_reception.services%rowtype;
begin
  if me is null then raise exception 'سجّل دخولك الأول'; end if;
  if not (public.has_role('head_nursing') or public.has_role('super_admin') or public.has_role('general_manager')) then
    raise exception 'تحديد خدمات التمريض لرئيسة التمريض أو الإدارة بس' using errcode = '42501';
  end if;
  update clinic_reception.services set nursing = coalesce(p_nursing, false) where workspace_id = p_workspace and id = p_service returning * into s;
  if not found then raise exception 'الخدمة غير موجودة'; end if;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  values (p_workspace, me, 'service_nursing', s.id, jsonb_build_object('nursing', s.nursing, 'service', s.name));
  return jsonb_build_object('id', s.id, 'nursing', s.nursing);
end $$;

alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_performer;
alter function public.command_before_performer(uuid, text, jsonb, uuid) set schema clinic_reception;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); self_ok boolean; top uuid; pl jsonb; it jsonb; ids uuid[] := '{}'; who uuid[] := '{}';
  oid uuid; p uuid; out jsonb; i int;
begin
  if p_action not in ('execute', 'execute_many') or jsonb_typeof(p_payload) is distinct from 'object' then
    return clinic_reception.command_before_performer(p_workspace, p_action, p_payload, p_token);
  end if;
  self_ok := clinic_reception.performer_ok(me);
  begin top := nullif(p_payload->>'performer_id', '')::uuid; exception when others then raise exception 'اختار مين نفّذ الخدمة من القايمة' using hint = 'performer_invalid'; end;
  if p_action = 'execute' then
    begin oid := nullif(p_payload->>'id', '')::uuid; exception when others then oid := null; end;
    ids := array[oid]; who := array[top];
    pl := p_payload - 'performer_id';
  else
    if jsonb_typeof(p_payload->'orders') is distinct from 'array' then
      return clinic_reception.command_before_performer(p_workspace, p_action, p_payload, p_token);  -- inner gives the message
    end if;
    pl := p_payload - 'performer_id';
    pl := jsonb_set(pl, '{orders}', coalesce((select jsonb_agg(x - 'performer_id' order by n) from jsonb_array_elements(p_payload->'orders') with ordinality t(x, n)), '[]'::jsonb));
    for it in select x from jsonb_array_elements(p_payload->'orders') x loop
      begin oid := nullif(it->>'id', '')::uuid; p := coalesce(nullif(it->>'performer_id', '')::uuid, top);
      exception when others then raise exception 'اختار مين نفّذ الخدمة من القايمة' using hint = 'performer_invalid'; end;
      ids := ids || oid; who := who || p;
    end loop;
  end if;
  -- decide every line BEFORE anything runs (nothing half-done)
  for i in 1 .. coalesce(cardinality(ids), 0) loop
    if ids[i] is null then continue; end if;
    if who[i] is null and self_ok then who[i] := me; end if;
    if who[i] is not null and not clinic_reception.performer_ok(who[i]) then
      raise exception 'اللي اخترته مش من التمريض — اختار مين نفّذ الخدمة من القايمة' using hint = 'performer_invalid';
    end if;
    if who[i] is null and clinic_reception.order_is_nursing(ids[i]) then
      raise exception 'اختار مين نفّذ الخدمة (ممرض/ة) — دي خدمة تمريض' using hint = 'performer_required',
        detail = jsonb_build_object('order_id', ids[i])::text;
    end if;
  end loop;
  out := clinic_reception.command_before_performer(p_workspace, p_action, pl, p_token);
  for i in 1 .. coalesce(cardinality(ids), 0) loop
    if ids[i] is null or who[i] is null then continue; end if;
    update clinic_reception.orders set performed_by = who[i], performed_set_by = me, performed_set_at = now()
     where workspace_id = p_workspace and id = ids[i] and status = 'completed' and performed_by is distinct from who[i];
  end loop;
  return out;
end $$;

-- the wrapper gets exactly the privileges of the function it wraps
do $$ declare r record; begin
  execute 'revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public, anon, authenticated';
  for r in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.command_before_performer(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_command(uuid,text,jsonb,uuid) to %s', r.privilege_type,
                   case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.command_before_performer(uuid,text,jsonb,uuid) from public, anon, authenticated';
end $$;

-- change the performer afterwards: head nursing / super admin / general manager, logged
create function public.clinic_reception_set_performer(p_workspace uuid, p_order uuid, p_performer uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); o clinic_reception.orders%rowtype; why text := btrim(coalesce(p_reason, ''));
begin
  if me is null then raise exception 'سجّل دخولك الأول'; end if;
  if not (public.has_role('head_nursing') or public.has_role('super_admin') or public.has_role('general_manager')) then
    raise exception 'تعديل المنفّذ لرئيسة التمريض أو الإدارة بس' using errcode = '42501';
  end if;
  if length(why) < 3 then raise exception 'اكتب سبب التعديل'; end if;
  if not clinic_reception.performer_ok(p_performer) then raise exception 'اختار مين نفّذ الخدمة من القايمة' using hint = 'performer_invalid'; end if;
  select * into o from clinic_reception.orders where workspace_id = p_workspace and id = p_order for update;
  if not found or o.status <> 'completed' then raise exception 'الخدمة دي مش متنفذة'; end if;
  if o.performed_by is not distinct from p_performer then return jsonb_build_object('id', o.id, 'unchanged', true); end if;
  update clinic_reception.orders set performed_by = p_performer, performed_set_by = me, performed_set_at = now() where id = o.id;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  values (p_workspace, me, 'performer_change', o.id,
          jsonb_build_object('from', coalesce(o.performed_by, o.executed_by), 'to', p_performer, 'reason', why));
  return jsonb_build_object('id', o.id, 'performed_by', p_performer);
end $$;

-- the picker list
create function public.clinic_reception_performers(p_workspace uuid)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجّل دخولك الأول'; end if;
  if not (clinic_reception.performer_ok(me) or public.has_role('super_admin') or public.has_role('general_manager')
          or exists (select 1 from clinic_reception.members m where m.workspace_id = p_workspace and m.admin_id = me)) then
    raise exception 'مش متاح' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'name', coalesce(nullif(trim(to_jsonb(a)->>'name'), ''), 'موظف'),
           'section', clinic_reception.nurse_section(a.id), 'me', a.id = me) order by (a.id = me) desc, to_jsonb(a)->>'name')
    from public.admins a where clinic_reception.performer_ok(a.id)), '[]'::jsonb);
end $$;

revoke all on function clinic_reception.performer_ok(uuid), clinic_reception.order_is_nursing(uuid), clinic_reception.service_nursing_default() from public, anon, authenticated;
revoke all on function public.clinic_reception_set_performer(uuid, uuid, uuid, text), public.clinic_reception_performers(uuid), public.clinic_reception_set_service_nursing(uuid, uuid, boolean) from public, anon;
grant execute on function public.clinic_reception_set_performer(uuid, uuid, uuid, text), public.clinic_reception_performers(uuid), public.clinic_reception_set_service_nursing(uuid, uuid, boolean) to authenticated;

-- targets count the performer (older rows: executed_by)
do $t$ begin
  if to_regprocedure('public.staff_day_counts(date,date)') is null then return; end if;  -- staff targets (20261201200000) not here
  execute $f1$create or replace function public.staff_day_counts(p_from date, p_to date)
returns table(admin_id uuid, dept text, day date, n bigint)
language sql stable security definer set search_path = pg_catalog, public as $$
  select v.opened_by, 'reception', clinic_reception.business_day(v.opened_at), count(*)
    from clinic_reception.visits v join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live'
   where v.opened_at >= public.staff_bd_lo(p_from) and v.opened_at < public.staff_bd_lo(p_to + 1)
   group by 1, 3
  union all
  select coalesce(o.performed_by, o.executed_by), 'nursing', clinic_reception.business_day(o.completed_at), count(*)
    from clinic_reception.orders o join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
   where o.status = 'completed' and coalesce(o.performed_by, o.executed_by) is not null
     and o.completed_at >= public.staff_bd_lo(p_from) and o.completed_at < public.staff_bd_lo(p_to + 1)
   group by 1, 3
  union all
  select la.employee_id, 'customer_service', clinic_reception.business_day(la.attempt_date), count(*)
    from public.lead_attempts la
   where la.employee_id is not null and la.attempt_date >= public.staff_bd_lo(p_from) and la.attempt_date < public.staff_bd_lo(p_to + 1)
   group by 1, 3
$$;

-- count / amount for one person and a business-day range$f1$;
  execute $f2$create or replace function public.staff_metric_actual(p_metric text, p_from date, p_to date, p_admin uuid) returns numeric
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v numeric; lo timestamptz := public.staff_bd_lo(p_from); hi timestamptz := public.staff_bd_lo(p_to + 1);
begin
  if p_metric = 'reception_arrivals' then
    select count(*) into v from clinic_reception.visits x join clinic_reception.workspaces w on w.id = x.workspace_id and w.mode = 'live'
     where x.opened_by = p_admin and x.opened_at >= lo and x.opened_at < hi;
  elsif p_metric = 'reception_collected' then
    select coalesce(sum(p.amount), 0) into v from clinic_reception.payments p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
     where p.created_by = p_admin and p.created_at >= lo and p.created_at < hi;
  elsif p_metric = 'nursing_services' then
    select count(*) into v from clinic_reception.orders o join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
     where o.status = 'completed' and coalesce(o.performed_by, o.executed_by) = p_admin and o.completed_at >= lo and o.completed_at < hi;
  elsif p_metric = 'nursing_revenue' then
    select coalesce(sum(o.net_revenue), 0) into v from clinic_reception.orders o join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
     where o.status = 'completed' and coalesce(o.performed_by, o.executed_by) = p_admin and o.completed_at >= lo and o.completed_at < hi;
  elsif p_metric = 'cs_lead_attempts' then
    select count(*) into v from public.lead_attempts la where la.employee_id = p_admin and la.attempt_date >= lo and la.attempt_date < hi;
  elsif p_metric = 'cs_revenue' then
    select coalesce(sum(r.collected), 0) into v from clinic_reception.lead_revenue_rows(p_from, p_to) r
      left join public.leads l on l.id = r.lead_id
     where coalesce(clinic_reception.lead_booking_agent(r.appointment_id), l.assigned_to) = p_admin;
  elsif p_metric = 'branch_visits' then
    select count(distinct visit_id) into v from public.report_orders(p_from, p_to, null);
  elsif p_metric = 'branch_revenue' then
    select coalesce(sum(net), 0) into v from public.report_orders(p_from, p_to, null);
  end if;
  return coalesce(v, 0);
end $$$f2$;
  execute 'revoke all on function public.staff_day_counts(date, date), public.staff_metric_actual(text, date, date, uuid) from public, anon, authenticated';
end $t$;

-- >>> END migration body <<<
create temp table np_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on np_live to authenticated; grant usage on sequence np_live_n_seq to authenticated;
do $$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; mz uuid; ws uuid; nurse record; np record; dp record; nsv uuid[]; dsv uuid; pat uuid;
  ap uuid; vis uuid; r jsonb; err text; hint text; o record; t0 numeric; t1 numeric; ord1 uuid; ord2 uuid; ord3 uuid; lst jsonb;
  today date := (now() at time zone 'Africa/Cairo' - interval '4 hours')::date;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into mz from public.admins where user_id = mazen and active limit 1;
  select a.id, a.user_id into nurse from public.admins a where a.active and a.user_id is not null and (public.has_role_for(a.id,'nursing') or public.has_role_for(a.id,'head_nursing'))
   order by public.has_role_for(a.id,'nursing') desc, a.created_at limit 1;
  -- an active provider that serves two NURSING services (same department, or a provider service scope — live emergency services
  -- are booked on doctors of other departments through scopes)
  select p.id, p.department into np from clinic_reception.providers p
   where p.workspace_id = ws and p.active
     and (select count(*) from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder,false) and s.nursing
            and (s.department = p.department or clinic_reception.has_provider_service_scope(p.id, s.code, today))) >= 2
   order by (select count(*) from clinic_reception.services s where s.workspace_id = ws and s.active and s.nursing and clinic_reception.has_provider_service_scope(p.id, s.code, today)) desc, p.name limit 1;
  select array_agg(id) into nsv from (select s.id from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder,false) and s.nursing
     and (s.department = np.department or clinic_reception.has_provider_service_scope(np.id, s.code, today)) order by s.minutes, s.name limit 2) x;
  -- a NON-nursing service + its provider (same department first)
  select p.id, p.department into dp from clinic_reception.providers p where p.workspace_id = ws and p.active
     and exists (select 1 from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder,false) and not s.nursing and s.department = p.department)
   order by (p.department = np.department) desc, p.name limit 1;
  select s.id into dsv from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder,false) and not s.nursing and s.department = dp.department order by s.minutes, s.name limit 1;
  select x.id into pat from clinic_reception.patients x where x.workspace_id = ws
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled','no_show') and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  insert into np_live(step, expected, actual, ok) values ('setup', 'nurse + nursing provider (2 services) + other provider + patient',
    coalesce(np.department,'—')||' · '||coalesce(array_length(nsv,1),0)||' · '||coalesce(dp.department,'—')||' · nurse '||(nurse.id is not null),
    nurse.id is not null and np.id is not null and array_length(nsv,1) = 2 and dsv is not null and pat is not null and mz is not null);
  insert into np_live(step, expected, actual, ok) select 'seed: rows marked per workspace (explains the UPDATE count)', 'info',
    string_agg(w2.mode || ' ' || c, ' · '), true from (select s.workspace_id, count(*) c from clinic_reception.services s where s.nursing group by 1) z
    join clinic_reception.workspaces w2 on w2.id = z.workspace_id;
  insert into np_live(step, expected, actual, ok) select 'seed: LIVE services marked nursing (info — check the list)', 'drips / cannula / injections / dressings …',
    count(*) || ': ' || left(string_agg(s.department || ' · ' || s.name, ' | ' order by s.department, s.name), 900), true
    from clinic_reception.services s where s.workspace_id = ws and s.active and s.nursing;
  if nurse.id is null or np.id is null or array_length(nsv,1) < 2 or dsv is null or pat is null then return; end if;
  -- Mazen: walk-in on the nursing service + arrive + 2 more orders (nursing #2, other)
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  begin
    r := public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pat, 'provider_id', np.id, 'service_id', nsv[1], 'same_day_ok', true, 'source', 'unknown', 'source_evidence', 'unknown'), gen_random_uuid());
    ap := (r->>'id')::uuid;
    r := public.clinic_reception_command(ws, 'arrive', jsonb_build_object('id', ap, 'encounter_type', 'session'), gen_random_uuid()); vis := (r->>'id')::uuid;
    perform public.clinic_reception_command(ws, 'order_add', jsonb_build_object('visit_id', vis, 'service_id', nsv[2], 'provider_id', np.id, 'quantity', 1, 'confirm_duplicate', true), gen_random_uuid());
    perform public.clinic_reception_command(ws, 'order_add', jsonb_build_object('visit_id', vis, 'service_id', dsv, 'provider_id', dp.id, 'quantity', 1, 'confirm_duplicate', true), gen_random_uuid());
    err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  insert into np_live(step, expected, actual, ok) values ('N0 Mazen: walk-in + arrive + 2 orders', 'ok', err, err = 'ok');
  if err <> 'ok' then execute 'reset role'; return; end if;
  execute 'reset role';
  select id into ord1 from clinic_reception.orders where visit_id = vis and service_id = nsv[1] limit 1;
  select id into ord2 from clinic_reception.orders where visit_id = vis and service_id = nsv[2] limit 1;
  select id into ord3 from clinic_reception.orders where visit_id = vis and service_id = dsv limit 1;
  execute 'set local role authenticated';
  -- N1 no performer
  begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', ord1, 'additional_confirmed', false, 'materials', '[]'::jsonb, 'material_note', 'dry-run'), gen_random_uuid()); err := 'executed';
  exception when others then err := 'refused'; get stacked diagnostics hint = pg_exception_hint; end;
  insert into np_live(step, expected, actual, ok) values ('N1 Mazen «تنفيذ» nursing, no performer', 'refused · performer_required', err||' · '||coalesce(hint,''), err = 'refused' and hint = 'performer_required');
  -- N2 a non-nurse (Mazen himself)
  hint := null;
  begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', ord1, 'additional_confirmed', false, 'performer_id', mz, 'materials', '[]'::jsonb, 'material_note', 'dry-run'), gen_random_uuid()); err := 'executed';
  exception when others then err := 'refused'; get stacked diagnostics hint = pg_exception_hint; end;
  insert into np_live(step, expected, actual, ok) values ('N2 performer = a non-nurse', 'refused · performer_invalid', err||' · '||coalesce(hint,''), err = 'refused' and hint = 'performer_invalid');
  -- N3 with the nurse
  execute 'reset role'; t0 := public.staff_metric_actual('nursing_services', today, today, nurse.id); execute 'set local role authenticated';
  begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', ord1, 'additional_confirmed', false, 'performer_id', nurse.id, 'materials', '[]'::jsonb, 'material_note', 'dry-run'), gen_random_uuid()); err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  execute 'reset role';
  select status, performed_by, executed_by into o from clinic_reception.orders where id = ord1;
  t1 := public.staff_metric_actual('nursing_services', today, today, nurse.id);
  insert into np_live(step, expected, actual, ok) values ('N3 Mazen «تنفيذ» with the nurse', 'completed · performed_by nurse · executed_by Mazen · target +1',
    err||' · '||coalesce(o.status,'')||' · nurse '||(o.performed_by = nurse.id)||' · mazen '||(o.executed_by = mz)||' · target '||t0||'→'||t1,
    err = 'ok' and o.status = 'completed' and o.performed_by = nurse.id and o.executed_by = mz and t1 = t0 + 1);
  -- N4 the nurse herself
  perform set_config('request.jwt.claims', json_build_object('sub', nurse.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', nurse.user_id::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', ord2, 'additional_confirmed', false, 'materials', '[]'::jsonb, 'material_note', 'dry-run'), gen_random_uuid()); err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  execute 'reset role';
  select status, performed_by into o from clinic_reception.orders where id = ord2;
  insert into np_live(step, expected, actual, ok) values ('N4 the nurse executes herself (no field)', 'completed · performed_by = her', err||' · '||coalesce(o.status,'')||' · '||(o.performed_by = nurse.id),
    err = 'ok' and o.status = 'completed' and o.performed_by = nurse.id);
  -- N5 non-nursing by Mazen
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', ord3, 'additional_confirmed', false, 'materials', '[]'::jsonb, 'material_note', 'dry-run'), gen_random_uuid()); err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  -- N6 list + change refused
  begin lst := public.clinic_reception_performers(ws); exception when others then lst := null; end;
  hint := null;
  begin perform public.clinic_reception_set_performer(ws, ord1, nurse.id, 'dry-run'); hint := 'allowed'; exception when others then get stacked diagnostics hint = returned_sqlstate; end;
  execute 'reset role';
  select status, performed_by into o from clinic_reception.orders where id = ord3;
  insert into np_live(step, expected, actual, ok) values ('N5 Mazen non-nursing, no performer', 'completed · performed_by empty', err||' · '||coalesce(o.status,'')||' · '||coalesce(o.performed_by::text,'empty'),
    err = 'ok' and o.status = 'completed' and o.performed_by is null);
  insert into np_live(step, expected, actual, ok) values ('N6 list for Mazen = nurses only · change by Mazen', 'n ≥ 1, all nurses · 42501',
    coalesce(jsonb_array_length(lst),-1)||' · all nurses '||coalesce((select bool_and(clinic_reception.performer_ok((x->>'id')::uuid)) from jsonb_array_elements(lst) x),false)||' · '||coalesce(hint,''),
    jsonb_array_length(lst) >= 1 and (select bool_and(clinic_reception.performer_ok((x->>'id')::uuid)) from jsonb_array_elements(lst) x) and hint = '42501');
end $$;
select step, expected, actual, ok from np_live order by n;
rollback;
