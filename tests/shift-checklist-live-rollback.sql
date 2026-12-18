-- Live dry-run of 20261218900000_shift_checklist — ONE transaction ending in ROLLBACK (nothing kept).
-- As a plain RECEPTION member of a LIVE workspace: the card answers (show, 7 or 8 tasks, list morning/evening by the 16:00 cutoff),
-- every automatic source answers without error, a manual task ticks and unticks, an automatic one refuses the tick; as an active
-- account with no reception / customer service role: no card and the tick is refused; as a super admin / general manager:
-- follow-up of the last 7 days and the editor list answer, the reception account is refused both; anon has no execute and
-- authenticated cannot call the internal functions. Output: one table + «999 all checks».
begin;
set local statement_timeout = '120s';
create temp table sc_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table sc_ctx(k text primary key, v text) on commit drop;
do $pre$
declare cu uuid; mg uuid; nu uuid;
begin
  select xr_a.user_id into cu from public.admins xr_a
    join clinic_reception.members m on m.admin_id = xr_a.id join clinic_reception.workspaces w on w.id = m.workspace_id and w.mode = 'live'
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','owner'))
   order by xr_a.created_at limit 1;
  select a.user_id into mg from public.admins a where a.active and a.user_id is not null and a.role in ('super_admin','general_manager') order by a.created_at limit 1;
  select a.user_id into nu from public.admins a where a.active and a.user_id is not null and a.role not in ('reception','customer_service','super_admin','general_manager')
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('reception','customer_service','super_admin','general_manager','owner'))
   order by a.created_at limit 1;
  insert into sc_ctx values ('cu', cu), ('mg', mg), ('nu', nu);
  insert into sc_res(chk, ok, detail) values ('00 fixture (plain reception of a live workspace + a manager + an account with neither role)',
    cu is not null and mg is not null and nu is not null, '');
end $pre$;

-- >>> body >>>
do $$ begin
  if to_regclass('public.shift_checklist_tasks') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.business_day(timestamptz)') is null or to_regprocedure('public.has_role(text)') is null then
    raise exception 'clinic_reception.business_day / public.has_role غير موجودة'; end if;
end $$;

create table public.shift_checklist_settings(
  id boolean primary key default true check (id),
  evening_from time not null default '16:00',
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now());
insert into public.shift_checklist_settings(id) values (true);

create table public.shift_checklist_tasks(
  id uuid primary key default gen_random_uuid(),
  list text not null check (list in ('morning','evening','treasury')),
  title text not null check (length(btrim(title)) between 2 and 120),
  mode text not null check (mode in ('auto','manual')),
  source text check (source in ('cases','doctors_arrived','confirm_today','confirm_tomorrow','archive','usage_yesterday','supplies_today',
                                'doctor_accounts','platforms','day_closed','social_replies')),
  open_target text check (open_target in ('journey','appointments','patients','visits','operations','leads','comments','archive','accounting')),
  weekdays smallint[] check (weekdays is null or (weekdays <@ array[0,1,2,3,4,5,6]::smallint[] and cardinality(weekdays) between 1 and 7)),
  position int not null default 0,
  hidden_at timestamptz, hidden_by uuid references public.admins(id),
  created_by uuid references public.admins(id), created_at timestamptz not null default now(),
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now(),
  check ((mode = 'auto') = (source is not null)));
create index shift_checklist_tasks_list on public.shift_checklist_tasks(list, position);

create table public.shift_checklist_ticks(
  task_id uuid not null references public.shift_checklist_tasks(id),
  work_day date not null,
  admin_id uuid not null references public.admins(id),
  note text check (note is null or length(note) <= 300),
  done_at timestamptz not null default now(),
  primary key (task_id, work_day, admin_id));
create index shift_checklist_ticks_day on public.shift_checklist_ticks(work_day, admin_id);

alter table public.shift_checklist_settings enable row level security;
alter table public.shift_checklist_tasks enable row level security;
alter table public.shift_checklist_ticks enable row level security;
revoke all on public.shift_checklist_settings, public.shift_checklist_tasks, public.shift_checklist_ticks from public, anon, authenticated;

