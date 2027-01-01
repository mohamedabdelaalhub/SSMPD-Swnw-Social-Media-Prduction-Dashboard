-- LIVE DRY-RUN of 20261223140000_simple_shifts_pending.sql — everything ROLLS BACK. PASS/FAIL only: no names, no real figures.
-- 20261223120000 is not on live yet, so its body runs first in the same transaction (delete that block once it is applied).
-- One idle reception drawer is used for throwaway shifts and requests.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
-- >>> body 20261223120000 >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.hand_ins') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.shift_available(uuid)') is null or to_regprocedure('clinic_finance.counts_total(jsonb)') is null
     or to_regprocedure('clinic_finance.shift_auto_review_submit()') is null or to_regprocedure('clinic_finance.cash_case_new_difference()') is null
     or to_regprocedure('clinic_finance.has_pending_shift(uuid)') is null or to_regclass('clinic_finance.intermediate_registers') is null
     or to_regprocedure('clinic_reception.business_day(timestamptz)') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'shifts' and column_name = 'branch_id') then
    raise exception 'المكونات المطلوبة مش موجودة (التسليم / فروق الخزينة / الفروع / يوم العمل)'; end if;
end $$;

create table clinic_finance.simple_shift_settings (
  id boolean primary key default true check (id),
  enabled boolean not null default false,
  deadline_time time not null default '12:00',
  updated_by uuid references public.admins(id), updated_at timestamptz);
insert into clinic_finance.simple_shift_settings(id) values (true);

create table clinic_finance.hand_in_receivers (
  branch_id uuid primary key references public.inventory_branches(id),
  receiver_admin uuid not null references public.admins(id),
  receiver_register uuid not null references clinic_finance.registers(id),
  deputy_admin uuid references public.admins(id),
  deputy_register uuid references clinic_finance.registers(id),
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now(),
  check ((deputy_admin is null) = (deputy_register is null)),
  check (deputy_admin is distinct from receiver_admin));

create table clinic_finance.hand_ins (
  id uuid primary key default gen_random_uuid(),
  shift_id uuid not null unique references clinic_finance.shifts(id),
  branch_id uuid not null references public.inventory_branches(id),
  giver_id uuid not null references public.admins(id),
  to_branch boolean not null,                                       -- true = the branch receiver (or the deputy), false = a chosen colleague
  to_admin uuid not null references public.admins(id),
  to_register uuid not null references clinic_finance.registers(id),
  sent_amount numeric(14,2) not null check (sent_amount >= 0),      -- what the giver counted
  expected_amount numeric(14,2) not null,                           -- the book at that moment; reviewers only
  counts jsonb,
  status text not null check (status in ('waiting', 'received', 'nothing')),
  sent_at timestamptz not null,
  due_at timestamptz not null,
  received_amount numeric(14,2) check (received_amount >= 0),       -- what the receiver counted
  received_by uuid references public.admins(id), received_at timestamptz,
  received_shift uuid references clinic_finance.shifts(id),
  receiver_note text check (length(receiver_note) <= 500),
  token uuid not null,
  unique (giver_id, token),
  check (received_by is distinct from giver_id),
  check ((status = 'received') = (received_at is not null)),
  check ((status = 'nothing') = (sent_amount = 0)));
create index hand_ins_waiting on clinic_finance.hand_ins(branch_id, due_at) where status = 'waiting';

-- every count anyone typed, in order, for the reviewer: nothing is overwritten silently
create table clinic_finance.hand_in_counts (
  id bigserial primary key,
  shift_id uuid not null references clinic_finance.shifts(id),
  actor uuid not null references public.admins(id),
  kind text not null check (kind in ('recount', 'sent', 'fixed', 'received')),
  amount numeric(14,2) not null, expected_amount numeric(14,2) not null,
  at timestamptz not null default clock_timestamp());
create index hand_in_counts_shift on clinic_finance.hand_in_counts(shift_id, id);

alter table clinic_finance.simple_shift_settings enable row level security;
revoke all on clinic_finance.simple_shift_settings from public, anon, authenticated;
alter table clinic_finance.hand_in_receivers enable row level security;
revoke all on clinic_finance.hand_in_receivers from public, anon, authenticated;
alter table clinic_finance.hand_ins enable row level security;
revoke all on clinic_finance.hand_ins from public, anon, authenticated;
alter table clinic_finance.hand_in_counts enable row level security;
revoke all on clinic_finance.hand_in_counts from public, anon, authenticated;
revoke all on sequence clinic_finance.hand_in_counts_id_seq from public, anon, authenticated;

