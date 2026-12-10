-- «تطبيق نسبة حالة الدكتور بأثر رجعي» (owner 2026-12-10, main chat, option ج: «العقد الجديد بنسبة 70% يتطبق بأثر رجعي على كل حالات
-- الشهر»). Needs 20261210900000_doctor_own_case_rate (its fee_rate). The narrowest path — «تعديل العقد» (contract_revise) is NOT touched
-- and still refuses a start date that is not after today for everyone.
--   * clinic_finance.own_case_rate_retro: ONE request per contract (pending / approved; rejected / cancelled kept) — the contract, its
--     doctor, the own-case rate, the retro effective date (the 1st of the current month at the earliest, not before the contract starts,
--     not after today), the reason, who filed / who decided, and the approval result.
--     Only for an ACTIVE PERCENT contract that has NO own_patient_rate (a contract that has one keeps it — nothing to backdate).
--   * public.clinic_finance_own_case_retro(action, payload, token):
--       'list'    {contract_id}                       → the contract's requests + the pending one with the orders it would change;
--       'preview' {contract_id, rate, effective_from} → the orders it would change (before filing);
--       'request' {contract_id, rate, effective_from, reason}  — «إضافة» في الحسابات (clinic_finance.require_access('create'));
--       'review'  {id, approve, note}                  — «مراجعة» (require_access('review')); maker ≠ checker. The owner's EXISTING
--                 contracts exception (clinic_finance.is_owner_override(), 20261205270000, scope 'contracts') applies exactly as on
--                 contract_review: his own request is reviewable, marked «اعتماد استثنائي من المالك» + audit. No new exception.
--       'cancel'  {id}                                 — the filer withdraws a pending one.
--   * clinic_reception.fee_rate (exact anchors, each once, in the body 20261210900000 leaves — md5(pg_get_functiondef) must start
--     30c7653c; saved in clinic_finance.own_case_retro_saved_defs): when the order's contract has no own_patient_rate, an APPROVED retro row
--     of that contract whose effective_from ≤ the order's execution day (Cairo; not executed yet = today) gives the own-case rate. The
--     own-case rule itself is unchanged (own_patient with owner = performer, or doctor_referral with a center referrer = performer; not
--     استشارة / متابعة) — so a walk-in / center case of the same contract keeps the normal rate.
--   * On approval: ONLY the executed orders of THAT contract (orders.agreement_id → doctor_agreements.finance_contract_id) executed between
--     effective_from and today, with a posted doctor_fee, whose rate changes (= own cases) are re-feed, the source-fix refee way:
--       base = fee ÷ old rate; new fee = round(base × new rate, 2); higher → Dr 5111 / Cr 2120 (event_post 'doctor_fee_retro_rate',
--       the original doctor_fee dimensions, so the desk / accounting dues see the case's new fee); lower → Dr 2120 / Cr 5111 up to what is
--       still owed, the rest Dr 1194 / Cr 5111 (already paid out → a debt netted off the next fee, the 20261126200000 pattern).
--     One row per order in clinic_reception.own_case_retro_fees (source_fix_fees needs a source-fix request id, so a sibling table with the
--     same columns + retro_id + paid_out), orders.doctor_fee updated, audit per order.
--     ALREADY PAID-OUT cases (the order's reception invoice in clinic_finance.desk_payout_rx, or its finance invoice in
--     clinic_finance.doctor_payout_invoices, of a pending / approved payout) are re-feed the same way but listed apart («paid_out» in the
--     result and in the preview): a higher fee leaves the difference owed (Cr 2120) → it shows in «المستحق للصرف» and is paid in the next
--     payout; a lower fee → the debt pattern above.
-- Nothing for any other contract / doctor. Nothing existing removed. Rollback: supabase/rollbacks/20261210910000_own_case_rate_retro.rollback.sql
-- Live dry-run (rolled back): tests/own-case-rate-retro-live-rollback.sql
begin;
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
  unique (requested_by, token));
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