insert into public.shift_checklist_tasks(list, title, mode, source, open_target, position) values
  ('morning','تسجيل الحالات','auto','cases','journey',1),
  ('morning','التأكيد على حضور الأطباء','auto','doctors_arrived','journey',2),
  ('morning','التأكيد على المرضى','auto','confirm_today','appointments',3),
  ('morning','تسجيل الأرشيف','auto','archive','archive',4),
  ('morning','تسجيل المستلزمات الطبية المستخدمة أمس غير المحتسبة على المريض','auto','usage_yesterday','operations',5),
  ('morning','إرسال الرسائل الدعائية للمرضى','manual',null,null,6),
  ('morning','الرد على إعلانات واتساب وفيسبوك والتعليقات','auto','social_replies','comments',7),
  ('evening','تسجيل الحالات','auto','cases','journey',1),
  ('evening','التأكيد على مرضى الغد','auto','confirm_tomorrow','appointments',2),
  ('evening','حساب الأطباء (يشمل التجميل والليزر)','auto','doctor_accounts','operations',3),
  ('evening','صرف المنصات','auto','platforms','operations',4),
  ('evening','تقفيل اليوم','auto','day_closed','operations',5),
  ('evening','الرد على المرضى','manual',null,null,6),
  ('evening','تسجيل المستلزمات الطبية المستخدمة اليوم المحتسبة على المريض','auto','supplies_today','visits',7),
  ('evening','الرد على إعلانات واتساب وفيسبوك والتعليقات','auto','social_replies','comments',8);