create function clinic_finance.simple_shifts_on() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select enabled from clinic_finance.simple_shift_settings where id), false) $$;

create function clinic_finance.hand_in_name(p_admin uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(nullif(btrim(name), ''), 'موظف') from public.admins where id = p_admin $$;

-- 12:00 Cairo on the day after the business day of the hand-in (a hand-in at 00:30 still belongs to the day before)
create function clinic_finance.hand_in_due(p_at timestamptz) returns timestamptz language sql stable security definer set search_path = pg_catalog, public as $$
  select ((clinic_reception.business_day(p_at) + 1) + (select deadline_time from clinic_finance.simple_shift_settings where id)) at time zone 'Africa/Cairo' $$;

-- an ordinary reception drawer: not the main, not a branch safe, not the platform custody
create function clinic_finance.hand_in_drawer(p_register uuid) returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare custody boolean := false;
begin
  if not exists (select 1 from clinic_finance.registers r where r.id = p_register and r.treasury_kind = 'collection')
     or exists (select 1 from clinic_finance.intermediate_registers i where i.register_id = p_register and i.active) then return false; end if;
  if to_regclass('clinic_finance.platform_custody') is not null then
    execute 'select exists (select 1 from clinic_finance.platform_custody where register_id = $1)' into custody using p_register; end if;
  return not custody;
end $$;

-- the register the caller would receive this hand-in into; null = not theirs to receive.
-- The branch receiver and the deputy are read from the settings of TODAY, so a hand-in never gets stuck on someone who left.
create function clinic_finance.hand_in_register(h clinic_finance.hand_ins, p_admin uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select case when p_admin is null or p_admin = h.giver_id then null else coalesce(
    (select case p_admin when c.receiver_admin then c.receiver_register when c.deputy_admin then c.deputy_register end
       from clinic_finance.hand_in_receivers c where c.branch_id = h.branch_id and (h.to_branch or h.due_at <= now())),
    case when p_admin = h.to_admin then h.to_register end) end $$;

-- the receiver's open shift on that register; opened by itself when there is none
create function clinic_finance.hand_in_receiver_shift(p_register uuid) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); s clinic_finance.shifts%rowtype; main boolean;
begin
  select treasury_kind = 'main' into strict main from clinic_finance.registers where id = p_register;
  select * into s from clinic_finance.shifts where register_id = p_register and status = 'open' and ended_at is null order by opened_at desc limit 1 for update;
  if found then
    if s.cashier_id <> me then
      raise exception 'الخزنة دي مفتوحة دلوقتي باسم % — لازم يقفلها أو يستلم هو', clinic_finance.hand_in_name(s.cashier_id) using hint = 'open_by_other'; end if;
    return s.id;
  end if;
  if main then return public.clinic_finance_open_shift(p_register, gen_random_uuid()); end if;
  return public.clinic_booking_shift('open', jsonb_build_object('register_id', p_register), gen_random_uuid());
end $$;

-- one balanced pair on one shift; a negative amount is the same pair reversed; 0 writes nothing
create function clinic_finance.hand_in_post(p_source text, p_source_id uuid, p_text text, p_shift uuid, p_debit text, p_credit text, p_amount numeric, p_at timestamptz)
returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare e uuid;
begin
  if coalesce(p_amount, 0) = 0 then return null; end if;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by, created_at)
    values (p_source, p_source_id, p_text, p_shift, public.my_admin_id(), p_at) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit)
    values (e, case when p_amount > 0 then p_debit else p_credit end, abs(p_amount), 0), (e, case when p_amount > 0 then p_credit else p_debit end, 0, abs(p_amount));
  return e;
end $$;

create function clinic_finance.hand_in_amount(p jsonb) returns numeric language plpgsql immutable set search_path = pg_catalog as $$
declare a numeric; c numeric;
begin
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then raise exception 'اكتب المبلغ اللي عدّيته' using hint = 'amount'; end if;
  a := (p->>'amount')::numeric;
  if jsonb_typeof(p->'counts') = 'object' and p->'counts' <> '{}'::jsonb then
    c := clinic_finance.counts_total(p->'counts');
    if c is distinct from a then raise exception 'مجموع الفئات مش زي المبلغ' using hint = 'amount'; end if;
  end if;
  return a;
end $$;

