-- Live dry-run of 20261207700000_reception_assistant_pending.sql («✦ مساعد الاستقبال» pending step). ONE transaction ending in ROLLBACK,
-- run as postgres. Nothing is kept. Output: ONE table (step, expected, actual, ok) — no patient names. Each RPC runs AS THE ROLE using it
-- (plain accounts: no extra role among super_admin / general_manager / financial_manager / head_nursing / accountant / owner):
--   B0 plain reception «سجّل» with no «مصدر الحجز» → refused (source_required)
--   B1 plain reception «سجّل» a booking (tomorrow or later, a free slot of a real doctor) → a real appointment, assistant_pending,
--      its patient / doctor messages held (outbox draft)
--   B2 the same slot from the normal booking → refused (held)
--   B3 «أكّد» by the same reception account → confirmed, ✦ tag (assistant_confirmed_by), messages released
--   B4 another hold, 15 minutes pass (expires_at moved back) → the sweep cancels it, slot free
--   C1 a plain accountant «سجّل» a collection on a real open invoice → no payment row, amount = the invoice due
--   C2 the accountant «أكّد» (method bank, a dry-run reference) → a payment with the ✦ tag, due 0 — or the server's reason
--   C3 the plain reception account: preparing a collection follows its real 'collect' grant (K1) — refused without it, held with it
--   K1 / K2 «can»: what each account may ask the assistant for (the screen shows only that)
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
-- «✦ مساعد الاستقبال» — the pending step (owner 2026-12-07, mockup docs/ui-references/mockups/reception-assistant.html, PR #1250:
-- «موافق على شكل المساعد»). Claude prepares a booking or a collection from what the staff member said; nothing is final until the
-- SAME staff member presses «أكّد».
--   booking   «سجّل» → a REAL appointment, made through public.clinic_reception_command('book') AS THE STAFF MEMBER (their exact
--             permissions, every guard: doctor hours, overlaps, gaps, closures, shift, same-patient), marked assistant_pending.
--             The slot is therefore held by every existing check. The patient / doctor messages it queued are put on hold (outbox
--             'approved' → 'draft') until «أكّد». Not confirmed within 15 minutes → cancelled by itself through the same command
--             chain (system account), reason «اتلغى — ماتأكدش من مساعد الاستقبال خلال 15 دقيقة».
--   collection «سجّل» → stored only (no money moves). The amount comes from the open invoice (clinic_reception.due), never from the
--             conversation; more than the due is refused. «أكّد» runs public.clinic_reception_command('collect') AS THE STAFF MEMBER
--             (capability 'collect', shift guard, references, proofs, posting) after checking the invoice did not change.
--   tag       appointments.assistant_action_id / assistant_confirmed_by and payments.assistant_action_id + the
--             clinic_reception.assistant_actions row (who asked, who confirmed / cancelled, when) and clinic_reception.audit rows
--             (assistant_hold / assistant_confirm / assistant_cancel / assistant_expire) → «✦ أجراه Claude بالنيابة عن X — أكّده X».
-- The model never writes to the database: the edge function (next PR) calls public.clinic_reception_assistant with the staff
-- member's own token, after the server matched patient / service / price / time.
-- «مصدر الحجز» is enforced here: the screen-call check of public.clinic_reception_command (20261206660000) is skipped when another
-- database function is the caller, so the same rules (source, referrer, doctor of «مريض الدكتور نفسه») are checked before 'book'.
-- Rollback: supabase/rollbacks/20261207700000_reception_assistant_pending.rollback.sql
do $$ begin
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null or to_regprocedure('clinic_reception.due(uuid)') is null
     or to_regprocedure('clinic_reception.access(uuid,text)') is null then
    raise exception 'طبّق الاستقبال والحسابات الأول'; end if;
  if to_regclass('clinic_reception.assistant_actions') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.assistant_actions (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  kind text not null check (kind in ('book', 'collect')),
  state text not null default 'pending' check (state in ('pending', 'confirmed', 'cancelled', 'expired')),
  requested_by uuid not null references public.admins(id),
  decided_by uuid references public.admins(id),
  appointment_id uuid references clinic_reception.appointments(id),
  invoice_id uuid references clinic_reception.invoices(id),
  payment_id uuid references clinic_reception.payments(id),
  payload jsonb not null default '{}' check (octet_length(payload::text) <= 20000),
  summary jsonb not null default '{}' check (octet_length(summary::text) <= 20000),
  held_outbox uuid[] not null default '{}',
  conversation_id text check (conversation_id is null or length(conversation_id) <= 120),
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  check ((kind = 'book' and appointment_id is not null) or (kind = 'collect' and invoice_id is not null))
);
create index assistant_actions_pending_idx on clinic_reception.assistant_actions (expires_at) where state = 'pending';
create index assistant_actions_ws_idx on clinic_reception.assistant_actions (workspace_id, created_at desc);
create unique index assistant_actions_appt_idx on clinic_reception.assistant_actions (appointment_id) where appointment_id is not null;
alter table clinic_reception.assistant_actions enable row level security;
revoke all on clinic_reception.assistant_actions from public, anon, authenticated;

