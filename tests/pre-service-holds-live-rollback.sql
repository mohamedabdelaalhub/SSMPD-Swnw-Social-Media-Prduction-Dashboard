-- Live rollback test for 20261214180000_pre_service_holds.sql («فلوس قبل الخدمة», owner design correction 2026-12-14
-- «مش لازم ندخل قيد في التحصيل ما قبل الخدمة»). Run the WHOLE file as postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK.
-- Isolated fixtures only (created inside the transaction): a test archive patient + its reception file; for the picked plain reception
-- account an ISOLATED receive-only collection register (a copy of its own register — same branch / columns — new id, no account code, no
-- count history) + a NEW finance shift + a test reception register / shift; the same for the financial manager (the handover receiver);
-- a test appointment / visit / invoice (100). No existing patient, register or shift is touched. Every expectation is read from the
-- system's own functions (shift_cash, cash_limit, visit_owed), never a constant.
--   01 roles · 02 fixtures (every row copied from a real row of its table: live-only NOT NULL columns come with it) · 03 take 150 as reception → no journal / finance line, shift_cash and cash_limit unchanged · 04 a non-cash
--   take refused · 05 return of a second hold → nothing posted · 06 the guard refuses closing her reception shift and ending her finance
--   shift · 07 convert before the visit ends waits · 08 after the end the holder converts → ONE normal cash receipt on HER shift
--   (shift_cash + least(150, due)), the rest stays pending · 08b the internal pre_service_holds_convert twice → no second receipt · 09 handover → the receiver confirms → her shift may close · 10 aging (FM)
--   · 11 rollback body (holds removed first) drops everything.
do $g$ begin
  if to_regclass('clinic_reception.pre_service_holds') is not null then raise exception '20261214180000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;

-- ===== migration body (verbatim between the markers; tests/pre-service-holds-sql.cjs checks it) =====
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.credit_free(uuid,uuid)') is null or to_regprocedure('clinic_reception.order_patient_estimate(uuid)') is null
     or to_regprocedure('clinic_reception.visit_owed(uuid)') is null or to_regprocedure('clinic_reception.due(uuid)') is null
     or to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null
     or to_regclass('clinic_finance.shifts') is null or to_regclass('clinic_reception.shifts') is null then
    raise exception 'طبّق الدفع قبل الخدمة (20261204090000) والتحصيل عند الوصول (20261205100000) الأول'; end if;
  if to_regclass('clinic_reception.pre_service_holds') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.pre_service_holds(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  branch_id uuid,
  patient_id uuid not null references clinic_reception.patients(id),
  visit_id uuid references clinic_reception.visits(id),
  appointment_id uuid references clinic_reception.appointments(id),
  amount numeric(14,2) not null check (amount > 0),
  method text not null default 'cash' check (method = 'cash'),
  taken_by uuid not null references public.admins(id),
  holder_id uuid not null references public.admins(id),
  holder_shift_id uuid references clinic_reception.shifts(id),
  handover_to uuid references public.admins(id),
  status text not null default 'pending' check (status in ('pending', 'converted', 'returned')),
  note text check (note is null or length(note) <= 300),
  reason text check (reason is null or length(reason) <= 300),
  token uuid not null,
  created_at timestamptz not null default now(),
  closed_at timestamptz, closed_by uuid references public.admins(id),
  converted_payment_id uuid references clinic_reception.payments(id),
  split_from uuid references clinic_reception.pre_service_holds(id),
  unique (workspace_id, taken_by, token),
  check ((status = 'pending') = (closed_at is null)));
create index pre_service_holds_holder on clinic_reception.pre_service_holds(holder_id) where status = 'pending';
create index pre_service_holds_patient on clinic_reception.pre_service_holds(patient_id, status);
create table clinic_reception.pre_service_hold_events(
  id bigserial primary key,
  hold_id uuid not null references clinic_reception.pre_service_holds(id),
  kind text not null check (kind in ('take', 'handover', 'handover_accept', 'handover_reject', 'handover_cancel', 'return', 'convert', 'split')),
  actor_id uuid not null references public.admins(id),
  from_admin uuid references public.admins(id), to_admin uuid references public.admins(id),
  amount numeric(14,2), payment_id uuid, note text,
  at timestamptz not null default now());
create index pre_service_hold_events_hold on clinic_reception.pre_service_hold_events(hold_id);
alter table clinic_reception.pre_service_holds enable row level security;
alter table clinic_reception.pre_service_hold_events enable row level security;
revoke all on clinic_reception.pre_service_holds, clinic_reception.pre_service_hold_events from public, anon, authenticated;

-- cash a person still holds before the service (for the shift-close window and the guard)
create function clinic_reception.holds_of(p_admin uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(amount), 0) from clinic_reception.pre_service_holds where holder_id = p_admin and status = 'pending'
$$;
revoke all on function clinic_reception.holds_of(uuid) from public, anon, authenticated;

-- the safeguard: no shift of a holder ends / closes while she holds pending pre-service cash
create function clinic_reception.pre_service_shift_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_n int; v_sum numeric;
begin
  if tg_table_schema = 'clinic_finance' then
    if not ((to_jsonb(old)->>'ended_at' is null and to_jsonb(new)->>'ended_at' is not null) or (old.status = 'open' and new.status is distinct from 'open')) then return new; end if;
  elsif not (old.status = 'open' and new.status is distinct from 'open') then return new; end if;
  select count(*), coalesce(sum(amount), 0) into v_n, v_sum from clinic_reception.pre_service_holds where holder_id = new.cashier_id and status = 'pending';
  if v_n > 0 then
    raise exception 'معاك فلوس قبل الخدمة (% ج لـ % مريض) — رجّعها أو حوّلها لإيصال أو سلّمها لزميل ورديته مفتوحة قبل ما تقفل الوردية', v_sum, v_n
      using hint = 'pre_service_holds';
  end if;
  return new;
end $$;
revoke all on function clinic_reception.pre_service_shift_guard() from public, anon, authenticated;
create trigger pre_service_holds_guard before update on clinic_finance.shifts for each row execute function clinic_reception.pre_service_shift_guard();
create trigger pre_service_holds_guard before update on clinic_reception.shifts for each row execute function clinic_reception.pre_service_shift_guard();