-- ---------- internal: one automatic source for one employee on one work day ----------
create function public.shift_checklist_eval(p_source text, p_day date, p_admin uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare n int := 0; m int := 0; ok boolean := false; sub text; today date := clinic_reception.business_day(now());
  ws uuid[] := array(select w.id from clinic_reception.workspaces w where w.mode = 'live' and not coalesce(w.training, false));
begin
  if p_source = 'cases' then
    select count(*) into n from clinic_reception.visits v
     where v.workspace_id = any(ws) and v.opened_by = p_admin and clinic_reception.business_day(v.opened_at) = p_day;
    ok := n > 0; sub := case when n > 0 then n || ' حالة مسجّلة' else 'لم تُسجَّل حالات بعد' end;
  elsif p_source = 'doctors_arrived' then
    select count(distinct a.provider_id) into n from clinic_reception.appointments a
     where a.workspace_id = any(ws) and a.provider_id is not null and a.status <> 'cancelled'
       and clinic_reception.business_day(a.starts_at) = p_day and (p_day < today or a.starts_at <= now());
    if to_regclass('clinic_reception.doctor_sessions') is not null then
      execute 'select count(distinct a.provider_id) from clinic_reception.appointments a
                where a.workspace_id = any($1) and a.provider_id is not null and a.status <> ''cancelled''
                  and clinic_reception.business_day(a.starts_at) = $2 and ($2 < $3 or a.starts_at <= now())
                  and exists (select 1 from clinic_reception.doctor_sessions s where s.workspace_id = a.workspace_id and s.provider_id = a.provider_id
                               and s.session_date = $2 and (s.arrived_at is not null or s.status in (''arrived'',''started'',''ended'')))'
        into m using ws, p_day, today;
    end if;
    ok := m >= n; sub := case when n = 0 then 'لا يوجد أطباء بحجوزات حتى الآن' else m || ' من ' || n || ' حضروا' end;
  elsif p_source in ('confirm_today','confirm_tomorrow') then
    select count(*) filter (where a.confirmed_at is null), count(*) into n, m from clinic_reception.appointments a
     where a.workspace_id = any(ws) and a.status not in ('cancelled','arrived','completed')
       and a.created_at < a.starts_at - interval '2 hours'
       and clinic_reception.business_day(a.starts_at) = p_day + case when p_source = 'confirm_tomorrow' then 1 else 0 end;
    ok := n = 0; sub := case when m = 0 then 'لا توجد حجوزات تحتاج تأكيدًا' when n = 0 then 'كل الحجوزات مؤكَّدة (' || m || ')' else n || ' من ' || m || ' لم تُؤكَّد بعد' end;
  elsif p_source = 'archive' then
    select count(*) into n from public.patient_files f where f.uploaded_by = p_admin and clinic_reception.business_day(f.uploaded_at) = p_day;
    ok := n > 0; sub := case when n > 0 then n || ' مستند مرفوع' else 'لم يُرفع شيء بعد' end;
  elsif p_source = 'usage_yesterday' then
    select count(*) filter (where vu.order_id is null and not exists (select 1 from clinic_reception.movements mv
              where mv.workspace_id = v.workspace_id and mv.source_id = od.id and mv.kind = 'included')), count(*) into n, m
      from clinic_reception.visits v join clinic_reception.orders od on od.visit_id = v.id and od.status <> 'cancelled'
      left join clinic_reception.visit_usage vu on vu.order_id = od.id
     where v.workspace_id = any(ws) and (v.opened_at at time zone 'Africa/Cairo')::date = p_day - 1;
    ok := n = 0; sub := case when m = 0 then 'لا توجد خدمات أمس' when n = 0 then 'كل خدمات أمس مسجّلة' else n || ' خدمة من أمس بلا مستلزمات مسجّلة' end;
  elsif p_source = 'supplies_today' then
    if to_regprocedure('clinic_reception.visit_missing_billable(uuid)') is not null then
      execute 'select count(*) from clinic_reception.visits v where v.workspace_id = any($1) and clinic_reception.business_day(v.opened_at) = $2
                 and coalesce(jsonb_array_length(clinic_reception.visit_missing_billable(v.id)), 0) > 0' into n using ws, p_day;
    end if;
    ok := n = 0; sub := case when n = 0 then 'لا توجد زيارات ناقصة المستلزمات' else n || ' زيارة ناقصة المستلزمات' end;
  elsif p_source = 'doctor_accounts' then
    select count(distinct a.provider_id), count(distinct a.provider_id) filter (where not exists (
             select 1 from clinic_finance.desk_payouts dp where dp.workspace_id = a.workspace_id and dp.provider_id = a.provider_id
                and clinic_reception.business_day(dp.created_at) = p_day)) into m, n
      from clinic_reception.appointments a
     where a.workspace_id = any(ws) and a.provider_id is not null and a.status in ('arrived','completed')
       and clinic_reception.business_day(a.starts_at) = p_day;
    ok := n = 0; sub := case when m = 0 then 'لا يوجد أطباء بحالات اليوم' when n = 0 then 'تم طلب حساب كل الأطباء (' || m || ')' else n || ' من ' || m || ' أطباء لم يُطلب حسابهم' end;
  elsif p_source = 'platforms' then
    ok := exists (select 1 from clinic_finance.platform_handovers h where clinic_reception.business_day(h.created_at) = p_day);
    if not ok and exists (select 1 from clinic_reception.shifts s where s.cashier_id = p_admin and clinic_reception.business_day(s.opened_at) = p_day)
       and not exists (select 1 from clinic_reception.shifts s where s.cashier_id = p_admin and s.status = 'open' and clinic_reception.business_day(s.opened_at) = p_day) then
      ok := true; sub := 'لا توجد مبالغ منصات اليوم';
    else sub := case when ok then 'تم تسليم المنصات' else 'يتم مع تقفيل الدرج' end; end if;
  elsif p_source = 'day_closed' then
    select count(*), count(*) filter (where s.status = 'open') into m, n from clinic_reception.shifts s
     where s.cashier_id = p_admin and clinic_reception.business_day(s.opened_at) = p_day;
    ok := m > 0 and n = 0; sub := case when m = 0 then 'لم تُفتح وردية' when n = 0 then 'الوردية مقفولة' else 'الوردية مفتوحة' end;
  elsif p_source = 'social_replies' then
    if to_regclass('public.social_comments') is not null then
      execute 'select count(*) from public.social_comments c where c.status = ''new'' and clinic_reception.business_day(c.commented_at) = $1' into n using p_day;
    end if;
    ok := n = 0; sub := case when n = 0 then 'لا توجد تعليقات بلا رد' else n || ' تعليق بلا رد' end;
  else
    raise exception 'مصدر غير معروف';
  end if;
  return jsonb_build_object('done', ok, 'sub', sub);
end $$;

-- ---------- internal: one employee's list on one work day ----------
create function public.shift_checklist_state(p_admin uuid, p_day date, p_list text) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare out jsonb := '[]'; t record; e jsonb; k record; dow smallint := extract(dow from p_day)::smallint;
begin
  for t in select * from public.shift_checklist_tasks x
            where x.list = p_list and (x.hidden_at is null or clinic_reception.business_day(x.hidden_at) > p_day)
              and x.created_at < (p_day + 1)::timestamp at time zone 'Africa/Cairo' + interval '4 hours'
              and (x.weekdays is null or dow = any(x.weekdays))
            order by x.position, x.created_at loop
    if t.mode = 'auto' then
      e := public.shift_checklist_eval(t.source, p_day, p_admin);
      out := out || jsonb_build_object('id', t.id, 'title', t.title, 'mode', 'auto', 'open', t.open_target,
                                       'state', case when (e->>'done')::boolean then 'auto' else 'none' end, 'sub', e->>'sub');
    else
      select * into k from public.shift_checklist_ticks c where c.task_id = t.id and c.work_day = p_day and c.admin_id = p_admin;
      out := out || jsonb_build_object('id', t.id, 'title', t.title, 'mode', 'manual', 'open', t.open_target,
                                       'state', case when k.task_id is not null then 'manual' else 'none' end,
                                       'at', k.done_at, 'note', k.note);
    end if;
  end loop;
  return out;
end $$;

-- ---------- the caller's card ----------
create function public.shift_checklist_mine() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); d date := clinic_reception.business_day(now()); cut time; sh record; lst text; tasks jsonb;
begin
  if me is null or not (public.has_role('reception') or public.has_role('customer_service')) then return jsonb_build_object('show', false); end if;
  select evening_from into cut from public.shift_checklist_settings;
  select s.opened_at, s.status into sh from clinic_reception.shifts s
   where s.cashier_id = me and clinic_reception.business_day(s.opened_at) = d order by s.opened_at limit 1;
  lst := case when ((coalesce(sh.opened_at, now()) at time zone 'Africa/Cairo')::time >= cut) then 'evening' else 'morning' end;
  tasks := public.shift_checklist_state(me, d, lst);
  return jsonb_build_object('show', jsonb_array_length(tasks) > 0, 'day', d, 'list', lst, 'evening_from', to_char(cut, 'HH24:MI'),
    'opened_at', sh.opened_at, 'shift_open', exists (select 1 from clinic_reception.shifts s where s.cashier_id = me and s.status = 'open'),
    'done', (select count(*) from jsonb_array_elements(tasks) x where x->>'state' <> 'none'), 'total', jsonb_array_length(tasks), 'tasks', tasks);