alter table clinic_reception.appointments
  add column assistant_action_id uuid references clinic_reception.assistant_actions(id),
  add column assistant_pending boolean not null default false,
  add column assistant_confirmed_by uuid references public.admins(id);
alter table clinic_reception.payments add column assistant_action_id uuid references clinic_reception.assistant_actions(id);

-- one reception command as the auto-booking system account (same pattern as auto_book_run / bsms_command); when that account is not
-- set up, as the staff member who asked (p_fallback_admin), so an expired hold is always released
create function clinic_reception.assistant_system_command(p_ws uuid, p_action text, p_payload jsonb, p_fallback_admin uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare sys uuid; oc text := current_setting('request.jwt.claims', true); os text := current_setting('request.jwt.claim.sub', true); r jsonb;
begin
  if to_regclass('clinic_reception.auto_book_settings') is not null then
    execute 'select a.user_id from clinic_reception.auto_book_settings s join public.admins a on a.id = s.system_admin_id and a.active where s.id limit 1' into sys;
  end if;
  if sys is null and p_fallback_admin is not null then select user_id into sys from public.admins where id = p_fallback_admin and user_id is not null; end if;
  if sys is null then raise exception 'حساب الحجز التلقائي مش متظبط'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sys, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sys::text, true);
  begin
    r := public.clinic_reception_command(p_ws, p_action, p_payload, gen_random_uuid());
  exception when others then
    perform set_config('request.jwt.claims', coalesce(oc, ''), true); perform set_config('request.jwt.claim.sub', coalesce(os, ''), true);
    raise;
  end;
  perform set_config('request.jwt.claims', coalesce(oc, ''), true); perform set_config('request.jwt.claim.sub', coalesce(os, ''), true);
  return r;
end $$;
revoke all on function clinic_reception.assistant_system_command(uuid, text, jsonb, uuid) from public, anon, authenticated;

-- 15 minutes passed without «أكّد»: a held booking is cancelled (slot back), a prepared collection just expires. Never fails.
create function clinic_reception.assistant_sweep() returns int
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r record; n int := 0; st text; sys_admin uuid;
begin
  for r in select * from clinic_reception.assistant_actions where state = 'pending' and expires_at < now() order by expires_at limit 200 for update skip locked loop
    begin
      if r.kind = 'book' then
        select status into st from clinic_reception.appointments where id = r.appointment_id;
        if st = 'booked' then
          perform clinic_reception.assistant_system_command(r.workspace_id, 'cancel',
            jsonb_build_object('id', r.appointment_id, 'reason', 'اتلغى — ماتأكدش من مساعد الاستقبال خلال 15 دقيقة'), r.requested_by);
        end if;
        update clinic_reception.appointments set assistant_pending = false where id = r.appointment_id;
      end if;
      update clinic_reception.assistant_actions set state = 'expired', decided_at = now() where id = r.id;
      sys_admin := null;
      if to_regclass('clinic_reception.auto_book_settings') is not null then
        execute 'select system_admin_id from clinic_reception.auto_book_settings where id limit 1' into sys_admin;
      end if;
      insert into clinic_reception.audit (workspace_id, actor_id, action, entity_id, detail)
        values (r.workspace_id, coalesce(sys_admin, r.requested_by), 'assistant_expire', coalesce(r.appointment_id, r.invoice_id),
                jsonb_build_object('action_id', r.id, 'kind', r.kind, 'requested_by', r.requested_by));
      n := n + 1;
    exception when others then
      raise warning 'assistant sweep skipped %: %', r.id, sqlerrm;
    end;
  end loop;
  return n;