-- what still blocks the close, in one place (step 4 replaces only this function)
create function clinic_finance.hand_in_clear(p_shift uuid) returns void language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if clinic_finance.has_pending_shift(p_shift) then raise exception 'فيه طلبات على الوردية مستنية رد — راجعها الأول' using hint = 'pending'; end if;
  if exists (select 1 from clinic_finance.peer_handovers q where (q.from_shift = p_shift or q.to_shift = p_shift) and q.status = 'pending')
     or exists (select 1 from clinic_finance.treasury_transfers q where q.from_shift = p_shift and q.status = 'pending') then
    raise exception 'فيه تسليم لسه ما اتستلمش على الوردية — خلّصه الأول' using hint = 'in_transit'; end if;
end $$;

-- the giver's / receiver's view of a hand-in: never the expected amount or a difference
create function clinic_finance.hand_in_mine(h clinic_finance.hand_ins) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', h.id, 'shift_id', h.shift_id, 'status', h.status, 'amount', h.sent_amount, 'sent_at', h.sent_at, 'due_at', h.due_at,
    'to_name', clinic_finance.hand_in_name(coalesce(h.received_by, h.to_admin)), 'received_at', h.received_at, 'can_fix', h.status = 'waiting') $$;

create function public.clinic_finance_hand_in(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  me uuid := public.my_admin_id(); s clinic_finance.shifts%rowtype; h clinic_finance.hand_ins%rowtype; c clinic_finance.hand_in_receivers%rowtype;
  st clinic_finance.simple_shift_settings%rowtype; amt numeric; expected numeric; again boolean := false; ended timestamptz;
  v_admin uuid; v_reg uuid; v_branch boolean; v_shift uuid; v_kind text; b uuid;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  if jsonb_typeof(p) <> 'object' then raise exception 'طلب غير صالح'; end if;
  select * into st from clinic_finance.simple_shift_settings where id;

  if p_action = 'state' then
    select * into s from clinic_finance.shifts where cashier_id = me and status = 'open' and ended_at is null and not is_main
       and clinic_finance.hand_in_drawer(register_id) order by opened_at desc limit 1;
    if s.id is not null then select * into c from clinic_finance.hand_in_receivers where branch_id = s.branch_id; end if;
    return jsonb_build_object('enabled', st.enabled,
      'shift', case when s.id is not null then jsonb_build_object('id', s.id, 'opened_at', s.opened_at) end,
      'receiver', case when c.branch_id is not null then jsonb_build_object('name', clinic_finance.hand_in_name(case when c.receiver_admin = me then c.deputy_admin else c.receiver_admin end)) end,
      'colleagues', case when s.id is null then '[]'::jsonb else coalesce((
        select jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name) order by q.name) from (
          select distinct a.id, clinic_finance.hand_in_name(a.id) as name from clinic_finance.registers r join public.admins a on a.id = r.assigned_to and a.active
           where r.branch_id = s.branch_id and a.id <> me and clinic_finance.hand_in_drawer(r.id)) q), '[]'::jsonb) end,
      'mine', coalesce((select jsonb_agg(clinic_finance.hand_in_mine(y) order by y.sent_at desc)
        from (select * from clinic_finance.hand_ins where giver_id = me order by sent_at desc limit 10) y), '[]'::jsonb));

  elsif p_action = 'inbox' then
    return jsonb_build_object('incoming', coalesce((
      select jsonb_agg(jsonb_build_object('id', y.id, 'from_name', clinic_finance.hand_in_name(y.giver_id), 'sent_at', y.sent_at, 'due_at', y.due_at, 'late', y.due_at <= now()) order by y.sent_at)
        from clinic_finance.hand_ins y where y.status = 'waiting' and clinic_finance.hand_in_register(y, me) is not null), '[]'::jsonb));

  elsif p_action = 'settings' then
    if not (public.has_role('super_admin') or public.has_role('financial_manager') or public.has_role('general_manager')) then
      raise exception 'الإعدادات للإدارة بس' using errcode = '42501'; end if;
    return jsonb_build_object('enabled', st.enabled, 'deadline_time', to_char(st.deadline_time, 'HH24:MI'), 'can_change', public.has_role('super_admin'),
      'receivers', coalesce((select jsonb_agg(to_jsonb(y) || jsonb_build_object('receiver_name', clinic_finance.hand_in_name(y.receiver_admin), 'deputy_name', clinic_finance.hand_in_name(y.deputy_admin)))
        from clinic_finance.hand_in_receivers y), '[]'::jsonb));

  elsif p_action = 'settings_save' then
    if not public.has_role('super_admin') then raise exception 'تغيير الإعدادات للسوبر أدمن بس' using errcode = '42501'; end if;
    perform clinic_finance.lock_day();
    if p ? 'branch_id' then
      b := (p->>'branch_id')::uuid;
      if p->>'receiver_admin' is null or p->>'receiver_register' is null or (p->>'deputy_admin' is null) <> (p->>'deputy_register' is null)
         or p->>'receiver_admin' = p->>'deputy_admin' then raise exception 'اختار المستلم وخزنته، والنايب لازم يكون شخص تاني وله خزنة'; end if;
      for v_admin, v_reg in select * from (values ((p->>'receiver_admin')::uuid, (p->>'receiver_register')::uuid), ((p->>'deputy_admin')::uuid, (p->>'deputy_register')::uuid)) z(a, r) where z.a is not null loop
        if not exists (select 1 from public.admins where id = v_admin and active) then raise exception 'الشخص ده حسابه مش شغال'; end if;
        if not exists (select 1 from clinic_finance.registers r where r.id = v_reg and r.branch_id = b
                         and (r.treasury_kind = 'main' or r.treasury_kind = 'collection' and r.assigned_to = v_admin)) then
          raise exception 'الخزنة لازم تكون في نفس الفرع وباسم الشخص، أو الخزينة الرئيسية'; end if;
      end loop;
      insert into clinic_finance.hand_in_receivers(branch_id, receiver_admin, receiver_register, deputy_admin, deputy_register, updated_by)
      values (b, (p->>'receiver_admin')::uuid, (p->>'receiver_register')::uuid, (p->>'deputy_admin')::uuid, (p->>'deputy_register')::uuid, me)
      on conflict (branch_id) do update set receiver_admin = excluded.receiver_admin, receiver_register = excluded.receiver_register,
        deputy_admin = excluded.deputy_admin, deputy_register = excluded.deputy_register, updated_by = me, updated_at = now();
    end if;
    if p ? 'deadline_time' then update clinic_finance.simple_shift_settings set deadline_time = (p->>'deadline_time')::time, updated_by = me, updated_at = now() where id; end if;
    if p ? 'enabled' then
      if jsonb_typeof(p->'enabled') <> 'boolean' then raise exception 'طلب غير صالح'; end if;
      if (p->>'enabled')::boolean and not exists (select 1 from clinic_finance.hand_in_receivers) then raise exception 'اختار مين بيستلم في الفرع الأول'; end if;
      update clinic_finance.simple_shift_settings set enabled = (p->>'enabled')::boolean, updated_by = me, updated_at = now() where id;
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'simple_shifts_settings', null, p);
    return public.clinic_finance_hand_in('settings');
  end if;

  if p_action not in ('send', 'fix', 'receive') or p_action is null then raise exception 'إجراء غير معروف'; end if;
  perform clinic_finance.booking_access('create');
  perform clinic_finance.lock_day();
  amt := clinic_finance.hand_in_amount(p);

  if p_action = 'send' then
    if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
    select * into h from clinic_finance.hand_ins where giver_id = me and token = p_token;
    if found then return jsonb_build_object('status', 'sent', 'hand_in', clinic_finance.hand_in_mine(h)); end if;
    if not st.enabled then raise exception '«سلّمت الفلوس» لسه مش متشغّلة' using hint = 'off'; end if;
    select * into s from clinic_finance.shifts where id = nullif(p->>'shift_id', '')::uuid for update;
    if not found or s.cashier_id <> me or s.is_main or not clinic_finance.hand_in_drawer(s.register_id) then raise exception 'دي مش ورديتك' using errcode = '42501'; end if;
    if s.status <> 'open' or s.ended_at is not null then raise exception 'الوردية دي اتقفلت خلاص' using hint = 'closed'; end if;
    -- who receives
    if nullif(p->>'to_admin', '') is not null then
      v_branch := false; v_admin := (p->>'to_admin')::uuid;
      if v_admin = me then raise exception 'ما ينفعش تسلّم لنفسك'; end if;
      select r.id into v_reg from clinic_finance.registers r join public.admins a on a.id = r.assigned_to and a.active
       where r.assigned_to = v_admin and r.branch_id = s.branch_id and clinic_finance.hand_in_drawer(r.id)
       order by exists (select 1 from clinic_finance.shifts q where q.register_id = r.id and q.status = 'open' and q.ended_at is null) desc, r.created_at limit 1;
      if v_reg is null then raise exception 'الزميل ده مالوش درج في الفرع'; end if;
    else
      v_branch := true;
      select * into c from clinic_finance.hand_in_receivers where branch_id = s.branch_id;
      if not found then raise exception 'لسه محدش متحدد يستلم في الفرع ده — كلّم الإدارة' using hint = 'no_receiver'; end if;
      if c.receiver_admin <> me then v_admin := c.receiver_admin; v_reg := c.receiver_register;
      elsif c.deputy_admin is not null then v_admin := c.deputy_admin; v_reg := c.deputy_register;
      else raise exception 'إنت المستلم ومفيش نايب — كلّم الإدارة' using hint = 'no_receiver'; end if;
    end if;
    perform clinic_finance.hand_in_clear(s.id);

    -- the platform share leaves the drawer first, as in every close today; a recount undoes it with everything else in this block
    begin
      if to_regprocedure('clinic_finance.platform_share_out(uuid)') is not null then execute 'select clinic_finance.platform_share_out($1)' using s.id; end if;
      expected := clinic_finance.shift_cash(s.id);
      if amt <> expected and (select k.expected_amount from clinic_finance.hand_in_counts k where k.shift_id = s.id and k.kind = 'recount' order by k.id desc limit 1) is distinct from expected then
        raise exception 'recount' using errcode = 'SS001'; end if;
      -- every entry of this shift is stamped before the end and the hand-in itself exactly at the end: the shift's own difference
      -- (shift_own_difference: entries strictly before ended_at) then counts the platform share and never the hand-in
      ended := clock_timestamp();
      insert into clinic_finance.hand_ins(shift_id, branch_id, giver_id, to_branch, to_admin, to_register, sent_amount, expected_amount, counts, status, sent_at, due_at, token)
      values (s.id, s.branch_id, me, v_branch, v_admin, v_reg, amt, expected, nullif(p->'counts', '{}'::jsonb), case when amt = 0 then 'nothing' else 'waiting' end,
              ended, clinic_finance.hand_in_due(ended), p_token) returning * into h;
      insert into clinic_finance.hand_in_counts(shift_id, actor, kind, amount, expected_amount) values (s.id, me, 'sent', amt, expected);
      -- end_expected waits for the receipt: the cashier's own shift list shows it, and «fix» must stay blind until then
      update clinic_finance.shifts set ended_at = ended, end_counted = amt, end_expected = case when amt = 0 then expected end, end_counts = h.counts, note = left(coalesce(p->>'note', note, ''), 1000) where id = s.id;
      perform clinic_finance.hand_in_post('treasury_transfer_out', h.id, 'تسليم فلوس الوردية', s.id, '1119', '1111', amt, ended);
      if amt = 0 and expected <> 0 then
        insert into clinic_finance.cash_cases(shift_id, difference) values (s.id, -expected) on conflict (shift_id) do nothing; end if;
      -- counted = what is left in the drawer after the hand-in (0), as every handed-over shift today; the count itself is end_counted
      update clinic_finance.shifts set status = 'submitted', closed_at = ended, counted = 0, denominations = '{"1":0}',
             close_event_no = (select coalesce(max(event_no), 0) from clinic_finance.entries) where id = s.id;
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'hand_in_sent', h.id, jsonb_build_object('shift', s.id, 'sent', amt, 'expected', expected, 'to', v_admin));
    exception when sqlstate 'SS001' then again := true;
    end;
    if again then
      insert into clinic_finance.hand_in_counts(shift_id, actor, kind, amount, expected_amount) values (s.id, me, 'recount', amt, expected);
      return jsonb_build_object('status', 'recount');
    end if;
    return jsonb_build_object('status', 'sent', 'hand_in', clinic_finance.hand_in_mine(h));
  end if;

  select * into h from clinic_finance.hand_ins where id = nullif(p->>'id', '')::uuid for update;

  if p_action = 'fix' then
    if not found or h.giver_id <> me then raise exception 'التسليم ده مش بتاعك' using errcode = '42501'; end if;
    if h.status <> 'waiting' then raise exception 'الفلوس اتستلمت خلاص — كلّم المدير المالي لو فيه غلط' using hint = 'received'; end if;
    if amt = 0 then raise exception 'لو ما سلّمتش حاجة، خلّي المستلم يسجّل إن ما وصلوش حاجة' using hint = 'amount'; end if;
    if amt <> h.sent_amount then
      perform clinic_finance.hand_in_post('treasury_transfer_out', gen_random_uuid(), 'تصليح عدّ التسليم', h.shift_id, '1119', '1111', amt - h.sent_amount, clock_timestamp());
      insert into clinic_finance.hand_in_counts(shift_id, actor, kind, amount, expected_amount) values (h.shift_id, me, 'fixed', amt, h.expected_amount);
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'hand_in_fixed', h.id, jsonb_build_object('from', h.sent_amount, 'to', amt));
      update clinic_finance.hand_ins set sent_amount = amt, counts = nullif(p->'counts', '{}'::jsonb) where id = h.id returning * into h;
      update clinic_finance.shifts set end_counted = amt, end_counts = h.counts where id = h.shift_id;
    end if;
    return jsonb_build_object('status', 'fixed', 'hand_in', clinic_finance.hand_in_mine(h));
  end if;

  -- receive
  if not found then raise exception 'التسليم ده مش موجود'; end if;
  if h.status = 'received' and h.received_by = me then return jsonb_build_object('status', 'received', 'id', h.id); end if;   -- replay
  v_reg := clinic_finance.hand_in_register(h, me);
  if v_reg is null then raise exception 'التسليم ده مش ليك' using errcode = '42501'; end if;
  if h.status <> 'waiting' then raise exception 'التسليم ده اتستلم قبل كده' using hint = 'received'; end if;
  if amt > 0 then
    v_shift := clinic_finance.hand_in_receiver_shift(v_reg);
    select case when treasury_kind = 'main' then 'treasury_transfer_in' else 'treasury_peer_in' end into v_kind from clinic_finance.registers where id = v_reg;
    perform clinic_finance.hand_in_post(v_kind, h.id, 'استلام فلوس وردية', v_shift, '1111', '1119', amt, clock_timestamp());
  end if;
  perform clinic_finance.hand_in_post('treasury_transfer_out', gen_random_uuid(), 'فرق استلام فلوس الوردية', h.shift_id, '1119', '1111', amt - h.sent_amount, clock_timestamp());
  update clinic_finance.hand_ins set status = 'received', received_amount = amt, received_by = me, received_at = clock_timestamp(), received_shift = v_shift,
         receiver_note = left(nullif(btrim(coalesce(p->>'note', '')), ''), 500) where id = h.id returning * into h;
  insert into clinic_finance.hand_in_counts(shift_id, actor, kind, amount, expected_amount) values (h.shift_id, me, 'received', amt, h.expected_amount);
  update clinic_finance.shifts set end_counted = amt, end_expected = h.expected_amount where id = h.shift_id;    -- what arrived is the shift's count, as in today's receipt
  if amt <> h.expected_amount then
    insert into clinic_finance.cash_cases(shift_id, difference) values (h.shift_id, amt - h.expected_amount) on conflict (shift_id) do nothing; end if;
  -- the shift leaves the review list on receipt, as today; a difference stays open in its own case for someone else to decide
  update clinic_finance.shifts set status = 'reviewed', review_note = 'اتقفلت تلقائي بعد الاستلام', reviewed_by = me, reviewed_at = now() where id = h.shift_id and status = 'submitted';
  if found then
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'shift_reviewed', h.shift_id,
      jsonb_build_object('difference', amt - h.expected_amount, 'note', 'اتقفلت تلقائي بعد الاستلام', 'auto', true)); end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'hand_in_received', h.id, jsonb_build_object('sent', h.sent_amount, 'received', amt, 'expected', h.expected_amount));
  return jsonb_build_object('status', 'received', 'id', h.id);
