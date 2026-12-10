-- Live dry-run (rolled back) of 20261210910000_own_case_rate_retro.sql. 20261210900000 is live (checked first, refused if missing);
-- then this migration's body verbatim between the body markers.
-- TEMPORARY rows only (cloned from real rows so every NOT NULL / check is met; inserted with session_replication_role = replica): a test
-- doctor, «جلسة» service, an ACTIVE percent contract 60% with no own rate, its agreement, and this month 3 executed orders with their
-- doctor_fee journal rows — A «تحويل من دكتور» with NO referrer yet (net 1,000 fee 600), B the same but already in an APPROVED payout
-- (net 800 fee 480), C walk-in (net 1,000 fee 600). No real order is touched; ROLLBACK at the end.
--   1 accountant: the form's candidates are A and B; marking the walk-in is refused; 'preview' with own_case_orders [A, B] lists both
--     (B flagged paid out); a start before the 1st of the month is refused; 'request' → pending; the accountant cannot 'review'.
--   2 a financial manager (another person) approves → A 600 → 700, B 480 → 560 in «paid_out», C 600; Dr 5111 / Cr 2120 100 and 80 with the
--     original dimensions; own_case_retro_fees rows; nothing else changed DB-wide (only these 2 doctor_fee values differ).
-- Output: PASS / FAIL rows.
begin;
set local lock_timeout = '5s';

-- 20261210900000 (#1361) is applied on live since 2026-12-10 17:32Z, so its body is NOT run here; refuse if it is missing.
do $$ begin
  if to_regclass('clinic_reception.own_case_rate_saved_defs') is null then raise exception 'طبّق 20261210900000_doctor_own_case_rate الأول'; end if;
end $$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.own_case_retro_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.own_case_rate_saved_defs') is null then raise exception 'طبّق 20261210900000_doctor_own_case_rate الأول'; end if;
  if left(md5(pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure)), 8) <> '30c7653c' then
    raise exception 'clinic_reception.fee_rate اتغيرت على السيرفر (md5 %) — راجع قبل التطبيق',
      md5(pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure)); end if;
end $$;

create table clinic_finance.own_case_retro_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.own_case_retro_saved_defs enable row level security;
revoke all on clinic_finance.own_case_retro_saved_defs from public, anon, authenticated;

create table if not exists clinic_finance.own_case_rate_retro (   -- kept by the rollback (records)
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references clinic_finance.doctor_contracts(id),
  doctor_key text not null,
  rate numeric(8,4) not null check (rate between 0 and 100),
  effective_from date not null,
  reason text not null check (length(btrim(reason)) between 5 and 300),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  requested_by uuid not null references public.admins(id),
  requested_at timestamptz not null default now(),
  token uuid,
  reviewed_by uuid references public.admins(id),
  reviewed_at timestamptz,
  review_note text check (review_note is null or length(review_note) <= 300),
  result jsonb,
  own_case_orders uuid[],
  unique (requested_by, token));
alter table clinic_finance.own_case_rate_retro add column if not exists own_case_orders uuid[];
create unique index if not exists own_case_rate_retro_one_live on clinic_finance.own_case_rate_retro(contract_id) where status in ('pending', 'approved');
alter table clinic_finance.own_case_rate_retro enable row level security;
revoke all on clinic_finance.own_case_rate_retro from public, anon, authenticated;

create table if not exists clinic_reception.own_case_retro_fees (
  id uuid primary key default gen_random_uuid(),
  retro_id uuid not null references clinic_finance.own_case_rate_retro(id),
  order_id uuid not null,
  workspace_id uuid not null,
  old_rate numeric not null, new_rate numeric not null,
  old_fee numeric(14,2) not null, new_fee numeric(14,2) not null,
  receivable numeric(14,2) not null default 0,
  paid_out text,
  created_by uuid not null, created_at timestamptz not null default now(),
  unique (retro_id, order_id));
alter table clinic_reception.own_case_retro_fees enable row level security;
revoke all on clinic_reception.own_case_retro_fees from public, anon, authenticated;

-- the approved retro rate of a contract for an execution time (null = none)
create function clinic_finance.own_case_retro_rate(p_contract uuid, p_at timestamptz) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select r.rate from clinic_finance.own_case_rate_retro r
   where r.contract_id = p_contract and r.status = 'approved'
     and r.effective_from <= (coalesce(p_at, now()) at time zone 'Africa/Cairo')::date
   limit 1 $$;
revoke all on function clinic_finance.own_case_retro_rate(uuid, timestamptz) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ fee_rate
do $$
declare d text := pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure); p record; n int;
begin
  insert into clinic_finance.own_case_retro_saved_defs(name, def) values ('fee_rate', d);
  for p in select * from (values
      ('select c.own_patient_rate', 'select coalesce(c.own_patient_rate, clinic_finance.own_case_retro_rate(c.id, o.completed_at))'),
      ('c.own_patient_rate is not null), p_rate)', 'coalesce(c.own_patient_rate, clinic_finance.own_case_retro_rate(c.id, o.completed_at)) is not null), p_rate)')) x(a, b) loop
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> 1 then raise exception 'fee_rate: السطر المتوقع موجود % مرة (لازم مرة واحدة): %', n, p.a; end if;
    d := replace(d, p.a, p.b);
  end loop;
  execute d;
