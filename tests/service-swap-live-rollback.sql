-- Live dry-run of 20261214140000_service_swap — ONE transaction ending in ROLLBACK (nothing kept, nothing sent, nothing posted for real).
-- Prerequisite on the server: 20261214130000 «اعتماد التشغيل» (the body refuses otherwise). Fixture inside the transaction only: a THROWAWAY
-- patient + a closed visit with one executed service (real doctor / service of the live Sono workspace, catalog read only, price 0 so the
-- existing void posts nothing) + its invoice; another live service is the new one. Calls run as a plain reception member (docs/LIVE-TESTS.md
-- snippet, own JWT) for the request / list / reopen; the finance step is called as the database owner with a financial reviewer id, like the
-- RPC does. Output: one table + «999 all checks». Ids / statuses only.
begin;
set local statement_timeout = '120s';
create temp table ss_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table ss_ctx(k text primary key, v uuid) on commit drop;
create function pg_temp.ss_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.ss_call(ws uuid, a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_service_swap(ws, a, p);
  perform set_config('role', 'postgres', true); return coalesce(r, '{}'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
do $pre$
declare ws uuid; ra uuid; ru uuid; fm uuid; fu uuid; prov uuid; s1 uuid; s2 uuid; pt uuid; ap uuid; vi uuid; od uuid; inv uuid; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select xr_a.id, xr_a.user_id into ra, ru from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.workspace_id = ws and m.admin_id = xr_a.id and 'collect' = any(m.capabilities))
   order by xr_a.created_at limit 1;
  select a.id, a.user_id into fm, fu from public.admins a where a.active and a.user_id is not null and a.role = 'financial_manager' order by a.created_at limit 1;
  select o.provider_id, o.service_id into prov, s1 from clinic_reception.orders o where o.workspace_id = ws and o.status = 'completed' order by o.created_at desc limit 1;
  select s.id into s2 from clinic_reception.services s where s.workspace_id = ws and coalesce(s.active, true) and s.id <> s1 order by s.name limit 1;
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
      values (ws, 'ZZ-DRY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', ra) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, prov, s1, now() - interval '3 hours', now() - interval '170 minutes', 'completed', ra) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at, closed_at)
      values (ws, ap, pt, 'completed', ra, now() - interval '3 hours', now() - interval '2 hours') returning id into vi;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      values (ws, vi, s1, prov, 0, jsonb_build_object('code', 'DRY', 'name', 'تجربة'), 'completed', ra) returning id into od;
    insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description)
      values (ws, pt, vi, od, 'service', 1, 'تجربة — تتلغي') returning id into inv;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into ss_res(chk, ok, detail) values ('00 fixture (throwaway patient / closed visit / executed service + invoice; a reception member; a financial manager)',
    err is null and inv is not null and ru is not null and fm is not null and s2 is not null,
    coalesce(err, 'rx ' || left(coalesce(ru::text, '-'), 8) || ' fm ' || left(coalesce(fm::text, '-'), 8)));
  if inv is null or ru is null or fm is null or s2 is null then return; end if;
  insert into ss_ctx values ('ws', ws), ('ru', ru), ('ra', ra), ('fm', fm), ('od', od), ('vi', vi), ('ap', ap), ('s2', s2);
  insert into ss_res(chk, ok, detail) values ('01 before: no swap yet', to_regprocedure('public.clinic_reception_service_swap(uuid,text,jsonb)') is null, 'absent');
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.review_operation_before_ops(uuid,jsonb,uuid)') is null then raise exception 'طبّق «اعتماد التشغيل» (20261214130000) الأول'; end if;
  if to_regprocedure('clinic_reception.money_request_kind(text)') is null then raise exception 'money_request_kind غير موجودة'; end if;
  if to_regclass('clinic_reception.service_swaps') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.service_swap_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.service_swap_saved_defs enable row level security;
revoke all on clinic_reception.service_swap_saved_defs from public, anon, authenticated;

