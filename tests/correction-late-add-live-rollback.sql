-- Live dry-run of 20261215540000_correction_late_add («خدمة اتاخدت ونُسيت») — ONE transaction ending in ROLLBACK (nothing kept, nothing
-- posted, nothing sent). Fixture inside the transaction only: a THROWAWAY patient + a finished visit (2 days old) with one executed service
-- (price 0) + an «خدمة غلط» report on it, and a second throwaway finished visit 40 days old with a report (the owner-only path). Catalog read
-- only. Real roles (docs/LIVE-TESTS.md plain-account snippet): an ACCOUNTANT prepares, a FINANCIAL MANAGER decides, a plain RECEPTION member
-- lists / re-opens. Each call runs under its own JWT as «authenticated». Output: one table + «999 all checks» + timings (ms). Ids / statuses only.
begin;
set local statement_timeout = '120s';
create temp table la_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table la_ctx(k text primary key, v uuid) on commit drop;
create function pg_temp.la_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select user_id from public.admins where id = u), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', (select user_id from public.admins where id = u)::text, true); end $f$;
create function pg_temp.la_corr(a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_finance_corrections(a, p, gen_random_uuid());
  perform set_config('role', 'postgres', true); return coalesce(r, '{}'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
create function pg_temp.la_rx(ws uuid, a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_late_add(ws, a, p);
  perform set_config('role', 'postgres', true); return coalesce(r, '{}'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
do $pre$
declare ws uuid; ra uuid; ac uuid; fm uuid; prov uuid; s1 uuid; s2 uuid; pt uuid; ap uuid; vi uuid; od uuid; rep uuid; ap2 uuid; vi2 uuid; rep2 uuid; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select xr_a.id into ra from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.workspace_id = ws and m.admin_id = xr_a.id and 'collect' = any(m.capabilities))
   order by xr_a.created_at limit 1;
  select a.id into ac from public.admins a where a.active and a.user_id is not null and a.role = 'accountant'
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','general_manager','financial_manager','owner'))
   order by a.created_at limit 1;
  select a.id into fm from public.admins a where a.active and a.user_id is not null and a.role = 'financial_manager'
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','owner'))
   order by a.created_at limit 1;
  select o.provider_id, o.service_id into prov, s1 from clinic_reception.orders o where o.workspace_id = ws and o.status = 'completed' and o.provider_id is not null order by o.created_at desc limit 1;
  select s.id into s2 from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false) and s.id <> s1 order by s.name limit 1;
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
      values (ws, 'ZZ-DRY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', ra) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, prov, s1, now() - interval '2 days', now() - interval '2 days' + interval '20 minutes', 'completed', ra) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at, closed_at)
      values (ws, ap, pt, 'completed', ra, now() - interval '2 days', now() - interval '2 days' + interval '1 hour') returning id into vi;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      values (ws, vi, s1, prov, 0, jsonb_build_object('code', 'DRY', 'name', 'تجربة'), 'completed', ra) returning id into od;
    insert into clinic_reception.error_reports(workspace_id, appointment_id, visit_id, kind, description, reported_by)
      values (ws, ap, vi, 'service', 'تجربة — المريض عمل خدمة واتنست', ra) returning id into rep;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, prov, s1, now() - interval '40 days', now() - interval '40 days' + interval '20 minutes', 'completed', ra) returning id into ap2;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at, closed_at)
      values (ws, ap2, pt, 'completed', ra, now() - interval '40 days', now() - interval '40 days' + interval '1 hour') returning id into vi2;
    insert into clinic_reception.error_reports(workspace_id, appointment_id, visit_id, kind, description, reported_by)
      values (ws, ap2, vi2, 'service', 'تجربة — خدمة اتنست من شهر ونص', ra) returning id into rep2;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into la_res(chk, ok, detail) values ('00 fixture (throwaway patient / 2 finished visits / reports; reception + accountant + financial manager)',
    err is null and rep2 is not null and ra is not null and ac is not null and fm is not null and s2 is not null and prov is not null,
    coalesce(err, 'rx ' || left(coalesce(ra::text, '-'), 8) || ' ac ' || left(coalesce(ac::text, '-'), 8) || ' fm ' || left(coalesce(fm::text, '-'), 8)));
  if rep2 is null or ra is null or ac is null or fm is null or s2 is null then return; end if;
  insert into la_ctx values ('ws', ws), ('ra', ra), ('ac', ac), ('fm', fm), ('vi', vi), ('ap', ap), ('s2', s2), ('prov', prov), ('rep', rep), ('rep2', rep2);
  insert into la_res(chk, ok, detail) values ('01 before: no late_add yet', to_regprocedure('public.clinic_reception_late_add(uuid,text,jsonb)') is null, 'absent');
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.late_adds') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.service_swaps') is null or to_regprocedure('clinic_reception.money_request_kind(text)') is null
     or to_regprocedure('public.clinic_finance_corrections(text,jsonb,uuid)') is null or to_regclass('clinic_reception.error_reports') is null then
    raise exception 'مكونات التبديل أو التصحيحات ناقصة'; end if;