end $$;

revoke all on function clinic_finance.simple_shifts_on() from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_name(uuid) from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_due(timestamptz) from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_drawer(uuid) from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_register(clinic_finance.hand_ins, uuid) from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_receiver_shift(uuid) from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_post(text, uuid, text, uuid, text, text, numeric, timestamptz) from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_amount(jsonb) from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_clear(uuid) from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_mine(clinic_finance.hand_ins) from public, anon, authenticated;
revoke all on function public.clinic_finance_hand_in(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_hand_in(text, jsonb, uuid) to authenticated;

-- system-supervisor write wall (#1605): the new tables get the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body 20261223120000 <<<
-- >>> body 20261223140000 >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.moved_requests') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.hand_in_clear(uuid)') is null then raise exception 'طبّق ملف «سلّمت الفلوس» (20261223120000) الأول'; end if;
end $$;

create table clinic_finance.moved_requests (
  id bigint generated always as identity primary key,
  source text not null check (source in ('requests', 'advance_uses', 'doctor_payouts', 'supplier_actions', 'business_requests')),
  request_id uuid not null,
  from_shift uuid not null references clinic_finance.shifts(id),
  to_shift uuid not null references clinic_finance.shifts(id),
  moved_at timestamptz not null default clock_timestamp()
);
create index moved_requests_request on clinic_finance.moved_requests(request_id);
alter table clinic_finance.moved_requests enable row level security;
revoke all on clinic_finance.moved_requests from public, anon, authenticated;
revoke all on sequence clinic_finance.moved_requests_id_seq from public, anon, authenticated;

create function clinic_finance.requests_follow_shift() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare old_ uuid[];
begin
  if new.status <> 'open' or new.is_main or not clinic_finance.simple_shifts_on() or not clinic_finance.hand_in_drawer(new.register_id) then return null; end if;
  select array_agg(s.id) into old_ from clinic_finance.shifts s
   where s.cashier_id = new.cashier_id and s.branch_id = new.branch_id and s.id <> new.id and s.status <> 'open' and clinic_finance.hand_in_drawer(s.register_id);
  if old_ is null then return null; end if;
  with f as (select id, shift_id from clinic_finance.requests where shift_id = any(old_) and status = 'pending' and kind <> 'opening' for update),
       u as (update clinic_finance.requests q set shift_id = new.id from f where q.id = f.id returning q.id)
    insert into clinic_finance.moved_requests(source, request_id, from_shift, to_shift) select 'requests', f.id, f.shift_id, new.id from f join u using (id);
  with f as (select id, shift_id from clinic_finance.advance_uses where shift_id = any(old_) and status = 'pending' for update),
       u as (update clinic_finance.advance_uses q set shift_id = new.id from f where q.id = f.id returning q.id)
    insert into clinic_finance.moved_requests(source, request_id, from_shift, to_shift) select 'advance_uses', f.id, f.shift_id, new.id from f join u using (id);
  with f as (select id, shift_id from clinic_finance.doctor_payouts where shift_id = any(old_) and status = 'pending' for update),
       u as (update clinic_finance.doctor_payouts q set shift_id = new.id from f where q.id = f.id returning q.id)
    insert into clinic_finance.moved_requests(source, request_id, from_shift, to_shift) select 'doctor_payouts', f.id, f.shift_id, new.id from f join u using (id);
  with f as (select id, shift_id from clinic_finance.supplier_actions where shift_id = any(old_) and status = 'pending' for update),
       u as (update clinic_finance.supplier_actions q set shift_id = new.id from f where q.id = f.id returning q.id)
    insert into clinic_finance.moved_requests(source, request_id, from_shift, to_shift) select 'supplier_actions', f.id, f.shift_id, new.id from f join u using (id);
  with f as (select id, (payload->>'shift_id')::uuid shift_id from clinic_finance.business_requests where payload->>'shift_id' = any(old_::text[]) and status = 'pending' for update),
       u as (update clinic_finance.business_requests q set payload = jsonb_set(q.payload, '{shift_id}', to_jsonb(new.id::text)) from f where q.id = f.id returning q.id)
    insert into clinic_finance.moved_requests(source, request_id, from_shift, to_shift) select 'business_requests', f.id, f.shift_id, new.id from f join u using (id);
  return null;
end $$;
revoke all on function clinic_finance.requests_follow_shift() from public, anon, authenticated;
create trigger zz_requests_follow_shift after insert on clinic_finance.shifts for each row execute function clinic_finance.requests_follow_shift();

-- the same check, called first and unchanged in what it refuses; only the sentence for a REVIEWER (p_own = false) is clearer
alter function clinic_finance.check_shift(uuid, boolean) rename to check_shift_before_simple;
create function clinic_finance.check_shift(p_shift uuid, p_own boolean default true) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if not p_own and clinic_finance.simple_shifts_on() and exists (select 1 from clinic_finance.shifts s where s.id = p_shift and s.status <> 'open' and clinic_finance.hand_in_drawer(s.register_id)) then
    raise exception 'وردية صاحب الطلب اتقفلت. الطلب مستني، وهيتنقل لورديته الجاية أول ما تتفتح — اعتمده ساعتها، أو ارفضه دلوقتي' using hint = 'waits_next_shift'; end if;
  perform clinic_finance.check_shift_before_simple(p_shift, p_own);
end $$;
revoke all on function clinic_finance.check_shift(uuid, boolean) from public, anon, authenticated;

create or replace function clinic_finance.hand_in_clear(p_shift uuid) returns void language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from clinic_finance.requests where shift_id = p_shift and status = 'pending' and kind = 'opening') then
    raise exception 'رصيد أول الوردية لسه مستني اعتماد — راجعه الأول' using hint = 'pending'; end if;
  if exists (select 1 from clinic_finance.peer_handovers q where (q.from_shift = p_shift or q.to_shift = p_shift) and q.status = 'pending')
     or exists (select 1 from clinic_finance.treasury_transfers q where q.from_shift = p_shift and q.status = 'pending') then
    raise exception 'فيه تسليم لسه ما اتستلمش على الوردية — خلّصه الأول' using hint = 'in_transit'; end if;
