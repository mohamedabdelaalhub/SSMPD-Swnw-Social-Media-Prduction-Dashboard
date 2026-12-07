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
-- Budget (owner 2026-12-07 «الحد 5 دولار»): a daily limit of its OWN (not «اسأل المساعد»'s), $5 by default, priced at the real
-- claude-sonnet-5-5 rates ($2 in / $10 out / $0.10 cache read / $2.50 cache write per million tokens); the super admin changes it
-- (public.clinic_reception_assistant_budget); at 80% the super admins get one notification a day (kind 'assistant_budget').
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

-- ------------------------------------------------------------------ the assistant's own daily budget
create table clinic_reception.assistant_settings (
  id boolean primary key default true check (id),
  daily_cap_usd numeric(10,2) not null default 5 check (daily_cap_usd >= 0 and daily_cap_usd <= 1000),
  updated_by uuid references public.admins(id),
  updated_at timestamptz
);
insert into clinic_reception.assistant_settings (id) values (true);
create table clinic_reception.assistant_usage_daily (
  day date primary key,
  questions int not null default 0, refused int not null default 0,
  input_tokens bigint not null default 0, output_tokens bigint not null default 0,
  cache_read_tokens bigint not null default 0, cache_write_tokens bigint not null default 0,
  cost_usd numeric(14,6) not null default 0,
  alerted_80 boolean not null default false
);
alter table clinic_reception.assistant_settings enable row level security;
alter table clinic_reception.assistant_usage_daily enable row level security;
revoke all on clinic_reception.assistant_settings, clinic_reception.assistant_usage_daily from public, anon, authenticated;

-- one more notification kind, rebuilt from the live list (nothing dropped)
do $$
declare d text := (select pg_get_constraintdef(c.oid) from pg_constraint c where c.conname = 'staff_notifications_kind_check'
                     and c.conrelid = to_regclass('public.staff_notifications'));
begin
  if d is not null and position('''assistant_budget''' in d) = 0 then
    if position('''booking_today''::text' in d) = 0 then raise exception 'قيد أنواع الإشعارات اتغيّر — راجع'; end if;
    alter table public.staff_notifications drop constraint staff_notifications_kind_check;
    execute 'alter table public.staff_notifications add constraint staff_notifications_kind_check '
      || replace(d, '''booking_today''::text', '''booking_today''::text, ''assistant_budget''::text');
  end if;
end $$;

create function clinic_reception.assistant_today() returns date language sql stable as $$ select (now() at time zone 'Africa/Cairo')::date $$;

-- as the staff member, before the model is called: refused once today's spend reached the limit
create function public.clinic_reception_assistant_usage_take() returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); cap numeric; u clinic_reception.assistant_usage_daily%rowtype; t date := clinic_reception.assistant_today();
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجّل دخولك الأول'; end if;
  select daily_cap_usd into cap from clinic_reception.assistant_settings where id;
  insert into clinic_reception.assistant_usage_daily (day) values (t) on conflict (day) do nothing;
  select * into u from clinic_reception.assistant_usage_daily where day = t for update;
  if u.cost_usd >= coalesce(cap, 5) then
    update clinic_reception.assistant_usage_daily set refused = refused + 1 where day = t;
    return jsonb_build_object('ok', false, 'reason', 'cap');
  end if;
  update clinic_reception.assistant_usage_daily set questions = questions + 1 where day = t;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.clinic_reception_assistant_usage_take() from public, anon;
grant execute on function public.clinic_reception_assistant_usage_take() to authenticated;

-- the edge function (service key) after each model call: tokens → dollars at Sonnet prices; 80% → one notice a day to super admins
create function public.clinic_reception_assistant_usage_record(p_input bigint, p_output bigint, p_cache_read bigint, p_cache_write bigint) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare t date := clinic_reception.assistant_today(); cap numeric; c numeric; warn boolean;
begin
  insert into clinic_reception.assistant_usage_daily (day) values (t) on conflict (day) do nothing;
  update clinic_reception.assistant_usage_daily set
    input_tokens = input_tokens + greatest(coalesce(p_input, 0), 0), output_tokens = output_tokens + greatest(coalesce(p_output, 0), 0),
    cache_read_tokens = cache_read_tokens + greatest(coalesce(p_cache_read, 0), 0), cache_write_tokens = cache_write_tokens + greatest(coalesce(p_cache_write, 0), 0),
    cost_usd = cost_usd + (greatest(coalesce(p_input, 0), 0) * 2.00 + greatest(coalesce(p_output, 0), 0) * 10.00
                         + greatest(coalesce(p_cache_read, 0), 0) * 0.10 + greatest(coalesce(p_cache_write, 0), 0) * 2.50) / 1000000.0
  where day = t returning cost_usd into c;
  select daily_cap_usd into cap from clinic_reception.assistant_settings where id;
  update clinic_reception.assistant_usage_daily set alerted_80 = true where day = t and not alerted_80 and c >= 0.8 * coalesce(cap, 5) returning true into warn;
  if coalesce(warn, false) and to_regclass('public.staff_notifications') is not null then
    insert into public.staff_notifications (recipient_admin_id, kind, title)
    select a.id, 'assistant_budget', left(format('«✦ مساعد الاستقبال» صرف %s$ من حد النهارده (%s$) — 80%%', round(c, 2), cap), 200)
      from public.admins a
     where a.active and (a.role = 'super_admin' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'super_admin'));
  end if;
end $$;
revoke all on function public.clinic_reception_assistant_usage_record(bigint, bigint, bigint, bigint) from public, anon, authenticated;
grant execute on function public.clinic_reception_assistant_usage_record(bigint, bigint, bigint, bigint) to service_role;

-- today's spend for anyone who may use the assistant; the super admin changes the limit (p_cap)
create function public.clinic_reception_assistant_budget(p_cap numeric default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); su boolean := coalesce(public.has_role('super_admin'), false); s clinic_reception.assistant_settings%rowtype;
  u clinic_reception.assistant_usage_daily%rowtype;
begin
  if me is null then raise exception 'سجّل دخولك الأول'; end if;
  if p_cap is not null then
    if not su then raise exception 'تعديل الحد للسوبر أدمن بس'; end if;
    if p_cap < 0 or p_cap > 1000 then raise exception 'الحد لازم يكون بين 0 و1000 دولار'; end if;
    update clinic_reception.assistant_settings set daily_cap_usd = round(p_cap, 2), updated_by = me, updated_at = now() where id;
    update clinic_reception.assistant_usage_daily set alerted_80 = alerted_80 and cost_usd >= 0.8 * round(p_cap, 2) where day = clinic_reception.assistant_today();
  end if;
  select * into s from clinic_reception.assistant_settings where id;
  select * into u from clinic_reception.assistant_usage_daily where day = clinic_reception.assistant_today();
  return jsonb_build_object('cap_usd', s.daily_cap_usd, 'spent_usd', round(coalesce(u.cost_usd, 0), 4), 'questions', coalesce(u.questions, 0),
    'refused', coalesce(u.refused, 0), 'can_edit', su, 'updated_at', s.updated_at);
end $$;
revoke all on function public.clinic_reception_assistant_budget(numeric) from public, anon;
grant execute on function public.clinic_reception_assistant_budget(numeric) to authenticated;

-- every minute: release holds nobody confirmed (the RPC also sweeps on each call)
do $$ begin
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    perform cron.schedule('reception-assistant-sweep-1m', '* * * * *', 'select clinic_reception.assistant_sweep()');
  end if;
end $$;
