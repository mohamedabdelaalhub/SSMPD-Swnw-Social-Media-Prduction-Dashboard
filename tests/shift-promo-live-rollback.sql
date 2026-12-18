-- Live dry-run of 20261218910000_shift_promo («الرسائل الدعائية», shift checklist phase 3) — ONE transaction ending in ROLLBACK.
-- Nothing is kept and NO message is sent (the system never sends; wa.me is opened by a person in the browser only).
-- Applies phase 1 (20261218900000, body 1) and phase 3 (body) — run it while phase 1 is NOT yet live; once phase 1 is applied,
-- run it with the «body 1» section removed.
-- As a plain RECEPTION member of a LIVE workspace: today's list answers (count = ceil(numbers / 26)), sending is refused while
-- the text still holds «...», the text edit is refused; as a super admin / general manager: the text is saved; then reception:
-- the first row is marked sent, the same number is refused a second time, undo, opt-out stored as md5; the morning checklist
-- task is automatic from the sends; an account with neither role is refused; grants. Output: one table + «999 all checks».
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

-- >>> body 1 >>>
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
-- <<< body 1 <<<

-- >>> body >>>
do $g$ begin
  if to_regclass('public.shift_checklist_tasks') is null then raise exception 'طبّق 20261218900000_shift_checklist أولًا'; end if;
  if to_regclass('public.promo_sends') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $g$;

create table public.promo_settings(
  id boolean primary key default true check (id),
  message_text text not null check (length(btrim(message_text)) between 10 and 1000),
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now());
insert into public.promo_settings(id, message_text) values (true,
  'مرحبًا، يسعد مركز عيادات سونو التخصصية تذكيركم بعرض هذا الشهر على ... للحجز ردّ على هذه الرسالة.');

create table public.promo_sends(
  id uuid primary key default gen_random_uuid(),
  patient_id uuid not null references clinic_reception.patients(id),
  phone_key text not null check (phone_key ~ '^[0-9a-f]{32}$'),
  work_day date not null,
  sent_by uuid not null references public.admins(id),
  sent_at timestamptz not null default now());
create index promo_sends_key on public.promo_sends(phone_key, sent_at desc);
create index promo_sends_day on public.promo_sends(work_day);

create table public.promo_optouts(
  phone_key text primary key check (phone_key ~ '^[0-9a-f]{32}$'),
  patient_id uuid not null references clinic_reception.patients(id),
  recorded_by uuid not null references public.admins(id),
  recorded_at timestamptz not null default now());

alter table public.promo_settings enable row level security;
alter table public.promo_sends enable row level security;
alter table public.promo_optouts enable row level security;
revoke all on public.promo_settings, public.promo_sends, public.promo_optouts from public, anon, authenticated;

-- ---------- internal ----------
-- '01xxxxxxxxx' / '+20 1x…' / '00201…' / Arabic-Indic digits → '201xxxxxxxxx'; anything else → null (not messaged)
create function public.promo_phone(p text) returns text language sql immutable set search_path = pg_catalog as $$
  select case when x ~ '^01[0-9]{9}$' then '2' || x when x ~ '^201[0-9]{9}$' then x end
    from (select regexp_replace(regexp_replace(translate(coalesce(p, ''), '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789'), '[^0-9]', '', 'g'), '^00', '') x) s $$;

