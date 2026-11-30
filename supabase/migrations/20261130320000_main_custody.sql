-- «استلام عهدة الخزينة الرئيسية» (owner 2026-11-30, approved mockup docs/ui-references/mockups/main-custody-handover.html:
-- «موافق، انا والمدير العام والسوبر أدمن، والحدود أنا اللي أحددها»).
-- Problem: the main treasury stays open in the financial manager's name (a count closes and reopens it for him), only the person whose
-- main shift is open can approve a reception handover (transfer_review needs the receiver's own open main shift), and only ONE main
-- shift may be open per register. So while he is away nobody can receive.
-- Now: a main custodian (clinic_finance.main_custodian(): super admin / general manager / financial manager with the review permission)
-- who is NOT the current holder can take custody: he counts the cash by denomination; in ONE transaction the holder's open main shift is
-- closed with that count (same checks and same result as a normal close: status «submitted» for review, a cash case on a difference,
-- nothing deducted from anyone) and a new main shift opens in the taker's name (the existing clinic_finance_open_shift). The financial
-- manager takes it back the same way when he returns. Every take is logged (clinic_finance.main_custody_log, never deleted) and the
-- previous holder sees a banner until he dismisses it. Still ONE main treasury; collection shifts, handovers, reviews unchanged.
-- New: table clinic_finance.main_custody_log; public.clinic_finance_main_custody(p_action, p, p_token): 'status' / 'take' / 'seen'.
-- Nothing existing is changed or removed.
-- Rollback: supabase/rollbacks/20261130320000_main_custody.rollback.sql
begin;
-- fail fast instead of waiting / deadlocking behind live reception traffic (hub 2026-11-30)
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_finance_main_custody(text,jsonb,uuid)') is not null or to_regclass('clinic_finance.main_custody_log') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.main_custodian()') is null or to_regprocedure('public.clinic_finance_open_shift(uuid,uuid)') is null
     or to_regprocedure('public.clinic_finance_main_count_status()') is null then
    raise exception 'طبّق ملفات الخزينة الرئيسية وجردها (20261019001000، 20261122200000) الأول'; end if;
end $$;

-- no foreign keys on purpose: a FK to registers / shifts / admins takes a SHARE ROW EXCLUSIVE lock on those hot tables while reception
-- works (the first live dry-run hit a deadlock). The rows are written only by clinic_finance_main_custody, inside the same transaction that
-- closes / opens the shifts, so the ids are always real.
create table clinic_finance.main_custody_log(
  id uuid primary key default gen_random_uuid(),
  register_id uuid not null,
  from_admin uuid not null,
  to_admin uuid not null,
  closed_shift uuid not null,
  new_shift uuid not null,
  counted numeric(14,2) not null,
  expected numeric(14,2) not null,
  reason text not null check (reason in ('vacation','absent','return','other')),
  note text not null default '' check (length(note) <= 1000),
  created_at timestamptz not null default now(),
  seen_at timestamptz,
  check (from_admin <> to_admin));
create index main_custody_log_from on clinic_finance.main_custody_log(from_admin, seen_at);
alter table clinic_finance.main_custody_log enable row level security;
revoke all on clinic_finance.main_custody_log from public, anon, authenticated;

