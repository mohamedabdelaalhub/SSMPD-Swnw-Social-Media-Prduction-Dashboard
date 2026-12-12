-- LIVE dry-run of 20261212780000_no_meter_fix_actions («كمّل الناقص» on «جلسات ليزر من غير قراية عداد»). Run the WHOLE file as postgres,
-- BEFORE the apply. ONE transaction, ends with ROLLBACK — nothing kept. Applies the body, then checks: the report still answers for a
-- manager (allowed + rows) and for a non-manager (allowed=false, asked=[]), the last-reading function still answers, the bell still
-- builds, and the new review function refuses a non-manager «كله تمام».
begin;
-- >>> body >>>

do $$ begin
  if to_regclass('clinic_reception.no_meter_reviews') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_no_meter_sessions(uuid,date,date)') is null
     or to_regprocedure('clinic_reception.command_before_no_meter(uuid,text,jsonb,uuid)') is null then raise exception 'طبّق 20261127300000 الأول'; end if;
  if to_regclass('clinic_reception.laser_pulse_services') is null then raise exception 'laser_pulse_services مش موجودة'; end if;
end $$;

-- ---------------------------------------------------------------- saved bodies (for the rollback)
create table clinic_reception.no_meter_fix_saved_defs (name text primary key, def text not null);
insert into clinic_reception.no_meter_fix_saved_defs values
  ('no_meter_sessions', pg_get_functiondef('public.clinic_reception_no_meter_sessions(uuid,date,date)'::regprocedure)),
  ('device_last_reading', pg_get_functiondef('public.clinic_reception_device_last_reading(uuid,uuid)'::regprocedure));
alter table clinic_reception.no_meter_fix_saved_defs enable row level security;
revoke all on clinic_reception.no_meter_fix_saved_defs from public, anon, authenticated;

-- ---------------------------------------------------------------- tables
create table clinic_reception.no_meter_reviews (
  order_id uuid primary key references clinic_reception.orders(id),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  status text not null check (status in ('fixed', 'ok')),
  mode text check (mode in ('meter', 'count')),
  typed_pulses numeric,
  pulses numeric,
  meter_before numeric,
  meter_after numeric,
  evidence text,
  reason text check (reason is null or length(reason) <= 300),
  billed numeric,
  per_pulse boolean not null default false,
  error_report_id uuid,
  report_note text,
  prev_meter_before numeric,
  prev_meter_after numeric,
  prev_evidence text,
  reviewed_by uuid not null references public.admins(id),
  at timestamptz not null default now(),
  check (status = 'ok' or (mode is not null and pulses is not null and reason is not null)));
create index no_meter_reviews_ws on clinic_reception.no_meter_reviews(workspace_id, at desc);
alter table clinic_reception.no_meter_reviews enable row level security;
revoke all on clinic_reception.no_meter_reviews from public, anon, authenticated;

create table clinic_reception.no_meter_asks (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  order_id uuid not null references clinic_reception.orders(id),
  recipient_admin_id uuid not null references public.admins(id) on delete cascade,
  message text not null check (length(message) <= 300),
  asked_by uuid not null references public.admins(id),
  batch uuid not null,
  asked_at timestamptz not null default now(),
  done_at timestamptz);
create unique index no_meter_asks_open on clinic_reception.no_meter_asks(order_id) where done_at is null;
create index no_meter_asks_recipient on clinic_reception.no_meter_asks(recipient_admin_id, asked_at desc);
alter table clinic_reception.no_meter_asks enable row level security;
revoke all on clinic_reception.no_meter_asks from public, anon, authenticated;

-- ---------------------------------------------------------------- helpers
create function clinic_reception.no_meter_manager(p_workspace uuid) returns boolean
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager') then return true; end if;
  begin perform clinic_reception.access(p_workspace, 'manage'); return true; exception when others then return false; end;
end $$;
revoke all on function clinic_reception.no_meter_manager(uuid) from public, anon, authenticated;