end $$;
revoke all on function clinic_reception.assistant_sweep() from public, anon, authenticated;

-- the same «مصدر الحجز» rules the booking screen and the server check apply to a screen booking (20261202210000 / 20261202220000)
create function clinic_reception.assistant_source_check(p jsonb) returns void
language plpgsql immutable set search_path = pg_catalog, public as $$
declare src text := nullif(btrim(coalesce(p->>'source', '')), ''); k text := coalesce(p->>'referrer_kind', '');
begin
  if src is null or src = 'unknown' then
    raise exception 'اختار مصدر الحجز — المريض جه منين؟' using hint = 'source_required'; end if;
  if src = 'doctor_referral' then
    if k = 'internal' and nullif(p->>'referrer_provider_id', '') is null then
      raise exception 'اختار الدكتور المحوِّل من القايمة' using hint = 'referrer_required'; end if;
    if k = 'external' and length(btrim(coalesce(p->>'referrer_name', ''))) < 3 then
      raise exception 'اكتب اسم الدكتور المحوِّل (٣ حروف على الأقل)' using hint = 'referrer_required'; end if;
    if k not in ('internal', 'external') then
      raise exception 'اختار الدكتور المحوِّل — من المركز أو من بره' using hint = 'referrer_required'; end if;
  end if;
  if src = 'own_patient' and nullif(p->>'patient_owner_provider_id', '') is null then
    raise exception 'اختار الدكتور صاحب المريض' using hint = 'referrer_required'; end if;
end $$;
revoke all on function clinic_reception.assistant_source_check(jsonb) from public, anon, authenticated;

-- true when access(ws, action) lets this member through (it raises otherwise)
create function clinic_reception.assistant_can(p_ws uuid, p_what text) returns boolean
language plpgsql security definer set search_path = pg_catalog, public as $$
begin perform clinic_reception.access(p_ws, p_what); return true; exception when others then return false; end $$;
revoke all on function clinic_reception.assistant_can(uuid, text) from public, anon, authenticated;

create function public.clinic_reception_assistant(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); a clinic_reception.assistant_actions%rowtype; bp jsonb; r jsonb; appt uuid; held uuid[];
  inv clinic_reception.invoices%rowtype; due numeric; amt numeric; aid uuid; boss boolean; st text; cp jsonb;