end $$;

-- ---------- manual tick (own, today, manual tasks of the caller's list only) ----------
create function public.shift_checklist_tick(p_task uuid, p_done boolean, p_note text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); d date := clinic_reception.business_day(now()); cur jsonb := public.shift_checklist_mine(); t record;
begin
  if not coalesce((cur->>'show')::boolean, false) then raise exception 'ليس لديك قائمة مهام' using errcode = '42501'; end if;
  select * into t from public.shift_checklist_tasks x where x.id = p_task;
  if not found or t.hidden_at is not null or t.list <> cur->>'list'
     or not exists (select 1 from jsonb_array_elements(cur->'tasks') x where x->>'id' = p_task::text) then
    raise exception 'المهمة ليست في قائمتك اليوم' using hint = 'stale'; end if;
  if t.mode <> 'manual' then raise exception 'هذه المهمة يحددها النظام تلقائيًا'; end if;
  if p_done then
    insert into public.shift_checklist_ticks(task_id, work_day, admin_id, note) values (p_task, d, me, nullif(btrim(coalesce(p_note, '')), ''))
      on conflict (task_id, work_day, admin_id) do update set note = excluded.note, done_at = now();
  else
    delete from public.shift_checklist_ticks c where c.task_id = p_task and c.work_day = d and c.admin_id = me;
  end if;
  return public.shift_checklist_mine();
end $$;

-- ---------- managers: follow-up per employee per work day ----------
create function public.shift_checklist_followup(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare today date := clinic_reception.business_day(now()); cut time; r record; tasks jsonb; out jsonb := '[]';
begin
  if not (public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('owner')) then
    raise exception 'ليس لديك صلاحية متابعة مهام الشيفتات' using errcode = '42501'; end if;
  if p_from is null or p_to is null or p_from > p_to or p_to > today or p_to - p_from > 13 then raise exception 'اختر فترة حتى 14 يومًا تنتهي اليوم أو قبله'; end if;
  select evening_from into cut from public.shift_checklist_settings;
  for r in select distinct on (s.cashier_id, clinic_reception.business_day(s.opened_at))
                  s.cashier_id, clinic_reception.business_day(s.opened_at) d, s.opened_at, a.name
             from clinic_reception.shifts s join public.admins a on a.id = s.cashier_id
             join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live' and not coalesce(w.training, false)
            where clinic_reception.business_day(s.opened_at) between p_from and p_to
            order by s.cashier_id, clinic_reception.business_day(s.opened_at), s.opened_at loop
    tasks := public.shift_checklist_state(r.cashier_id, r.d,
               case when (r.opened_at at time zone 'Africa/Cairo')::time >= cut then 'evening' else 'morning' end);
    out := out || jsonb_build_object('day', r.d, 'admin_id', r.cashier_id, 'name', r.name,
      'list', case when (r.opened_at at time zone 'Africa/Cairo')::time >= cut then 'evening' else 'morning' end,
      'opened_at', r.opened_at, 'done', (select count(*) from jsonb_array_elements(tasks) x where x->>'state' <> 'none'),
      'total', jsonb_array_length(tasks), 'tasks', tasks);
  end loop;
  return jsonb_build_object('from', p_from, 'to', p_to, 'today', today, 'rows', out);
end $$;

-- ---------- managers: the lists and the cutoff ----------
create function public.shift_checklist_admin(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v_id uuid; v_mode text; v_src text; v_list text; v_days smallint[]; v_pos int; o record;
begin
  if me is null or not (public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('owner')) then
    raise exception 'ليس لديك صلاحية تعديل قوائم المهام' using errcode = '42501'; end if;
  p := coalesce(p, '{}');
  if p_action = 'save' then
    v_id := nullif(p->>'id', '')::uuid; v_mode := p->>'mode'; v_src := nullif(p->>'source', ''); v_list := p->>'list';
    if v_mode = 'manual' then v_src := null; end if;
    if jsonb_typeof(p->'weekdays') = 'array' and jsonb_array_length(p->'weekdays') between 1 and 6 then
      v_days := array(select distinct x::smallint from jsonb_array_elements_text(p->'weekdays') x order by 1); end if;
    if v_id is null then
      select coalesce(max(position), 0) + 1 into v_pos from public.shift_checklist_tasks where list = v_list;
      insert into public.shift_checklist_tasks(list, title, mode, source, open_target, weekdays, position, created_by, updated_by)
        values (v_list, btrim(p->>'title'), v_mode, v_src, nullif(p->>'open', ''), v_days, v_pos, me, me) returning id into v_id;
    else
      update public.shift_checklist_tasks set title = btrim(p->>'title'), mode = v_mode, source = v_src, open_target = nullif(p->>'open', ''),
             weekdays = v_days, updated_by = me, updated_at = now()
       where id = v_id and hidden_at is null;
      if not found then raise exception 'المهمة غير موجودة' using hint = 'stale'; end if;
    end if;
  elsif p_action in ('hide','restore') then
    update public.shift_checklist_tasks set hidden_at = case when p_action = 'hide' then now() end,
           hidden_by = case when p_action = 'hide' then me end, updated_by = me, updated_at = now()
     where id = (p->>'id')::uuid and (hidden_at is null) = (p_action = 'hide');
    if not found then raise exception 'المهمة غير موجودة' using hint = 'stale'; end if;
  elsif p_action = 'move' then
    select * into o from public.shift_checklist_tasks where id = (p->>'id')::uuid and hidden_at is null;
    if not found then raise exception 'المهمة غير موجودة' using hint = 'stale'; end if;
    with sw as (select x.id, x.position from public.shift_checklist_tasks x
                 where x.list = o.list and x.hidden_at is null and x.id <> o.id
                   and case when p->>'dir' = 'up' then x.position < o.position else x.position > o.position end
                 order by case when p->>'dir' = 'up' then -x.position else x.position end limit 1)
    update public.shift_checklist_tasks t set position = case when t.id = o.id then sw.position else o.position end, updated_by = me, updated_at = now()
      from sw where t.id in (o.id, sw.id);
  elsif p_action = 'settings' then
    update public.shift_checklist_settings set evening_from = (p->>'evening_from')::time, updated_by = me, updated_at = now();
  elsif p_action <> 'list' then
    raise exception 'إجراء غير معروف';
  end if;
  return jsonb_build_object(
    'evening_from', (select to_char(evening_from, 'HH24:MI') from public.shift_checklist_settings),
    'tasks', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'list', t.list, 'title', t.title, 'mode', t.mode, 'source', t.source,
                'open', t.open_target, 'weekdays', t.weekdays, 'position', t.position, 'hidden', t.hidden_at is not null)
                order by t.list, t.hidden_at is not null, t.position, t.created_at), '[]') from public.shift_checklist_tasks t));