-- the kind (requests_kind_check + money kinds + ops) — old definitions saved
do $$ declare d text; nd text; n int; begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_reception.requests'::regclass and conname = 'requests_kind_check';
  if d is null or position('''visit_edit''::text' in d) = 0 then raise exception 'requests_kind_check غير متوقع: %', d; end if;
  insert into clinic_reception.service_swap_saved_defs values ('constraint:requests_kind_check', d);
  nd := replace(d, '''visit_edit''::text', '''visit_edit''::text, ''service_swap''::text');
  execute 'alter table clinic_reception.requests drop constraint requests_kind_check';
  execute 'alter table clinic_reception.requests add constraint requests_kind_check ' || nd;
  d := pg_get_functiondef('clinic_reception.money_request_kind(text)'::regprocedure);
  insert into clinic_reception.service_swap_saved_defs values ('clinic_reception.money_request_kind(text)', d);
  -- anchor = the quoted kind only (the live body continues after it: «'visit_edit', 'approval_conversion', 'approval_refund')», 20261213100000)
  n := (length(d) - length(replace(d, '''visit_edit''', ''))) / length('''visit_edit'''); if n <> 1 then raise exception 'money_request_kind anchor found % times (md5 %)', n, md5(d); end if;
  execute replace(d, '''visit_edit''', '''visit_edit'', ''service_swap''');
  if not clinic_reception.money_request_kind('service_swap') or not clinic_reception.money_request_kind('visit_edit') or not clinic_reception.money_request_kind('refund') then
    raise exception 'money_request_kind patch failed'; end if;
  d := pg_get_functiondef('clinic_reception.ops_needed(text,jsonb)'::regprocedure);
  insert into clinic_reception.service_swap_saved_defs values ('clinic_reception.ops_needed(text,jsonb)', d);
  n := (length(d) - length(replace(d, 'p_kind = ''visit_edit'' or', ''))) / length('p_kind = ''visit_edit'' or'); if n <> 1 then raise exception 'ops_needed anchor found % times', n; end if;
  execute replace(d, 'p_kind = ''visit_edit'' or', 'p_kind in (''visit_edit'', ''service_swap'') or');
end $$;

create table clinic_reception.service_swaps(
  request_id uuid primary key references clinic_reception.requests(id),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  order_id uuid not null references clinic_reception.orders(id),
  invoice_id uuid not null references clinic_reception.invoices(id),
  visit_id uuid not null references clinic_reception.visits(id),
  appointment_id uuid not null references clinic_reception.appointments(id),
  new_service_id uuid not null references clinic_reception.services(id),
  new_provider_id uuid references clinic_reception.providers(id),
  status text not null default 'pending' check (status in ('pending', 'rejected', 'voided', 'reopened', 'done')),
  void_request_id uuid references clinic_reception.requests(id),
  new_order_id uuid references clinic_reception.orders(id),
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  reopened_by uuid references public.admins(id), reopened_at timestamptz, done_at timestamptz);
create index service_swaps_visit on clinic_reception.service_swaps(visit_id, status);
alter table clinic_reception.service_swaps enable row level security;
revoke all on clinic_reception.service_swaps from public, anon, authenticated;