-- why one waiting service needs no reason (null = self-pay)
create function clinic_reception.unpaid_exempt(p_order uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select case
    when to_jsonb(o)->>'entitlement_id' is not null then 'package'
    when exists (select 1 from clinic_reception.order_quotes q where q.order_id = o.id) or to_jsonb(a)->>'payer_kind' = 'contract'
         or coalesce(to_jsonb(a)->>'payer_pending', 'false') = 'true' then 'payer'
    when (to_jsonb(a)->>'source' = 'own_patient' and to_jsonb(a)->>'patient_owner_provider_id' = o.provider_id::text)
         or (to_jsonb(a)->>'source' = 'doctor_referral' and to_jsonb(a)->>'referrer_kind' = 'internal' and to_jsonb(a)->>'referrer_provider_id' = o.provider_id::text) then 'own_case'
    else null end
    from clinic_reception.orders o
    join clinic_reception.visits v on v.id = o.visit_id
    left join clinic_reception.appointments a on a.id = v.appointment_id
   where o.id = p_order
$$;
revoke all on function clinic_reception.unpaid_exempt(uuid) from public, anon, authenticated;

create function clinic_reception.hold_json(h clinic_reception.pre_service_holds) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', h.id, 'patient_id', h.patient_id, 'patient_name', p.name, 'file_no', p.file_no, 'visit_id', h.visit_id,
    'appointment_id', h.appointment_id, 'amount', h.amount, 'status', h.status, 'note', h.note, 'reason', h.reason, 'created_at', h.created_at,
    'closed_at', h.closed_at, 'taken_by', h.taken_by, 'taken_by_name', coalesce(nullif(t.name, ''), t.email),
    'holder_id', h.holder_id, 'holder_name', coalesce(nullif(o.name, ''), o.email), 'handover_to', h.handover_to,
    'handover_to_name', coalesce(nullif(x.name, ''), x.email), 'branch_id', h.branch_id, 'converted_payment_id', h.converted_payment_id,
    'receipt_no', (select to_jsonb(y)->>'receipt_no' from clinic_reception.payments y where y.id = h.converted_payment_id),
    'visit_status', (select v.status from clinic_reception.visits v where v.id = h.visit_id),
    'age_days', (now() at time zone 'Africa/Cairo')::date - (h.created_at at time zone 'Africa/Cairo')::date)
    from clinic_reception.patients p
    left join public.admins t on t.id = h.taken_by left join public.admins o on o.id = h.holder_id left join public.admins x on x.id = h.handover_to
   where p.id = h.patient_id
$$;
revoke all on function clinic_reception.hold_json(clinic_reception.pre_service_holds) from public, anon, authenticated;