-- one file per eligible number (live, non-training workspaces; refusals left out)
create function public.promo_pool() returns table(patient_id uuid, phone text, phone_key text, file_no text, name text, created_at timestamptz)
language sql stable security definer set search_path = pg_catalog, public as $$
  with f as (
    select p.id, p.patient_id as pub_id, p.file_no, p.name, p.created_at, public.promo_phone(p.phone) as ph
      from clinic_reception.patients p
      join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live' and not coalesce(w.training, false)),
  k as (select f.*, md5(f.ph) as key from f where f.ph is not null),
  blocked as (
    select o.phone_key as key from public.promo_optouts o
    union select k.key from k join clinic_reception.consents c on c.patient_id = k.id and not c.allowed
    union select k.key from k join public.leads l on k.pub_id is not null and l.patient_id = k.pub_id and l.do_not_contact
    union select k.key from k join public.patient360_contacts pc on k.pub_id is not null and pc.patient_id = k.pub_id
                               and (pc.do_not_contact or pc.contact_consent = 'opt_out'))
  select distinct on (k.key) k.id, k.ph, k.key, k.file_no, k.name, k.created_at
    from k where not exists (select 1 from blocked b where b.key = k.key)
   order by k.key, k.created_at, k.id $$;

-- {base, n, sent, ready} for one work day
create function public.promo_counts(p_day date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare b int; s int; t text;
begin
  select count(*) into b from public.promo_pool();
  select count(*) into s from public.promo_sends where work_day = p_day;
  select message_text into t from public.promo_settings;
  return jsonb_build_object('base', b, 'n', case when b = 0 then 0 else ceil(b / 26.0)::int end, 'sent', s,
    'ready', t is not null and position('...' in t) = 0 and position('…' in t) = 0);
end $$;

-- ---------- public ----------
create function public.promo_today() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); d date := clinic_reception.business_day(now()); c jsonb; t text; rows jsonb;
  mgr boolean := public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('owner');
begin
  if me is null or not (mgr or public.has_role('reception') or public.has_role('customer_service')) then
    raise exception 'قائمة الرسائل الدعائية لموظفي الاستقبال وخدمة العملاء' using errcode = '42501'; end if;
  c := public.promo_counts(d);
  select message_text into t from public.promo_settings;
  with sent as (
    select s.patient_id, s.sent_at, s.sent_by, p.file_no, p.name, public.promo_phone(p.phone) as phone
      from public.promo_sends s join clinic_reception.patients p on p.id = s.patient_id where s.work_day = d),
  nxt as (
    select q.patient_id, q.file_no, q.name, q.phone,
           (select max(s.sent_at) from public.promo_sends s where s.phone_key = q.phone_key) as last_sent
      from public.promo_pool() q
     where not exists (select 1 from public.promo_sends s where s.phone_key = q.phone_key and s.sent_at > now() - interval '30 days')
     order by 5 asc nulls first, q.created_at, q.patient_id
     limit greatest((c->>'n')::int - (c->>'sent')::int, 0))
  select coalesce(jsonb_agg(r order by r.ord, r.at nulls last, r.file_no), '[]') into rows from (
    select 0 as ord, s.sent_at as at, s.patient_id as id, s.file_no, s.name, s.phone, true as sent,
           s.sent_by = me as mine, s.sent_at,
           (select max(v.opened_at) from clinic_reception.visits v where v.patient_id = s.patient_id) as last_visit
      from sent s
    union all
    select 1, null, n.patient_id, n.file_no, n.name, n.phone, false, false, null,
           (select max(v.opened_at) from clinic_reception.visits v where v.patient_id = n.patient_id)
      from nxt n) r;
  return c || jsonb_build_object('day', d, 'text', t, 'manager', mgr, 'rows', rows);
end $$;

create function public.promo_mark(p_patient uuid, p_action text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); d date := clinic_reception.business_day(now()); q record; c jsonb; k text;
begin
  if me is null or not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('super_admin')
                        or public.has_role('general_manager') or public.has_role('owner')) then
    raise exception 'قائمة الرسائل الدعائية لموظفي الاستقبال وخدمة العملاء' using errcode = '42501'; end if;
  if p_action = 'undo' then
    delete from public.promo_sends where patient_id = p_patient and work_day = d and sent_by = me;
    if not found then raise exception 'لا يوجد إرسال لك اليوم لهذا الملف' using hint = 'stale'; end if;
  elsif p_action = 'optout' then
    select p.id, public.promo_phone(p.phone) ph into q from clinic_reception.patients p
      join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live' and not coalesce(w.training, false)
     where p.id = p_patient;
    if q.id is null or q.ph is null then raise exception 'الملف غير موجود' using hint = 'stale'; end if;
    insert into public.promo_optouts(phone_key, patient_id, recorded_by) values (md5(q.ph), q.id, me) on conflict (phone_key) do nothing;
  elsif p_action = 'sent' then
    select * into q from public.promo_pool() x where x.patient_id = p_patient;
    if q.patient_id is null then raise exception 'هذا الملف ليس في قائمة الرسائل (رفض الرسائل أو لا يوجد رقم صحيح)' using hint = 'stale'; end if;
    k := q.phone_key;
    perform pg_advisory_xact_lock(hashtext('promo_send:' || k));
    perform pg_advisory_xact_lock(hashtext('promo_day:' || d));
    if exists (select 1 from public.promo_sends s where s.phone_key = k and s.sent_at > now() - interval '30 days') then
      raise exception 'وصلت رسالة دعائية لهذا الرقم خلال آخر 30 يومًا' using hint = 'stale'; end if;
    c := public.promo_counts(d);
    if not (c->>'ready')::boolean then raise exception 'نص الرسالة لم يكتمل بعد — يكمله المدير أولًا' using hint = 'stale'; end if;
    if (c->>'sent')::int >= (c->>'n')::int then raise exception 'اكتملت قائمة اليوم' using hint = 'stale'; end if;
    insert into public.promo_sends(patient_id, phone_key, work_day, sent_by) values (q.patient_id, k, d, me);
  else
    raise exception 'إجراء غير معروف';
  end if;
  return public.promo_today();
end $$;