end $$;
revoke all on function clinic_finance.hand_in_clear(uuid) from public, anon, authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body 20261223140000 <<<
do $$ declare a record; s0 uuid; s1 uuid; s2 uuid; q0 uuid; q1 uuid; q2 uuid; q3 uuid; q4 uuid; n0 bigint; msg text;
begin
  select rg.id reg, rg.assigned_to who into a from clinic_finance.registers rg join public.admins ad on ad.id = rg.assigned_to and ad.active
   where clinic_finance.hand_in_drawer(rg.id) and not exists (select 1 from clinic_finance.shifts q where (q.cashier_id = rg.assigned_to or q.register_id = rg.id) and q.status = 'open' and q.ended_at is null)
   order by rg.created_at, rg.id limit 1;
  if a.reg is null then raise exception 'محتاج درج استقبال فاضي للتجربة'; end if;
  select count(*) into n0 from clinic_finance.entries;
  -- OFF: nothing follows
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (a.reg, a.who, gen_random_uuid(), 0) returning id into s0;
  insert into clinic_finance.requests(kind, shift_id, amount, reason, evidence, payload, created_by, token) values ('expense', s0, 1, 'dry-run', 'dry-run', '{}', a.who, gen_random_uuid()) returning id into q0;
  update clinic_finance.shifts set status = 'submitted', closed_at = now(), counted = 0 where id = s0;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (a.reg, a.who, gen_random_uuid(), 0) returning id into s1;
  insert into t_res select '01 OFF: a pending request stays', (select shift_id from clinic_finance.requests where id = q0) = s0 and not exists (select 1 from clinic_finance.moved_requests), '';
  begin perform clinic_finance.check_shift(s0, false); msg := 'no refusal'; exception when others then msg := sqlerrm; end;
  insert into t_res values ('02 OFF: today''s sentence', msg like 'اختر وردية مفتوحة%', msg);
  update clinic_finance.simple_shift_settings set enabled = true where id;
  insert into clinic_finance.requests(kind, shift_id, amount, reason, evidence, payload, created_by, token) values ('expense', s1, 2, 'dry-run', 'dry-run', '{}', a.who, gen_random_uuid()) returning id into q1;
  insert into clinic_finance.supplier_actions(kind, amount, method, shift_id, reference, note, payload, created_by, token) values ('supplier_payment', 3, 'cash', s1, 'dry-' || gen_random_uuid(), 'dry-run', '{}', a.who, gen_random_uuid()) returning id into q2;
  insert into clinic_finance.business_requests(kind, subject, reference, amount, payload, created_by, token) values ('advance', 'dry-run', 'dry-' || gen_random_uuid(), 4, jsonb_build_object('shift_id', s1::text, 'method', 'cash'), a.who, gen_random_uuid()) returning id into q3;
  insert into clinic_finance.requests(kind, shift_id, amount, reason, evidence, payload, created_by, token) values ('opening', s1, 5, 'dry-run', 'dry-run', '{}', a.who, gen_random_uuid()) returning id into q4;
  begin perform clinic_finance.hand_in_clear(s1); msg := 'no refusal'; exception when others then msg := sqlerrm; end;
  insert into t_res values ('03 an opening balance still blocks', msg like 'رصيد أول الوردية%', msg);
  update clinic_finance.requests set status = 'rejected' where id = q4;
  begin perform clinic_finance.hand_in_clear(s1); msg := ''; exception when others then msg := sqlerrm; end;
  insert into t_res values ('04 other pending requests do not block', msg = '', msg);
  update clinic_finance.shifts set status = 'submitted', closed_at = now(), counted = 0 where id = s1;
  begin perform clinic_finance.check_shift(s1, false); msg := 'no refusal'; exception when others then msg := sqlerrm; end;
  insert into t_res values ('05 closed: an approval is refused, clearly', msg like '%ورديته الجاية%', msg);
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (a.reg, a.who, gen_random_uuid(), 0) returning id into s2;
  insert into t_res select '06 all pending ones follow to the next shift', (select shift_id from clinic_finance.requests where id = q1) = s2 and (select shift_id from clinic_finance.requests where id = q0) = s2
    and (select shift_id from clinic_finance.supplier_actions where id = q2) = s2 and (select payload->>'shift_id' from clinic_finance.business_requests where id = q3) = s2::text, '';
  insert into t_res select '07 a decided request stays', (select shift_id from clinic_finance.requests where id = q4) = s1, '';
  begin perform clinic_finance.check_shift(s2, false); msg := ''; exception when others then msg := sqlerrm; end;
  insert into t_res values ('08 approvals find an open shift', msg = '', msg);
  insert into t_res select '09 no ledger row was written', (select count(*) from clinic_finance.entries) = n0, '';
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