end $$;

revoke all on function public.shift_checklist_eval(text, date, uuid) from public, anon, authenticated;
revoke all on function public.shift_checklist_state(uuid, date, text) from public, anon, authenticated;
revoke all on function public.shift_checklist_mine() from public, anon;
grant execute on function public.shift_checklist_mine() to authenticated;
revoke all on function public.shift_checklist_tick(uuid, boolean, text) from public, anon;
grant execute on function public.shift_checklist_tick(uuid, boolean, text) to authenticated;
revoke all on function public.shift_checklist_followup(date, date) from public, anon;
grant execute on function public.shift_checklist_followup(date, date) to authenticated;
revoke all on function public.shift_checklist_admin(text, jsonb) from public, anon;
grant execute on function public.shift_checklist_admin(text, jsonb) to authenticated;
-- <<< body <<<

create function pg_temp.sc_as(u uuid, q text) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  perform set_config('role', 'authenticated', true);
  execute q into r;
  perform set_config('role', 'postgres', true); return r;
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 140)); end $f$;
do $chk$
declare cu uuid := (select v from sc_ctx where k = 'cu'); mg uuid := (select v from sc_ctx where k = 'mg'); nu uuid := (select v from sc_ctx where k = 'nu');
  r jsonb; man text; aut text; d date := clinic_reception.business_day(now());