end $$;

create table clinic_reception.late_add_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.late_add_saved_defs enable row level security;
revoke all on clinic_reception.late_add_saved_defs from public, anon, authenticated;

do $$ declare d text; n int; c text; begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_reception.requests'::regclass and conname = 'requests_kind_check';
  n := (length(d) - length(replace(d, '''service_swap''::text', ''))) / length('''service_swap''::text');
  if n <> 1 then raise exception 'requests_kind_check anchor found % times', n; end if;
  insert into clinic_reception.late_add_saved_defs values ('constraint:requests_kind_check', d);
  execute 'alter table clinic_reception.requests drop constraint requests_kind_check';
  execute 'alter table clinic_reception.requests add constraint requests_kind_check ' || replace(d, '''service_swap''::text', '''service_swap''::text, ''late_add''::text');
  select conname, pg_get_constraintdef(oid) into c, d from pg_constraint where conrelid = 'clinic_reception.error_reports'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%correction_kind%';
  if c is null or position('''source_fix''::text' in d) = 0 then raise exception 'error_reports correction_kind check غير متوقع'; end if;
  insert into clinic_reception.late_add_saved_defs values ('constraint:' || c, d);
  execute format('alter table clinic_reception.error_reports drop constraint %I', c);
  execute format('alter table clinic_reception.error_reports add constraint %I ', c) || replace(d, '''source_fix''::text', '''source_fix''::text, ''late_add''::text');
  d := pg_get_functiondef('clinic_reception.money_request_kind(text)'::regprocedure);
  n := (length(d) - length(replace(d, '''service_swap''', ''))) / length('''service_swap''');
  if n <> 1 then raise exception 'money_request_kind anchor found % times', n; end if;
  insert into clinic_reception.late_add_saved_defs values ('clinic_reception.money_request_kind(text)', d);
  execute replace(d, '''service_swap''', '''service_swap'', ''late_add''');
  if not clinic_reception.money_request_kind('late_add') or not clinic_reception.money_request_kind('service_swap') then raise exception 'money_request_kind patch failed'; end if;
end $$;

create table clinic_reception.late_adds(
  request_id uuid primary key references clinic_reception.requests(id),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  visit_id uuid not null references clinic_reception.visits(id),
  appointment_id uuid not null references clinic_reception.appointments(id),
  service_id uuid not null references clinic_reception.services(id),
  provider_id uuid references clinic_reception.providers(id),
  qty int not null default 1 check (qty between 1 and 20),
  report_id uuid references clinic_reception.error_reports(id),
  status text not null default 'pending' check (status in ('pending', 'rejected', 'approved', 'reopened', 'done')),
  new_order_id uuid references clinic_reception.orders(id),
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  reopened_by uuid references public.admins(id), reopened_at timestamptz, done_at timestamptz);
create index late_adds_visit on clinic_reception.late_adds(visit_id, status);
alter table clinic_reception.late_adds enable row level security;
revoke all on clinic_reception.late_adds from public, anon, authenticated;

-- the financial decision: approve = nothing posts; the visit may now be re-opened for that service
alter function clinic_reception.review_operation(uuid, jsonb, uuid) rename to review_operation_before_late_add;
revoke all on function clinic_reception.review_operation_before_late_add(uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.review_operation(p_workspace uuid, p_payload jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- correction_late_add wrapper
declare q clinic_reception.requests%rowtype; la clinic_reception.late_adds%rowtype; ok boolean; note text; age int;
begin
  select * into q from clinic_reception.requests where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace for update;
  if not found or q.kind <> 'late_add' then return clinic_reception.review_operation_before_late_add(p_workspace, p_payload, p_me); end if;
  if not clinic_finance.allowed('review') then raise exception 'القرار ده للمدير المالي أو الإدارة بس' using errcode = '42501'; end if;
  ok := (p_payload->>'approve')::boolean; note := btrim(coalesce(p_payload->>'note', ''));
  if q.created_by = p_me or q.status <> 'pending' or ok is null or length(note) < 3 then
    raise exception 'الطلب يحتاج مراجعًا آخر غير اللي قدّمه، وسبب القرار'; end if;
  select * into la from clinic_reception.late_adds where request_id = q.id for update;
  if ok then
    select clinic_reception.today() - (a.starts_at at time zone 'Africa/Cairo')::date into age from clinic_reception.appointments a where a.id = la.appointment_id;
    if coalesce(age, 0) > 30 and not coalesce(clinic_finance.is_owner_override(), false) then
      raise exception 'الزيارة أقدم من 30 يوم — الاعتماد للمالك بس' using errcode = '42501'; end if;
  end if;
  update clinic_reception.requests set status = case when ok then 'approved' else 'rejected' end, reviewed_by = p_me, review_note = note where id = q.id;
  update clinic_reception.late_adds set status = case when ok then 'approved' else 'rejected' end where request_id = q.id;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, p_me, case when ok then 'late_add_approved' else 'late_add_rejected' end, q.id, jsonb_build_object('note', note));
  return jsonb_build_object('id', q.id, 'status', case when ok then 'approved' else 'rejected' end);
end $$;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;

-- «اتنفّذ» when that service is executed on the visit
create function clinic_reception.late_add_on_execute() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'completed' and old.status is distinct from 'completed' then
    -- done once «qty» (sum of orders.quantity) of that service were executed on the visit since the request (Finance 5 review)
    update clinic_reception.late_adds x set status = 'done', new_order_id = new.id, done_at = now()
     where x.request_id = (select y.request_id from clinic_reception.late_adds y where y.visit_id = new.visit_id and y.service_id = new.service_id
                            and y.status in ('approved', 'reopened') order by y.created_at limit 1)
       and (select coalesce(sum(o.quantity), 0) from clinic_reception.orders o where o.visit_id = new.visit_id and o.service_id = new.service_id
             and o.status = 'completed' and o.created_at >= x.created_at) >= x.qty;
  end if;
  return new;
end $$;
revoke all on function clinic_reception.late_add_on_execute() from public, anon, authenticated;
create trigger trg_late_add_on_execute after update of status on clinic_reception.orders for each row execute function clinic_reception.late_add_on_execute();

-- the RPC (catalog / request / list / reopen)
create function public.clinic_reception_late_add(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'); me uuid; v clinic_reception.visits%rowtype; s clinic_reception.services%rowtype; pr uuid; why text;
        rid uuid; la clinic_reception.late_adds%rowtype; tok text; qty int;
begin
  me := clinic_reception.access(p_workspace, case when p_action in ('list', 'catalog') then 'view' else 'collect' end);
  if p_action = 'catalog' then
    return jsonb_build_object(
      'services', coalesce((select jsonb_agg(jsonb_build_object('id', s2.id, 'name', s2.name, 'price', s2.price, 'department', s2.department) order by s2.department, s2.name)
                   from clinic_reception.services s2 where s2.workspace_id = p_workspace and s2.active and not coalesce(s2.placeholder, false)), '[]'::jsonb),
      'providers', coalesce((select jsonb_agg(jsonb_build_object('id', p2.id, 'name', p2.name, 'department', p2.department) order by p2.name)
                   from clinic_reception.providers p2 where p2.workspace_id = p_workspace and p2.active), '[]'::jsonb));
  elsif p_action = 'request' then
    why := btrim(coalesce(p->>'reason', ''));
    if length(why) < 5 then raise exception 'اكتب السبب (5 حروف على الأقل)'; end if;
    tok := nullif(p->>'token', '');
    if tok is not null then
      select q.id into rid from clinic_reception.requests q where q.workspace_id = p_workspace and q.kind = 'late_add' and q.payload->>'token' = tok;
      if rid is not null then return jsonb_build_object('id', rid, 'replayed', true); end if;
    end if;
    select * into v from clinic_reception.visits where workspace_id = p_workspace and id = nullif(p->>'visit_id', '')::uuid for update;
    if not found then raise exception 'الزيارة مش موجودة'; end if;
    if v.status = 'open' then raise exception 'الزيارة لسه مفتوحة — ضيف الخدمة من كارت المريض عادي'; end if;
    if coalesce((select w.mode from clinic_reception.workspaces w where w.id = p_workspace), 'live') <> 'live' then
      raise exception 'دي مساحة التجربة — الإضافة المتأخرة للمساحة الحقيقية بس'; end if;
    if (select to_jsonb(a)->>'package_id' from clinic_reception.appointments a where a.id = v.appointment_id) is not null
       or exists (select 1 from clinic_reception.orders o where o.visit_id = v.id and o.entitlement_id is not null) then
      raise exception 'زيارة باقة — اتعامل من الباقة'; end if;
    select * into s from clinic_reception.services where workspace_id = p_workspace and id = nullif(p->>'service_id', '')::uuid and active;
    if not found then raise exception 'اختار الخدمة من القايمة'; end if;
    pr := nullif(p->>'provider_id', '')::uuid;
    if pr is null or not exists (select 1 from clinic_reception.providers where id = pr and workspace_id = p_workspace) then raise exception 'اختار الطبيب من القايمة'; end if;
    qty := coalesce(nullif(p->>'qty', '')::int, 1);
    if qty < 1 or qty > 20 then raise exception 'العدد من 1 لـ 20'; end if;
    if exists (select 1 from clinic_reception.late_adds x where x.visit_id = v.id and x.service_id = s.id and x.status in ('pending', 'approved', 'reopened')) then
      raise exception 'الخدمة دي عليها طلب إضافة لسه ما خلصش'; end if;
    if exists (select 1 from clinic_reception.orders o where o.visit_id = v.id and o.service_id = s.id and o.status = 'completed')
       and lower(coalesce(p->>'again', '')) <> 'true' then
      raise exception 'الخدمة دي متسجّلة على الزيارة — لو اتعملت مرة تانية علّم «اتعملت مرة تانية»' using hint = 'late_add_duplicate'; end if;
    insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
      values (p_workspace, 'late_add', v.id, s.price * qty,
              jsonb_build_object('visit_id', v.id, 'appointment_id', v.appointment_id, 'service_id', s.id, 'service_name', s.name, 'price', s.price,
                                 'qty', qty, 'provider_id', pr, 'provider_name', (select name from clinic_reception.providers where id = pr),
                                 'report_id', nullif(p->>'report_id', ''), 'again', lower(coalesce(p->>'again', '')) = 'true', 'token', tok),
              why, coalesce(nullif(p->>'evidence', ''), 'خدمة اتاخدت ونُسيت'), me) returning id into rid;
    insert into clinic_reception.late_adds(request_id, workspace_id, visit_id, appointment_id, service_id, provider_id, qty, report_id, created_by)
      values (rid, p_workspace, v.id, v.appointment_id, s.id, pr, qty, nullif(p->>'report_id', '')::uuid, me);
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'late_add_requested', rid, jsonb_build_object('visit_id', v.id, 'service', s.name, 'qty', qty, 'reason', why));
    return jsonb_build_object('id', rid, 'status', 'pending', 'amount', s.price * qty);
  elsif p_action = 'list' then
    return coalesce((select jsonb_agg(jsonb_build_object('id', x.request_id, 'status', x.status, 'visit_id', x.visit_id, 'appointment_id', x.appointment_id,
             'patient', pt.name, 'file_no', pt.file_no, 'service', q.payload->>'service_name', 'service_id', x.service_id, 'qty', x.qty,
             'provider_id', x.provider_id, 'provider', q.payload->>'provider_name', 'reason', q.reason, 'created_at', x.created_at,
             'created_by', clinic_reception.admin_name(x.created_by), 'review_note', q.review_note) order by x.created_at desc)
      from clinic_reception.late_adds x join clinic_reception.requests q on q.id = x.request_id
      join clinic_reception.visits vv on vv.id = x.visit_id join clinic_reception.patients pt on pt.id = vv.patient_id
     where x.workspace_id = p_workspace and (x.status in ('pending', 'approved', 'reopened') or x.created_at > now() - interval '7 days')), '[]'::jsonb);
  elsif p_action = 'reopen' then
    select * into la from clinic_reception.late_adds where workspace_id = p_workspace and request_id = nullif(p->>'id', '')::uuid for update;
    if not found or la.status not in ('approved', 'reopened') then raise exception 'الطلب ده لسه ما اتعتمدش أو خلص'; end if;
    select * into v from clinic_reception.visits where id = la.visit_id for update;
    if v.status <> 'open' then
      update clinic_reception.visits set status = 'open', closed_at = null where id = v.id;
      update clinic_reception.appointments set status = 'arrived' where id = v.appointment_id and status in ('completed', 'no_show');
      if to_regclass('clinic_reception.queue_entries') is not null then
        execute 'update clinic_reception.queue_entries set status = ''in_service'', service_ended_at = null, updated_by = $1, updated_at = now() where appointment_id = $2 and status = ''completed'''
          using me, v.appointment_id;
      end if;
    end if;
    update clinic_reception.late_adds set status = 'reopened', reopened_by = me, reopened_at = now() where request_id = la.request_id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'late_add_reopen', la.request_id, jsonb_build_object('visit_id', v.id, 'close_note', v.close_note, 'closed_at', v.closed_at));
    return jsonb_build_object('id', la.request_id, 'visit_id', v.id, 'appointment_id', v.appointment_id, 'service_id', la.service_id,
                              'provider_id', la.provider_id, 'qty', la.qty);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_late_add(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_late_add(uuid, text, jsonb) to authenticated;

-- reviewers' inbox: approved / re-opened but not executed yet
alter function public.clinic_review_inbox() rename to review_inbox_before_late_add;
alter function public.review_inbox_before_late_add() set schema clinic_reception;
revoke all on function clinic_reception.review_inbox_before_late_add() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- correction_late_add wrapper
declare r jsonb := coalesce(clinic_reception.review_inbox_before_late_add(), '{}'::jsonb); fin boolean;
begin
  fin := coalesce(public.is_super(), false) or coalesce(clinic_finance.allowed('review'), false);
  return r || jsonb_build_object('late_adds_open', coalesce((select jsonb_agg(jsonb_build_object('id', x.request_id, 'status', x.status,
             'workspace_id', x.workspace_id, 'appointment_id', x.appointment_id, 'patient', pt.name, 'file_no', pt.file_no,
             'service', q.payload->>'service_name', 'qty', x.qty, 'since', coalesce(x.reopened_at, x.created_at), 'created_by', clinic_reception.admin_name(x.created_by))
             order by coalesce(x.reopened_at, x.created_at))
      from clinic_reception.late_adds x join clinic_reception.requests q on q.id = x.request_id
      join clinic_reception.workspaces ww on ww.id = x.workspace_id and ww.mode = 'live'
      join clinic_reception.visits vv on vv.id = x.visit_id join clinic_reception.patients pt on pt.id = vv.patient_id
     where x.status in ('approved', 'reopened') and (fin or coalesce(clinic_reception.can_manage(x.workspace_id), false))), '[]'::jsonb));
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

-- the accountant's window: 'context' + catalog, 'impact' / 'prepare' for late_add
alter function public.clinic_finance_corrections(text, jsonb, uuid) rename to corrections_before_late_add;
alter function public.corrections_before_late_add(text, jsonb, uuid) set schema clinic_reception;
revoke all on function clinic_reception.corrections_before_late_add(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_corrections(p_action text, p_payload jsonb default '{}', p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- correction_late_add wrapper
declare p jsonb := coalesce(p_payload, '{}'); e clinic_reception.error_reports%rowtype; r jsonb; s clinic_reception.services%rowtype; qty int;
        why text; rid uuid; imp jsonb; age int; me uuid := public.my_admin_id();
begin
  if p_action = 'context' then
    r := clinic_reception.corrections_before_late_add(p_action, p_payload, p_token);
    select * into e from clinic_reception.error_reports where id = nullif(p->>'id', '')::uuid;
    if e.id is null then return r; end if;
    return r || jsonb_build_object('late_add_catalog', public.clinic_reception_late_add(e.workspace_id, 'catalog', '{}'::jsonb),
      'late_add_visit_open', (select v.status = 'open' from clinic_reception.visits v where v.id = e.visit_id),
      'late_add_on_visit', coalesce((select jsonb_agg(o.service_id) from clinic_reception.orders o where o.visit_id = e.visit_id and o.status = 'completed'), '[]'::jsonb));
  end if;
  if p_action not in ('impact', 'prepare') or coalesce(p->>'correction', '') <> 'late_add' then
    return clinic_reception.corrections_before_late_add(p_action, p_payload, p_token);
  end if;
  select * into e from clinic_reception.error_reports where id = nullif(p->>'id', '')::uuid;
  if not found then raise exception 'البلاغ مش موجود'; end if;
  perform clinic_reception.access(e.workspace_id, 'view');
  select * into s from clinic_reception.services where workspace_id = e.workspace_id and id = nullif(p->>'subject_id', '')::uuid and active;
  if not found then raise exception 'اختار الخدمة من القايمة'; end if;
  qty := coalesce(nullif(p->>'qty', '')::int, 1);
  if qty < 1 or qty > 20 then raise exception 'العدد من 1 لـ 20'; end if;
  imp := jsonb_build_object('lines', jsonb_build_array(
           jsonb_build_object('key', 'add', 'label', 'خدمة هتتضاف: ' || s.name || case when qty > 1 then ' × ' || qty else '' end || ' (سعر القائمة)', 'change', s.price * qty),
           jsonb_build_object('key', 'price', 'label', 'السعر', 'note', 'سعر القائمة بس — السعر الفعلي بيتحسب وقت التنفيذ حسب اتفاق الزيارة والخصم وتنازل الدكتور'),
           jsonb_build_object('key', 'how', 'label', 'إزاي', 'note', 'بعد الاعتماد الاستقبال يدوس «ضيف الخدمة اللي اتنست» وينفّذها — السعر والخصم وأتعاب الدكتور والمستلزمات بتتحسب وقت التنفيذ زي أي خدمة')),
         'credit', 0, 'total', s.price * qty);
  if p_action = 'impact' then return imp; end if;
  -- prepare
  if not (clinic_finance.allowed('create') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'مش مسموح لك تعمل تعديل — محتاج صلاحية إضافة في الحسابات' using errcode = '42501'; end if;
  select * into e from clinic_reception.error_reports where id = e.id for update;
  if e.status <> 'open' then raise exception 'البلاغ ده اتبعت أو اتقفل قبل كده'; end if;
  why := btrim(coalesce(p->>'reason', ''));
  if length(why) < 5 then raise exception 'اكتب سبب التعديل (5 حروف على الأقل)'; end if;
  r := public.clinic_reception_late_add(e.workspace_id, 'request', jsonb_build_object('visit_id', e.visit_id, 'service_id', s.id,
         'provider_id', p->>'provider_id', 'qty', qty, 'again', p->>'again', 'reason', 'بلاغ من الاستقبال: ' || left(why, 280),
         'evidence', 'بلاغ ' || left(e.id::text, 8), 'report_id', e.id, 'token', coalesce(p_token::text, gen_random_uuid()::text)));
  rid := (r->>'id')::uuid;
  select clinic_reception.today() - (a.starts_at at time zone 'Africa/Cairo')::date into age from clinic_reception.appointments a where a.id = e.appointment_id;
  update clinic_reception.error_reports
     set status = 'sent', correction_kind = 'late_add', correction_id = rid, reason = left(why, 500), impact = imp,
         needs_owner = coalesce(age, 0) > 30, handled_by = me, handled_at = now(),
         history = history || jsonb_build_array(jsonb_build_object('at', now(), 'by', me, 'step', 'prepared', 'kind', 'late_add', 'id', rid, 'note', why))
   where id = e.id;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (e.workspace_id, me, 'correction_prepared', e.appointment_id, jsonb_build_object('report', e.id, 'kind', 'late_add', 'request', rid, 'impact', imp, 'age_days', age));
  return jsonb_build_object('id', e.id, 'status', 'sent', 'correction_id', rid, 'needs_owner', coalesce(age, 0) > 30, 'impact', imp);
end $$;
revoke all on function public.clinic_finance_corrections(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_corrections(text, jsonb, uuid) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare ws uuid; ra uuid; ac uuid; fm uuid; vi uuid; ap uuid; s2 uuid; prov uuid; rep uuid; rep2 uuid; r jsonb; rid uuid; ib jsonb; t0 timestamptz; tm text := '';
begin
  select v into ws from la_ctx where k = 'ws'; select v into ra from la_ctx where k = 'ra'; select v into ac from la_ctx where k = 'ac'; select v into fm from la_ctx where k = 'fm';
  select v into vi from la_ctx where k = 'vi'; select v into ap from la_ctx where k = 'ap'; select v into s2 from la_ctx where k = 's2'; select v into prov from la_ctx where k = 'prov';
  select v into rep from la_ctx where k = 'rep'; select v into rep2 from la_ctx where k = 'rep2';
  if rep is null then return; end if;
  -- the accountant
  perform pg_temp.la_as(ac);
  t0 := clock_timestamp(); r := pg_temp.la_corr('context', jsonb_build_object('id', rep)); tm := tm || 'context ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  insert into la_res(chk, ok, detail) values ('02 context: the catalog of active services + doctors, the visit is not open',
    jsonb_array_length(coalesce(r->'late_add_catalog'->'services', '[]')) > 0 and jsonb_array_length(coalesce(r->'late_add_catalog'->'providers', '[]')) > 0
    and r->>'late_add_visit_open' = 'false' and r ? 'invoices', coalesce(r->>'error', 'services ' || jsonb_array_length(coalesce(r->'late_add_catalog'->'services', '[]'))));
  t0 := clock_timestamp(); r := pg_temp.la_corr('impact', jsonb_build_object('id', rep, 'correction', 'late_add', 'subject_id', s2, 'qty', 2)); tm := tm || 'impact ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  insert into la_res(chk, ok, detail) values ('03 impact: the service × 2, credit 0, list-price label, «how» note',
    r->>'credit' = '0' and (r->'lines'->0->>'key') = 'add' and (r->'lines'->1->>'key') = 'price' and (r->'lines'->2->>'key') = 'how', coalesce(r->>'error', left(r::text, 200)));
  r := pg_temp.la_corr('prepare', jsonb_build_object('id', rep, 'correction', 'late_add', 'subject_id', s2, 'reason', 'تجربة — اتنست'));
  insert into la_res(chk, ok, detail) values ('04 prepare without the doctor is refused', r->>'error' like '%الطبيب%', coalesce(r->>'error', 'filed?!'));
  t0 := clock_timestamp();
  r := pg_temp.la_corr('prepare', jsonb_build_object('id', rep, 'correction', 'late_add', 'subject_id', s2, 'provider_id', prov, 'qty', 1, 'reason', 'تجربة — اتنست'));
  tm := tm || 'prepare ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  rid := nullif(r->>'correction_id', '')::uuid;
  insert into la_res(chk, ok, detail) values ('05 the accountant files it: request late_add pending, report «sent», nothing added to the visit',
    r->>'status' = 'sent' and rid is not null and (select kind = 'late_add' and status = 'pending' and created_by = ac from clinic_reception.requests where id = rid)
    and (select count(*) from clinic_reception.orders where visit_id = vi) = 1, coalesce(r->>'error', left(r::text, 200)));
  if rid is null then return; end if;
  r := pg_temp.la_corr('decide', jsonb_build_object('id', rep, 'approve', 'true', 'note', 'تجربة'));
  insert into la_res(chk, ok, detail) values ('06 the maker cannot approve his own', r ? 'error' and (select status from clinic_reception.late_adds where request_id = rid) = 'pending', coalesce(r->>'error', 'approved?!'));
  -- the plain reception cannot decide
  perform pg_temp.la_as(ra);
  r := pg_temp.la_corr('decide', jsonb_build_object('id', rep, 'approve', 'true', 'note', 'تجربة'));
  insert into la_res(chk, ok, detail) values ('07 the reception cannot approve', r ? 'error' and (select status from clinic_reception.late_adds where request_id = rid) = 'pending', coalesce(r->>'error', 'approved?!'));
  -- the financial manager
  perform pg_temp.la_as(fm);
  t0 := clock_timestamp(); r := pg_temp.la_corr('decide', jsonb_build_object('id', rep, 'approve', 'true', 'note', 'تجربة — موافقة')); tm := tm || 'decide ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  insert into la_res(chk, ok, detail) values ('08 the financial manager approves: late_add approved, report closed, NOTHING added / posted',
    (select status from clinic_reception.late_adds where request_id = rid) = 'approved' and (select status from clinic_reception.requests where id = rid) = 'approved'
    and (select status from clinic_reception.error_reports where id = rep) in ('done', 'refund_due') and (select count(*) from clinic_reception.orders where visit_id = vi) = 1
    and (select status from clinic_reception.visits where id = vi) = 'completed', coalesce(r->>'error', left(r::text, 200)));
  t0 := clock_timestamp(); begin ib := public.clinic_review_inbox(); exception when others then ib := jsonb_build_object('error', sqlerrm); end; tm := tm || 'inbox ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  insert into la_res(chk, ok, detail) values ('09 the reviewers inbox lists it until executed', coalesce(ib->'late_adds_open' @> jsonb_build_array(jsonb_build_object('id', rid, 'status', 'approved')), false),
    coalesce(ib->>'error', left((ib->'late_adds_open')::text, 200)));
  -- the reception
  perform pg_temp.la_as(ra);
  t0 := clock_timestamp(); r := pg_temp.la_rx(ws, 'list', '{}'); tm := tm || 'list ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  insert into la_res(chk, ok, detail) values ('10 the reception list shows it approved', coalesce(r @> jsonb_build_array(jsonb_build_object('id', rid, 'status', 'approved')), false), coalesce(r->>'error', 'list'));
  r := pg_temp.la_rx(ws, 'reopen', jsonb_build_object('id', rid));
  insert into la_res(chk, ok, detail) values ('11 «افتح الزيارة وضيفها» re-opens the visit', (r->>'service_id')::uuid = s2 and (select status from clinic_reception.visits where id = vi) = 'open'
    and (select status from clinic_reception.appointments where id = ap) = 'arrived', coalesce(r->>'error', left(r::text, 200)));
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
    values (ws, vi, s2, prov, 0, jsonb_build_object('code', 'DRY2', 'name', 'تجربة'), 'ordered', ra);
  update clinic_reception.orders set status = 'completed' where visit_id = vi and service_id = s2 and status = 'ordered';
  insert into la_res(chk, ok, detail) values ('12 executing it marks the request done', (select status from clinic_reception.late_adds where request_id = rid) = 'done',
    (select status from clinic_reception.late_adds where request_id = rid));
  perform pg_temp.la_as(fm);
  begin ib := public.clinic_review_inbox(); exception when others then ib := jsonb_build_object('error', sqlerrm); end;
  insert into la_res(chk, ok, detail) values ('13 done leaves the inbox', ib ? 'late_adds_open' and not exists (select 1 from jsonb_array_elements(ib->'late_adds_open') e where e->>'id' = rid::text), coalesce(ib->>'error', 'ok'));
  -- > 30 days: the owner only
  perform pg_temp.la_as(ac);
  r := pg_temp.la_corr('prepare', jsonb_build_object('id', rep2, 'correction', 'late_add', 'subject_id', s2, 'provider_id', prov, 'reason', 'تجربة — من شهر ونص'));
  insert into la_res(chk, ok, detail) values ('14 a visit older than 30 days → needs the owner', r->>'needs_owner' = 'true', coalesce(r->>'error', left(r::text, 200)));
  perform pg_temp.la_as(fm);
  r := pg_temp.la_corr('decide', jsonb_build_object('id', rep2, 'approve', 'true', 'note', 'تجربة'));
  insert into la_res(chk, ok, detail) values ('15 the financial manager cannot approve it (owner only)', r ? 'error', coalesce(r->>'error', 'approved?!'));
  r := pg_temp.la_corr('decide', jsonb_build_object('id', rep2, 'approve', 'false', 'note', 'تجربة — رفض'));
  insert into la_res(chk, ok, detail) values ('16 … but can reject it', (select status from clinic_reception.late_adds where report_id = rep2) = 'rejected', coalesce(r->>'error', left(r::text, 200)));
  insert into la_res(chk, ok, detail) values ('17 timings', true, tm);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into la_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 18, count(*) filter (where ok) || '/' || count(*) from la_res;
select n, chk, ok, detail from la_res order by n;
rollback;
