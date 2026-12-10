-- Live check for supabase/migrations/20261209500000_recurring_expenses.sql («مصروف شهري متكرر») — SELF-CONTAINED (docs/LIVE-TESTS.md: one
-- stdin file, no \i). Run it BEFORE applying the migration (its own guard stops it once applied). One transaction: the migration body
-- pasted VERBATIM (kept in sync by tests/recurring-expenses-live-file.cjs), then checks with real accounts — the financial manager, a
-- super admin, a plain accountant, a plain reception employee — each printing PASS / FAIL, the daily run called directly (no waiting
-- for cron), then ROLLBACK: nothing kept (no template, no request, no posting, no cron job).
begin;

do $g$ begin
  if to_regclass('clinic_finance.requests') is null or to_regprocedure('clinic_finance.allowed(text)') is null
     or to_regprocedure('clinic_finance.overhead_account(text)') is null or to_regprocedure('public.has_role(text)') is null
     or to_regprocedure('public.my_admin_id()') is null then
    raise exception 'مكونات الحسابات (requests / allowed / overhead_account) مش موجودة'; end if;
  if to_regnamespace('cron') is null then raise exception 'pg_cron مش متفعّل على السيرفر'; end if;
  if to_regclass('clinic_finance.recurring_expenses') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $g$;

create table clinic_finance.recurring_expenses (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 2 and 80),
  category text not null check (length(category) between 2 and 40),
  amount numeric(14,2) not null check (amount > 0 and amount <= 10000000),
  day_of_month int not null check (day_of_month between 1 and 28),
  method text not null check (method in ('bank', 'instapay')),
  reference text not null check (length(btrim(reference)) between 2 and 60),
  note text not null default '' check (length(note) <= 300),
  active boolean not null default true,
  starts_month date not null default date_trunc('month', (now() at time zone 'Africa/Cairo'))::date check (starts_month = date_trunc('month', starts_month)::date),
  branch_id uuid,
  last_error text,
  last_error_at timestamptz,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now()
);
create table clinic_finance.recurring_expense_runs (
  template_id uuid not null,
  month date not null check (month = date_trunc('month', month)::date),
  request_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (template_id, month)
);
alter table clinic_finance.recurring_expenses enable row level security;
alter table clinic_finance.recurring_expense_runs enable row level security;
revoke all on clinic_finance.recurring_expenses, clinic_finance.recurring_expense_runs from public, anon, authenticated;

-- may the signed-in person manage templates?
create function clinic_finance.recurring_can_manage() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or (public.has_role('financial_manager') and clinic_finance.allowed('review')))
$$;
revoke all on function clinic_finance.recurring_can_manage() from public, anon, authenticated;

-- the daily run (pg_cron). p_today is for the live dry-run / tests; the job uses Cairo's today.
create function clinic_finance.recurring_expenses_run(p_today date default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare d date := coalesce(p_today, (now() at time zone 'Africa/Cairo')::date); m date := date_trunc('month', d)::date;
        t clinic_finance.recurring_expenses%rowtype; v uuid; pl jsonb; why text; ev text; made int := 0; failed int := 0;
        has_branch boolean := exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'requests' and column_name = 'branch_id');
begin
  perform pg_advisory_xact_lock(927311);
  for t in select * from clinic_finance.recurring_expenses x
            where x.active and x.starts_month <= m and x.day_of_month <= extract(day from d)
              and not exists (select 1 from clinic_finance.recurring_expense_runs u where u.template_id = x.id and u.month = m)
            order by x.created_at, x.id loop
    begin
      if not exists (select 1 from public.admins a where a.id = t.created_by and a.active) then raise exception 'صاحب القالب مش نشط — حد تاني يعدّل القالب'; end if;
      if exists (select 1 from clinic_finance.periods where closed_through >= d) then raise exception 'الفترة المالية مقفلة'; end if;
      if clinic_finance.overhead_account(t.category) is null then raise exception 'بند المصروف مش موجود أو اتقفل — عدّل القالب'; end if;
      why := left('من قالب: ' || t.name || ' — ' || coalesce(nullif(btrim(t.note), ''), t.name) || ' — شهر ' || to_char(m, 'MM-YYYY'), 1000);
      ev := left(btrim(t.reference) || '-' || to_char(m, 'YYYY-MM'), 200);
      pl := jsonb_build_object('kind', 'general_expense', 'category', t.category, 'method', t.method, 'amount', t.amount, 'reason', why, 'evidence', ev,
                               'source', 'recurring', 'template_id', t.id, 'template_name', t.name, 'month', m);
      if has_branch then
        execute 'insert into clinic_finance.requests(kind, shift_id, amount, reason, evidence, payload, created_by, token, branch_id)
                 values (''general_expense'', null, $1, $2, $3, $4, $5, gen_random_uuid(), $6) returning id'
          into v using t.amount, why, ev, pl, t.created_by, t.branch_id;
      else
        insert into clinic_finance.requests(kind, shift_id, amount, reason, evidence, payload, created_by, token)
        values ('general_expense', null, t.amount, why, ev, pl, t.created_by, gen_random_uuid()) returning id into v;
      end if;
      insert into clinic_finance.audit(actor, action, entity_id, detail)
      values (t.created_by, 'request_created', v, jsonb_build_object('kind', 'general_expense', 'source', 'recurring', 'template_id', t.id, 'month', m));
      insert into clinic_finance.recurring_expense_runs(template_id, month, request_id) values (t.id, m, v);
      update clinic_finance.recurring_expenses set last_error = null, last_error_at = null where id = t.id;
      made := made + 1;
    exception when others then
      update clinic_finance.recurring_expenses set last_error = left(sqlerrm, 300), last_error_at = now() where id = t.id;
      failed := failed + 1;
    end;
  end loop;
  return jsonb_build_object('day', d, 'month', m, 'created', made, 'failed', failed);
