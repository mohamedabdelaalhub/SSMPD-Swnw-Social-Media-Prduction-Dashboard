-- «تبديل الخدمة بعد التنفيذ» (item 3, part 2 — owner «نفذ الباقي بالترتيب» 2026-12-14; main chat chose option A: «آمن ومفيش محاسبة
-- جديدة»). SCOPE (owner 2026-12-14): only a visit that is already FINISHED («انهاء») and posted — while the visit is open,
-- service changes are free and need no approval (separate PR). Swap ANY executed service of a finished visit to ANY other service, whatever the price difference — built ONLY from existing money paths:
--   1) the reception files ONE «تبديل الخدمة» request (kind service_swap; collect right): the executed service, the new service (optionally
--      its doctor) and the reason. Refused for a package / entitlement service, an insurance / entity claim, or a service with a pending
--      request. Nothing changes yet.
--   2) «اعتماد التشغيل» first (20261214130000 — the swap joins clinic_reception.ops_needed), then the financial reviewer (a money kind:
--      clinic_reception.money_request_kind + clinic_finance.allowed('review'); maker ≠ checker; ops ≠ finance).
--   3) on the financial approval the OLD service is cancelled through the EXISTING «إلغاء خدمة اتدخلت بالغلط»: a service_void request
--      (filed in the requester's name, amount fixed by the existing check trigger) is approved through the full existing review chain —
--      the same postings (unpaid → 4192/1122, paid → the patient's credit 2150, the doctor's fee reversed, a paid-out part → 1194, the
--      30-day owner rule). No new journal kind.
--   4) the swap then waits for the reception: «نفّذ الخدمة الجديدة» re-opens the visit (status open, as «تعديل قبل التحصيل» does, but
--      allowed for an approved swap on any day). The reception adds and executes the new service through the NORMAL path (its real price,
--      discount, doctor fee from the contract, center share, supplies); the patient's credit is applied automatically when the new
--      service is EXECUTED (not at collection), and the visit is finished as usual. The swap is «اتنفّذ» when an order of the new service on that visit is executed (trigger).
--   The swap is complete only when the reception executes the new service — the screens say so.
-- clinic_reception.service_swaps keeps the trail. Nothing removed.
-- Rollback: supabase/rollbacks/20261214140000_service_swap.rollback.sql — Live dry-run: tests/service-swap-live-rollback.sql
begin;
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
commit;