-- the financial decision of a swap: approve = the existing service_void through the whole existing review chain
alter function clinic_reception.review_operation(uuid, jsonb, uuid) rename to review_operation_before_swap;
revoke all on function clinic_reception.review_operation_before_swap(uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.review_operation(p_workspace uuid, p_payload jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare q clinic_reception.requests%rowtype; sw clinic_reception.service_swaps%rowtype; ok boolean; note text; vid uuid;
begin
  select * into q from clinic_reception.requests where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace for update;
  if not found or q.kind <> 'service_swap' then return clinic_reception.review_operation_before_swap(p_workspace, p_payload, p_me); end if;
  if q.ops_status = 'pending' then raise exception 'الطلب ده مستني «اعتماد التشغيل» الأول' using errcode = '42501'; end if;
  if q.ops_status = 'approved' and q.ops_by = p_me then raise exception 'إنت اعتمدت الطلب ده في التشغيل — المراجعة المالية لحد تاني' using errcode = '42501'; end if;
  if not clinic_finance.allowed('review') then raise exception 'القرار ده للمدير المالي أو الإدارة بس' using errcode = '42501'; end if;
  ok := (p_payload->>'approve')::boolean; note := btrim(coalesce(p_payload->>'note', ''));
  if q.created_by = p_me or q.status <> 'pending' or ok is null or length(note) < 3 then
    raise exception 'الطلب يحتاج مراجعًا آخر غير اللي قدّمه، وسبب القرار'; end if;
  select * into sw from clinic_reception.service_swaps where request_id = q.id for update;
  if not ok then
    update clinic_reception.requests set status = 'rejected', reviewed_by = p_me, review_note = note where id = q.id;
    update clinic_reception.service_swaps set status = 'rejected' where request_id = q.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, p_me, 'service_swap_rejected', q.id, jsonb_build_object('note', note));
    return jsonb_build_object('id', q.id, 'status', 'rejected');
  end if;
  -- the old service: the EXISTING «إلغاء خدمة اتدخلت بالغلط» (check trigger fixes the amount; full review chain posts it)
  insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
    values (p_workspace, 'service_void', sw.invoice_id, 0,
            jsonb_build_object('kind', 'service_void', 'subject_id', sw.invoice_id, 'from_swap', q.id, 'visit_id', sw.visit_id, 'appointment_id', sw.appointment_id),
            q.reason, 'تبديل خدمة — ' || coalesce(q.payload->>'new_service_name', ''), q.created_by) returning id into vid;
  perform clinic_reception.review_operation(p_workspace, jsonb_build_object('id', vid, 'approve', true, 'note', 'تبديل خدمة: ' || note), p_me);
  update clinic_reception.requests set status = 'approved', reviewed_by = p_me, review_note = note where id = q.id;
  update clinic_reception.service_swaps set status = 'voided', void_request_id = vid where request_id = q.id;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, p_me, 'service_swap_approved', q.id, jsonb_build_object('void_request', vid, 'note', note));
  return jsonb_build_object('id', q.id, 'status', 'approved', 'void_request', vid);
end $$;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;

-- the swap is «اتنفّذ» when an order of the new service on that visit is executed
create function clinic_reception.service_swap_on_execute() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'completed' and old.status is distinct from 'completed' then
    update clinic_reception.service_swaps set status = 'done', new_order_id = new.id, done_at = now()
     where visit_id = new.visit_id and new_service_id = new.service_id and status in ('voided', 'reopened');
  end if;
  return new;
end $$;
create trigger trg_service_swap_on_execute after update of status on clinic_reception.orders for each row execute function clinic_reception.service_swap_on_execute();
revoke all on function clinic_reception.service_swap_on_execute() from public, anon, authenticated;