-- the conversion, ONE callable, idempotent function (also for a future «إنهاء الزيارة» that posts at the end — Reception 2 «option Y»):
-- the ACTOR's pending holds of that visit → the visit's due invoices through the EXISTING public.clinic_reception_command 'collect' /
-- 'collect_multi', on the actor's own open shift. The collect path runs as the signed-in person, so p_actor must be that person (the
-- holder converts her own cash; another holder's holds are returned as 'waiting'). No open shift → no change, reason 'no_shift' + a clear
-- message (it never raises for that, so a caller's transaction is never broken by it). Nothing due → nothing changes. Safe inside another
-- transaction (the deferred auto credit still runs at commit on what is left). Revoked from every client role.
create function clinic_reception.pre_service_holds_convert(p_workspace uuid, p_visit uuid, p_actor uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := p_actor; v_sh clinic_reception.shifts%rowtype; v_vis clinic_reception.visits%rowtype; h clinic_reception.pre_service_holds%rowtype;
  v_ids uuid[]; v_amt numeric; v_due numeric; v_sum numeric; v_inv uuid[]; v_ref text; v_tok uuid; v_pay uuid; v_left numeric; v_use numeric; v_wait jsonb;
begin
  if p_actor is null or p_actor is distinct from public.my_admin_id() then raise exception 'التحويل لإيصال بيتعمل باسم اللي معاه الفلوس بس'; end if;
    select * into v_vis from clinic_reception.visits where id = p_visit and workspace_id = p_workspace;
    if not found then raise exception 'الزيارة مش موجودة'; end if;
    select * into v_sh from clinic_reception.shifts where workspace_id = p_workspace and cashier_id = me and status = 'open' order by opened_at desc, id desc limit 1;
    select coalesce(jsonb_agg(jsonb_build_object('holder_id', x.holder_id, 'holder_name', (select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = x.holder_id),
                     'amount', x.s)), '[]'::jsonb) into v_wait
      from (select holder_id, sum(amount) s from clinic_reception.pre_service_holds y
             where y.workspace_id = p_workspace and y.status = 'pending' and y.holder_id <> me
               and (y.visit_id = v_vis.id or (y.visit_id is null and y.appointment_id = v_vis.appointment_id)
                    or (y.visit_id is null and y.appointment_id is null and y.patient_id = v_vis.patient_id)) group by holder_id) x;
    select array_agg(y.id order by y.created_at, y.id), coalesce(sum(y.amount), 0) into v_ids, v_sum from clinic_reception.pre_service_holds y
     where y.workspace_id = p_workspace and y.status = 'pending' and y.holder_id = me
       and (y.visit_id = v_vis.id or (y.visit_id is null and y.appointment_id = v_vis.appointment_id)
            or (y.visit_id is null and y.appointment_id is null and y.patient_id = v_vis.patient_id));
    if v_ids is null then return jsonb_build_object('converted', 0, 'waiting', v_wait); end if;
    if v_sh.id is null then return jsonb_build_object('converted', 0, 'held', v_sum, 'reason', 'no_shift', 'waiting', v_wait,
      'message', 'معاك ' || v_sum || ' ج كاش قبل الخدمة للزيارة دي — افتح ورديتك وحوّلها لإيصال، أو سلّمها لزميل ورديته مفتوحة'); end if;
    perform 1 from clinic_reception.pre_service_holds where id = any(v_ids) for update;
    v_due := clinic_reception.visit_owed(v_vis.id); v_amt := round(least(v_sum, greatest(v_due, 0)), 2);
    if v_amt > 0 then
      select array_agg(i.id order by i.created_at, i.id) into v_inv from clinic_reception.invoices i
       where i.visit_id = v_vis.id and clinic_reception.due(i.id) > 0 and i.package_id is null;
      if v_inv is null then v_amt := 0; end if;
    end if;
    if v_amt <= 0 then return jsonb_build_object('converted', 0, 'held', v_sum, 'reason', 'nothing_due', 'waiting', v_wait); end if;
    if v_amt > 0 then
      v_tok := md5(array_to_string(v_ids, ',') || ':convert')::uuid;
      v_ref := 'PSH-' || upper(left(md5(array_to_string(v_ids, ',')), 10));
      if array_length(v_inv, 1) = 1 or to_regprocedure('clinic_reception.command_before_collect_multi(uuid,text,jsonb,uuid)') is null then
        v_left := v_amt;
        foreach v_pay in array v_inv[1:10] loop   -- one invoice (or no collect_multi): one collect per invoice, in order
          exit when v_left <= 0;
          v_use := least(v_left, clinic_reception.due(v_pay));
          perform public.clinic_reception_command(p_workspace, 'collect', jsonb_build_object('patient_id', v_vis.patient_id, 'invoice_id', v_pay, 'amount', v_use,
            'method', 'cash', 'shift_id', v_sh.id, 'reference', v_ref || case when v_pay = v_inv[1] then '' else '-' || left(v_pay::text, 4) end,
            'note', 'فلوس قبل الخدمة اتحوّلت لإيصال'), case when v_pay = v_inv[1] then v_tok else md5(v_tok::text || v_pay::text)::uuid end);
          v_left := v_left - v_use;
        end loop;
      else
        perform public.clinic_reception_command(p_workspace, 'collect_multi', jsonb_build_object('patient_id', v_vis.patient_id, 'invoice_ids', to_jsonb(v_inv[1:10]),
          'amount', v_amt, 'method', 'cash', 'shift_id', v_sh.id, 'reference', v_ref, 'note', 'فلوس قبل الخدمة اتحوّلت لإيصال'), v_tok);
      end if;
      select y.id into v_pay from clinic_reception.payments y where y.workspace_id = p_workspace and y.reference = v_ref order by y.created_at desc limit 1;
    end if;
    -- every converted hold is closed; what the visit did not need stays ONE pending hold (to return)
    for h in select * from clinic_reception.pre_service_holds where id = any(v_ids) order by created_at, id loop
      update clinic_reception.pre_service_holds set status = 'converted', closed_at = now(), closed_by = me, converted_payment_id = v_pay, handover_to = null where id = h.id;
      insert into clinic_reception.pre_service_hold_events(hold_id, kind, actor_id, from_admin, amount, payment_id) values (h.id, 'convert', me, me, h.amount, v_pay);
    end loop;
    if v_sum - v_amt > 0 then
      insert into clinic_reception.pre_service_holds(workspace_id, branch_id, patient_id, visit_id, appointment_id, amount, taken_by, holder_id, holder_shift_id, note, token, split_from)
        select workspace_id, branch_id, patient_id, visit_id, appointment_id, v_sum - v_amt, me, me, v_sh.id, 'الباقي بعد التحويل لإيصال — رجّعه للمريض',
               md5(array_to_string(v_ids, ',') || ':rest')::uuid, id
          from clinic_reception.pre_service_holds where id = v_ids[1] returning * into h;
      insert into clinic_reception.pre_service_hold_events(hold_id, kind, actor_id, to_admin, amount, note) values (h.id, 'split', me, me, h.amount, 'الباقي بعد التحويل');
    end if;
    return jsonb_build_object('converted', v_amt, 'payment_id', v_pay, 'reference', v_ref, 'rest', v_sum - v_amt, 'rest_id', case when v_sum - v_amt > 0 then h.id end, 'waiting', v_wait);

end $$;
revoke all on function clinic_reception.pre_service_holds_convert(uuid, uuid, uuid) from public, anon, authenticated;

create function public.clinic_reception_holds(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb, p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); p jsonb := coalesce(p_payload, '{}'::jsonb); v_live boolean; v_fin boolean; v_can boolean := false;
  v_sh clinic_reception.shifts%rowtype; v_vis clinic_reception.visits%rowtype; v_pat clinic_reception.patients%rowtype;
  h clinic_reception.pre_service_holds%rowtype; v_ids uuid[]; v_amt numeric; v_due numeric; v_sum numeric; v_n int; v_to uuid;
  v_reason text; v_note text; v_inv uuid[]; v_ref text; v_tok uuid; v_pay uuid; v_left numeric; v_use numeric; v_branch uuid;
  v_out jsonb := '[]'::jsonb; v_wait jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if p_workspace is null or not exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace) then raise exception 'مساحة الاستقبال مش موجودة'; end if;
  select w.mode = 'live' into v_live from clinic_reception.workspaces w where w.id = p_workspace;
  perform clinic_reception.access(p_workspace, 'view');
  begin perform clinic_reception.access(p_workspace, 'collect'); v_can := true; exception when others then v_can := false; end;
  v_fin := public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager') or public.has_role('accountant');
  begin v_ids := (select array_agg(distinct e::uuid) from jsonb_array_elements_text(coalesce(p->'ids', '[]'::jsonb)) e); exception when others then v_ids := null; end;
  select * into v_sh from clinic_reception.shifts where workspace_id = p_workspace and cashier_id = me and status = 'open' order by opened_at desc, id desc limit 1;

  if p_action = 'access' then
    if not v_fin then begin perform clinic_reception.access(p_workspace, 'manage'); v_fin := true; exception when others then v_fin := false; end; end if;
    return jsonb_build_object('live', coalesce(v_live, false), 'take', v_can, 'aging', v_fin, 'mine', clinic_reception.holds_of(me),
      'mine_count', (select count(*) from clinic_reception.pre_service_holds where holder_id = me and status = 'pending'),
      'incoming', (select count(*) from clinic_reception.pre_service_holds where handover_to = me and status = 'pending'), 'shift_id', v_sh.id);

  elsif p_action = 'list' then
    return jsonb_build_object('me', me, 'can_take', v_can, 'shift_id', v_sh.id, 'mine', clinic_reception.holds_of(me),
      'rows', coalesce((select jsonb_agg(clinic_reception.hold_json(x) order by x.created_at desc) from clinic_reception.pre_service_holds x
        where x.workspace_id = p_workspace
          and case when coalesce((p->>'mine')::boolean, false) then x.status = 'pending' and (x.holder_id = me or x.handover_to = me)
                   when nullif(p->>'visit_id', '') is not null then x.visit_id = (p->>'visit_id')::uuid
                     or (x.visit_id is null and x.appointment_id = (select v.appointment_id from clinic_reception.visits v where v.id = (p->>'visit_id')::uuid))
                     or (x.visit_id is null and x.appointment_id is null and x.status = 'pending'
                         and x.patient_id = (select v.patient_id from clinic_reception.visits v where v.id = (p->>'visit_id')::uuid))
                   when nullif(p->>'appointment_id', '') is not null then x.appointment_id = (p->>'appointment_id')::uuid
                   else x.patient_id = nullif(p->>'patient_id', '')::uuid end
        limit 200), '[]'::jsonb));

  elsif p_action = 'take' then
    if not v_can then perform clinic_reception.access(p_workspace, 'collect'); end if;
    if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
    select * into h from clinic_reception.pre_service_holds where workspace_id = p_workspace and taken_by = me and token = p_token;
    if found then return clinic_reception.hold_json(h) || jsonb_build_object('replayed', true); end if;
    if v_sh.id is null then raise exception 'افتح ورديتك الأول — الفلوس بتبقى معاك على ورديتك' using hint = 'no_shift'; end if;
    select * into v_pat from clinic_reception.patients where id = nullif(p->>'patient_id', '')::uuid and workspace_id = p_workspace;
    if not found then raise exception 'المريض مش موجود'; end if;
    if nullif(p->>'visit_id', '') is not null then
      select * into v_vis from clinic_reception.visits where id = (p->>'visit_id')::uuid and workspace_id = p_workspace and patient_id = v_pat.id;
      if not found or v_vis.status <> 'open' then raise exception 'الزيارة دي مش مفتوحة'; end if;
    end if;
    if coalesce(p->>'method', 'cash') <> 'cash' then raise exception 'فلوس قبل الخدمة كاش بس — الفيزا / إنستا باي / المحفظة سجّلها «💵 دفع مقدّم» عادي' using hint = 'cash_only'; end if;
    begin v_amt := nullif(p->>'amount', '')::numeric; exception when others then v_amt := null; end;
    if v_amt is null or v_amt <= 0 or v_amt <> round(v_amt, 2) or v_amt > 1000000 then raise exception 'اكتب المبلغ'; end if;
    v_note := left(nullif(btrim(coalesce(p->>'note', '')), ''), 300);
    select nullif(to_jsonb(g)->>'branch_id', '')::uuid into v_branch from clinic_finance.shifts fs join clinic_finance.registers g on g.id = fs.register_id where fs.id = v_sh.finance_shift_id;
    insert into clinic_reception.pre_service_holds(workspace_id, branch_id, patient_id, visit_id, appointment_id, amount, taken_by, holder_id, holder_shift_id, note, token)
      values (p_workspace, v_branch, v_pat.id, v_vis.id, coalesce(v_vis.appointment_id, nullif(p->>'appointment_id', '')::uuid), v_amt, me, me, v_sh.id, v_note, p_token)
      returning * into h;
    insert into clinic_reception.pre_service_hold_events(hold_id, kind, actor_id, to_admin, amount, note) values (h.id, 'take', me, me, v_amt, v_note);
    return clinic_reception.hold_json(h);

  elsif p_action = 'return' then
    select * into h from clinic_reception.pre_service_holds where id = nullif(p->>'id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'المبلغ ده مش موجود'; end if;
    if h.status = 'returned' then return clinic_reception.hold_json(h); end if;
    if h.status <> 'pending' then raise exception 'المبلغ ده اتحوّل لإيصال — الاسترداد بطلب ومراجعة من الحسابات' using hint = 'converted'; end if;
    if h.holder_id <> me then raise exception 'الفلوس دي مع %، هي اللي ترجّعها', (select coalesce(nullif(name, ''), email) from public.admins where id = h.holder_id) using hint = 'not_holder'; end if;
    v_reason := btrim(coalesce(p->>'reason', ''));
    if length(v_reason) < 3 then raise exception 'اكتب السبب (3 حروف على الأقل)' using hint = 'reason_required'; end if;
    update clinic_reception.pre_service_holds set status = 'returned', closed_at = now(), closed_by = me, reason = left(v_reason, 300), handover_to = null
     where id = h.id returning * into h;
    insert into clinic_reception.pre_service_hold_events(hold_id, kind, actor_id, from_admin, amount, note) values (h.id, 'return', me, me, h.amount, left(v_reason, 300));
    return clinic_reception.hold_json(h);

  elsif p_action in ('handover', 'handover_cancel', 'handover_accept', 'handover_reject') then
    if v_ids is null then raise exception 'اختار المبالغ'; end if;
    v_note := left(nullif(btrim(coalesce(p->>'note', '')), ''), 300);
    if p_action = 'handover' then
      v_to := nullif(p->>'to_admin_id', '')::uuid;
      if v_to is null or v_to = me then raise exception 'اختار الزميل اللي هيستلم'; end if;
      if not exists (select 1 from clinic_reception.shifts s where s.workspace_id = p_workspace and s.cashier_id = v_to and s.status = 'open') then
        raise exception 'الزميل ده ورديته مش مفتوحة' using hint = 'receiver_no_shift'; end if;
      if v_note is null or length(v_note) < 3 then raise exception 'اكتب ملاحظة التسليم' using hint = 'note_required'; end if;
    end if;
    for h in select * from clinic_reception.pre_service_holds where id = any(v_ids) and workspace_id = p_workspace and status = 'pending' for update loop
      if p_action in ('handover', 'handover_cancel') and h.holder_id <> me then raise exception 'الفلوس دي مش معاك'; end if;
      if p_action in ('handover_accept', 'handover_reject') and h.handover_to is distinct from me then raise exception 'التسليم ده مش ليك'; end if;
      if p_action = 'handover' then
        update clinic_reception.pre_service_holds set handover_to = v_to where id = h.id;
        insert into clinic_reception.pre_service_hold_events(hold_id, kind, actor_id, from_admin, to_admin, amount, note) values (h.id, 'handover', me, me, v_to, h.amount, v_note);
      elsif p_action = 'handover_accept' then
        if v_sh.id is null then raise exception 'افتح ورديتك الأول علشان تستلم' using hint = 'no_shift'; end if;
        update clinic_reception.pre_service_holds set holder_id = me, holder_shift_id = v_sh.id, handover_to = null where id = h.id;
        insert into clinic_reception.pre_service_hold_events(hold_id, kind, actor_id, from_admin, to_admin, amount, note) values (h.id, 'handover_accept', me, h.holder_id, me, h.amount, v_note);
      else
        update clinic_reception.pre_service_holds set handover_to = null where id = h.id;
        insert into clinic_reception.pre_service_hold_events(hold_id, kind, actor_id, from_admin, to_admin, amount, note)
          values (h.id, case p_action when 'handover_cancel' then 'handover_cancel' else 'handover_reject' end, me, h.holder_id, h.handover_to, h.amount, v_note);
      end if;
      v_out := v_out || jsonb_build_array(h.id);
    end loop;
    return jsonb_build_object('ids', v_out);

  elsif p_action = 'convert' then
    select * into v_vis from clinic_reception.visits where id = nullif(p->>'visit_id', '')::uuid and workspace_id = p_workspace;
    if not found then raise exception 'الزيارة مش موجودة'; end if;
    if v_vis.status <> 'completed' then
      return jsonb_build_object('converted', 0, 'reason', 'visit_open', 'held', coalesce((select sum(y.amount) from clinic_reception.pre_service_holds y
        where y.workspace_id = p_workspace and y.status = 'pending' and y.holder_id = me
          and (y.visit_id = v_vis.id or (y.visit_id is null and y.appointment_id = v_vis.appointment_id)
               or (y.visit_id is null and y.appointment_id is null and y.patient_id = v_vis.patient_id))), 0), 'waiting', '[]'::jsonb);
    end if;
    return clinic_reception.pre_service_holds_convert(p_workspace, v_vis.id, me);
  elsif p_action = 'execute_check' then
    begin select array_agg(distinct e::uuid) into v_ids from jsonb_array_elements_text(coalesce(p->'order_ids', '[]'::jsonb)) e; exception when others then v_ids := null; end;
    if v_ids is null then return jsonb_build_object('needs_reason', false, 'orders', '[]'::jsonb); end if;
    return (with o as (
        select o.id, v.patient_id, coalesce(o.snapshot->>'name', '') sname, clinic_reception.unpaid_exempt(o.id) exempt, clinic_reception.order_patient_estimate(o.id) share
          from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
         where o.workspace_id = p_workspace and o.id = any(v_ids[1:100]) and o.status = 'ordered'),
      pt as (select o.patient_id, sum(o.share) filter (where o.exempt is null) due,
                    clinic_reception.credit_free(p_workspace, o.patient_id)
                    + coalesce((select sum(z.amount) from clinic_reception.pre_service_holds z where z.patient_id = o.patient_id and z.status = 'pending'), 0) free
               from o group by o.patient_id)
      select jsonb_build_object('live', coalesce(v_live, false),
        'needs_reason', coalesce(v_live, false) and exists (select 1 from pt where coalesce(pt.due, 0) > pt.free + 0.004),
        'due', coalesce((select sum(coalesce(due, 0)) from pt), 0), 'credit_free', coalesce((select sum(free) from pt), 0),
        'uncovered', coalesce((select sum(greatest(0, coalesce(due, 0) - free)) from pt), 0),
        'orders', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.sname, 'share', o.share, 'exempt', o.exempt) order by o.sname) from o), '[]'::jsonb)));

  elsif p_action = 'unpaid_reason' then
    v_reason := btrim(coalesce(p->>'reason', ''));
    if length(v_reason) < 5 then raise exception 'اكتب السبب (5 حروف على الأقل)' using hint = 'reason_required'; end if;
    begin select array_agg(distinct e::uuid) into v_ids from jsonb_array_elements_text(coalesce(p->'order_ids', '[]'::jsonb)) e; exception when others then v_ids := null; end;
    if v_ids is null then raise exception 'مفيش خدمة'; end if;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      select p_workspace, me, 'unpaid_execute_reason', o.id,
             jsonb_build_object('unpaid_execute_reason', left(v_reason, 300), 'order_status', o.status, 'uncovered', nullif(p->>'uncovered', ''),
                                'patient_id', v.patient_id, 'context', left(coalesce(p->>'context', ''), 40))
        from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
       where o.workspace_id = p_workspace and o.id = any(v_ids[1:100]);
    get diagnostics v_n = row_count;
    if v_n = 0 then raise exception 'الخدمة مش موجودة'; end if;
    return jsonb_build_object('ok', true, 'rows', v_n);

  elsif p_action = 'aging' then
    if not v_fin then
      begin perform clinic_reception.access(p_workspace, 'manage'); exception when others then
        raise exception 'التقرير ده للحسابات والإدارة ومسؤول الاستقبال بس' using errcode = '42501'; end;
    end if;
    return (with r as (
        select clinic_reception.hold_json(x) j, x.amount, x.holder_id, x.branch_id,
               (now() at time zone 'Africa/Cairo')::date - (x.created_at at time zone 'Africa/Cairo')::date age
          from clinic_reception.pre_service_holds x where x.workspace_id = p_workspace and x.status = 'pending'),
      rb as (select r.*, case when r.age >= 90 then '90' when r.age >= 60 then '60' when r.age >= 30 then '30' else '0' end bucket from r)
      select jsonb_build_object('total', coalesce((select sum(amount) from rb), 0),
        'rows', coalesce((select jsonb_agg(rb.j || jsonb_build_object('bucket', rb.bucket) order by rb.age desc, rb.amount desc) from rb), '[]'::jsonb),
        'holders', coalesce((select jsonb_agg(jsonb_build_object('holder_id', g.holder_id, 'holder_name', (select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = g.holder_id),
                     'branch_id', g.branch_id, 'count', g.n, 'amount', g.s, 'oldest_days', g.o) order by g.s desc)
                   from (select holder_id, branch_id, count(*) n, sum(amount) s, max(age) o from rb group by holder_id, branch_id) g), '[]'::jsonb),
        'buckets', jsonb_build_object(
          '0', jsonb_build_object('count', (select count(*) from rb where bucket = '0'), 'amount', coalesce((select sum(amount) from rb where bucket = '0'), 0)),
          '30', jsonb_build_object('count', (select count(*) from rb where bucket = '30'), 'amount', coalesce((select sum(amount) from rb where bucket = '30'), 0)),
          '60', jsonb_build_object('count', (select count(*) from rb where bucket = '60'), 'amount', coalesce((select sum(amount) from rb where bucket = '60'), 0)),
          '90', jsonb_build_object('count', (select count(*) from rb where bucket = '90'), 'amount', coalesce((select sum(amount) from rb where bucket = '90'), 0)))));
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_holds(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_holds(uuid, text, jsonb, uuid) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

-- ===== fixture copy helpers (temp, rolled back) =====
-- psh_row: keep the real row's columns (live-only NOT NULL ones included), override o, clear keys matching the pattern, drop identity keys
create function pg_temp.psh_row(j jsonb, o jsonb, null_pat text, drop_keys text[]) returns jsonb language sql immutable as $f$
  select coalesce(jsonb_object_agg(e.key, case when o ? e.key then o->e.key when null_pat is not null and e.key ~ null_pat then 'null'::jsonb else e.value end), '{}'::jsonb)
    || (select coalesce(jsonb_object_agg(k.key, k.value), '{}'::jsonb) from jsonb_each(o) k where j ? k.key)
    from jsonb_each(j) e where not (e.key = any(drop_keys))
$f$;
-- the state fields of a shift row that must start empty on a fresh open shift
create function pg_temp.psh_state() returns text language sql immutable as $f$
  select '^(closed_at|ended_at|reviewed_at|reviewed_by|review_note|submitted_at|counted|counted_at|expected|difference|close_event_no|closed_by)$|handover|handed|settle'
$f$;

-- ===== the checks (REAL roles; everything below is rolled back) =====
do $t$
declare w uuid; rec uuid; rec_u uuid; fm uuid; fm_u uuid; freg uuid; freg2 uuid; rreg uuid; fsh uuid; rsh uuid; fsh2 uuid; rsh2 uuid; person uuid; pat uuid;
  pr uuid; svc uuid; ap uuid; vis uuid; inv uuid; x jsonb; y jsonb; h1 uuid; h2 uuid; c0 numeric; l0 numeric; d0 numeric; j0 int; ok2 boolean; e text; cand record;
begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role — one with its own collection register
  for cand in select xr_a.id aid, xr_a.user_id uid, g.id gid
                from public.admins xr_a join clinic_finance.registers g on g.assigned_to = xr_a.id and g.treasury_kind = 'collection'
               where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
                 and not exists (select 1 from public.admin_extra_roles xr_e
                                  where xr_e.admin_id = xr_a.id
                                    and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
               order by xr_a.created_at, xr_a.id loop
    rec := cand.aid; rec_u := cand.uid; freg := cand.gid; exit;
  end loop;
  select id, user_id into fm, fm_u from public.admins where role = 'financial_manager' and active and user_id is not null order by created_at, id limit 1;
  insert into _r(step, ok, detail) values ('01 roles: workspace, plain reception with a collection register, financial manager', w is not null and rec_u is not null and fm_u is not null,
    'rec ' || coalesce(rec::text, '-') || ' · fm ' || coalesce(fm::text, '-'));
  if rec is null or w is null or fm is null then return; end if;

  -- 02 fixtures (triggers off ONLY for the two copied registers and their two finance shifts)
  begin
    select p0.id into pr from clinic_reception.providers p0 where p0.workspace_id = w and p0.active order by p0.name limit 1;
    select s.id into svc from clinic_reception.services s where s.workspace_id = w and s.active order by s.price desc limit 1;
    insert into public.patients(full_name, phone, age, created_by) values ('مريض اختبار تراجع قبل الخدمة', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, rec) returning id into person;
    insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by)
      select w, id, coalesce(patient_code, 'PSH-' || left(gen_random_uuid()::text, 8)), full_name, phone, rec from public.patients where id = person returning id into pat;
    execute 'set local session_replication_role = replica';
    -- every fixture row is a COPY of a real row of its own table (so live-only NOT NULL columns such as branch_id come with it), with the
    -- fields that matter overridden and the state fields cleared (pg_temp.psh_row); identity columns are dropped from the copy
    insert into clinic_finance.registers
      select (jsonb_populate_record(null::clinic_finance.registers, pg_temp.psh_row(to_jsonb(g), jsonb_build_object('id', gen_random_uuid(),
              'name', 'درج اختبار تراجع ' || left(gen_random_uuid()::text, 6), 'account_code', null, 'assigned_to', rec,
              'treasury_kind', 'collection', 'operation_mode', 'receive'), null, '{}'))).*
        from clinic_finance.registers g where g.id = freg returning id into freg;
    insert into clinic_finance.registers
      select (jsonb_populate_record(null::clinic_finance.registers, pg_temp.psh_row(to_jsonb(g), jsonb_build_object('id', gen_random_uuid(),
              'name', 'درج اختبار تراجع ' || left(gen_random_uuid()::text, 6), 'account_code', null, 'assigned_to', fm), null, '{}'))).*
        from clinic_finance.registers g where g.id = freg returning id into freg2;
    insert into clinic_finance.shifts
      select (jsonb_populate_record(null::clinic_finance.shifts, pg_temp.psh_row(to_jsonb(s0), jsonb_build_object('id', gen_random_uuid(), 'register_id', freg,
              'cashier_id', rec, 'token', gen_random_uuid(), 'status', 'open', 'opening_book', 0, 'opened_at', now(), 'created_at', now(), 'is_main', false,
              'branch_id', (select to_jsonb(g)->'branch_id' from clinic_finance.registers g where g.id = freg)), pg_temp.psh_state(), '{}'))).*
        from clinic_finance.shifts s0 where not coalesce((to_jsonb(s0)->>'is_main')::boolean, false) order by s0.opened_at desc limit 1 returning id into fsh;
    insert into clinic_finance.shifts
      select (jsonb_populate_record(null::clinic_finance.shifts, pg_temp.psh_row(to_jsonb(s0), jsonb_build_object('id', gen_random_uuid(), 'register_id', freg2,
              'cashier_id', fm, 'token', gen_random_uuid(), 'status', 'open', 'opening_book', 0, 'opened_at', now(), 'created_at', now(), 'is_main', false,
              'branch_id', (select to_jsonb(g)->'branch_id' from clinic_finance.registers g where g.id = freg2)), pg_temp.psh_state(), '{}'))).*
        from clinic_finance.shifts s0 where not coalesce((to_jsonb(s0)->>'is_main')::boolean, false) order by s0.opened_at desc limit 1 returning id into fsh2;
    execute 'set local session_replication_role = origin';
    insert into clinic_reception.registers
      select (jsonb_populate_record(null::clinic_reception.registers, pg_temp.psh_row(to_jsonb(g), jsonb_build_object('id', gen_random_uuid(), 'workspace_id', w,
              'name', 'درج اختبار تراجع ' || left(gen_random_uuid()::text, 6), 'direction', 'receive', 'finance_register_id', freg), null, '{}'))).*
        from clinic_reception.registers g where g.workspace_id = w order by g.name limit 1 returning id into rreg;
    insert into clinic_reception.shifts
      select (jsonb_populate_record(null::clinic_reception.shifts, pg_temp.psh_row(to_jsonb(s0), jsonb_build_object('id', gen_random_uuid(), 'workspace_id', w,
              'register_id', rreg, 'cashier_id', rec, 'status', 'open', 'opened_at', now(), 'created_at', now(), 'finance_shift_id', fsh,
              'branch_id', (select to_jsonb(g)->'branch_id' from clinic_finance.registers g where g.id = freg)), pg_temp.psh_state(), '{}'))).*
        from clinic_reception.shifts s0 where s0.workspace_id = w order by s0.opened_at desc limit 1 returning id into rsh;
    insert into clinic_reception.registers
      select (jsonb_populate_record(null::clinic_reception.registers, pg_temp.psh_row(to_jsonb(g), jsonb_build_object('id', gen_random_uuid(), 'workspace_id', w,
              'name', 'درج اختبار تراجع ' || left(gen_random_uuid()::text, 6), 'direction', 'receive', 'finance_register_id', freg2), null, '{}'))).*
        from clinic_reception.registers g where g.workspace_id = w order by g.name limit 1 returning id into rreg;
    insert into clinic_reception.shifts
      select (jsonb_populate_record(null::clinic_reception.shifts, pg_temp.psh_row(to_jsonb(s0), jsonb_build_object('id', gen_random_uuid(), 'workspace_id', w,
              'register_id', rreg, 'cashier_id', fm, 'status', 'open', 'opened_at', now(), 'created_at', now(), 'finance_shift_id', fsh2,
              'branch_id', (select to_jsonb(g)->'branch_id' from clinic_finance.registers g where g.id = freg2)), pg_temp.psh_state(), '{}'))).*
        from clinic_reception.shifts s0 where s0.workspace_id = w order by s0.opened_at desc limit 1 returning id into rsh2;
    insert into clinic_reception.appointments
      select (jsonb_populate_record(null::clinic_reception.appointments, pg_temp.psh_row(to_jsonb(a0), jsonb_build_object('id', gen_random_uuid(), 'workspace_id', w,
              'patient_id', pat, 'provider_id', pr, 'service_id', svc, 'starts_at', now(), 'ends_at', now() + interval '15 minutes', 'status', 'arrived',
              'created_by', rec, 'created_at', now(), 'arrived_at', now(), 'payer_kind', 'cash', 'payer_pending', false, 'source', 'phone'),
              '(cancel|note|lead|package|entitlement|referrer|owner_provider|reschedul|no_show|confirm|remind|started|ended|queue|nurse|device|attribution|approval|coupon|card|discount|external|token|message)', '{}'))).*
        from clinic_reception.appointments a0 where a0.workspace_id = w order by a0.created_at desc limit 1 returning id into ap;
    insert into clinic_reception.visits
      select (jsonb_populate_record(null::clinic_reception.visits, pg_temp.psh_row(to_jsonb(v0), jsonb_build_object('id', gen_random_uuid(), 'workspace_id', w,
              'appointment_id', ap, 'patient_id', pat, 'status', 'open', 'opened_by', rec, 'opened_at', now()),
              '(close|archive|void|reopen|note|completed|ended|finish)', array['visit_no']))).*
        from clinic_reception.visits v0 where v0.workspace_id = w order by v0.opened_at desc limit 1 returning id into vis;
    insert into _r(step, ok, detail) values ('02 fixtures: test patient / visit, ISOLATED drawers for reception + FM', clinic_finance.shift_cash(fsh) = 0,
      'shift cash ' || clinic_finance.shift_cash(fsh) || ' · limit ' || clinic_finance.cash_limit(fsh));
  exception when others then insert into _r(step, ok, detail) values ('02 fixtures', false, left(sqlerrm, 300)); return; end;

  -- 03 take 150 as reception: no entries, drawer untouched
  c0 := clinic_finance.shift_cash(fsh); l0 := clinic_finance.cash_limit(fsh);
  j0 := (select count(*) from clinic_reception.journal j where j.workspace_id = w and j.dimensions->>'patient_id' = pat::text);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
  execute 'set local role authenticated';
  begin x := public.clinic_reception_holds(w, 'take', jsonb_build_object('patient_id', pat, 'visit_id', vis, 'amount', 150, 'note', 'اختبار تراجع'), gen_random_uuid());
    y := public.clinic_reception_holds(w, 'take', jsonb_build_object('patient_id', pat, 'appointment_id', ap, 'amount', 40), gen_random_uuid());
  exception when others then execute 'reset role'; insert into _r(step, ok, detail) values ('03 take', false, left(sqlerrm, 300)); return; end;
  execute 'reset role';
  h1 := (x->>'id')::uuid; h2 := (y->>'id')::uuid;
  insert into _r(step, ok, detail) values ('03 take 150 (+40) cash → no journal / finance line, shift_cash and cash_limit unchanged',
    x->>'status' = 'pending' and clinic_finance.shift_cash(fsh) = c0 and clinic_finance.cash_limit(fsh) = l0
    and (select count(*) from clinic_reception.journal j where j.workspace_id = w and j.dimensions->>'patient_id' = pat::text) = j0
    and not exists (select 1 from clinic_finance.entries fe where fe.shift_id = fsh),
    'shift cash ' || clinic_finance.shift_cash(fsh) || ' · limit ' || clinic_finance.cash_limit(fsh));

  -- 04 non-cash refused · 05 return (nothing posted)
  execute 'set local role authenticated';
  begin perform public.clinic_reception_holds(w, 'take', jsonb_build_object('patient_id', pat, 'amount', 10, 'method', 'instapay'), gen_random_uuid()); ok2 := false;
  exception when others then ok2 := sqlerrm like '%كاش بس%'; end;
  begin y := public.clinic_reception_holds(w, 'return', jsonb_build_object('id', h2, 'reason', 'اختبار تراجع: المريض مشي'), null); e := y->>'status';
  exception when others then e := left(sqlerrm, 200); end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('04 a non-cash take → refused (stays «دفع مقدّم»)', ok2, null);
  insert into _r(step, ok, detail) values ('05 return → closed, nothing posted', e = 'returned' and clinic_finance.shift_cash(fsh) = c0 and not exists (select 1 from clinic_finance.entries fe where fe.shift_id = fsh), e);

  -- 06 the guard
  begin update clinic_reception.shifts set status = 'submitted' where id = rsh; ok2 := false; exception when others then ok2 := sqlerrm like '%معاك فلوس قبل الخدمة%'; end;
  begin update clinic_finance.shifts set status = 'submitted' where id = fsh; exception when others then ok2 := ok2 and sqlerrm like '%معاك فلوس قبل الخدمة%'; e := 'refused'; end;
  insert into _r(step, ok, detail) values ('06 closing her reception shift / ending her finance shift → refused while she holds cash', ok2 and e = 'refused', null);

  -- 07 convert before the visit ends → waits
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (w, pat, vis, 'service', 100, 'خدمة اختبار تراجع') returning id into inv;
  execute 'set local role authenticated';
  begin x := public.clinic_reception_holds(w, 'convert', jsonb_build_object('visit_id', vis), null); exception when others then x := jsonb_build_object('err', left(sqlerrm, 200)); end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('07 convert while the visit is open → waits', (x->>'converted')::numeric = 0 and x->>'reason' = 'visit_open', x::text);

  -- 08 «إنهاء الزيارة» → the holder converts: one normal receipt on HER shift
  update clinic_reception.visits set status = 'completed', closed_at = now() where id = vis;
  c0 := clinic_finance.shift_cash(fsh); d0 := clinic_reception.visit_owed(vis);
  execute 'set local role authenticated';
  begin x := public.clinic_reception_holds(w, 'convert', jsonb_build_object('visit_id', vis), null); exception when others then x := jsonb_build_object('err', left(sqlerrm, 300)); end;
  execute 'reset role';
  insert into _r(step, ok, detail) select '08 convert after the end → one cash receipt on her shift (shift_cash + least(150, due)), rest pending',
    (x->>'converted')::numeric = least(150, d0) and clinic_finance.shift_cash(fsh) = c0 + least(150, d0)
    and exists (select 1 from clinic_reception.payments y2 where y2.id = (x->>'payment_id')::uuid and y2.method = 'cash' and y2.shift_id = rsh and y2.amount = least(150, d0))
    and clinic_reception.visit_owed(vis) = d0 - least(150, d0)
    and (select status from clinic_reception.pre_service_holds where id = h1) = 'converted'
    and coalesce((select sum(amount) from clinic_reception.pre_service_holds where split_from = h1 and status = 'pending'), 0) = 150 - least(150, d0),
    coalesce(x::text, '-') || ' · due ' || d0 || ' · shift Δ ' || (clinic_finance.shift_cash(fsh) - c0);

  -- 08b the internal callable twice (as the holder) → no second receipt
  begin
    j0 := (select count(*) from clinic_reception.payments y2 where y2.patient_id = pat);
    perform clinic_reception.pre_service_holds_convert(w, vis, rec); perform clinic_reception.pre_service_holds_convert(w, vis, rec);
    insert into _r(step, ok, detail) values ('08b pre_service_holds_convert called twice → no second receipt', (select count(*) from clinic_reception.payments y2 where y2.patient_id = pat) = j0, null);
  exception when others then insert into _r(step, ok, detail) values ('08b pre_service_holds_convert twice', false, left(sqlerrm, 200)); end;

  -- 09 handover of the rest → FM confirms → her shift may close
  begin
    execute 'set local role authenticated';
    perform public.clinic_reception_holds(w, 'handover', jsonb_build_object('ids', (select jsonb_agg(id) from clinic_reception.pre_service_holds where holder_id = rec and status = 'pending' and patient_id = pat),
      'to_admin_id', fm, 'note', 'اختبار تراجع: تسليم'), null);
    execute 'reset role';
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
    execute 'set local role authenticated';
    perform public.clinic_reception_holds(w, 'handover_accept', jsonb_build_object('ids', (select jsonb_agg(id) from clinic_reception.pre_service_holds where handover_to = fm and status = 'pending')), null);
    execute 'reset role';
    update clinic_reception.shifts set status = 'submitted' where id = rsh;
    insert into _r(step, ok, detail) values ('09 handover → the receiver confirms → her reception shift closes', not exists (select 1 from clinic_reception.pre_service_holds where holder_id = rec and status = 'pending'), null);
  exception when others then execute 'reset role'; insert into _r(step, ok, detail) values ('09 handover / close', false, left(sqlerrm, 300)); end;

  -- 10 aging (financial manager)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  execute 'set local role authenticated';
  begin x := public.clinic_reception_holds(w, 'aging', '{}'::jsonb, null); execute 'reset role';
    insert into _r(step, ok, detail) values ('10 aging (FM): totals add up', (x->>'total')::numeric = (select coalesce(sum((r0->>'amount')::numeric), 0) from jsonb_array_elements(x->'rows') r0),
      jsonb_array_length(x->'rows') || ' holds · total ' || (x->>'total'));
  exception when others then execute 'reset role'; insert into _r(step, ok, detail) values ('10 aging (FM)', false, left(sqlerrm, 200)); end;
end $t$;

-- ===== the rollback body (as in supabase/rollbacks/20261214180000_pre_service_holds.rollback.sql; this txn's holds removed first) =====
delete from clinic_reception.pre_service_hold_events;
delete from clinic_reception.pre_service_holds;
drop trigger pre_service_holds_guard on clinic_finance.shifts;
drop trigger pre_service_holds_guard on clinic_reception.shifts;
drop function public.clinic_reception_holds(uuid, text, jsonb, uuid);
drop function clinic_reception.pre_service_holds_convert(uuid, uuid, uuid);
drop function clinic_reception.hold_json(clinic_reception.pre_service_holds);
drop function clinic_reception.unpaid_exempt(uuid);
drop function clinic_reception.pre_service_shift_guard();
drop function clinic_reception.holds_of(uuid);
drop table clinic_reception.pre_service_hold_events;
drop table clinic_reception.pre_service_holds;
insert into _r(step, ok, detail) select '11 rollback body drops everything', to_regprocedure('public.clinic_reception_holds(uuid,text,jsonb,uuid)') is null
  and to_regprocedure('clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)') is null and to_regclass('clinic_reception.pre_service_holds') is null and not exists (select 1 from pg_trigger where tgname = 'pre_service_holds_guard'), null;
select step, ok, detail from _r order by n;
rollback;