end $$;
revoke all on function clinic_reception.fee_rate(uuid, uuid, numeric) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ helpers
-- a pending / approved doctor payout already covers this order's case → 'approved' / 'pending' (null = not paid out)
create function clinic_finance.own_case_order_paid_out(p_order uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select q.status from clinic_reception.invoices i
    join clinic_finance.desk_payout_rx k on k.rx_invoice_id = i.id
    join clinic_finance.doctor_payouts q on q.id = k.payout_id and q.status in ('pending', 'approved')
   where i.order_id = p_order
  union all
  select q.status from clinic_reception.invoices i
    join clinic_finance.doctor_payout_invoices k on k.invoice_id = i.finance_invoice_id
    join clinic_finance.doctor_payouts q on q.id = k.payout_id and q.status in ('pending', 'approved')
   where i.order_id = p_order
  order by 1 limit 1 $$;
revoke all on function clinic_finance.own_case_order_paid_out(uuid) from public, anon, authenticated;

-- the executed orders of the contract from a day on, with a posted doctor fee
create function clinic_finance.own_case_retro_orders(p_contract uuid, p_from date)
returns table(order_id uuid, workspace_id uuid, doctor_fee numeric, agreement_rate numeric, executed_on date, rate_now numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select o.id, o.workspace_id, coalesce(o.doctor_fee, 0), ag.rate, (o.completed_at at time zone 'Africa/Cairo')::date,
         clinic_reception.fee_rate(o.id, ag.finance_contract_id, ag.rate)
    from clinic_reception.orders o join clinic_reception.doctor_agreements ag on ag.id = o.agreement_id
   where ag.finance_contract_id = p_contract and o.status = 'completed' and o.completed_at is not null
     and (o.completed_at at time zone 'Africa/Cairo')::date between p_from and (now() at time zone 'Africa/Cairo')::date
     and exists (select 1 from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = 'doctor_fee' and j.source_id = o.id) $$;
revoke all on function clinic_finance.own_case_retro_orders(uuid, date) from public, anon, authenticated;

-- the cases the request marks as the doctor's own (see the header) — raises on the first invalid one
create function clinic_finance.own_case_retro_check_orders(p_contract uuid, p_from date, p_orders uuid[]) returns void
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare oid uuid; o record;
begin
  if p_orders is null then return; end if;
  if cardinality(p_orders) > 200 then raise exception 'الحالات كتير — 200 بالكتير في الطلب'; end if;
  if cardinality(p_orders) <> (select count(distinct x) from unnest(p_orders) x) then raise exception 'فيه حالة متكررة في القايمة'; end if;
  foreach oid in array p_orders loop
    select oo.id, oo.provider_id, a.id ap, a.source, a.referrer_kind, a.referrer_provider_id into o
      from clinic_reception.orders oo
      join clinic_reception.doctor_agreements ag on ag.id = oo.agreement_id and ag.finance_contract_id = p_contract and ag.provider_id = oo.provider_id
      join clinic_reception.visits v on v.id = oo.visit_id join clinic_reception.appointments a on a.id = v.appointment_id
     where oo.id = oid and oo.status = 'completed' and oo.completed_at is not null
       and (oo.completed_at at time zone 'Africa/Cairo')::date between p_from and (now() at time zone 'Africa/Cairo')::date
       and exists (select 1 from clinic_reception.journal j where j.workspace_id = oo.workspace_id and j.source = 'doctor_fee' and j.source_id = oo.id);
    if o.id is null then raise exception 'الحالة % مش من حالات العقد ده المنفذة في الفترة دي', left(oid::text, 8); end if;
    if o.source is distinct from 'doctor_referral' then
      raise exception 'الحالة % مصدرها مش «تحويل من دكتور» — صحّح المصدر الأول من «تصحيح المصدر»', left(oid::text, 8); end if;
    if o.referrer_kind is not null and not (o.referrer_kind = 'internal' and o.referrer_provider_id = o.provider_id) then
      raise exception 'الحالة % متسجل عليها محوِّل تاني', left(oid::text, 8); end if;
  end loop;
end $$;
revoke all on function clinic_finance.own_case_retro_check_orders(uuid, date, uuid[]) from public, anon, authenticated;

-- mark them: the performing doctor becomes the booking's center referrer (only where not already), audited under the request
create function clinic_finance.own_case_retro_mark(p_request uuid, p_orders uuid[], p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x record; outv jsonb := '[]'::jsonb;
begin
  for x in select oo.id oid, oo.workspace_id, a.id ap, pr.id pid, pr.name, pr.department
             from unnest(coalesce(p_orders, '{}'::uuid[])) u(id) join clinic_reception.orders oo on oo.id = u.id
             join clinic_reception.visits v on v.id = oo.visit_id join clinic_reception.appointments a on a.id = v.appointment_id
             join clinic_reception.providers pr on pr.id = oo.provider_id
            where a.referrer_kind is null loop
    update clinic_reception.appointments set referrer_kind = 'internal', referrer_provider_id = x.pid, referrer_name = x.name, referrer_specialty = x.department,
      referrer_clinic = null, referrer_phone = null, referrer_by = p_me, referrer_at = now() where id = x.ap;
    if p_me is not null then
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (x.workspace_id, p_me, 'own_case_retro_referrer', x.ap, jsonb_build_object('retro', p_request, 'order_id', x.oid, 'to_provider_id', x.pid));
    end if;
    outv := outv || jsonb_build_object('order_id', x.oid, 'appointment_id', x.ap);
  end loop;
  return outv;
end $$;
revoke all on function clinic_finance.own_case_retro_mark(uuid, uuid[], uuid) from public, anon, authenticated;

-- the executed «تحويل من دكتور» cases of the contract with no referrer yet (the checkboxes of the form)
create function clinic_finance.own_case_retro_candidates(p_contract uuid, p_from date) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('order_id', oo.id, 'executed_on', (oo.completed_at at time zone 'Africa/Cairo')::date, 'visit_no', v.visit_no,
           'service', coalesce(oo.snapshot->>'name', s.name), 'fee', oo.doctor_fee) order by oo.completed_at), '[]'::jsonb)
    from clinic_reception.orders oo
    join clinic_reception.doctor_agreements ag on ag.id = oo.agreement_id and ag.finance_contract_id = p_contract and ag.provider_id = oo.provider_id
    join clinic_reception.visits v on v.id = oo.visit_id join clinic_reception.appointments a on a.id = v.appointment_id
    left join clinic_reception.services s on s.id = oo.service_id
   where oo.status = 'completed' and oo.completed_at is not null
     and (oo.completed_at at time zone 'Africa/Cairo')::date between p_from and (now() at time zone 'Africa/Cairo')::date
     and a.source = 'doctor_referral' and a.referrer_kind is null
     and exists (select 1 from clinic_reception.journal j where j.workspace_id = oo.workspace_id and j.source = 'doctor_fee' and j.source_id = oo.id) $$;
revoke all on function clinic_finance.own_case_retro_candidates(uuid, date) from public, anon, authenticated;

-- what an approval WOULD change (computed inside a sub-transaction that is always rolled back)
create function clinic_finance.own_case_retro_preview(p_contract uuid, p_rate numeric, p_from date, p_request uuid, p_orders uuid[] default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare pre jsonb := '{}'::jsonb; outv jsonb := '[]'::jsonb; x record; nf numeric; me uuid := public.my_admin_id();
begin
  for x in select * from clinic_finance.own_case_retro_orders(p_contract, p_from) loop
    pre := pre || jsonb_build_object(x.order_id::text, jsonb_build_object('fee', x.doctor_fee, 'rate', x.rate_now));
  end loop;
  if pre = '{}'::jsonb then return outv; end if;
  begin
    perform clinic_finance.own_case_retro_mark(p_request, p_orders, null);
    if p_request is not null then
      update clinic_finance.own_case_rate_retro set status = 'approved' where id = p_request;
    else
      insert into clinic_finance.own_case_rate_retro(contract_id, doctor_key, rate, effective_from, reason, status, requested_by)
        select c.id, c.doctor_key, p_rate, p_from, 'معاينة فقط', 'approved', me from clinic_finance.doctor_contracts c where c.id = p_contract;
    end if;
    for x in select * from clinic_finance.own_case_retro_orders(p_contract, p_from) loop
      if (pre->(x.order_id::text)->>'rate')::numeric is distinct from x.rate_now and coalesce((pre->(x.order_id::text)->>'rate')::numeric, 0) > 0 then
        nf := round((pre->(x.order_id::text)->>'fee')::numeric * 100 / (pre->(x.order_id::text)->>'rate')::numeric * x.rate_now / 100, 2);
        outv := outv || jsonb_build_object('order_id', x.order_id, 'executed_on', x.executed_on, 'old_rate', (pre->(x.order_id::text)->>'rate')::numeric,
          'new_rate', x.rate_now, 'old_fee', (pre->(x.order_id::text)->>'fee')::numeric, 'new_fee', nf, 'diff', nf - (pre->(x.order_id::text)->>'fee')::numeric,
          'paid_out', clinic_finance.own_case_order_paid_out(x.order_id), 'marked', x.order_id = any(coalesce(p_orders, '{}'::uuid[])));
      end if;
    end loop;
    raise exception using errcode = 'P0099', message = 'preview rollback';
  exception when sqlstate 'P0099' then null;
  end;
  return outv;
end $$;
revoke all on function clinic_finance.own_case_retro_preview(uuid, numeric, date, uuid, uuid[]) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the RPC
create function public.clinic_finance_own_case_retro(p_action text, p_payload jsonb default '{}', p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'::jsonb); me uuid; c clinic_finance.doctor_contracts%rowtype; rq clinic_finance.own_case_rate_retro%rowtype;
  today date := (now() at time zone 'Africa/Cairo')::date; v_from date; v_rate numeric; why text; note text; approval boolean;
  pre jsonb := '{}'::jsonb; x record; y jsonb; base numeric; new_fee numeric; diff numeric; liab numeric; p1 numeric; p2 numeric; fid uuid; dims jsonb;
  fees jsonb := '[]'::jsonb; paid jsonb := '[]'::jsonb; po text; total numeric := 0; v_id uuid; v_orders uuid[]; marked jsonb := '[]'::jsonb;
begin
  if p_action = 'list' then
    me := clinic_finance.require_access('view');
    select * into c from clinic_finance.doctor_contracts where id = nullif(p->>'contract_id', '')::uuid;
    if not found then raise exception 'العقد مش موجود'; end if;
    select * into rq from clinic_finance.own_case_rate_retro where contract_id = c.id and status = 'pending';
    return jsonb_build_object('contract_id', c.id, 'today', today, 'min_from', greatest(date_trunc('month', today)::date, c.valid_from),
      'can_request', clinic_finance.allowed('create') and c.status = 'active' and c.fee_kind = 'percent' and c.own_patient_rate is null
                     and not exists (select 1 from clinic_finance.own_case_rate_retro r where r.contract_id = c.id and r.status in ('pending', 'approved')),
      'can_review', clinic_finance.allowed('review'), 'me', me, 'owner_override', clinic_finance.is_owner_override(),
      'candidates', clinic_finance.own_case_retro_candidates(c.id, greatest(date_trunc('month', today)::date, c.valid_from)),
      'pending', case when rq.id is not null then jsonb_build_object('id', rq.id, 'rate', rq.rate, 'effective_from', rq.effective_from, 'reason', rq.reason,
                   'requested_by', rq.requested_by, 'requested_by_name', (select coalesce(nullif(btrim(a.name), ''), a.email) from public.admins a where a.id = rq.requested_by),
                   'requested_at', rq.requested_at, 'mine', rq.requested_by = me, 'own_case_orders', to_jsonb(coalesce(rq.own_case_orders, '{}'::uuid[])),
                   'orders', clinic_finance.own_case_retro_preview(c.id, rq.rate, rq.effective_from, rq.id, rq.own_case_orders)) end,
      'history', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'rate', r.rate, 'effective_from', r.effective_from, 'status', r.status,
                   'reviewed_at', r.reviewed_at, 'review_note', r.review_note, 'result', r.result) order by r.requested_at desc)
                   from clinic_finance.own_case_rate_retro r where r.contract_id = c.id and r.status <> 'pending'), '[]'::jsonb));
  end if;

  if p_action in ('preview', 'request') then
    me := clinic_finance.require_access('create');
    select * into c from clinic_finance.doctor_contracts where id = nullif(p->>'contract_id', '')::uuid for update;
    if not found then raise exception 'العقد مش موجود'; end if;
    if c.status <> 'active' or c.fee_kind <> 'percent' then raise exception 'ده بيتعمل على عقد معتمد بالنسبة المئوية بس'; end if;
    if c.own_patient_rate is not null then raise exception 'العقد ده فيه نسبة حالة الدكتور بالفعل (%)', c.own_patient_rate; end if;
    begin v_rate := nullif(btrim(coalesce(p->>'rate', '')), '')::numeric; exception when others then v_rate := null; end;
    if v_rate is null or v_rate < 0 or v_rate > 100 then raise exception 'نسبة حالة الدكتور لازم تكون من 0 لـ 100'; end if;
    begin v_from := nullif(p->>'effective_from', '')::date; exception when others then v_from := null; end;
    if v_from is null then raise exception 'اختار من أي يوم تتطبق'; end if;
    if v_from < date_trunc('month', today)::date then raise exception 'الأثر الرجعي من أول الشهر ده بس (%) — مش أقدم', date_trunc('month', today)::date; end if;
    if v_from > today then raise exception 'التاريخ ده لسه ما جاش — للي جاي استخدم «تعديل العقد»'; end if;
    if v_from < c.valid_from or v_from > c.valid_to then raise exception 'التاريخ لازم يكون جوه مدة العقد (% — %)', c.valid_from, c.valid_to; end if;
    if jsonb_typeof(p->'own_case_orders') = 'array' and jsonb_array_length(p->'own_case_orders') > 0 then
      begin select array_agg(e::uuid) into v_orders from jsonb_array_elements_text(p->'own_case_orders') e;
      exception when others then raise exception 'اختار الحالات من القايمة'; end;
      perform clinic_finance.own_case_retro_check_orders(c.id, v_from, v_orders);
    end if;
    if p_token is not null and p_action = 'request' then
      select * into rq from clinic_finance.own_case_rate_retro where requested_by = me and token = p_token;
      if found then return jsonb_build_object('id', rq.id, 'status', rq.status); end if;
    end if;
    if exists (select 1 from clinic_finance.own_case_rate_retro r where r.contract_id = c.id and r.status in ('pending', 'approved')) then
      raise exception 'فيه طلب أثر رجعي على العقد ده بالفعل (مستني أو اتعتمد)'; end if;
    if p_action = 'preview' then return jsonb_build_object('orders', clinic_finance.own_case_retro_preview(c.id, v_rate, v_from, null, v_orders)); end if;
    why := btrim(coalesce(p->>'reason', ''));
    if length(why) < 5 then raise exception 'اكتب السبب (5 حروف على الأقل)'; end if;
    insert into clinic_finance.own_case_rate_retro(contract_id, doctor_key, rate, effective_from, reason, requested_by, token, own_case_orders)
      values (c.id, c.doctor_key, v_rate, v_from, left(why, 300), me, p_token, v_orders) returning id into v_id;
    insert into clinic_finance.audit(actor, action, entity_id, detail)
      values (me, 'own_case_retro_requested', v_id, jsonb_build_object('contract_id', c.id, 'doctor_key', c.doctor_key, 'rate', v_rate, 'effective_from', v_from, 'reason', why,
              'own_case_orders', to_jsonb(coalesce(v_orders, '{}'::uuid[]))));
    return jsonb_build_object('id', v_id, 'status', 'pending');
  end if;

  if p_action = 'cancel' then
    me := public.my_admin_id();
    select * into rq from clinic_finance.own_case_rate_retro where id = nullif(p->>'id', '')::uuid for update;
    if not found or rq.status <> 'pending' then raise exception 'الطلب ده مش مستني'; end if;
    if rq.requested_by is distinct from me then raise exception 'اللي طلب بس اللي يقدر يسحبه' using errcode = '42501'; end if;
    update clinic_finance.own_case_rate_retro set status = 'cancelled', reviewed_by = me, reviewed_at = now() where id = rq.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'own_case_retro_cancelled', rq.id, jsonb_build_object('contract_id', rq.contract_id));
    return jsonb_build_object('id', rq.id, 'status', 'cancelled');
  end if;

  if p_action is distinct from 'review' then raise exception 'إجراء غير معروف'; end if;
  me := clinic_finance.require_access('review');
  select * into rq from clinic_finance.own_case_rate_retro where id = nullif(p->>'id', '')::uuid for update;
  if not found or rq.status <> 'pending' then raise exception 'الطلب ده مش مستني اعتماد'; end if;
  approval := (p->>'approve')::boolean;
  note := btrim(coalesce(p->>'note', ''));
  if approval is null or length(note) < 3 then raise exception 'اختار القرار واكتب سببه (3 حروف على الأقل)'; end if;
  if rq.requested_by = me then
    if not clinic_finance.is_owner_override() then raise exception 'مينفعش تعتمد طلب إنت اللي طلبته' using errcode = '42501'; end if;
    note := 'اعتماد استثنائي من المالك — ' || note;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'own_case_retro_owner_self_review', rq.id, jsonb_build_object('approve', approval, 'note', note));
  end if;
  if not approval then
    update clinic_finance.own_case_rate_retro set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = left(note, 300) where id = rq.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'own_case_retro_rejected', rq.id, jsonb_build_object('note', note));
    return jsonb_build_object('id', rq.id, 'status', 'rejected');
  end if;
  select * into c from clinic_finance.doctor_contracts where id = rq.contract_id for update;
  if c.status <> 'active' or c.fee_kind <> 'percent' or c.own_patient_rate is not null then
    raise exception 'العقد اتغيّر من وقت الطلب — ارفض الطلب ده'; end if;
  if rq.effective_from < date_trunc('month', today)::date then raise exception 'الطلب أقدم من أول الشهر ده — ارفضه واعمل طلب جديد'; end if;
  perform clinic_finance.own_case_retro_check_orders(rq.contract_id, rq.effective_from, rq.own_case_orders);   -- again: things may have moved

  -- the rate and fee of every executed order of the contract BEFORE
  for x in select * from clinic_finance.own_case_retro_orders(rq.contract_id, rq.effective_from) loop
    pre := pre || jsonb_build_object(x.order_id::text, jsonb_build_object('fee', x.doctor_fee, 'rate', x.rate_now));
  end loop;
  marked := clinic_finance.own_case_retro_mark(rq.id, rq.own_case_orders, me);   -- the listed cases become the doctor's own (referrer = performer)
  update clinic_finance.own_case_rate_retro set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = left(note, 300) where id = rq.id;

  for x in select r.*, o.doctor_fee cur_fee from clinic_finance.own_case_retro_orders(rq.contract_id, rq.effective_from) r
             join clinic_reception.orders o on o.id = r.order_id for update of o loop
    y := pre->(x.order_id::text);
    if y is null or (y->>'rate')::numeric = x.rate_now or coalesce((y->>'rate')::numeric, 0) <= 0 then continue; end if;
    base := coalesce(x.cur_fee, 0) * 100 / (y->>'rate')::numeric;
    new_fee := round(base * x.rate_now / 100, 2);
    diff := new_fee - coalesce(x.cur_fee, 0);
    if diff = 0 then continue; end if;
    po := clinic_finance.own_case_order_paid_out(x.order_id);
    select j.dimensions into dims from clinic_reception.journal j where j.workspace_id = x.workspace_id and j.source = 'doctor_fee' and j.source_id = x.order_id;
    insert into clinic_reception.own_case_retro_fees(retro_id, order_id, workspace_id, old_rate, new_rate, old_fee, new_fee, paid_out, created_by)
      values (rq.id, x.order_id, x.workspace_id, (y->>'rate')::numeric, x.rate_now, coalesce(x.cur_fee, 0), new_fee, po, me) returning id into fid;
    p2 := 0;
    if diff < 0 then
      liab := -clinic_reception.balance(x.workspace_id, '2120', 'provider_id', dims->>'provider_id');
      p1 := least(-diff, greatest(coalesce(liab, 0), 0)); p2 := -diff - p1;
      if p1 > 0 then perform clinic_reception.event_post(x.workspace_id, 'doctor_fee_retro_rate', fid, 'تصحيح أتعاب بنسبة حالة الدكتور بأثر رجعي', '2120', '5111', p1, dims); end if;
      if p2 > 0 then perform clinic_reception.event_post(x.workspace_id, 'doctor_receivable_retro_rate', fid, 'مبلغ مستحق من الطبيب بعد تصحيح أتعاب سبق صرفها', '1194', '5111', p2, dims);
        update clinic_reception.own_case_retro_fees set receivable = p2 where id = fid; end if;
    else
      perform clinic_reception.event_post(x.workspace_id, 'doctor_fee_retro_rate', fid, 'تصحيح أتعاب بنسبة حالة الدكتور بأثر رجعي', '5111', '2120', diff, dims);
    end if;
    update clinic_reception.orders set doctor_fee = new_fee where id = x.order_id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (x.workspace_id, me, 'own_case_retro_fee', x.order_id, jsonb_build_object('retro', rq.id, 'contract_id', rq.contract_id, 'old_fee', x.cur_fee,
              'new_fee', new_fee, 'old_rate', y->>'rate', 'new_rate', x.rate_now, 'paid_out', po));
    total := total + diff;
    if po is null then
      fees := fees || jsonb_build_object('order_id', x.order_id, 'executed_on', x.executed_on, 'old_fee', coalesce(x.cur_fee, 0), 'new_fee', new_fee, 'diff', diff);
    else
      paid := paid || jsonb_build_object('order_id', x.order_id, 'executed_on', x.executed_on, 'old_fee', coalesce(x.cur_fee, 0), 'new_fee', new_fee, 'diff', diff,
        'payout', po, 'receivable', p2,
        'note', case when diff > 0 then 'الحالة اتصرفت قبل كده — الفرق بقى مستحق للدكتور ويتصرف في الصرف الجاي'
                     else 'الحالة اتصرفت قبل كده — الفرق اتسجل على الدكتور ويتخصم من صرفه الجاي' end);
    end if;
  end loop;
  update clinic_finance.own_case_rate_retro set result = jsonb_build_object('fees', fees, 'paid_out', paid, 'total_diff', total, 'marked', marked) where id = rq.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (me, 'own_case_retro_approved', rq.id, jsonb_build_object('contract_id', rq.contract_id, 'rate', rq.rate, 'effective_from', rq.effective_from,
            'note', note, 'orders', jsonb_array_length(fees) + jsonb_array_length(paid), 'total_diff', total, 'marked', marked));
  return jsonb_build_object('id', rq.id, 'status', 'approved', 'fees', fees, 'paid_out', paid, 'total_diff', total, 'marked', marked);