create function public.promo_admin(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); t text; c jsonb; d date := clinic_reception.business_day(now());
begin
  if me is null or not (public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('owner')) then
    raise exception 'ليس لديك صلاحية تعديل الرسائل الدعائية' using errcode = '42501'; end if;
  if p_action = 'text' then
    t := btrim(coalesce(p->>'text', ''));
    if length(t) not between 10 and 1000 then raise exception 'النص بين 10 و1000 حرف'; end if;
    update public.promo_settings set message_text = t, updated_by = me, updated_at = now();
  elsif p_action <> 'get' then
    raise exception 'إجراء غير معروف';
  end if;
  c := public.promo_counts(d);
  select message_text into t from public.promo_settings;
  return c || jsonb_build_object('text', t,
    'optouts', (select count(*) from public.promo_optouts),
    'sent_30', (select count(*) from public.promo_sends where sent_at > now() - interval '30 days'),
    'updated_at', (select updated_at from public.promo_settings));
end $$;

-- ---------- shift checklist: source 'promo' and «افتح» target 'promo' ----------
alter table public.shift_checklist_tasks drop constraint shift_checklist_tasks_source_check;
alter table public.shift_checklist_tasks add constraint shift_checklist_tasks_source_check check (source in ('cases','doctors_arrived',
  'confirm_today','confirm_tomorrow','archive','usage_yesterday','supplies_today','doctor_accounts','platforms','day_closed','social_replies','promo'));
alter table public.shift_checklist_tasks drop constraint shift_checklist_tasks_open_target_check;
alter table public.shift_checklist_tasks add constraint shift_checklist_tasks_open_target_check check (open_target in ('journey','appointments',
  'patients','visits','operations','leads','comments','archive','accounting','promo'));