create function clinic_reception.no_meter_name(p_admin uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select nullif(trim(to_jsonb(a)->>'name'), '') from public.admins a where a.id = p_admin), 'موظف')
$$;
revoke all on function clinic_reception.no_meter_name(uuid) from public, anon, authenticated;

create function clinic_reception.no_meter_num(x numeric) returns text language sql immutable set search_path = pg_catalog as $$
  select case when x is null then '' when x::text like '%.%' then rtrim(rtrim(x::text, '0'), '.') else x::text end
$$;
revoke all on function clinic_reception.no_meter_num(numeric) from public, anon, authenticated;

create function clinic_reception.no_meter_row(p_order uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object(
      'order_id', o.id, 'at', coalesce(u.no_meter_at, o.completed_at), 'device', d.name, 'device_id', d.id,
      'service', coalesce(o.snapshot->>'name', 'خدمة'), 'pulses', u.no_meter_pulses, 'file_no', pt.file_no,
      'by', clinic_reception.no_meter_name(coalesce(u.no_meter_by, o.executed_by)), 'by_id', coalesce(u.no_meter_by, o.executed_by),
      'evidence', u.no_meter_evidence, 'visit_id', o.visit_id, 'appointment_id', v.appointment_id,
      'billed', o.quantity, 'per_pulse', exists (select 1 from clinic_reception.laser_pulse_services lp where lp.service_code = o.snapshot->>'code'),
      'meter_before', u.meter_before, 'meter_after', u.meter_after,
      'review', (select jsonb_build_object('status', r.status, 'mode', r.mode, 'pulses', r.pulses, 'meter_before', r.meter_before,
                   'meter_after', r.meter_after, 'reason', r.reason, 'by', clinic_reception.no_meter_name(r.reviewed_by), 'by_id', r.reviewed_by, 'at', r.at,
                   'report', r.error_report_id is not null, 'report_note', r.report_note)
                   from clinic_reception.no_meter_reviews r where r.order_id = o.id),
      'ask', (select jsonb_build_object('to', clinic_reception.no_meter_name(k.recipient_admin_id), 'to_id', k.recipient_admin_id, 'at', k.asked_at)
                from clinic_reception.no_meter_asks k where k.order_id = o.id and k.done_at is null))
    from clinic_reception.device_uses u join clinic_reception.orders o on o.id = u.order_id
    join clinic_reception.devices d on d.id = u.device_id
    left join clinic_reception.visits v on v.id = o.visit_id left join clinic_reception.patients pt on pt.id = v.patient_id
   where u.order_id = p_order
$$;
revoke all on function clinic_reception.no_meter_row(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- the report (same signature; more per row + the asked rows)
create or replace function public.clinic_reception_no_meter_sessions(p_workspace uuid, p_from date default null, p_to date default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare ok boolean := clinic_reception.no_meter_manager(p_workspace); me uuid := public.my_admin_id();
  f date := coalesce(p_from, (now() at time zone 'Africa/Cairo')::date - 30); t date := coalesce(p_to, (now() at time zone 'Africa/Cairo')::date);
begin
  if not ok then
    return jsonb_build_object('allowed', false, 'rows', '[]'::jsonb, 'asked', coalesce((select jsonb_agg(clinic_reception.no_meter_row(k.order_id) order by k.asked_at desc)
      from clinic_reception.no_meter_asks k
     where me is not null and k.workspace_id = p_workspace and k.recipient_admin_id = me and k.done_at is null
       and not exists (select 1 from clinic_reception.no_meter_reviews r where r.order_id = k.order_id)), '[]'::jsonb));
  end if;
  if t < f or t - f > 92 then raise exception 'اختار فترة لحد 3 شهور'; end if;
  return jsonb_build_object('allowed', true, 'from', f, 'to', t, 'me', me, 'rows', coalesce((select jsonb_agg(clinic_reception.no_meter_row(u.order_id)
      order by coalesce(u.no_meter_at, o.completed_at) desc)
    from clinic_reception.device_uses u join clinic_reception.orders o on o.id = u.order_id
   where u.workspace_id = p_workspace and u.no_meter
     and (coalesce(u.no_meter_at, o.completed_at) at time zone 'Africa/Cairo')::date between f and t), '[]'::jsonb));
end $$;
revoke all on function public.clinic_reception_no_meter_sessions(uuid, date, date) from public, anon;
grant execute on function public.clinic_reception_no_meter_sessions(uuid, date, date) to authenticated;

-- ---------------------------------------------------------------- last reading: a session fixed with a real reading counts again
create or replace function public.clinic_reception_device_last_reading(p_workspace uuid, p_device uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v_after numeric; v_at timestamptz; v_by uuid; nm int;
begin
  perform clinic_reception.access(p_workspace, 'execute');
  select u.meter_after, o.completed_at, o.executed_by into v_after, v_at, v_by
    from clinic_reception.device_uses u join clinic_reception.orders o on o.id = u.order_id
   where u.workspace_id = p_workspace and u.device_id = p_device and u.meter_after is not null
     and (not u.no_meter or exists (select 1 from clinic_reception.no_meter_reviews r where r.order_id = u.order_id and r.status = 'fixed' and r.mode = 'meter'))
   order by o.completed_at desc nulls last, u.meter_after desc limit 1;
  select count(*) into nm from clinic_reception.device_uses u where u.workspace_id = p_workspace and u.device_id = p_device and u.no_meter;
  if v_after is null then return jsonb_build_object('device_id', p_device, 'meter_after', null, 'no_meter_sessions', nm); end if;
  return jsonb_build_object('device_id', p_device, 'meter_after', v_after, 'at', v_at, 'no_meter_sessions', nm,
    'by', (select coalesce(nullif(trim(to_jsonb(a)->>'name'), ''), 'موظف') from public.admins a where a.id = v_by));
end $$;

-- ---------------------------------------------------------------- the actions
create function public.clinic_reception_no_meter_review(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'::jsonb); me uuid := public.my_admin_id(); mgr boolean; ids uuid[]; k int; cnt int;
  u clinic_reception.device_uses%rowtype; o clinic_reception.orders%rowtype; x record;
  v_mode text; b numeric; a numeric; n numeric; ev text; why text; pp boolean; ap uuid; rid uuid; rnote text; rep jsonb;
  typed numeric; ni numeric; left_n numeric; cur numeric; who uuid; msg text; fno text; dname text; batch uuid := gen_random_uuid();
  reports int := 0; notes text[] := '{}'; first_at timestamptz;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجّل دخولك الأول'; end if;
  if p_action not in ('fix', 'ok', 'undo', 'ask') then raise exception 'إجراء مش معروف'; end if;
  mgr := clinic_reception.no_meter_manager(p_workspace);
  -- one session = one or more services executed together (same visit, same device)
  begin
    if jsonb_typeof(p->'order_ids') = 'array' then select array_agg(distinct (e #>> '{}')::uuid) into ids from jsonb_array_elements(p->'order_ids') e;
    else ids := array[(p->>'order_id')::uuid]; end if;
  exception when others then raise exception 'الجلسة مش موجودة'; end;
  cnt := coalesce(cardinality(ids), 0);
  if cnt = 0 or ids[1] is null then raise exception 'الجلسة مش موجودة'; end if;
  if cnt > 20 then raise exception 'خدمات كتير في جلسة واحدة'; end if;
  perform 1 from clinic_reception.device_uses where workspace_id = p_workspace and order_id = any(ids) and no_meter for update;
  if (select count(*) from clinic_reception.device_uses where workspace_id = p_workspace and order_id = any(ids) and no_meter) <> cnt then
    raise exception 'الجلسة مش موجودة'; end if;
  if (select count(distinct (u2.device_id, o2.visit_id)) from clinic_reception.device_uses u2 join clinic_reception.orders o2 on o2.id = u2.order_id
       where u2.order_id = any(ids)) > 1 then raise exception 'الخدمات دي مش من نفس الجلسة'; end if;

  if p_action = 'undo' then
    if exists (select 1 from unnest(ids) i where not exists (select 1 from clinic_reception.no_meter_reviews r where r.order_id = i)) then
      raise exception 'الجلسة دي لسه ما اتراجعتش'; end if;
    if not mgr and exists (select 1 from clinic_reception.no_meter_reviews r where r.order_id = any(ids) and r.reviewed_by <> me) then
      raise exception 'مش مسموح' using errcode = '42501'; end if;
    if exists (select 1 from clinic_reception.no_meter_reviews r where r.order_id = any(ids) and r.error_report_id is not null) then
      raise exception 'التصليح ده وصل الحسابات كبلاغ — كمّله من «طلبات مستنية موافقتك»'; end if;
    for x in select * from clinic_reception.no_meter_reviews r where r.order_id = any(ids) loop
      if x.status = 'fixed' then
        update clinic_reception.device_uses set meter_before = x.prev_meter_before, meter_after = x.prev_meter_after, no_meter_evidence = x.prev_evidence
         where workspace_id = p_workspace and order_id = x.order_id;
      end if;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'no_meter_undo', x.order_id, jsonb_build_object('status', x.status, 'pulses', x.pulses));
    end loop;
    delete from clinic_reception.no_meter_reviews where order_id = any(ids);
    return jsonb_build_object('ok', true, 'rows', (select jsonb_agg(clinic_reception.no_meter_row(i)) from unnest(ids) i));
  end if;

  if exists (select 1 from clinic_reception.no_meter_reviews r where r.order_id = any(ids)) then
    raise exception 'الجلسة دي اتراجعت قبل كده — رجّعها الأول بـ «تراجع» لو عايز تعدّلها'; end if;

  if p_action = 'fix' then
    if not mgr and exists (select 1 from unnest(ids) i where not exists (select 1 from clinic_reception.no_meter_asks k2
         where k2.order_id = i and k2.recipient_admin_id = me and k2.done_at is null)) then
      raise exception 'مش مسموح' using errcode = '42501'; end if;
    v_mode := p->>'mode';
    if v_mode = 'meter' then
      begin b := (p->>'meter_before')::numeric; a := (p->>'meter_after')::numeric; exception when others then raise exception 'قراية العداد لازم تبقى أرقام'; end;
      if b is null or a is null then raise exception 'اكتب العداد قبل الجلسة وبعدها'; end if;
      if b < 0 or b <> round(b, 3) or a <> round(a, 3) then raise exception 'قراية العداد لازم تبقى رقم موجب'; end if;
      if a <= b then raise exception 'العداد بعد الجلسة لازم يبقى أكبر من قبلها'; end if;
      n := a - b;
    elsif v_mode = 'count' then
      begin n := (p->>'pulses')::numeric; exception when others then raise exception 'عدد النبضات لازم يبقى رقم'; end;
      if n is null or n <= 0 or n <> round(n, 3) then raise exception 'عدد النبضات لازم يبقى أكبر من صفر'; end if;
      b := 0;
    else raise exception 'اختار: عندك قراية العداد ولا العدد بس'; end if;
    why := btrim(coalesce(p->>'reason', ''));
    if length(why) < 3 then raise exception 'اكتب السبب'; end if;
    if length(why) > 300 then raise exception 'السبب طويل — 300 حرف بالكتير'; end if;
    ev := nullif(btrim(coalesce(p->>'evidence', '')), '');
    if ev is not null then
      if split_part(ev, '/', 1) <> auth.uid()::text
         or not exists (select 1 from storage.objects so where so.bucket_id = 'shift-expense-receipts' and so.name = ev) then
        raise exception 'صورة شاشة الجهاز مش مرفوعة — ارفعها تاني أو احفظ من غيرها'; end if;
    end if;
    -- several services: the right total is shared like the employee shared it (the last one takes the rest), the counter is chained
    select sum(no_meter_pulses) into typed from clinic_reception.device_uses where order_id = any(ids);
    left_n := n; cur := b; k := 0;
    for x in select u2.*, o2.quantity o_qty, o2.snapshot o_snap, o2.visit_id o_visit from clinic_reception.device_uses u2
               join clinic_reception.orders o2 on o2.id = u2.order_id where u2.order_id = any(ids) order by u2.created_at, u2.order_id loop
      k := k + 1;
      if k = cnt then ni := left_n;
      elsif typed is null or typed = 0 then ni := round(n / cnt);
      else ni := round(n * x.no_meter_pulses / typed); end if;
      if ni <= 0 then raise exception 'العدد الصح قليل على عدد الخدمات اللي في الجلسة'; end if;
      left_n := left_n - ni;
      update clinic_reception.device_uses set meter_before = cur, meter_after = cur + ni, no_meter_evidence = coalesce(ev, no_meter_evidence) where id = x.id;
      pp := exists (select 1 from clinic_reception.laser_pulse_services lp where lp.service_code = x.o_snap->>'code');
      rid := null; rnote := null;
      if pp and ni is distinct from x.o_qty then
        select v.appointment_id into ap from clinic_reception.visits v where v.id = x.o_visit;
        if to_regprocedure('public.clinic_finance_corrections(text,jsonb,uuid)') is null or ap is null then
          rnote := 'مقدرتش أبعت الفاتورة للمراجعة — ابعتها من «في غلطة»';
        else
          begin
            rep := public.clinic_finance_corrections('report', jsonb_build_object('workspace_id', p_workspace, 'appointment_id', ap, 'kind', 'price',
              'description', left(format('جلسة ليزر من غير قراية عداد: %s — الفاتورة اتعملت على %s نبضة، والعدد الصح بعد التصليح %s نبضة (الخدمة سعرها بالنبضة). السبب: %s',
                coalesce(x.o_snap->>'name', 'خدمة'), clinic_reception.no_meter_num(x.o_qty), clinic_reception.no_meter_num(ni), why), 500)), null);
            rid := nullif(rep->>'id', '')::uuid;
          exception when others then rnote := sqlerrm; end;
        end if;
        if rid is not null then reports := reports + 1; end if;
        if rnote is not null then notes := notes || rnote; end if;
      end if;
      insert into clinic_reception.no_meter_reviews(order_id, workspace_id, status, mode, typed_pulses, pulses, meter_before, meter_after, evidence, reason,
          billed, per_pulse, error_report_id, report_note, prev_meter_before, prev_meter_after, prev_evidence, reviewed_by)
        values (x.order_id, p_workspace, 'fixed', v_mode, x.no_meter_pulses, ni, case when v_mode = 'meter' then cur end, case when v_mode = 'meter' then cur + ni end,
          ev, why, x.o_qty, pp, rid, left(rnote, 300), x.meter_before, x.meter_after, x.no_meter_evidence, me);
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'no_meter_fix', x.order_id, jsonb_build_object('mode', v_mode, 'pulses', ni, 'typed', x.no_meter_pulses,
          'meter_before', cur, 'meter_after', cur + ni, 'evidence', ev is not null, 'reason', why, 'per_pulse', pp, 'billed', x.o_qty, 'report', rid));
      cur := cur + ni;
    end loop;
    update clinic_reception.no_meter_asks set done_at = now() where order_id = any(ids) and done_at is null;
    return jsonb_build_object('ok', true, 'pulses', n, 'typed', typed, 'reports', reports, 'report_note', array_to_string(notes, ' · '),
      'rows', (select jsonb_agg(clinic_reception.no_meter_row(i)) from unnest(ids) i));

  elsif p_action = 'ok' then
    if not mgr then raise exception 'مش مسموح' using errcode = '42501'; end if;
    insert into clinic_reception.no_meter_reviews(order_id, workspace_id, status, typed_pulses, pulses, billed, per_pulse, reviewed_by)
      select u2.order_id, p_workspace, 'ok', u2.no_meter_pulses, u2.no_meter_pulses, o2.quantity,
             exists (select 1 from clinic_reception.laser_pulse_services lp where lp.service_code = o2.snapshot->>'code'), me
        from clinic_reception.device_uses u2 join clinic_reception.orders o2 on o2.id = u2.order_id where u2.order_id = any(ids);
    update clinic_reception.no_meter_asks set done_at = now() where order_id = any(ids) and done_at is null;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      select p_workspace, me, 'no_meter_ok', u2.order_id, jsonb_build_object('pulses', u2.no_meter_pulses) from clinic_reception.device_uses u2 where u2.order_id = any(ids);
    return jsonb_build_object('ok', true, 'rows', (select jsonb_agg(clinic_reception.no_meter_row(i)) from unnest(ids) i));

  else -- ask
    if not mgr then raise exception 'مش مسموح' using errcode = '42501'; end if;
    select coalesce(u2.no_meter_by, o2.executed_by), u2.device_id, o2.visit_id, coalesce(u2.no_meter_at, o2.completed_at)
      into who, u.device_id, o.visit_id, first_at
      from clinic_reception.device_uses u2 join clinic_reception.orders o2 on o2.id = u2.order_id where u2.order_id = any(ids) order by u2.created_at limit 1;
    if who is null or not exists (select 1 from public.admins where id = who and active) then raise exception 'الموظف اللي نفّذ الجلسة مش موجود'; end if;
    if who = me then raise exception 'إنت اللي نفّذت الجلسة دي — كمّلها بنفسك'; end if;
    if exists (select 1 from clinic_reception.no_meter_asks k2 where k2.order_id = any(ids) and k2.done_at is null) then
      raise exception 'اتطلب من الموظف قبل كده ولسه ما ردّش'; end if;
    select pt.file_no into fno from clinic_reception.visits v join clinic_reception.patients pt on pt.id = v.patient_id where v.id = o.visit_id;
    select d.name into dname from clinic_reception.devices d where d.id = u.device_id;
    msg := left(format('%s طالب منك تكمّل قراية العداد أو صورة الجهاز لجلسة %s يوم %s%s — من «جلسات ليزر من غير قراية عداد» في الاستقبال',
      clinic_reception.no_meter_name(me), coalesce(dname, 'ليزر'), to_char(first_at at time zone 'Africa/Cairo', 'DD/MM'),
      case when fno is not null then ' (ملف ' || fno || ')' else '' end), 300);
    insert into clinic_reception.no_meter_asks(workspace_id, order_id, recipient_admin_id, message, asked_by, batch)
      select p_workspace, i, who, msg, me, batch from unnest(ids) i;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      select p_workspace, me, 'no_meter_ask', i, jsonb_build_object('to', who) from unnest(ids) i;
    return jsonb_build_object('ok', true, 'to', clinic_reception.no_meter_name(who), 'rows', (select jsonb_agg(clinic_reception.no_meter_row(i)) from unnest(ids) i));
  end if;
end $$;
revoke all on function public.clinic_reception_no_meter_review(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_no_meter_review(uuid, text, jsonb) to authenticated;

-- ---------------------------------------------------------------- the 🔔 bell (same merge pattern as 20261209200000)
create function clinic_reception.no_meter_ask_feed() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); out_rows jsonb; rd text[] := '{}';
begin
  if me is null then return '[]'::jsonb; end if;
  if to_regclass('public.personal_notice_reads') is not null then
    execute 'select coalesce(array_agg(notice_key), ''{}'') from public.personal_notice_reads where admin_id = $1 and notice_key like ''nma:%''' into rd using me; end if;
  select coalesce(jsonb_agg(jsonb_build_object('key', 'nma:' || k.id, 'type', 'tab', 'id', 'reception_services', 'at', k.asked_at,
           'native_read', false, 'message', '📟 ' || k.message,
           'read', k.done_at is not null or ('nma:' || k.id) = any(rd)) order by k.asked_at desc), '[]'::jsonb)
    into out_rows
    from (select distinct on (batch) id, message, asked_at, done_at from clinic_reception.no_meter_asks
           where recipient_admin_id = me and asked_at > now() - interval '14 days' order by batch, asked_at) k;
  return out_rows;
end $$;
create function clinic_reception.no_meter_ask_inbox_merge(base jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare extra jsonb; all_rows jsonb; unread integer;
begin
  begin extra := clinic_reception.no_meter_ask_feed(); exception when others then return base; end;
  if base is null or jsonb_typeof(base->'notices') <> 'array' or extra is null or jsonb_array_length(extra) = 0 then return base; end if;
  with all_notices as (select value n from jsonb_array_elements(base->'notices') union all select value from jsonb_array_elements(extra)),
  latest as (select n from all_notices order by (n->>'at')::timestamptz desc limit 80)
  select coalesce(jsonb_agg(n order by (n->>'at')::timestamptz desc), '[]'), count(*) filter (where not coalesce((n->>'read')::boolean, false)) into all_rows, unread from latest;
  return base || jsonb_build_object('notices', all_rows, 'unread', unread,
    'limited', coalesce((base->>'limited')::boolean, false) or jsonb_array_length(base->'notices') + jsonb_array_length(extra) > 80);
end $$;
revoke all on function clinic_reception.no_meter_ask_feed(), clinic_reception.no_meter_ask_inbox_merge(jsonb) from public, anon, authenticated;
do $$ begin
  if to_regclass('public.personal_notice_reads') is null then raise notice 'personal home inbox not installed: no «اطلب من» notices in the bell'; return; end if;
  if to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null then
    alter function clinic_finance.home_inbox_before_unread_daily() rename to home_inbox_before_no_meter_asks;
    execute $f$create function clinic_finance.home_inbox_before_unread_daily() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select clinic_reception.no_meter_ask_inbox_merge(clinic_finance.home_inbox_before_no_meter_asks())'$f$;
    revoke all on function clinic_finance.home_inbox_before_unread_daily(), clinic_finance.home_inbox_before_no_meter_asks() from public, anon, authenticated;
  elsif to_regprocedure('public.personal_home_inbox()') is not null then
    alter function public.personal_home_inbox() rename to home_inbox_before_no_meter_asks;
    alter function public.home_inbox_before_no_meter_asks() set schema clinic_finance;
    execute $f$create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select clinic_reception.no_meter_ask_inbox_merge(clinic_finance.home_inbox_before_no_meter_asks())'$f$;
    revoke all on function public.personal_home_inbox(), clinic_finance.home_inbox_before_no_meter_asks() from public, anon, authenticated;
    grant execute on function public.personal_home_inbox() to authenticated;
  else raise notice 'personal home inbox not installed: no «اطلب من» notices in the bell'; end if;
end $$;

-- <<< body <<<
create temp table nmf_live(n serial, step text, ok boolean, detail text);
do $$ declare w uuid; mgr uuid; emp uuid; r jsonb; dv uuid; ok boolean;
begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select a.user_id into mgr from public.admins a where a.active and a.user_id is not null and a.role in ('super_admin', 'financial_manager') order by a.role = 'super_admin' desc limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.user_id into emp
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  select d.id into dv from clinic_reception.devices d where d.workspace_id = w and d.meter_kind <> 'none' limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mgr, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mgr::text, true);
  r := public.clinic_reception_no_meter_sessions(w);
  insert into nmf_live(step, ok, detail) values ('manager report', (r->>'allowed')::boolean and jsonb_typeof(r->'rows') = 'array', 'rows ' || jsonb_array_length(r->'rows'));
  if dv is not null then r := public.clinic_reception_device_last_reading(w, dv);
    insert into nmf_live(step, ok, detail) values ('last reading answers', true, coalesce(r::text, 'null')); end if;
  r := public.personal_home_inbox();
  insert into nmf_live(step, ok, detail) values ('bell builds', r is not null, left(coalesce(r::text, ''), 80));
  if emp is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', emp, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', emp::text, true);
    r := public.clinic_reception_no_meter_sessions(w);
    insert into nmf_live(step, ok, detail) values ('non-manager report', not (r->>'allowed')::boolean and jsonb_array_length(r->'asked') = 0, r::text);
    ok := false; begin perform public.clinic_reception_no_meter_review(w, 'ok', jsonb_build_object('order_ids', jsonb_build_array(gen_random_uuid())));
    exception when others then ok := true; end;
    insert into nmf_live(step, ok, detail) values ('non-manager «كله تمام» refused', ok, '');
  end if;
end $$;
select * from nmf_live order by n;
rollback;