end $$;
revoke all on function clinic_finance.recurring_expenses_run(date) from public, anon, authenticated;

-- the screen: list (read) · save / pause / resume / delete (manage)
create function public.clinic_finance_recurring_expense(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); can boolean := clinic_finance.recurring_can_manage(); t clinic_finance.recurring_expenses%rowtype;
        v_id uuid := nullif(p->>'id', '')::uuid; amt numeric; dom int; br uuid; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if me is null then raise exception 'سجّل دخول الأول' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  if p_action = 'list' then
    if not (can or clinic_finance.allowed('view')) then raise exception 'المصروفات الشهرية المتكررة للحسابات بس' using errcode = '42501'; end if;
    return jsonb_build_object('can_manage', can, 'today', today,
      'templates', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'category', x.category, 'amount', x.amount, 'day_of_month', x.day_of_month,
          'method', x.method, 'reference', x.reference, 'note', x.note, 'active', x.active, 'starts_month', x.starts_month, 'last_error', x.last_error,
          'last_error_at', x.last_error_at, 'owner', x.created_by, 'owner_name', (select a.name from public.admins a where a.id = x.created_by),
          'next_month', case when exists (select 1 from clinic_finance.recurring_expense_runs u where u.template_id = x.id and u.month = date_trunc('month', today)::date)
                             then (date_trunc('month', today) + interval '1 month')::date else greatest(date_trunc('month', today)::date, x.starts_month) end,
          'runs', coalesce((select jsonb_agg(jsonb_build_object('month', u.month, 'request_id', u.request_id, 'status', q.status, 'amount', q.amount, 'reviewed_at', q.reviewed_at) order by u.month desc)
                     from (select * from clinic_finance.recurring_expense_runs u2 where u2.template_id = x.id order by u2.month desc limit 6) u
                     left join clinic_finance.requests q on q.id = u.request_id), '[]'::jsonb))
        order by x.active desc, x.day_of_month, x.name) from clinic_finance.recurring_expenses x), '[]'::jsonb));
  end if;
  if not can then raise exception 'تعديل المصروفات الشهرية المتكررة للمدير المالي أو السوبر أدمن بس' using errcode = '42501'; end if;
  if p_action = 'save' then
    begin amt := (p->>'amount')::numeric; dom := (p->>'day_of_month')::int; exception when others then raise exception 'راجع المبلغ ويوم الشهر'; end;
    if amt is null or amt <= 0 or amt > 10000000 or amt <> round(amt, 2) then raise exception 'اكتب المبلغ بالجنيه'; end if;
    if dom is null or dom not between 1 and 28 then raise exception 'يوم الشهر من 1 لـ 28'; end if;
    if length(btrim(coalesce(p->>'name', ''))) < 2 then raise exception 'اكتب اسم المصروف'; end if;
    if clinic_finance.overhead_account(p->>'category') is null then raise exception 'اختار بند المصروف'; end if;
    if coalesce(p->>'method', '') not in ('bank', 'instapay') then raise exception 'طريقة السداد بنك أو إنستا باي بس (النقدي محتاج وردية مفتوحة وقت الطلب)'; end if;
    if length(btrim(coalesce(p->>'reference', ''))) < 2 then raise exception 'اكتب المرجع (مثلًا رقم العقد أو العداد)'; end if;
    if v_id is null then
      if to_regprocedure('public.write_branch_id()') is not null then execute 'select public.write_branch_id()' into br; end if;
      insert into clinic_finance.recurring_expenses(name, category, amount, day_of_month, method, reference, note, branch_id, created_by, updated_by)
      values (btrim(p->>'name'), p->>'category', amt, dom, p->>'method', btrim(p->>'reference'), btrim(coalesce(p->>'note', '')), br, me, me) returning * into t;
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'recurring_expense_created', t.id, to_jsonb(t) - 'last_error');
    else
      update clinic_finance.recurring_expenses set name = btrim(p->>'name'), category = p->>'category', amount = amt, day_of_month = dom, method = p->>'method',
             reference = btrim(p->>'reference'), note = btrim(coalesce(p->>'note', '')), updated_by = me, updated_at = now()
       where id = v_id returning * into t;
      if t.id is null then raise exception 'القالب مش موجود'; end if;
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'recurring_expense_updated', t.id, to_jsonb(t) - 'last_error');
    end if;
    return jsonb_build_object('id', t.id, 'active', t.active);
  elsif p_action in ('pause', 'resume') then
    update clinic_finance.recurring_expenses set active = (p_action = 'resume'), updated_by = me, updated_at = now() where id = v_id returning * into t;
    if t.id is null then raise exception 'القالب مش موجود'; end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'recurring_expense_' || p_action, t.id, jsonb_build_object('name', t.name));
    return jsonb_build_object('id', t.id, 'active', t.active);
  elsif p_action = 'delete' then
    delete from clinic_finance.recurring_expenses where id = v_id returning * into t;
    if t.id is null then raise exception 'القالب مش موجود'; end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'recurring_expense_deleted', t.id, to_jsonb(t) - 'last_error');
    return jsonb_build_object('id', t.id, 'deleted', true);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_recurring_expense(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_recurring_expense(text, jsonb) to authenticated;

-- every day 05:17 UTC (07:17 Cairo)
select cron.schedule('ssmpd-recurring-expenses-daily', '17 5 * * *', $$select clinic_finance.recurring_expenses_run()$$);

-- <<< end of migration body <<<

do $$
declare
  fm_admin uuid; fm_uid uuid; su_admin uuid; su_uid uuid; acc_admin uuid; acc_uid uuid; rec_admin uuid; rec_uid uuid;
  t uuid; res jsonb; lst jsonb; q clinic_finance.requests%rowtype; n int; today date := (now() at time zone 'Africa/Cairo')::date;
  fails int := 0;
begin
  select xr_a.id, xr_a.user_id into fm_admin, fm_uid
    from public.admins xr_a where xr_a.active and xr_a.role = 'financial_manager' and xr_a.user_id is not null
   order by xr_a.created_at, xr_a.id limit 1;
  if fm_admin is null then raise exception 'no financial_manager account to test with'; end if;
  select xr_a.id, xr_a.user_id into su_admin, su_uid
    from public.admins xr_a where xr_a.active and xr_a.role = 'super_admin' and xr_a.user_id is not null and xr_a.id <> fm_admin
   order by xr_a.created_at, xr_a.id limit 1;
  if su_admin is null then raise exception 'no super_admin account to test with'; end if;
  -- the accountant must not also be a manager (a read-only check)
  select xr_a.id, xr_a.user_id into acc_admin, acc_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'accountant' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if acc_admin is null then raise exception 'no plain accountant account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;

  -- 1) the financial manager creates a template due on day 1 (so today's run makes it)
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', fm_uid::text, true);
    execute 'set local role authenticated';
    res := public.clinic_finance_recurring_expense('save', jsonb_build_object('name', 'live test — إيجار', 'category', 'rent', 'amount', 1234.5,
      'day_of_month', 1, 'method', 'bank', 'reference', 'LIVE-RENT', 'note', 'live test'));
    t := (res->>'id')::uuid;
    lst := public.clinic_finance_recurring_expense('list');
    execute 'reset role';
    if t is not null and (lst->>'can_manage')::boolean then raise notice 'PASS financial manager created a template and manages';
    else fails := fails + 1; raise notice 'FAIL financial manager: % %', res, lst->>'can_manage'; end if;
  exception when others then execute 'reset role'; fails := fails + 1; raise notice 'FAIL financial manager save: %', sqlerrm; end;

  -- 2) cash refused
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', fm_uid::text, true);
    execute 'set local role authenticated';
    perform public.clinic_finance_recurring_expense('save', jsonb_build_object('name', 'live cash', 'category', 'rent', 'amount', 10, 'day_of_month', 1, 'method', 'cash', 'reference', 'LC'));
    execute 'reset role'; fails := fails + 1; raise notice 'FAIL a cash template was accepted';
  exception when others then execute 'reset role'; raise notice 'PASS cash refused: %', sqlerrm; end;

  -- 3) the accountant reads only
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', acc_uid::text, true);
    execute 'set local role authenticated';
    lst := public.clinic_finance_recurring_expense('list');
    execute 'reset role';
    if not (lst->>'can_manage')::boolean and exists (select 1 from jsonb_array_elements(lst->'templates') e where (e->>'id')::uuid = t) then raise notice 'PASS accountant sees the list read-only';
    else fails := fails + 1; raise notice 'FAIL accountant list: %', lst->>'can_manage'; end if;
  exception when others then execute 'reset role'; fails := fails + 1; raise notice 'FAIL accountant list: %', sqlerrm; end;
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', acc_uid::text, true);
    execute 'set local role authenticated';
    perform public.clinic_finance_recurring_expense('pause', jsonb_build_object('id', t));
    execute 'reset role'; fails := fails + 1; raise notice 'FAIL accountant paused a template';
  exception when others then execute 'reset role'; raise notice 'PASS accountant refused pause: %', sqlerrm; end;

  -- 4) reception sees nothing
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', rec_uid::text, true);
    execute 'set local role authenticated';
    perform public.clinic_finance_recurring_expense('list');
    execute 'reset role'; fails := fails + 1; raise notice 'FAIL reception got the list';
  exception when others then execute 'reset role'; raise notice 'PASS reception refused: %', sqlerrm; end;

  -- 5) the super admin pauses and resumes it
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', su_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', su_uid::text, true);
    execute 'set local role authenticated';
    res := public.clinic_finance_recurring_expense('pause', jsonb_build_object('id', t));
    res := public.clinic_finance_recurring_expense('resume', jsonb_build_object('id', t));
    execute 'reset role';
    if (res->>'active')::boolean then raise notice 'PASS super admin paused and resumed'; else fails := fails + 1; raise notice 'FAIL super admin: %', res; end if;
  exception when others then execute 'reset role'; fails := fails + 1; raise notice 'FAIL super admin pause/resume: %', sqlerrm; end;

  -- 6) the daily run (called directly, no waiting for cron): one pending request, requester = the template owner; never twice
  begin
    execute 'reset role';
    res := clinic_finance.recurring_expenses_run(today);
    select * into q from clinic_finance.requests xr_q where xr_q.payload->>'template_id' = t::text;
    if q.id is not null and q.status = 'pending' and q.kind = 'general_expense' and q.created_by = fm_admin and q.reason like 'من قالب: live test — إيجار%'
       and q.amount = 1234.5 and q.payload->>'method' = 'bank' then raise notice 'PASS run made the pending request (%): %', res, q.reason;
    else fails := fails + 1; raise notice 'FAIL run: % / % % %', res, q.status, q.created_by, q.reason; end if;
    res := clinic_finance.recurring_expenses_run(today);
    select count(*) into n from clinic_finance.requests xr_q where xr_q.payload->>'template_id' = t::text;
    if n = 1 then raise notice 'PASS second run made nothing (%)', res; else fails := fails + 1; raise notice 'FAIL second run: % requests', n; end if;
  exception when others then fails := fails + 1; raise notice 'FAIL run: %', sqlerrm; end;

  -- 7) the owner (financial manager) cannot approve his own request; the super admin approves and it posts
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', fm_uid::text, true);
    execute 'set local role authenticated';
    perform public.clinic_finance_review_request(q.id, true, 'live test — اعتماد');
    execute 'reset role'; fails := fails + 1; raise notice 'FAIL the owner approved his own request';
  exception when others then execute 'reset role';
    if sqlerrm like '%بنفسك%' then raise notice 'PASS owner refused to approve his own request: %', sqlerrm;
    else fails := fails + 1; raise notice 'FAIL owner approve refused for another reason: %', sqlerrm; end if; end;
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', su_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', su_uid::text, true);
    execute 'set local role authenticated';
    perform public.clinic_finance_review_request(q.id, true, 'live test — اعتماد');
    execute 'reset role';
    select * into q from clinic_finance.requests xr_q where xr_q.id = q.id;
    if q.status = 'approved' and q.reviewed_by = su_admin and exists (select 1 from clinic_finance.entries xr_e where xr_e.source_id = q.id)
      then raise notice 'PASS super admin approved and it posted'; else fails := fails + 1; raise notice 'FAIL approve: %', q.status; end if;
  exception when others then execute 'reset role'; fails := fails + 1; raise notice 'FAIL super admin approve: %', sqlerrm; end;

  -- 8) the cron job
  if exists (select 1 from cron.job xr_j where xr_j.jobname = 'ssmpd-recurring-expenses-daily' and xr_j.schedule = '17 5 * * *'
             and xr_j.command = 'select clinic_finance.recurring_expenses_run()') then raise notice 'PASS cron job scheduled at 05:17 UTC';
  else fails := fails + 1; raise notice 'FAIL cron job missing'; end if;

  if fails = 0 then raise notice 'PASS all recurring expenses checks'; else raise notice 'FAIL % recurring expenses checks', fails; end if;
end $$;

rollback;