alter function public.shift_checklist_eval(text, date, uuid) rename to shift_checklist_eval_p1;
create function public.shift_checklist_eval(p_source text, p_day date, p_admin uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c jsonb; n int; s int;
begin
  if p_source <> 'promo' then return public.shift_checklist_eval_p1(p_source, p_day, p_admin); end if;
  c := public.promo_counts(p_day); n := (c->>'n')::int; s := (c->>'sent')::int;
  return jsonb_build_object('done', n = 0 or s >= n,
    'sub', case when n = 0 then 'لا توجد أرقام في قائمة اليوم'
                when not (c->>'ready')::boolean and s < n then 'نص الرسالة لم يكتمل بعد'
                else s || ' من ' || n || ' رسالة اليوم' end);
end $$;

update public.shift_checklist_tasks set mode = 'auto', source = 'promo', open_target = 'promo', updated_at = now()
 where list = 'morning' and title = 'إرسال الرسائل الدعائية للمرضى' and mode = 'manual' and created_by is null;

revoke all on function public.promo_phone(text) from public, anon, authenticated;
revoke all on function public.promo_pool() from public, anon, authenticated;
revoke all on function public.promo_counts(date) from public, anon, authenticated;
revoke all on function public.shift_checklist_eval(text, date, uuid) from public, anon, authenticated;
revoke all on function public.shift_checklist_eval_p1(text, date, uuid) from public, anon, authenticated;
revoke all on function public.promo_today() from public, anon;
revoke all on function public.promo_mark(uuid, text) from public, anon;
revoke all on function public.promo_admin(text, jsonb) from public, anon;
grant execute on function public.promo_today() to authenticated;
grant execute on function public.promo_mark(uuid, text) to authenticated;
grant execute on function public.promo_admin(text, jsonb) to authenticated;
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
  r jsonb; p uuid; b int; d date := clinic_reception.business_day(now());
begin
  r := pg_temp.sc_as(cu, 'select public.promo_today()');
  insert into sc_res(chk, ok, detail) values ('01 reception: today''s list answers (count = ceil(numbers / 26), rows ≤ count, «...» → not ready)',
    not (r ? 'error') and (r->>'n')::int = ceil((r->>'base')::int / 26.0)::int and jsonb_array_length(r->'rows') <= (r->>'n')::int
    and (r->>'ready')::boolean = false, 'base ' || coalesce(r->>'base', '?') || ' · n ' || coalesce(r->>'n', '?') || ' ' || left(coalesce(r->>'error', ''), 100));
  b := (r->>'base')::int; p := (r->'rows'->0->>'id')::uuid;
  insert into sc_res(chk, ok, detail) values ('02 there is at least one number to test with', p is not null, coalesce(p::text, 'no rows'));
  r := pg_temp.sc_as(cu, format('select public.promo_mark(%L, ''sent'')', p));
  insert into sc_res(chk, ok, detail) values ('03 reception: «اتبعتت» refused while the text holds «...»', r->>'error' like '%لم يكتمل%', coalesce(r->>'error', 'base ' || (r->>'base') || ' · n ' || (r->>'n') || ' · sent ' || (r->>'sent')));
  r := pg_temp.sc_as(cu, 'select public.promo_admin(''text'', ''{"text":"نص تجريبي للاختبار — يتراجع تلقائيًا"}'')');
  insert into sc_res(chk, ok, detail) values ('04 reception: text edit refused', r ? 'error', coalesce(r->>'error', 'base ' || (r->>'base') || ' · n ' || (r->>'n') || ' · sent ' || (r->>'sent')));
  r := pg_temp.sc_as(mg, 'select public.promo_admin(''text'', ''{"text":"مرحبًا، يسعد مركز عيادات سونو التخصصية تذكيركم بعرض هذا الشهر. للحجز ردّ على هذه الرسالة."}'')');
  insert into sc_res(chk, ok, detail) values ('05 manager: text saved → ready', (r->>'ready')::boolean is true, coalesce(r->>'error', 'base ' || (r->>'base') || ' · n ' || (r->>'n') || ' · sent ' || (r->>'sent')));
  r := pg_temp.sc_as(cu, format('select public.promo_mark(%L, ''sent'')', p));
  insert into sc_res(chk, ok, detail) values ('06 reception: «اتبعتت ✓» records the send (nothing is sent by the system)',
    (r->>'sent')::int = 1 and exists (select 1 from jsonb_array_elements(r->'rows') x where (x->>'id')::uuid = p and (x->>'sent')::boolean and (x->>'mine')::boolean), coalesce(r->>'error', 'base ' || (r->>'base') || ' · n ' || (r->>'n') || ' · sent ' || (r->>'sent')));
  r := pg_temp.sc_as(cu, format('select public.promo_mark(%L, ''sent'')', p));
  insert into sc_res(chk, ok, detail) values ('07 the same number a second time is refused (30 days)', r->>'error' like '%30 يومًا%', coalesce(r->>'error', 'base ' || (r->>'base') || ' · n ' || (r->>'n') || ' · sent ' || (r->>'sent')));
  insert into sc_res(chk, ok, detail) values ('08 the morning checklist task is automatic from the sends',
    exists (select 1 from jsonb_array_elements(public.shift_checklist_state((select id from public.admins where user_id = cu), d, 'morning')) t
            where t->>'open' = 'promo' and t->>'mode' = 'auto' and t->>'sub' like '1 من %'), '');
  r := pg_temp.sc_as(cu, format('select public.promo_mark(%L, ''undo'')', p));
  insert into sc_res(chk, ok, detail) values ('09 reception: undo own send', (r->>'sent')::int = 0, coalesce(r->>'error', 'base ' || (r->>'base') || ' · n ' || (r->>'n') || ' · sent ' || (r->>'sent')));
  r := pg_temp.sc_as(cu, format('select public.promo_mark(%L, ''optout'')', p));
  insert into sc_res(chk, ok, detail) values ('10 reception: «لا يريد رسائل» leaves the number out, stored as md5 only',
    (r->>'base')::int = b - 1 and exists (select 1 from public.promo_optouts o where o.patient_id = p and o.phone_key ~ '^[0-9a-f]{32}$'), coalesce(r->>'error', 'base ' || (r->>'base') || ' · n ' || (r->>'n') || ' · sent ' || (r->>'sent')));
  r := pg_temp.sc_as(nu, 'select public.promo_today()');
  insert into sc_res(chk, ok, detail) values ('11 no reception role: list refused', r ? 'error', coalesce(r->>'error', 'base ' || (r->>'base') || ' · n ' || (r->>'n') || ' · sent ' || (r->>'sent')));
  r := pg_temp.sc_as(nu, format('select public.promo_mark(%L, ''sent'')', p));
  insert into sc_res(chk, ok, detail) values ('12 no reception role: send refused', r ? 'error', coalesce(r->>'error', 'base ' || (r->>'base') || ' · n ' || (r->>'n') || ' · sent ' || (r->>'sent')));
  insert into sc_res(chk, ok, detail) values ('13 grants: anon none; internal functions and tables not for authenticated',
    not has_function_privilege('anon', 'public.promo_today()', 'execute')
    and not has_function_privilege('authenticated', 'public.promo_pool()', 'execute')
    and not has_function_privilege('authenticated', 'public.promo_counts(date)', 'execute')
    and not has_function_privilege('authenticated', 'public.shift_checklist_eval(text,date,uuid)', 'execute')
    and not has_function_privilege('authenticated', 'public.shift_checklist_eval_p1(text,date,uuid)', 'execute')
    and not has_table_privilege('authenticated', 'public.promo_sends', 'select')
    and not has_table_privilege('authenticated', 'public.promo_optouts', 'select'), '');
end $chk$;

insert into sc_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where ok) || '/' || count(*) from sc_res;
select n, ok, chk, detail from sc_res order by n;
rollback;