end $$;
revoke all on function public.clinic_finance_own_case_retro(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_own_case_retro(text, jsonb, uuid) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

create temp table ocr2(step text, ok boolean, detail text) on commit drop;
create temp table ocr2_fees on commit drop as select id, doctor_fee from clinic_reception.orders;
grant all on ocr2, ocr2_fees to authenticated, service_role;
do $$
declare ws uuid; acc_admin uuid; acc_uid uuid; fin_admin uuid; fin_uid uuid; t text := left(replace(gen_random_uuid()::text, '-', ''), 8);
  p_id uuid := gen_random_uuid(); pt_id uuid := gen_random_uuid(); sv_id uuid := gen_random_uuid(); c_id uuid := gen_random_uuid(); ag_id uuid := gen_random_uuid();
  a1 uuid := gen_random_uuid(); a2 uuid := gen_random_uuid(); a3 uuid := gen_random_uuid(); v1 uuid := gen_random_uuid(); v2 uuid := gen_random_uuid(); v3 uuid := gen_random_uuid();
  o1 uuid := gen_random_uuid(); o2 uuid := gen_random_uuid(); o3 uuid := gen_random_uuid(); i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid(); i3 uuid := gen_random_uuid();
  po uuid; m1 date := date_trunc('month', (now() at time zone 'Africa/Cairo')::date)::date; r jsonb; ok boolean; msg text; aa uuid; vv uuid; oo uuid; ii uuid; k int;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.id, xr_a.user_id into acc_admin, acc_uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'accountant' and xr_a.user_id is not null order by xr_a.created_at, xr_a.id limit 1;
  if acc_admin is null then raise exception 'no accountant to file with'; end if;
  select xr_f.id, xr_f.user_id into fin_admin, fin_uid from public.admins xr_f
   where xr_f.active and xr_f.role = 'financial_manager' and xr_f.user_id is not null and xr_f.id <> acc_admin order by xr_f.created_at, xr_f.id limit 1;
  if fin_admin is null then raise exception 'no financial manager to approve with'; end if;
  select q.id into po from clinic_finance.doctor_payouts q where q.status = 'approved' order by q.created_at desc limit 1;
  if po is null then raise exception 'no approved payout to attach the paid-out case to'; end if;

  set local session_replication_role = replica;
  insert into clinic_reception.providers select (jsonb_populate_record(null::clinic_reception.providers, to_jsonb(x) || jsonb_build_object('id', p_id, 'name', 'د. اختبار حي ' || t, 'doctor_key', 'LT-' || t))).*
    from clinic_reception.providers x where x.workspace_id = ws order by x.id limit 1;
  insert into clinic_reception.patients select (jsonb_populate_record(null::clinic_reception.patients, to_jsonb(x) || jsonb_build_object('id', pt_id, 'file_no', 'LT-' || t,
      'name', 'اختبار حي', 'phone', '', 'patient_id', null))).*
    from clinic_reception.patients x where x.workspace_id = ws order by x.id limit 1;
  insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(x) || jsonb_build_object('id', sv_id, 'code', 'LT-' || t, 'name', 'جلسة اختبار حي'))).*
    from clinic_reception.services x where x.workspace_id = ws order by x.id limit 1;
  insert into clinic_finance.doctor_contracts select (jsonb_populate_record(null::clinic_finance.doctor_contracts, to_jsonb(x) || jsonb_build_object('id', c_id,
      'doctor_key', 'LT-' || t, 'rate', 60, 'own_patient_rate', null, 'status', 'active', 'valid_from', m1 - 30, 'valid_to', m1 + 400, 'token', gen_random_uuid(),
      'supersedes', null, 'ended_at', null))).*
    from clinic_finance.doctor_contracts x where x.fee_kind = 'percent' order by x.created_at, x.id limit 1;
  insert into clinic_reception.doctor_agreements select (jsonb_populate_record(null::clinic_reception.doctor_agreements, to_jsonb(x) || jsonb_build_object('id', ag_id,
      'provider_id', p_id, 'rate', 60, 'finance_contract_id', c_id))).*
    from clinic_reception.doctor_agreements x where x.workspace_id = ws order by x.id limit 1;
  for k in 1..3 loop
    aa := (array[a1, a2, a3])[k]; vv := (array[v1, v2, v3])[k]; oo := (array[o1, o2, o3])[k]; ii := (array[i1, i2, i3])[k];
    insert into clinic_reception.appointments select (jsonb_populate_record(null::clinic_reception.appointments, to_jsonb(x) || jsonb_build_object('id', aa,
        'patient_id', pt_id, 'provider_id', p_id, 'service_id', sv_id, 'starts_at', now() - interval '2 hours', 'ends_at', now() - interval '1 hour', 'status', 'completed',
        'source', case when k = 3 then 'walk_in' else 'doctor_referral' end, 'referrer_kind', null,
        'referrer_provider_id', null, 'referrer_name', null, 'referrer_specialty', null, 'referrer_clinic', null,
        'referrer_phone', null, 'patient_owner_provider_id', null, 'cancel_reason', null))).*
      from clinic_reception.appointments x where x.workspace_id = ws and x.status = 'completed' order by x.id limit 1;
    insert into clinic_reception.visits overriding system value select (jsonb_populate_record(null::clinic_reception.visits, to_jsonb(x) || jsonb_build_object('id', vv,
        'appointment_id', aa, 'patient_id', pt_id, 'visit_no', 990000000 + floor(random() * 9000000)::int))).*
      from clinic_reception.visits x where x.workspace_id = ws order by x.id limit 1;
    insert into clinic_reception.orders select (jsonb_populate_record(null::clinic_reception.orders, to_jsonb(x) || jsonb_build_object('id', oo,
        'visit_id', vv, 'service_id', sv_id, 'provider_id', p_id, 'quantity', 1, 'price', case when k = 2 then 800 else 1000 end, 'discount', 0,
        'net_revenue', case when k = 2 then 800 else 1000 end, 'doctor_fee', case when k = 2 then 480 else 600 end, 'agreement_id', ag_id, 'status', 'completed',
        'completed_at', now() - interval '1 hour'))).*
      from clinic_reception.orders x where x.workspace_id = ws and x.status = 'completed' and x.agreement_id is not null order by x.id limit 1;
    insert into clinic_reception.invoices overriding system value select (jsonb_populate_record(null::clinic_reception.invoices, to_jsonb(x) || jsonb_build_object('id', ii,
        'visit_id', vv, 'order_id', oo, 'patient_id', pt_id, 'finance_invoice_id', null, 'invoice_no', 990000000 + floor(random() * 9000000)::int))).*
      from clinic_reception.invoices x where x.workspace_id = ws and x.order_id is not null order by x.id limit 1;
    insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions, actor_id)
      values (ws, 'doctor_fee', oo, 'اختبار حي', jsonb_build_object('provider_id', p_id, 'order_id', oo, 'invoice_id', ii), acc_admin);
  end loop;
  insert into clinic_finance.desk_payout_rx(payout_id, rx_invoice_id, doctor_key, fee) values (po, i2, 'LT-' || t, 480);
  set local session_replication_role = origin;

  -- 1) the accountant
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', acc_uid::text, true);
  execute 'set local role authenticated';
  r := public.clinic_finance_own_case_retro('list', jsonb_build_object('contract_id', c_id), null);
  insert into ocr2 values ('1 candidates = A and B', jsonb_array_length(r->'candidates') = 2
    and exists (select 1 from jsonb_array_elements(r->'candidates') e where e->>'order_id' = o1::text)
    and exists (select 1 from jsonb_array_elements(r->'candidates') e where e->>'order_id' = o2::text), r->>'candidates');
  begin perform public.clinic_finance_own_case_retro('preview', jsonb_build_object('contract_id', c_id, 'rate', 70, 'effective_from', m1, 'own_case_orders', jsonb_build_array(o3)), null);
    ok := false; msg := 'accepted';
  exception when others then ok := sqlerrm like '%تحويل من دكتور%'; msg := sqlerrm; end;
  insert into ocr2 values ('1 walk-in cannot be marked', ok, msg);
  r := public.clinic_finance_own_case_retro('preview', jsonb_build_object('contract_id', c_id, 'rate', 70, 'effective_from', m1, 'own_case_orders', jsonb_build_array(o1, o2)), null);
  insert into ocr2 values ('1a preview: A and B (B paid out)', jsonb_array_length(r->'orders') = 2
    and exists (select 1 from jsonb_array_elements(r->'orders') e where e->>'order_id' = o1::text and (e->>'new_fee')::numeric = 700 and e->>'paid_out' is null)
    and exists (select 1 from jsonb_array_elements(r->'orders') e where e->>'order_id' = o2::text and (e->>'new_fee')::numeric = 560 and e->>'paid_out' = 'approved'), r::text);
  begin perform public.clinic_finance_own_case_retro('request', jsonb_build_object('contract_id', c_id, 'rate', 70, 'effective_from', m1 - 1, 'reason', 'اختبار حي — يتراجع'), null);
    ok := false; msg := 'accepted';
  exception when others then ok := sqlerrm like '%أول الشهر%'; msg := sqlerrm; end;
  insert into ocr2 values ('1b before the 1st of the month refused', ok, msg);
  r := public.clinic_finance_own_case_retro('request', jsonb_build_object('contract_id', c_id, 'rate', 70, 'effective_from', m1, 'reason', 'اختبار حي — يتراجع',
         'own_case_orders', jsonb_build_array(o1, o2)), gen_random_uuid());
  begin perform public.clinic_finance_own_case_retro('review', jsonb_build_object('id', r->>'id', 'approve', true, 'note', 'اختبار'), null); ok := false; msg := 'approved';
  exception when others then ok := true; msg := sqlerrm; end;
  execute 'reset role';
  insert into ocr2 values ('1c request pending; the accountant cannot review', r->>'status' = 'pending' and ok, msg);

  -- 2) the financial manager approves
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fin_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fin_uid::text, true);
  execute 'set local role authenticated';
  r := public.clinic_finance_own_case_retro('review', jsonb_build_object('id', r->>'id', 'approve', true, 'note', 'اختبار حي — يتراجع'), gen_random_uuid());
  execute 'reset role';
  insert into ocr2 values ('2a approved: A 600 → 700, B 480 → 560 (paid out), C 600', r->>'status' = 'approved' and (r->>'total_diff')::numeric = 180
    and (select doctor_fee from clinic_reception.orders where id = o1) = 700 and (select doctor_fee from clinic_reception.orders where id = o2) = 560
    and (select doctor_fee from clinic_reception.orders where id = o3) = 600
    and jsonb_array_length(r->'paid_out') = 1 and r#>>'{paid_out,0,order_id}' = o2::text, r::text);
  insert into ocr2 values ('2b Dr 5111 / Cr 2120 100 + 80, original dimensions', (select count(*) from clinic_reception.own_case_retro_fees f
      join clinic_reception.journal j on j.source = 'doctor_fee_retro_rate' and j.source_id = f.id
     where f.order_id in (o1, o2) and j.dimensions ? 'invoice_id'
       and exists (select 1 from clinic_reception.journal_lines l where l.entry_id = j.id and l.account = '5111' and l.debit = f.new_fee - f.old_fee)
       and exists (select 1 from clinic_reception.journal_lines l where l.entry_id = j.id and l.account = '2120' and l.credit = f.new_fee - f.old_fee)) = 2, 'contract ' || c_id);
  insert into ocr2 values ('2d A and B marked (referrer = the doctor, by the approver), C not', (select count(*) from clinic_reception.appointments a
     where a.id in (a1, a2) and a.referrer_kind = 'internal' and a.referrer_provider_id = p_id and a.referrer_by = fin_admin) = 2
    and (select a.referrer_kind from clinic_reception.appointments a where a.id = a3) is null
    and (select count(*) from clinic_reception.audit au where au.action = 'own_case_retro_referrer' and au.actor_id = fin_admin and au.entity_id in (a1, a2)) = 2, coalesce(r->>'marked', '-'));
  insert into ocr2 values ('2c nothing else changed DB-wide', (select count(*) from clinic_reception.orders o join ocr2_fees b on b.id = o.id where o.doctor_fee is distinct from b.doctor_fee) = 0
    and (select count(*) from clinic_reception.orders o where o.id in (o1, o2, o3)) = 3, 'real orders compared to the snapshot taken before');
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from ocr2 order by step;
do $$ begin if exists (select 1 from ocr2 where not ok) then raise exception 'own_case_rate_retro live check failed'; end if; end $$;
rollback;