begin
  begin perform clinic_reception.assistant_sweep(); exception when others then null; end;
  if me is null then raise exception 'سجّل دخولك الأول'; end if;
  if p_workspace is null or jsonb_typeof(coalesce(p_payload, '{}')) <> 'object' or octet_length(coalesce(p_payload, '{}')::text) > 40000 then
    raise exception 'طلب غير صالح'; end if;
  boss := coalesce(public.has_role('super_admin'), false) or coalesce(public.has_role('general_manager'), false);

  if p_action = 'hold_book' then
    perform clinic_reception.access(p_workspace, 'book');
    bp := coalesce(p_payload->'booking', '{}');
    if jsonb_typeof(bp) <> 'object' or nullif(bp->>'patient_id', '') is null or nullif(bp->>'provider_id', '') is null
       or nullif(bp->>'service_id', '') is null or nullif(bp->>'starts_at', '') is null then
      raise exception 'بيانات الحجز ناقصة (المريض، الدكتور، الخدمة، الميعاد)'; end if;
    perform clinic_reception.assistant_source_check(bp);
    r := public.clinic_reception_command(p_workspace, 'book', bp - 'walk_in', coalesce(nullif(p_payload->>'token', '')::uuid, gen_random_uuid()));
    appt := nullif(r->>'id', '')::uuid;
    if appt is null then raise exception 'الحجز ماتسجّلش'; end if;
    select * into a from clinic_reception.assistant_actions where appointment_id = appt;
    if found then  -- the same request sent twice (same token): the first hold is the answer
      return jsonb_build_object('id', a.id, 'kind', a.kind, 'state', a.state, 'appointment_id', a.appointment_id, 'expires_at', a.expires_at);
    end if;
    select coalesce(array_agg(o.id), '{}') into held from clinic_reception.outbox o where o.appointment_id = appt and o.status = 'approved';
    update clinic_reception.outbox set status = 'draft' where id = any(held);
    insert into clinic_reception.assistant_actions (workspace_id, kind, requested_by, appointment_id, payload, summary, held_outbox, conversation_id, expires_at)
      values (p_workspace, 'book', me, appt, bp, coalesce(p_payload->'summary', '{}'), held, left(nullif(p_payload->>'conversation_id', ''), 120), now() + interval '15 minutes')
      returning * into a;
    update clinic_reception.appointments set assistant_action_id = a.id, assistant_pending = true where id = appt;
    insert into clinic_reception.audit (workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'assistant_hold', appt, jsonb_build_object('action_id', a.id, 'kind', 'book', 'by', 'claude'));
    return jsonb_build_object('id', a.id, 'kind', 'book', 'state', 'pending', 'appointment_id', appt, 'expires_at', a.expires_at);

  elsif p_action = 'hold_collect' then
    perform clinic_reception.access(p_workspace, 'collect');
    select * into inv from clinic_reception.invoices where id = nullif(p_payload->>'invoice_id', '')::uuid and workspace_id = p_workspace;
    if not found then raise exception 'الفاتورة مش موجودة'; end if;
    due := coalesce(clinic_reception.due(inv.id), 0);
    if due <= 0 then raise exception 'الفاتورة دي مدفوعة بالكامل' using hint = 'invoice_paid'; end if;
    amt := coalesce(nullif(p_payload->>'amount', '')::numeric, due);
    if amt <= 0 then raise exception 'المبلغ لازم يكون أكبر من صفر'; end if;
    if amt > due then raise exception 'الفاتورة عليها % ج.م بس', trim(to_char(due, 'FM999999990.00')) using hint = 'amount_over_due'; end if;
    if coalesce(p_payload->>'method', '') not in ('cash', 'pos', 'bank', 'instapay', 'wallet') then raise exception 'اختار طريقة الدفع'; end if;
    cp := jsonb_strip_nulls(jsonb_build_object('patient_id', inv.patient_id, 'invoice_id', inv.id, 'amount', amt::text,
      'method', p_payload->>'method', 'reference', nullif(btrim(coalesce(p_payload->>'reference', '')), ''),
      'shift_id', nullif(p_payload->>'shift_id', ''), 'note', nullif(btrim(coalesce(p_payload->>'note', '')), '')));
    insert into clinic_reception.assistant_actions (workspace_id, kind, requested_by, invoice_id, payload, summary, conversation_id, expires_at)
      values (p_workspace, 'collect', me, inv.id, cp, coalesce(p_payload->'summary', '{}') || jsonb_build_object('due', due),
              left(nullif(p_payload->>'conversation_id', ''), 120), now() + interval '15 minutes')
      returning * into a;
    insert into clinic_reception.audit (workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'assistant_hold', inv.id, jsonb_build_object('action_id', a.id, 'kind', 'collect', 'by', 'claude'));
    return jsonb_build_object('id', a.id, 'kind', 'collect', 'state', 'pending', 'invoice_id', inv.id, 'due', due, 'amount', amt, 'expires_at', a.expires_at);

  elsif p_action in ('confirm', 'cancel') then
    aid := nullif(p_payload->>'id', '')::uuid;
    select * into a from clinic_reception.assistant_actions where id = aid and workspace_id = p_workspace for update;
    if not found then raise exception 'العملية مش موجودة'; end if;
    -- answered, not raised: a raise would also undo the sweep that just released an expired hold
    if a.state <> 'pending' or a.expires_at < now() then
      return jsonb_build_object('id', a.id, 'kind', a.kind, 'state', case when a.state = 'pending' then 'expired' else a.state end,
        'appointment_id', a.appointment_id, 'payment_id', a.payment_id,
        'message', case when a.state in ('expired', 'pending') then 'المهلة خلصت (15 دقيقة) — اطلبها تاني' else 'العملية دي خلصت قبل كده' end);
    end if;

    if p_action = 'confirm' then
      if a.requested_by <> me then raise exception 'التأكيد للي طلب العملية بس'; end if;
      if a.kind = 'book' then
        perform clinic_reception.access(p_workspace, 'book');
        select status into st from clinic_reception.appointments where id = a.appointment_id;
        if st is distinct from 'booked' then raise exception 'الحجز ده مبقاش متاح للتأكيد'; end if;
        update clinic_reception.appointments set assistant_pending = false, assistant_confirmed_by = me where id = a.appointment_id;
        update clinic_reception.outbox set status = 'approved' where id = any(a.held_outbox) and status = 'draft';
      else
        perform clinic_reception.access(p_workspace, 'collect');
        -- the receipt / transfer reference and the shift are given on the pending card, right before «أكّد التحصيل»
        if length(btrim(coalesce(p_payload->>'reference', ''))) >= 2 then a.payload := a.payload || jsonb_build_object('reference', btrim(p_payload->>'reference')); end if;
        if nullif(p_payload->>'shift_id', '') is not null then a.payload := a.payload || jsonb_build_object('shift_id', p_payload->>'shift_id'); end if;
        if length(btrim(coalesce(a.payload->>'reference', ''))) < 2 then raise exception 'اكتب رقم المرجع / الإيصال قبل التأكيد' using hint = 'reference_required'; end if;
        due := coalesce(clinic_reception.due(a.invoice_id), 0);
        if due < (a.payload->>'amount')::numeric or due is distinct from (a.summary->>'due')::numeric then
          raise exception 'الفاتورة اتغيّرت من وقت ما اتجهّز التحصيل — اطلبه تاني' using hint = 'invoice_changed'; end if;
        r := public.clinic_reception_command(p_workspace, 'collect', a.payload, a.id);
        update clinic_reception.payments set assistant_action_id = a.id where id = nullif(r->>'id', '')::uuid;
        a.payment_id := nullif(r->>'id', '')::uuid;
      end if;
      update clinic_reception.assistant_actions set state = 'confirmed', decided_by = me, decided_at = now(), payment_id = a.payment_id, payload = a.payload where id = a.id;
    else
      if a.requested_by <> me and not boss then raise exception 'الإلغاء للي طلب العملية أو المدير العام'; end if;
      if a.kind = 'book' then
        select status into st from clinic_reception.appointments where id = a.appointment_id;
        if st = 'booked' then
          perform public.clinic_reception_command(p_workspace, 'cancel',
            jsonb_build_object('id', a.appointment_id, 'reason', 'إلغاء من مساعد الاستقبال قبل التأكيد'), gen_random_uuid());
        end if;
        update clinic_reception.appointments set assistant_pending = false where id = a.appointment_id;
      end if;
      update clinic_reception.assistant_actions set state = 'cancelled', decided_by = me, decided_at = now() where id = a.id;
    end if;
    insert into clinic_reception.audit (workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'assistant_' || p_action, coalesce(a.appointment_id, a.invoice_id),
              jsonb_build_object('action_id', a.id, 'kind', a.kind, 'requested_by', a.requested_by, 'payment_id', a.payment_id));
    return jsonb_build_object('id', a.id, 'kind', a.kind, 'state', case when p_action = 'confirm' then 'confirmed' else 'cancelled' end,
      'appointment_id', a.appointment_id, 'payment_id', a.payment_id);

  elsif p_action = 'can' then  -- what this member may ask the assistant for (the screen shows only these)
    return jsonb_build_object('book', clinic_reception.assistant_can(p_workspace, 'book'), 'collect', clinic_reception.assistant_can(p_workspace, 'collect'));

  elsif p_action = 'list' then
    perform clinic_reception.access(p_workspace, 'view');
    return jsonb_build_object('actions', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'kind', x.kind, 'state', x.state,
        'appointment_id', x.appointment_id, 'invoice_id', x.invoice_id, 'payment_id', x.payment_id, 'summary', x.summary,
        'requested_by', x.requested_by, 'requested_by_name', ra.name, 'decided_by', x.decided_by, 'decided_by_name', da.name,
        'expires_at', x.expires_at, 'created_at', x.created_at, 'decided_at', x.decided_at) order by x.created_at desc)
      from (select * from clinic_reception.assistant_actions y where y.workspace_id = p_workspace
              and (y.requested_by = me or boss) and (y.state = 'pending' or y.created_at > now() - interval '1 day')
            order by y.created_at desc limit 100) x
      left join public.admins ra on ra.id = x.requested_by left join public.admins da on da.id = x.decided_by), '[]'::jsonb));
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_assistant(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_assistant(uuid, text, jsonb) to authenticated;

-- every minute: release holds nobody confirmed (the RPC also sweeps on each call)
do $$ begin
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    perform cron.schedule('reception-assistant-sweep-1m', '* * * * *', 'select clinic_reception.assistant_sweep()');
  end if;
end $$;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
do $t$
declare ws uuid; rec_admin uuid; rec_uid uuid; acc_admin uuid; acc_uid uuid; pr record; sv record; pat uuid; t timestamptz; t2 timestamptz;
  r jsonb; h jsonb; ap record; n int; inv uuid; due0 numeric; err text;
  as_user constant text := 'select set_config(''request.jwt.claims'', jsonb_build_object(''sub'', $1, ''role'', ''authenticated'')::text, true), set_config(''request.jwt.claim.sub'', $1::text, true)';
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  select xr_a.id, xr_a.user_id into acc_admin, acc_uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'accountant' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  -- a real doctor with hours tomorrow or later, a service of his department, a free slot (helper reads as postgres)
  for pr in select v.provider_id, v.starts_at, v.ends_at, p.department from clinic_reception.availability v
              join clinic_reception.providers p on p.id = v.provider_id and p.active
             where v.workspace_id = ws and v.starts_at > now() + interval '1 day' order by v.starts_at limit 60 loop
    select s.id, s.minutes into sv from clinic_reception.services s
     where s.workspace_id = ws and s.active and s.department = pr.department and coalesce(s.minutes, 0) > 0 order by s.minutes, s.id limit 1;
    continue when sv.id is null;
    select g into t from generate_series(pr.starts_at, pr.ends_at - make_interval(mins => sv.minutes) - interval '30 minutes', interval '15 minutes') g
     where not exists (select 1 from clinic_reception.appointments a where a.provider_id = pr.provider_id and a.status not in ('cancelled','no_show')
                         and a.starts_at < g + make_interval(mins => sv.minutes) + interval '30 minutes' and a.ends_at > g - interval '30 minutes')
     order by g limit 1;
    exit when t is not null;
  end loop;
  select id into pat from clinic_reception.patients where workspace_id = ws order by created_at desc limit 1;
  insert into dry values ('S0 setup', 'live workspace, plain reception + accountant, free slot', concat_ws(' / ', ws is not null, rec_uid is not null, acc_uid is not null, t is not null, pat is not null),
                          ws is not null and rec_uid is not null and t is not null and pat is not null);
  if t is null or rec_uid is null then return; end if;

  -- B0 / B1 as the reception account
  execute as_user using rec_uid;
  r := public.clinic_reception_assistant(ws, 'can', '{}');
  insert into dry values ('K1 can (reception)', 'book true (collect = its real grant)', r::text, (r->>'book')::boolean);
  begin
    perform public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('booking', jsonb_build_object('patient_id', pat, 'provider_id', pr.provider_id, 'service_id', sv.id, 'starts_at', t)));
    insert into dry values ('B0 no source', 'refused source_required', 'accepted', false);
  exception when others then
    insert into dry values ('B0 no source', 'refused source_required', sqlerrm, sqlerrm like '%مصدر الحجز%');
  end;
  begin
    h := public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('booking', jsonb_build_object('patient_id', pat, 'provider_id', pr.provider_id,
           'service_id', sv.id, 'starts_at', t, 'source', 'phone', 'same_day_ok', true), 'summary', jsonb_build_object('dry_run', true)));
    select * into ap from clinic_reception.appointments where id = (h->>'appointment_id')::uuid;
    select count(*) into n from clinic_reception.outbox where appointment_id = ap.id and status = 'approved';
    insert into dry values ('B1 hold booking', 'booked + pending + no approved message', concat_ws(' / ', ap.status, ap.assistant_pending, n), ap.status = 'booked' and ap.assistant_pending and n = 0);
  exception when others then
    insert into dry values ('B1 hold booking', 'booked + pending', sqlerrm, false); return;
  end;
  begin
    perform public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', pr.provider_id, 'service_id', sv.id,
      'starts_at', t, 'source', 'phone', 'same_day_ok', true), gen_random_uuid());
    insert into dry values ('B2 same slot', 'refused (held)', 'accepted', false);
  exception when others then
    insert into dry values ('B2 same slot', 'refused (held)', sqlerrm, true);
  end;
  r := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', h->>'id'));
  select * into ap from clinic_reception.appointments where id = (h->>'appointment_id')::uuid;
  select count(*) into n from clinic_reception.outbox where appointment_id = ap.id and status = 'draft' and id = any(
    coalesce((select held_outbox from clinic_reception.assistant_actions where id = (h->>'id')::uuid), '{}'::uuid[]));
  insert into dry values ('B3 confirm', 'confirmed + tag + messages released', concat_ws(' / ', r->>'state', ap.assistant_pending, ap.assistant_confirmed_by = rec_admin, n),
                          r->>'state' = 'confirmed' and not ap.assistant_pending and ap.assistant_confirmed_by = rec_admin and n = 0);
  -- B4 expiry
  t2 := t + make_interval(mins => sv.minutes) + interval '30 minutes';
  begin
    h := public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('booking', jsonb_build_object('patient_id', pat, 'provider_id', pr.provider_id,
           'service_id', sv.id, 'starts_at', t2, 'source', 'phone', 'same_day_ok', true)));
    update clinic_reception.assistant_actions set expires_at = now() - interval '1 second' where id = (h->>'id')::uuid;
    perform clinic_reception.assistant_sweep();
    select * into ap from clinic_reception.appointments where id = (h->>'appointment_id')::uuid;
    insert into dry values ('B4 15 minutes pass', 'cancelled by itself, slot free', concat_ws(' / ', ap.status, ap.assistant_pending,
      (select state from clinic_reception.assistant_actions where id = (h->>'id')::uuid)), ap.status = 'cancelled' and not ap.assistant_pending);
  exception when others then
    insert into dry values ('B4 15 minutes pass', 'cancelled by itself', sqlerrm, false);
  end;
  -- C3 reception cannot prepare a collection
  select i.id, clinic_reception.due(i.id) into inv, due0 from clinic_reception.invoices i
   where i.workspace_id = ws and clinic_reception.due(i.id) > 0 order by i.created_at desc limit 1;
  if inv is not null then
    execute as_user using rec_uid;
    r := public.clinic_reception_assistant(ws, 'can', '{}');
    begin
      perform public.clinic_reception_assistant(ws, 'hold_collect', jsonb_build_object('invoice_id', inv, 'method', 'bank'));
      insert into dry values ('C3 reception collect', 'same as can.collect', 'held (can.collect=' || (r->>'collect') || ')', (r->>'collect')::boolean);
    exception when others then
      insert into dry values ('C3 reception collect', 'same as can.collect', sqlerrm || ' (can.collect=' || (r->>'collect') || ')', not (r->>'collect')::boolean);
    end;
  end if;
  -- C1 / C2 as the accountant
  if inv is null or acc_uid is null then
    insert into dry values ('C1 collect', 'an open invoice + a plain accountant', 'none found — skipped', null); return;
  end if;
  execute as_user using acc_uid;
  r := public.clinic_reception_assistant(ws, 'can', '{}');
  insert into dry values ('K2 can (accountant)', 'collect true', r::text, (r->>'collect')::boolean);
  select count(*) into n from clinic_reception.payments where workspace_id = ws;
  begin
    h := public.clinic_reception_assistant(ws, 'hold_collect', jsonb_build_object('invoice_id', inv, 'method', 'bank', 'reference', 'ASST-DRY-' || substr(md5(random()::text), 1, 8)));
    insert into dry values ('C1 prepare collection', 'no payment, amount = due', concat_ws(' / ', h->>'amount', due0, (select count(*) from clinic_reception.payments where workspace_id = ws) = n),
                            (h->>'amount')::numeric = due0 and (select count(*) from clinic_reception.payments where workspace_id = ws) = n);
    begin
      r := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', h->>'id'));
      insert into dry values ('C2 confirm collection', 'payment with ✦ tag, due 0', concat_ws(' / ', r->>'state', clinic_reception.due(inv),
        (select assistant_action_id from clinic_reception.payments where id = (r->>'payment_id')::uuid) = (h->>'id')::uuid),
        r->>'state' = 'confirmed' and clinic_reception.due(inv) = 0);
    exception when others then
      insert into dry values ('C2 confirm collection', 'payment with ✦ tag (or the server reason)', sqlerrm, null);
    end;
  exception when others then
    insert into dry values ('C1 prepare collection', 'no payment, amount = due', sqlerrm, false);
  end;
end $t$;
select * from dry;
rollback;