-- what an approval WOULD change (computed inside a sub-transaction that is always rolled back)
create function clinic_finance.own_case_retro_preview(p_contract uuid, p_rate numeric, p_from date, p_request uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare pre jsonb := '{}'::jsonb; outv jsonb := '[]'::jsonb; x record; nf numeric; me uuid := public.my_admin_id();
begin
  for x in select * from clinic_finance.own_case_retro_orders(p_contract, p_from) loop
    pre := pre || jsonb_build_object(x.order_id::text, jsonb_build_object('fee', x.doctor_fee, 'rate', x.rate_now));
  end loop;
  if pre = '{}'::jsonb then return outv; end if;
  begin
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
          'paid_out', clinic_finance.own_case_order_paid_out(x.order_id));
      end if;
    end loop;
    raise exception using errcode = 'P0099', message = 'preview rollback';
  exception when sqlstate 'P0099' then null;
  end;
  return outv;
end $$;
revoke all on function clinic_finance.own_case_retro_preview(uuid, numeric, date, uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the RPC
create function public.clinic_finance_own_case_retro(p_action text, p_payload jsonb default '{}', p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'::jsonb); me uuid; c clinic_finance.doctor_contracts%rowtype; rq clinic_finance.own_case_rate_retro%rowtype;
  today date := (now() at time zone 'Africa/Cairo')::date; v_from date; v_rate numeric; why text; note text; approval boolean;
  pre jsonb := '{}'::jsonb; x record; y jsonb; base numeric; new_fee numeric; diff numeric; liab numeric; p1 numeric; p2 numeric; fid uuid; dims jsonb;
  fees jsonb := '[]'::jsonb; paid jsonb := '[]'::jsonb; po text; total numeric := 0; v_id uuid;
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
      'pending', case when rq.id is not null then jsonb_build_object('id', rq.id, 'rate', rq.rate, 'effective_from', rq.effective_from, 'reason', rq.reason,
                   'requested_by', rq.requested_by, 'requested_by_name', (select coalesce(nullif(btrim(a.name), ''), a.email) from public.admins a where a.id = rq.requested_by),
                   'requested_at', rq.requested_at, 'mine', rq.requested_by = me,
                   'orders', clinic_finance.own_case_retro_preview(c.id, rq.rate, rq.effective_from, rq.id)) end,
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
    if p_token is not null and p_action = 'request' then
      select * into rq from clinic_finance.own_case_rate_retro where requested_by = me and token = p_token;
      if found then return jsonb_build_object('id', rq.id, 'status', rq.status); end if;
    end if;
    if exists (select 1 from clinic_finance.own_case_rate_retro r where r.contract_id = c.id and r.status in ('pending', 'approved')) then
      raise exception 'فيه طلب أثر رجعي على العقد ده بالفعل (مستني أو اتعتمد)'; end if;
    if p_action = 'preview' then return jsonb_build_object('orders', clinic_finance.own_case_retro_preview(c.id, v_rate, v_from, null)); end if;
    why := btrim(coalesce(p->>'reason', ''));
    if length(why) < 5 then raise exception 'اكتب السبب (5 حروف على الأقل)'; end if;
    insert into clinic_finance.own_case_rate_retro(contract_id, doctor_key, rate, effective_from, reason, requested_by, token)
      values (c.id, c.doctor_key, v_rate, v_from, left(why, 300), me, p_token) returning id into v_id;
    insert into clinic_finance.audit(actor, action, entity_id, detail)
      values (me, 'own_case_retro_requested', v_id, jsonb_build_object('contract_id', c.id, 'doctor_key', c.doctor_key, 'rate', v_rate, 'effective_from', v_from, 'reason', why));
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

  -- the rate and fee of every executed order of the contract BEFORE
  for x in select * from clinic_finance.own_case_retro_orders(rq.contract_id, rq.effective_from) loop
    pre := pre || jsonb_build_object(x.order_id::text, jsonb_build_object('fee', x.doctor_fee, 'rate', x.rate_now));
  end loop;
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
  update clinic_finance.own_case_rate_retro set result = jsonb_build_object('fees', fees, 'paid_out', paid, 'total_diff', total) where id = rq.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (me, 'own_case_retro_approved', rq.id, jsonb_build_object('contract_id', rq.contract_id, 'rate', rq.rate, 'effective_from', rq.effective_from,
            'note', note, 'orders', jsonb_array_length(fees) + jsonb_array_length(paid), 'total_diff', total));
  return jsonb_build_object('id', rq.id, 'status', 'approved', 'fees', fees, 'paid_out', paid, 'total_diff', total);
end $$;
revoke all on function public.clinic_finance_own_case_retro(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_own_case_retro(text, jsonb, uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