create function public.clinic_finance_main_custody(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_finance.require_access('view'); custodian boolean := clinic_finance.main_custodian();
  r clinic_finance.registers%rowtype; s clinic_finance.shifts%rowtype; op clinic_finance.journal_operations%rowtype;
  c record; total numeric := 0; v_expected numeric; nid uuid; pl jsonb; res jsonb; v_reason text; v_note text; lid uuid;
begin
  p := coalesce(p, '{}'::jsonb);
  select * into r from clinic_finance.registers where treasury_kind = 'main' order by created_at limit 1;

  if p_action = 'status' then
    if r.id is null then return jsonb_build_object('configured', false); end if;
    select * into s from clinic_finance.shifts where register_id = r.id and status = 'open' order by opened_at desc limit 1;
    return jsonb_build_object('configured', true, 'register_id', r.id, 'is_custodian', custodian,
      'holder', case when s.id is null then null else jsonb_build_object('id', s.cashier_id, 'mine', s.cashier_id = me, 'since', s.opened_at,
        'name', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = s.cashier_id),
        'last_activity', greatest(s.opened_at, (select max(t.reviewed_at) from clinic_finance.treasury_transfers t where t.to_shift = s.id))) end,
      'can_take', custodian and s.id is not null and s.cashier_id <> me,
      -- the taker counts against the book; blind count is postponed in the trial (owner 2026-11-26), and only a custodian gets it
      'expected', case when custodian and s.id is not null and s.cashier_id <> me then clinic_finance.shift_cash(s.id) end,
      'pending', case when custodian then coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'amount', t.amount, 'at', t.created_at,
            'from', (select coalesce(nullif(trim(a.name), ''), 'موظف') from public.admins a join clinic_finance.shifts fs on fs.cashier_id = a.id where fs.id = t.from_shift),
            'register', (select rg.name from clinic_finance.shifts fs join clinic_finance.registers rg on rg.id = fs.register_id where fs.id = t.from_shift),
            'end_of_shift', exists (select 1 from clinic_finance.shifts fs where fs.id = t.from_shift and fs.ended_at is not null),
            'mine', t.created_by = me) order by t.created_at)
          from clinic_finance.treasury_transfers t where t.to_register = r.id and t.status = 'pending'), '[]'::jsonb) else '[]'::jsonb end,
      'taken_from_me', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'at', l.created_at, 'counted', l.counted, 'difference', l.counted - l.expected,
            'reason', l.reason, 'by', (select coalesce(nullif(trim(a.name), ''), 'الإدارة') from public.admins a where a.id = l.to_admin)) order by l.created_at)
          from clinic_finance.main_custody_log l where l.from_admin = me and l.seen_at is null), '[]'::jsonb),
      'log', case when custodian or clinic_finance.allowed('review') then coalesce((select jsonb_agg(x.j order by x.at desc) from (
            select l.created_at at, jsonb_build_object('at', l.created_at, 'counted', l.counted, 'difference', l.counted - l.expected, 'reason', l.reason, 'note', l.note,
              'from', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = l.from_admin),
              'to', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = l.to_admin)) j
              from clinic_finance.main_custody_log l order by l.created_at desc limit 30) x), '[]'::jsonb) else '[]'::jsonb end,
      -- for «⚡ إجراءات سريعة»: a collection register assigned to me with no open shift → «لسه ما فتحتش ورديتي» can be offered
      'my_collection_register', (select jsonb_build_object('id', g.id, 'name', g.name) from clinic_finance.registers g
          where g.treasury_kind = 'collection' and g.assigned_to = me
            and not exists (select 1 from clinic_finance.shifts x where x.register_id = g.id and x.status = 'open' and x.ended_at is null)
          order by g.created_at limit 1));

  elsif p_action = 'seen' then
    update clinic_finance.main_custody_log set seen_at = now() where from_admin = me and seen_at is null;
    return jsonb_build_object('ok', true);

  elsif p_action = 'take' then
    if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
    perform clinic_finance.lock_day();
    v_reason := coalesce(p->>'reason', ''); v_note := left(trim(coalesce(p->>'note', '')), 1000);
    pl := jsonb_build_object('counts', p->'counts', 'reason', v_reason, 'note', v_note);
    select * into op from clinic_finance.journal_operations where actor = me and token = p_token;
    if found then
      if op.action <> 'main_custody' or op.payload <> pl then raise exception 'مفتاح مكرر لبيانات مختلفة'; end if;
      return op.result;
    end if;
    if not custodian then raise exception 'استلام عهدة الخزينة الرئيسية للمالك والمدير العام والمدير المالي بس' using errcode = '42501'; end if;
    if v_reason not in ('vacation','absent','return','other') then raise exception 'اختار سبب الاستلام'; end if;
    if v_reason = 'other' and length(v_note) < 3 then raise exception 'اكتب السبب في الملاحظة'; end if;
    if r.id is null then raise exception 'جهّز الخزينة الرئيسية أولًا'; end if;
    select * into s from clinic_finance.shifts where register_id = r.id and status = 'open' order by opened_at desc limit 1 for update;
    if not found then raise exception 'الخزينة الرئيسية مش مفتوحة باسم حد — افتحها من «افتح الخزينة الرئيسية»'; end if;
    if s.cashier_id = me then raise exception 'الخزينة الرئيسية معاك بالفعل'; end if;
    -- the same checks a normal close does (clinic_finance_close_shift chain), without «must be your own shift»
    perform clinic_finance.check_shift(s.id, false);
    if exists (select 1 from clinic_finance.requests where shift_id = s.id and status = 'pending') then raise exception 'فيه طلبات مستنية على وردية الخزينة الرئيسية — تتراجع الأول'; end if;
    if clinic_finance.has_pending_shift(s.id) then raise exception 'توجد طلبات معلقة على الوردية'; end if;
    if p->'counts' is null or jsonb_typeof(p->'counts') <> 'object' or p->'counts' = '{}'::jsonb then raise exception 'أدخل جرد الفئات النقدية'; end if;
    for c in select key, value from jsonb_each_text(p->'counts') loop
      if c.key not in ('200','100','50','20','10','5','1','0.5','0.25') or c.value is null or c.value !~ '^[0-9]{1,7}$' then raise exception 'الفئات أو أعداد الأوراق غير صالحة'; end if;
      total := total + c.key::numeric * c.value::numeric;
    end loop;
    v_expected := clinic_finance.shift_cash(s.id);
    update clinic_finance.shifts set counted = total, denominations = p->'counts', status = 'submitted', closed_at = now(),
      note = left('استلام عهدة: ' || case v_reason when 'vacation' then 'أجازة' when 'absent' then 'مش موجود' when 'return' then 'رجوع' else 'سبب تاني' end
                  || case when v_note <> '' then ' — ' || v_note else '' end, 1000),
      close_event_no = coalesce((select max(event_no) from clinic_finance.entries), 0)
     where id = s.id;
    if total <> v_expected then insert into clinic_finance.cash_cases(shift_id, difference) values (s.id, total - v_expected) on conflict (shift_id) do nothing; end if;
    insert into clinic_finance.audit(actor, action, entity_id) values (me, 'shift_submitted', s.id);
    nid := public.clinic_finance_open_shift(r.id, md5('main-custody:' || me::text || ':' || p_token::text)::uuid);
    insert into clinic_finance.main_custody_log(register_id, from_admin, to_admin, closed_shift, new_shift, counted, expected, reason, note)
      values (r.id, s.cashier_id, me, s.id, nid, total, v_expected, v_reason, v_note) returning id into lid;
    res := jsonb_build_object('log_id', lid, 'closed_shift', s.id, 'new_shift', nid, 'counted', total, 'expected', v_expected,
      'difference', total - v_expected, 'from', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = s.cashier_id), 'at', now());
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'main_custody_take', s.id, res);
    insert into clinic_finance.journal_operations(actor, token, action, payload, result, created_at) values (me, p_token, 'main_custody', pl, res, now());
    return res;
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_main_custody(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_main_custody(text, jsonb, uuid) to authenticated;

commit;