create function public.clinic_reception_service_swap(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'); me uuid; o clinic_reception.orders%rowtype; v clinic_reception.visits%rowtype; i clinic_reception.invoices%rowtype;
        s clinic_reception.services%rowtype; pr uuid; why text; rid uuid; sw clinic_reception.service_swaps%rowtype; tok text;
begin
  me := clinic_reception.access(p_workspace, case when p_action in ('list', 'orders') then 'view' else 'collect' end);
  if p_action = 'request' then
    why := btrim(coalesce(p->>'reason', ''));
    if length(why) < 5 then raise exception 'اكتب السبب (مثلاً: الدكتور عمل حشو عادي مش حشو عصب)'; end if;
    tok := nullif(p->>'token', '');
    if tok is not null then
      select q.id into rid from clinic_reception.requests q where q.workspace_id = p_workspace and q.kind = 'service_swap' and q.payload->>'token' = tok;
      if rid is not null then return jsonb_build_object('id', rid, 'replayed', true); end if;
    end if;
    select * into o from clinic_reception.orders where workspace_id = p_workspace and id = nullif(p->>'order_id', '')::uuid for update;
    if not found or o.status <> 'completed' then raise exception 'اختار خدمة اتنفذت'; end if;
    select * into v from clinic_reception.visits where id = o.visit_id;
    select * into i from clinic_reception.invoices where order_id = o.id and kind = 'service' order by created_at limit 1;
    if i.id is null then raise exception 'الخدمة دي مالهاش فاتورة — كلّم الحسابات'; end if;
    if o.entitlement_id is not null or i.package_id is not null then raise exception 'خدمة من باكج — التبديل مش متاح عليها في النسخة دي'; end if;
    if coalesce(i.payer_amount, 0) > 0 or exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id) then
      raise exception 'خدمة على جهة / تأمين — التبديل مش متاح عليها في النسخة دي'; end if;
    if exists (select 1 from clinic_reception.requests q where q.workspace_id = p_workspace and q.subject_id = i.id and q.status = 'pending') then
      raise exception 'على الخدمة دي طلب تاني مستني الموافقة'; end if;
    if exists (select 1 from clinic_reception.service_swaps x where x.order_id = o.id and x.status in ('pending', 'voided', 'reopened')) then
      raise exception 'على الخدمة دي تبديل لسه ما خلصش'; end if;
    select * into s from clinic_reception.services where workspace_id = p_workspace and id = nullif(p->>'service_id', '')::uuid and coalesce(active, true);
    if not found then raise exception 'اختار الخدمة الجديدة من القايمة'; end if;
    if s.id = o.service_id then raise exception 'نفس الخدمة — مفيش تبديل'; end if;
    pr := nullif(p->>'provider_id', '')::uuid;
    if pr is not null and not exists (select 1 from clinic_reception.providers where id = pr and workspace_id = p_workspace) then raise exception 'اختار الطبيب من القايمة'; end if;
    insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
      values (p_workspace, 'service_swap', i.id, coalesce(i.amount, 0),
              jsonb_build_object('order_id', o.id, 'old_service_name', o.snapshot->>'name', 'new_service_id', s.id, 'new_service_name', s.name,
                                 'new_price', s.price, 'new_provider_id', pr, 'visit_id', v.id, 'appointment_id', v.appointment_id, 'token', tok),
              why, 'تبديل خدمة من الاستقبال', me) returning id into rid;
    insert into clinic_reception.service_swaps(request_id, workspace_id, order_id, invoice_id, visit_id, appointment_id, new_service_id, new_provider_id, created_by)
      values (rid, p_workspace, o.id, i.id, v.id, v.appointment_id, s.id, pr, me);
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'service_swap_requested', rid, jsonb_build_object('order_id', o.id, 'new_service', s.name, 'reason', why));
    return jsonb_build_object('id', rid, 'status', 'pending');
  elsif p_action = 'orders' then  -- the executed services of a visit, and whether each can be swapped
    select * into v from clinic_reception.visits where workspace_id = p_workspace and id = nullif(p->>'visit_id', '')::uuid;
    if not found then raise exception 'الزيارة مش موجودة'; end if;
    return coalesce((select jsonb_agg(jsonb_build_object('order_id', o2.id, 'service', o2.snapshot->>'name', 'service_id', o2.service_id, 'amount', i2.amount,
             'why_not', case when i2.id is null then 'مالهاش فاتورة'
                             when o2.entitlement_id is not null or i2.package_id is not null then 'من باكج'
                             when coalesce(i2.payer_amount, 0) > 0 or exists (select 1 from clinic_reception.claims c where c.invoice_id = i2.id) then 'على جهة / تأمين'
                             when exists (select 1 from clinic_reception.requests q where q.workspace_id = p_workspace and q.subject_id = i2.id and q.status = 'pending') then 'عليها طلب مستني'
                             when exists (select 1 from clinic_reception.service_swaps x where x.order_id = o2.id and x.status in ('pending', 'voided', 'reopened')) then 'عليها تبديل لسه ما خلصش'
                        end) order by o2.created_at)
      from clinic_reception.orders o2 left join clinic_reception.invoices i2 on i2.order_id = o2.id and i2.kind = 'service'
     where o2.visit_id = v.id and o2.status = 'completed'), '[]'::jsonb);
  elsif p_action = 'list' then
    return coalesce((select jsonb_agg(jsonb_build_object('id', x.request_id, 'status', x.status, 'visit_id', x.visit_id, 'appointment_id', x.appointment_id,
             'patient', pt.name, 'file_no', pt.file_no, 'old_service', q.payload->>'old_service_name', 'new_service', q.payload->>'new_service_name',
             'new_service_id', x.new_service_id, 'new_provider_id', x.new_provider_id, 'new_price', q.payload->'new_price', 'reason', q.reason,
             'ops_status', q.ops_status, 'created_at', x.created_at, 'created_by', clinic_reception.admin_name(x.created_by), 'review_note', q.review_note)
             order by x.created_at desc)
      from clinic_reception.service_swaps x join clinic_reception.requests q on q.id = x.request_id
      join clinic_reception.visits vv on vv.id = x.visit_id join clinic_reception.patients pt on pt.id = vv.patient_id
     where x.workspace_id = p_workspace and (x.status in ('pending', 'voided', 'reopened') or x.created_at > now() - interval '7 days')), '[]'::jsonb);
  elsif p_action = 'reopen' then
    select * into sw from clinic_reception.service_swaps where workspace_id = p_workspace and request_id = nullif(p->>'id', '')::uuid for update;
    if not found or sw.status not in ('voided', 'reopened') then raise exception 'التبديل ده لسه ما اتعتمدش أو خلص'; end if;
    select * into v from clinic_reception.visits where id = sw.visit_id for update;
    if v.status <> 'open' then
      update clinic_reception.visits set status = 'open', closed_at = null where id = v.id;
      update clinic_reception.appointments set status = 'arrived' where id = v.appointment_id and status in ('completed', 'no_show');
      if to_regclass('clinic_reception.queue_entries') is not null then
        execute 'update clinic_reception.queue_entries set status = ''in_service'', service_ended_at = null, updated_by = $1, updated_at = now() where appointment_id = $2 and status = ''completed'''
          using me, v.appointment_id;
      end if;
    end if;
    update clinic_reception.service_swaps set status = 'reopened', reopened_by = me, reopened_at = now() where request_id = sw.request_id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'service_swap_reopen', sw.request_id, jsonb_build_object('visit_id', v.id, 'close_note', v.close_note, 'closed_at', v.closed_at));
    return jsonb_build_object('id', sw.request_id, 'visit_id', v.id, 'appointment_id', v.appointment_id, 'new_service_id', sw.new_service_id, 'new_provider_id', sw.new_provider_id);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_service_swap(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_service_swap(uuid, text, jsonb) to authenticated;


-- Finance 4 review: a swap that is approved / re-opened but whose new service is NOT executed yet must not stay silent. The
-- reviewers' inbox (public.clinic_review_inbox, wrapped again; previous body → clinic_reception.review_inbox_before_swap) adds a
-- read-only list «swaps_open»: every swap in 'voided' / 'reopened' the caller may see (reception manager of that workspace, the
-- financial reviewer, super admin). Nothing in «requests» changes and nothing is counted as money: a swap carries no amount here.
alter function public.clinic_review_inbox() rename to review_inbox_before_swap;
alter function public.review_inbox_before_swap() set schema clinic_reception;
revoke all on function clinic_reception.review_inbox_before_swap() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := coalesce(clinic_reception.review_inbox_before_swap(), '{}'::jsonb); fin boolean; sa boolean;
begin
  sa := coalesce(public.is_super(), false);
  fin := sa or coalesce(clinic_finance.allowed('review'), false);
  return r || jsonb_build_object('swaps_open', coalesce((select jsonb_agg(jsonb_build_object('id', x.request_id, 'status', x.status,
             'workspace_id', x.workspace_id, 'appointment_id', x.appointment_id, 'patient', pt.name, 'file_no', pt.file_no,
             'old_service', q.payload->>'old_service_name', 'new_service', q.payload->>'new_service_name',
             'since', coalesce(x.reopened_at, x.created_at), 'created_by', clinic_reception.admin_name(x.created_by))
             order by coalesce(x.reopened_at, x.created_at))
      from clinic_reception.service_swaps x join clinic_reception.requests q on q.id = x.request_id
      join clinic_reception.visits vv on vv.id = x.visit_id join clinic_reception.patients pt on pt.id = vv.patient_id
     where x.status in ('voided', 'reopened') and (fin or coalesce(clinic_reception.can_manage(x.workspace_id), false))), '[]'::jsonb));
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare ws uuid; ru uuid; ra uuid; fm uuid; od uuid; vi uuid; ap uuid; s2 uuid; r jsonb; rid uuid; x jsonb; ib jsonb;
begin
  select v into ws from ss_ctx where k = 'ws'; select v into ru from ss_ctx where k = 'ru'; select v into ra from ss_ctx where k = 'ra'; select v into fm from ss_ctx where k = 'fm';
  select v into od from ss_ctx where k = 'od'; select v into vi from ss_ctx where k = 'vi'; select v into ap from ss_ctx where k = 'ap'; select v into s2 from ss_ctx where k = 's2';
  if od is null then return; end if;
  perform pg_temp.ss_as(ru);
  r := pg_temp.ss_call(ws, 'request', jsonb_build_object('order_id', od, 'service_id', s2, 'reason', 'x'));
  insert into ss_res(chk, ok, detail) values ('02 a reason is required', r->>'error' like '%اكتب السبب%', coalesce(r->>'error', 'filed?!'));
  r := pg_temp.ss_call(ws, 'request', jsonb_build_object('order_id', od, 'service_id', s2, 'reason', 'تجربة — الخدمة اتسجلت غلط'));
  rid := nullif(r->>'id', '')::uuid;
  insert into ss_res(chk, ok, detail) values ('03 the reception files ONE swap request', r->>'status' = 'pending' and rid is not null, coalesce(r->>'error', r::text));
  if rid is null then return; end if;
  r := pg_temp.ss_call(ws, 'list', '{}');
  insert into ss_res(chk, ok, detail) values ('04 the list shows it pending', r @> jsonb_build_array(jsonb_build_object('id', rid, 'status', 'pending')), coalesce(r->>'error', 'list'));
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select user_id from public.admins where id = fm), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', (select user_id from public.admins where id = fm)::text, true);
  x := clinic_reception.review_operation(ws, jsonb_build_object('id', rid, 'approve', true, 'note', 'تجربة — موافقة'), fm);
  insert into ss_res(chk, ok, detail) values ('05 finance approves → the existing service_void is approved in the requester name + old service cancelled',
    x->>'status' = 'approved' and (select status = 'approved' and kind = 'service_void' and created_by = ra from clinic_reception.requests where id = (x->>'void_request')::uuid)
    and (select status from clinic_reception.orders where id = od) = 'cancelled', x::text);
  perform pg_temp.ss_as(ru);
  r := pg_temp.ss_call(ws, 'reopen', jsonb_build_object('id', rid));
  insert into ss_res(chk, ok, detail) values ('06 «نفّذ الخدمة الجديدة» re-opens the visit for the reception',
    (r->>'visit_id')::uuid = vi and (select status from clinic_reception.visits where id = vi) = 'open', coalesce(r->>'error', r::text));
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select user_id from public.admins where id = fm), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', (select user_id from public.admins where id = fm)::text, true);
  begin ib := public.clinic_review_inbox(); exception when others then ib := jsonb_build_object('error', sqlerrm); end;
  insert into ss_res(chk, ok, detail) values ('06b the reviewers inbox lists the re-opened swap (read-only, no amount)',
    coalesce(ib->'swaps_open' @> jsonb_build_array(jsonb_build_object('id', rid, 'status', 'reopened')), false)
    and not exists (select 1 from jsonb_array_elements(coalesce(ib->'swaps_open', '[]')) e where e->>'id' = rid::text and e ? 'amount'),
    coalesce(ib->>'error', left((ib->'swaps_open')::text, 300)));
  perform pg_temp.ss_as(ru);
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
    select ws, vi, s2, o.provider_id, 0, jsonb_build_object('code', 'DRY2', 'name', 'تجربة'), 'ordered', ra from clinic_reception.orders o where o.id = od;
  update clinic_reception.orders set status = 'completed' where visit_id = vi and service_id = s2 and status = 'ordered';
  insert into ss_res(chk, ok, detail) values ('07 executing the new service marks the swap done',
    (select status from clinic_reception.service_swaps where request_id = rid) = 'done', (select status from clinic_reception.service_swaps where request_id = rid));
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select user_id from public.admins where id = fm), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', (select user_id from public.admins where id = fm)::text, true);
  begin ib := public.clinic_review_inbox(); exception when others then ib := jsonb_build_object('error', sqlerrm); end;
  insert into ss_res(chk, ok, detail) values ('07b the done swap leaves the inbox list',
    ib ? 'swaps_open' and not exists (select 1 from jsonb_array_elements(ib->'swaps_open') e where e->>'id' = rid::text), coalesce(ib->>'error', 'ok'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into ss_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 10, count(*) filter (where ok) || '/' || count(*) from ss_res;
select n, chk, ok, detail from ss_res order by n;
rollback;