begin
  r := pg_temp.sc_as(cu, 'select public.shift_checklist_mine()');
  insert into sc_res(chk, ok, detail) values ('01 reception: the card answers (7 morning / 8 evening)',
    (r->>'show')::boolean and ((r->>'list' = 'morning' and (r->>'total')::int = 7) or (r->>'list' = 'evening' and (r->>'total')::int = 8)), left(r::text, 140));
  insert into sc_res(chk, ok, detail) values ('02 every automatic source answers (state + sub)',
    not (r ? 'error') and not exists (select 1 from jsonb_array_elements(r->'tasks') t where t->>'mode' = 'auto' and (t->>'sub' is null or t->>'state' not in ('auto','none'))),
    (select string_agg(t->>'title' || ': ' || coalesce(t->>'sub', '?'), ' | ') from jsonb_array_elements(r->'tasks') t where t->>'mode' = 'auto'));
  -- every source, also the other list's, for this account today
  insert into sc_res(chk, ok, detail) values ('03 the other list answers too (internal, as the owner)',
    jsonb_array_length(public.shift_checklist_state((select id from public.admins where user_id = cu), d, case when r->>'list' = 'morning' then 'evening' else 'morning' end)) in (7, 8), '');
  select t->>'id' into man from jsonb_array_elements(r->'tasks') t where t->>'mode' = 'manual' limit 1;
  select t->>'id' into aut from jsonb_array_elements(r->'tasks') t where t->>'mode' = 'auto' limit 1;
  r := pg_temp.sc_as(cu, format('select public.shift_checklist_tick(%L, true, %L)', man, 'اختبار — يتراجع'));
  insert into sc_res(chk, ok, detail) values ('04 reception: manual task ticks (own row, today)',
    exists (select 1 from jsonb_array_elements(r->'tasks') t where t->>'id' = man and t->>'state' = 'manual')
    and exists (select 1 from public.shift_checklist_ticks k join public.admins a on a.id = k.admin_id where a.user_id = cu and k.work_day = d), left(r::text, 120));
  r := pg_temp.sc_as(cu, format('select public.shift_checklist_tick(%L, false, null)', man));
  insert into sc_res(chk, ok, detail) values ('05 reception: untick', exists (select 1 from jsonb_array_elements(r->'tasks') t where t->>'id' = man and t->>'state' = 'none'), '');
  r := pg_temp.sc_as(cu, format('select public.shift_checklist_tick(%L, true, null)', aut));
  insert into sc_res(chk, ok, detail) values ('06 reception: an automatic task refuses the tick', r ? 'error', left(r::text, 120));
  r := pg_temp.sc_as(nu, 'select public.shift_checklist_mine()');
  insert into sc_res(chk, ok, detail) values ('07 no reception role: no card', r->>'show' = 'false', left(r::text, 80));
  r := pg_temp.sc_as(nu, format('select public.shift_checklist_tick(%L, true, null)', man));
  insert into sc_res(chk, ok, detail) values ('08 no reception role: tick refused', r ? 'error', left(r::text, 80));
  r := pg_temp.sc_as(mg, format('select public.shift_checklist_followup(%L::date, %L::date)', d - 6, d));
  insert into sc_res(chk, ok, detail) values ('09 manager: follow-up of 7 days answers', jsonb_typeof(r->'rows') = 'array',
    'rows ' || coalesce(jsonb_array_length(r->'rows')::text, left(r::text, 120)));
  r := pg_temp.sc_as(mg, 'select public.shift_checklist_admin(''list'', ''{}'')');
  insert into sc_res(chk, ok, detail) values ('10 manager: editor list (15 tasks, 16:00)', jsonb_array_length(r->'tasks') = 15 and r->>'evening_from' = '16:00', left(r::text, 80));
  r := pg_temp.sc_as(cu, format('select public.shift_checklist_followup(%L::date, %L::date)', d, d));
  insert into sc_res(chk, ok, detail) values ('11 reception: follow-up refused', r ? 'error', left(r::text, 80));
  r := pg_temp.sc_as(cu, 'select public.shift_checklist_admin(''list'', ''{}'')');
  insert into sc_res(chk, ok, detail) values ('12 reception: editor refused', r ? 'error', left(r::text, 80));
  insert into sc_res(chk, ok, detail) values ('13 grants: anon none; internal functions not for authenticated',
    not has_function_privilege('anon', 'public.shift_checklist_mine()', 'execute')
    and not has_function_privilege('authenticated', 'public.shift_checklist_eval(text,date,uuid)', 'execute')
    and not has_function_privilege('authenticated', 'public.shift_checklist_state(uuid,date,text)', 'execute')
    and not has_table_privilege('authenticated', 'public.shift_checklist_ticks', 'select'), '');
end $chk$;

insert into sc_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where ok) || '/' || count(*) from sc_res;
select n, ok, chk, detail from sc_res order by n;
rollback;
