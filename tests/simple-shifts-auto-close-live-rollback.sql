-- LIVE DRY-RUN of 20261223170000_simple_shifts_auto_close.sql — everything ROLLS BACK. PASS/FAIL only: no names, no real figures.
-- The earlier simple-shifts files are not on live yet, so their bodies run first in the same transaction (delete a block once it is applied).
-- Two throwaway reception accounts with their own drawers are used, so it runs at any hour. The whole run is NOT called: on live it would touch real open shifts inside this transaction,
-- so the one-shift function is called on the throwaway shifts only. No job is created.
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
-- >>> body 20261223150000 >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.simple_shift_settings') is null then raise exception 'طبّق 20261223120000 الأول'; end if;
  if to_regprocedure('public.clinic_finance_shift_ensure(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.shift_guard_state()') is null then raise exception 'shift_guard_state مش موجودة'; end if;
end $$;

create function public.clinic_finance_shift_ensure(p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v uuid; drawers uuid[];
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if p_token is null then raise exception 'طلب غير صالح'; end if;
  if not coalesce((select enabled from clinic_finance.simple_shift_settings where id), false) then return jsonb_build_object('enabled', false); end if;
  perform clinic_finance.lock_day();   -- the same lock every opening takes: two tabs paying together get ONE shift
  select id into v from clinic_finance.shifts where cashier_id = me and status = 'open' and ended_at is null and not is_main order by opened_at desc limit 1;
  if v is not null then return jsonb_build_object('enabled', true, 'shift_id', v, 'opened', false); end if;
  select array_agg(r.id) into drawers from clinic_finance.registers r where r.assigned_to = me and r.operation_mode <> 'pay' and clinic_finance.hand_in_drawer(r.id);
  if drawers is null then
    raise exception 'مفيش درج متسجّل باسمك، والكاش والفيزا محتاجين درج. كلّم الحسابات يجهّزلك درج.' using hint = 'no_drawer';
  elsif array_length(drawers, 1) > 1 then
    raise exception 'فيه أكتر من درج باسمك. افتح ورديتك على الدرج اللي هتشتغل عليه، وبعدين سجّل الدفعة.' using hint = 'many_drawers';
  end if;
  v := public.clinic_booking_shift('open', jsonb_build_object('register_id', drawers[1]), p_token);
  -- the same token again after that shift has closed must not hand back a closed shift
  if not exists (select 1 from clinic_finance.shifts where id = v and status = 'open' and ended_at is null) then raise exception 'ورديتك اتقفلت. جرّب تاني.' using hint = 'retry'; end if;
  insert into clinic_finance.audit(actor, action, entity_id) values (me, 'reception_shift_auto_open', v);
  return jsonb_build_object('enabled', true, 'shift_id', v, 'opened', true);
end $$;
revoke all on function public.clinic_finance_shift_ensure(uuid) from public, anon;
grant execute on function public.clinic_finance_shift_ensure(uuid) to authenticated;

alter function clinic_reception.shift_guard_state() rename to shift_guard_state_before_simple;
create function clinic_reception.shift_guard_state() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare g jsonb := clinic_reception.shift_guard_state_before_simple();
begin
  if coalesce((g->>'locked')::boolean, false) and coalesce((select enabled from clinic_finance.simple_shift_settings where id), false) then
    return g || jsonb_build_object('locked', false, 'why', 'simple_shifts');
  end if;
  return g;
end $$;
revoke all on function clinic_reception.shift_guard_state() from public, anon, authenticated;

notify pgrst, 'reload schema';
-- <<< body 20261223150000 <<<
-- >>> body 20261223160000 >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.hand_in_parts') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.moved_requests') is null then raise exception 'طبّق ملف طلبات الوردية (20261223140000) الأول'; end if;
end $$;

create table clinic_finance.hand_in_parts (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('peer', 'main')),
  source_id uuid not null unique,                                   -- the handover it came from
  from_shift uuid not null references clinic_finance.shifts(id),
  from_register uuid not null references clinic_finance.registers(id),
  giver_id uuid not null references public.admins(id),
  branch_id uuid not null references public.inventory_branches(id),
  to_admin uuid not null references public.admins(id),
  to_register uuid not null references clinic_finance.registers(id),
  sent_amount numeric(14,2) not null check (sent_amount > 0),
  status text not null default 'waiting' check (status in ('waiting', 'received', 'returned')),
  sent_at timestamptz not null, due_at timestamptz not null,
  received_amount numeric(14,2) check (received_amount >= 0),
  received_by uuid references public.admins(id), received_at timestamptz,
  received_shift uuid references clinic_finance.shifts(id),
  receiver_note text check (length(receiver_note) <= 500),
  remainder numeric(14,2) not null default 0,                       -- sent − arrived; negative when more arrived
  remainder_shift uuid references clinic_finance.shifts(id),        -- the giver's shift that took it; null = still in 1119
  check (to_admin <> giver_id),
  check ((status = 'waiting') = (received_at is null)),
  check (status <> 'received' or (received_by <> giver_id and remainder = sent_amount - received_amount)));
create index hand_in_parts_waiting on clinic_finance.hand_in_parts(branch_id, due_at) where status = 'waiting';
create index hand_in_parts_remainder on clinic_finance.hand_in_parts(giver_id) where remainder <> 0 and remainder_shift is null;
alter table clinic_finance.hand_in_parts enable row level security;
revoke all on clinic_finance.hand_in_parts from public, anon, authenticated;

-- one balanced pair on one of the giver's shifts: positive = out of the drawer to 1119, negative = back into the drawer
create function clinic_finance.hand_in_part_post(p_giver uuid, p_shift uuid, p_text text, p_amount numeric) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare e uuid;
begin
  if p_amount = 0 then return; end if;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by, created_at)
    values ('treasury_transfer_out', gen_random_uuid(), p_text, p_shift, coalesce(public.my_admin_id(), p_giver), clock_timestamp()) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit)
    values (e, case when p_amount > 0 then '1119' else '1111' end, abs(p_amount), 0), (e, case when p_amount > 0 then '1111' else '1119' end, 0, abs(p_amount));
end $$;

create function clinic_finance.hand_in_part_release(p_kind text, p_source uuid, p_shift uuid, p_to uuid, p_register uuid, p_amount numeric) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare s clinic_finance.shifts%rowtype; at_ timestamptz := clock_timestamp();
begin
  select * into strict s from clinic_finance.shifts where id = p_shift for update;
  if p_to is null or p_to = s.cashier_id then
    select case when c.receiver_admin <> s.cashier_id then c.receiver_admin else c.deputy_admin end, case when c.receiver_admin <> s.cashier_id then c.receiver_register else c.deputy_register end
      into p_to, p_register from clinic_finance.hand_in_receivers c where c.branch_id = s.branch_id;
    if p_to is null then raise exception 'فيه تسليم مستني ومحدش متحدد يستلمه — كلّم الإدارة' using hint = 'in_transit'; end if;
  end if;
  insert into clinic_finance.hand_in_parts(kind, source_id, from_shift, from_register, giver_id, branch_id, to_admin, to_register, sent_amount, sent_at, due_at)
    values (p_kind, p_source, s.id, s.register_id, s.cashier_id, s.branch_id, p_to, p_register, p_amount, at_, clinic_finance.hand_in_due(at_));
  perform clinic_finance.hand_in_part_post(s.cashier_id, s.id, 'فلوس في الطريق — تسليم قبل قفل الوردية', p_amount);
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (coalesce(public.my_admin_id(), s.cashier_id), 'handover_on_way', p_source, jsonb_build_object('kind', p_kind, 'shift', s.id, 'amount', p_amount, 'to', p_to));
end $$;

-- the main safe belongs to a role, not a person: whoever has it open now, else the receiver / deputy set on that register, else its last holder
create function clinic_finance.hand_in_main_holder(p_register uuid, p_giver uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select z.who from (
    select m.cashier_id who, 1 k, m.opened_at at from clinic_finance.shifts m where m.register_id = p_register and m.status = 'open' and m.ended_at is null
    union all select c.receiver_admin, 2, null from clinic_finance.hand_in_receivers c where c.receiver_register = p_register
    union all select c.deputy_admin, 3, null from clinic_finance.hand_in_receivers c where c.deputy_register = p_register
    union all select m.cashier_id, 4, m.opened_at from clinic_finance.shifts m where m.register_id = p_register) z
   join public.admins a on a.id = z.who and a.active where z.who <> p_giver order by z.k, z.at desc nulls last limit 1 $$;

create or replace function clinic_finance.hand_in_clear(p_shift uuid) returns void language plpgsql volatile security definer set search_path = pg_catalog, public as $$
declare h record; v_note constant text := 'اتحوّلت لـ«فلوس في الطريق» مع قفل الوردية';
begin
  if exists (select 1 from clinic_finance.requests where shift_id = p_shift and status = 'pending' and kind = 'opening') then
    raise exception 'رصيد أول الوردية لسه مستني اعتماد — راجعه الأول' using hint = 'pending'; end if;
  if exists (select 1 from clinic_finance.peer_handovers q where q.to_shift = p_shift and q.status = 'pending' and q.end_of_shift) then
    raise exception 'زميلك قفل ورديته وسلّمها لك، ولسه ما أكّدتش الاستلام — أكّده الأول' using hint = 'in_transit'; end if;
  for h in select q.id, q.from_shift, q.amount, t.cashier_id, t.register_id from clinic_finance.peer_handovers q join clinic_finance.shifts t on t.id = q.to_shift
            where q.status = 'pending' and (q.from_shift = p_shift or q.to_shift = p_shift) order by q.created_at, q.id for update of q loop
    update clinic_finance.peer_handovers set status = 'cancelled', decided_by = public.my_admin_id(), decided_at = now(), decision_note = v_note where id = h.id;
    perform clinic_finance.hand_in_part_release('peer', h.id, h.from_shift, h.cashier_id, h.register_id, h.amount);
  end loop;
  for h in select q.id, q.amount, q.to_register, clinic_finance.hand_in_main_holder(q.to_register, (select cashier_id from clinic_finance.shifts where id = p_shift)) holder
             from clinic_finance.treasury_transfers q
            where q.status = 'pending' and q.from_shift = p_shift order by q.created_at, q.id for update of q loop
    update clinic_finance.treasury_transfers set status = 'rejected', reviewed_by = public.my_admin_id(), reviewed_at = now(), review_note = v_note where id = h.id;
    perform clinic_finance.hand_in_part_release('main', h.id, p_shift, h.holder, h.to_register, h.amount);
  end loop;
end $$;

-- the giver's open drawer shift takes what did not arrive (or gives what arrived extra)
create function clinic_finance.hand_in_remainders(p_giver uuid, p_shift uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare y clinic_finance.hand_in_parts%rowtype;
begin
  for y in select * from clinic_finance.hand_in_parts where giver_id = p_giver and remainder <> 0 and remainder_shift is null
              and branch_id = (select branch_id from clinic_finance.shifts where id = p_shift) order by received_at, id for update loop
    perform clinic_finance.hand_in_part_post(p_giver, p_shift, 'فرق استلام فلوس في الطريق', -y.remainder);
    update clinic_finance.hand_in_parts set remainder_shift = p_shift where id = y.id;
  end loop;
end $$;

create function clinic_finance.remainders_follow_shift() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'open' and not new.is_main and clinic_finance.hand_in_drawer(new.register_id) then perform clinic_finance.hand_in_remainders(new.cashier_id, new.id); end if;
  return null;
end $$;
create trigger zz_remainders_follow_shift after insert on clinic_finance.shifts for each row execute function clinic_finance.remainders_follow_shift();

-- who may receive it: the same rule as a hand-in to a named person (after the deadline, the branch receiver and the deputy too);
-- money for the main safe: also whoever has that safe open now
create function clinic_finance.hand_in_part_register(y clinic_finance.hand_in_parts, p_admin uuid) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare h clinic_finance.hand_ins%rowtype;
begin
  if y.kind = 'main' and p_admin <> y.giver_id and exists (select 1 from clinic_finance.shifts m where m.register_id = y.to_register and m.is_main and m.cashier_id = p_admin and m.status = 'open' and m.ended_at is null) then
    return y.to_register; end if;
  h.giver_id := y.giver_id; h.branch_id := y.branch_id; h.to_branch := false; h.to_admin := y.to_admin; h.to_register := y.to_register; h.due_at := y.due_at;
  return clinic_finance.hand_in_register(h, p_admin);
end $$;

create function clinic_finance.hand_in_part_decide(p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); y clinic_finance.hand_in_parts%rowtype; amt numeric; v_reg uuid; v_shift uuid; v_kind text; v_open uuid;
begin
  perform clinic_finance.booking_access('create');
  perform clinic_finance.lock_day();
  select * into y from clinic_finance.hand_in_parts where id = (p->>'id')::uuid for update;
  if p_action = 'take_back' then
    if y.giver_id is distinct from me then raise exception 'التسليم ده مش بتاعك' using errcode = '42501'; end if;
    if y.status = 'returned' then return jsonb_build_object('status', 'returned', 'id', y.id); end if;   -- replay
    if y.status <> 'waiting' then raise exception 'الفلوس اتستلمت خلاص' using hint = 'received'; end if;
    v_shift := clinic_finance.hand_in_receiver_shift(y.from_register);
    perform clinic_finance.hand_in_part_post(me, v_shift, 'فلوس في الطريق رجعت لصاحبها', -y.sent_amount);
    update clinic_finance.hand_in_parts set status = 'returned', received_at = clock_timestamp(), received_by = me, received_shift = v_shift where id = y.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'handover_on_way_returned', y.id, jsonb_build_object('amount', y.sent_amount, 'shift', v_shift));
    return jsonb_build_object('status', 'returned', 'id', y.id);
  end if;
  amt := clinic_finance.hand_in_amount(p);
  if y.status = 'received' and y.received_by = me then return jsonb_build_object('status', 'received', 'id', y.id); end if;   -- replay
  v_reg := clinic_finance.hand_in_part_register(y, me);
  if v_reg is null then raise exception 'التسليم ده مش ليك' using errcode = '42501'; end if;
  if y.status <> 'waiting' then raise exception 'التسليم ده خلص قبل كده' using hint = 'received'; end if;
  if amt > 0 then
    v_shift := clinic_finance.hand_in_receiver_shift(v_reg);
    select case when treasury_kind = 'main' then 'treasury_transfer_in' else 'treasury_peer_in' end into v_kind from clinic_finance.registers where id = v_reg;
    perform clinic_finance.hand_in_post(v_kind, y.id, 'استلام فلوس في الطريق', v_shift, '1111', '1119', amt, clock_timestamp());
  end if;
  update clinic_finance.hand_in_parts set status = 'received', received_amount = amt, received_by = me, received_at = clock_timestamp(), received_shift = v_shift,
         receiver_note = left(nullif(btrim(coalesce(p->>'note', '')), ''), 500), remainder = sent_amount - amt where id = y.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'handover_on_way_received', y.id, jsonb_build_object('sent', y.sent_amount, 'received', amt));
  if amt <> y.sent_amount then
    select s.id into v_open from clinic_finance.shifts s where s.cashier_id = y.giver_id and s.branch_id = y.branch_id and s.status = 'open' and s.ended_at is null and not s.is_main
       and clinic_finance.hand_in_drawer(s.register_id) order by s.opened_at desc limit 1 for update;
    if v_open is not null then perform clinic_finance.hand_in_remainders(y.giver_id, v_open); end if;
  end if;
  return jsonb_build_object('status', 'received', 'id', y.id);
end $$;

-- same entry point for the screens; every action it had stays as it was
alter function public.clinic_finance_hand_in(text, jsonb, uuid) rename to clinic_finance_hand_in_before_parts;
alter function public.clinic_finance_hand_in_before_parts(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.clinic_finance_hand_in_before_parts(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_hand_in(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb; me uuid := public.my_admin_id(); sid uuid;
begin
  if p_action in ('receive', 'take_back') and exists (select 1 from clinic_finance.hand_in_parts where id::text = p->>'id') then return clinic_finance.hand_in_part_decide(p_action, p); end if;
  v := clinic_finance.clinic_finance_hand_in_before_parts(p_action, p, p_token);
  if p_action = 'inbox' then
    v := jsonb_set(v, '{incoming}', coalesce((select jsonb_agg(z.e order by z.e->>'sent_at') from (
      select e from jsonb_array_elements(v->'incoming') e
      union all select jsonb_build_object('id', y.id, 'from_name', clinic_finance.hand_in_name(y.giver_id), 'sent_at', y.sent_at, 'due_at', y.due_at, 'late', y.due_at <= now())
        from clinic_finance.hand_in_parts y where y.status = 'waiting' and clinic_finance.hand_in_part_register(y, me) is not null) z), '[]'::jsonb));
  elsif p_action = 'state' then
    sid := nullif(v->'shift'->>'id', '')::uuid;
    v := v || jsonb_build_object(
      -- what I gave: my own figure. What waits for me: a name only, the receiver counts blind
      'on_way', coalesce((select jsonb_agg(jsonb_build_object('id', y.id, 'amount', y.sent_amount, 'to_name', clinic_finance.hand_in_name(y.to_admin), 'sent_at', y.sent_at) order by y.sent_at)
        from clinic_finance.hand_in_parts y where y.giver_id = me and y.status = 'waiting'), '[]'::jsonb),
      'differs', coalesce((select jsonb_agg(distinct clinic_finance.hand_in_name(y.received_by)) from clinic_finance.hand_in_parts y where y.giver_id = me and y.remainder <> 0 and y.remainder_shift = sid), '[]'::jsonb),
      'unconfirmed_out', coalesce((select jsonb_agg(jsonb_build_object('amount', q.amount, 'to_name', q.to_name) order by q.at) from (
          select h.amount, clinic_finance.hand_in_name(t.cashier_id) to_name, h.created_at at from clinic_finance.peer_handovers h join clinic_finance.shifts t on t.id = h.to_shift where h.from_shift = sid and h.status = 'pending'
          union all select x.amount, r.name, x.created_at from clinic_finance.treasury_transfers x join clinic_finance.registers r on r.id = x.to_register where x.from_shift = sid and x.status = 'pending') q), '[]'::jsonb),
      'unconfirmed_in', coalesce((select jsonb_agg(distinct clinic_finance.hand_in_name(f.cashier_id)) from clinic_finance.peer_handovers h join clinic_finance.shifts f on f.id = h.from_shift where h.to_shift = sid and h.status = 'pending'), '[]'::jsonb));
  end if;
  return v;
end $$;

revoke all on function clinic_finance.hand_in_clear(uuid) from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_main_holder(uuid, uuid) from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_part_post(uuid, uuid, text, numeric) from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_part_release(text, uuid, uuid, uuid, uuid, numeric) from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_remainders(uuid, uuid) from public, anon, authenticated;
revoke all on function clinic_finance.remainders_follow_shift() from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_part_register(clinic_finance.hand_in_parts, uuid) from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_part_decide(text, jsonb) from public, anon, authenticated;
revoke all on function public.clinic_finance_hand_in(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_hand_in(text, jsonb, uuid) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body 20261223160000 <<<
-- >>> body 20261223170000 >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.uncounted_closes') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.hand_in_parts') is null or to_regprocedure('public.clinic_finance_shift_ensure(uuid)') is null then
    raise exception 'طبّق ملفات الورديات البسيطة اللي قبله (20261223150000 و20261223160000) الأول'; end if;
end $$;

create table clinic_finance.uncounted_closes (
  shift_id uuid primary key references clinic_finance.shifts(id),
  cashier_id uuid not null references public.admins(id),
  register_id uuid not null references clinic_finance.registers(id),
  branch_id uuid not null references public.inventory_branches(id),
  closed_at timestamptz not null, due_at timestamptz not null,
  settled_at timestamptz, settled_by uuid references public.admins(id),
  check ((settled_at is null) = (settled_by is null)));
create index uncounted_closes_open on clinic_finance.uncounted_closes(cashier_id, closed_at) where settled_at is null;
create table clinic_finance.auto_close_blocked (
  shift_id uuid primary key references clinic_finance.shifts(id),
  reason text not null, first_at timestamptz not null default now(), last_at timestamptz not null default now());
alter table clinic_finance.uncounted_closes enable row level security;
revoke all on clinic_finance.uncounted_closes from public, anon, authenticated;
alter table clinic_finance.auto_close_blocked enable row level security;
revoke all on clinic_finance.auto_close_blocked from public, anon, authenticated;
alter table clinic_finance.simple_shift_settings add column auto_close_ran_at timestamptz;   -- the step 6 screen shows when the job last ran

-- one shift; true = closed, false = kept open with its reason
create function clinic_finance.simple_shift_auto_close(p_shift uuid) returns boolean language plpgsql security definer set search_path = pg_catalog, public as $$
declare s clinic_finance.shifts%rowtype; at_ timestamptz; held numeric;
begin
  begin
    perform clinic_finance.lock_day();
    select * into s from clinic_finance.shifts where id = p_shift for update;
    if not found or s.status <> 'open' or s.ended_at is not null or s.is_main or not clinic_finance.hand_in_drawer(s.register_id)
       or clinic_reception.business_day(s.opened_at) >= clinic_reception.business_day(now()) then return false; end if;
    perform clinic_finance.hand_in_clear(s.id);
    held := clinic_finance.shift_cash(s.id); at_ := clock_timestamp();
    if held <> 0 then
      insert into clinic_finance.uncounted_closes(shift_id, cashier_id, register_id, branch_id, closed_at, due_at)
        values (s.id, s.cashier_id, s.register_id, s.branch_id, at_, clinic_finance.hand_in_due(s.opened_at)); end if;
    update clinic_finance.shifts set status = 'submitted', ended_at = at_, closed_at = at_, counted = null, denominations = null, end_counted = null, end_expected = null, end_counts = null,
           note = left(concat_ws(' — ', nullif(btrim(note), ''), 'اتقفلت لوحدها من غير عدّ'), 1000), close_event_no = (select coalesce(max(event_no), 0) from clinic_finance.entries) where id = s.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (s.cashier_id, 'shift_auto_closed', s.id, jsonb_build_object('auto', true, 'counted', null, 'follow_up', held <> 0));
    delete from clinic_finance.auto_close_blocked where shift_id = s.id;
    return true;
  exception when lock_not_available or deadlock_detected or query_canceled then raise;
    when others then
      insert into clinic_finance.auto_close_blocked(shift_id, reason) values (p_shift, left(sqlerrm, 500))
        on conflict (shift_id) do update set reason = excluded.reason, last_at = now();
      return false;
  end;
end $$;

create function clinic_finance.simple_shift_auto_close_run() returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r record; done_ int := 0; kept int := 0;
begin
  if not clinic_finance.simple_shifts_on() then return jsonb_build_object('enabled', false); end if;
  for r in select id from clinic_finance.shifts where status = 'open' and ended_at is null and not is_main and clinic_finance.hand_in_drawer(register_id)
              and clinic_reception.business_day(opened_at) < clinic_reception.business_day(now()) order by opened_at, id loop
    if clinic_finance.simple_shift_auto_close(r.id) then done_ := done_ + 1; else kept := kept + 1; end if;
  end loop;
  update clinic_finance.simple_shift_settings set auto_close_ran_at = clock_timestamp() where id;
  return jsonb_build_object('enabled', true, 'closed', done_, 'kept_open', kept);
end $$;

-- a shift without a count is not «reviewed»: somebody counts it first
create function clinic_finance.uncounted_review_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'reviewed' and old.status <> 'reviewed' and exists (select 1 from clinic_finance.uncounted_closes where shift_id = new.id and settled_at is null) then
    raise exception 'الوردية دي اتقفلت من غير عدّ — لازم فلوسها تتعدّ وتتسلّم الأول' using hint = 'uncounted'; end if;
  return new;
end $$;
create trigger zz_uncounted_review_guard before update of status on clinic_finance.shifts for each row execute function clinic_finance.uncounted_review_guard();

create or replace function public.clinic_finance_shift_ensure(p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v uuid; drawers uuid[]; o record;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if p_token is null then raise exception 'طلب غير صالح'; end if;
  if not coalesce((select enabled from clinic_finance.simple_shift_settings where id), false) then return jsonb_build_object('enabled', false); end if;
  perform clinic_finance.lock_day();   -- the same lock every opening takes: two tabs paying together get ONE shift
  -- the 04:00 job did not run: today's money never goes on yesterday's shift. A shift the rules keep open is used as it is, a payment is never refused for it
  for o in select id from clinic_finance.shifts where cashier_id = me and status = 'open' and ended_at is null and not is_main
              and clinic_reception.business_day(opened_at) < clinic_reception.business_day(now()) loop
    perform clinic_finance.simple_shift_auto_close(o.id);
  end loop;
  select id into v from clinic_finance.shifts where cashier_id = me and status = 'open' and ended_at is null and not is_main order by opened_at desc limit 1;
  if v is not null then return jsonb_build_object('enabled', true, 'shift_id', v, 'opened', false); end if;
  select array_agg(r.id) into drawers from clinic_finance.registers r where r.assigned_to = me and r.operation_mode <> 'pay' and clinic_finance.hand_in_drawer(r.id);
  if drawers is null then
    raise exception 'مفيش درج متسجّل باسمك، والكاش والفيزا محتاجين درج. كلّم الحسابات يجهّزلك درج.' using hint = 'no_drawer';
  elsif array_length(drawers, 1) > 1 then
    raise exception 'فيه أكتر من درج باسمك. افتح ورديتك على الدرج اللي هتشتغل عليه، وبعدين سجّل الدفعة.' using hint = 'many_drawers';
  end if;
  v := public.clinic_booking_shift('open', jsonb_build_object('register_id', drawers[1]), p_token);
  -- the same token again after that shift has closed must not hand back a closed shift
  if not exists (select 1 from clinic_finance.shifts where id = v and status = 'open' and ended_at is null) then raise exception 'ورديتك اتقفلت. جرّب تاني.' using hint = 'retry'; end if;
  insert into clinic_finance.audit(actor, action, entity_id) values (me, 'reception_shift_auto_open', v);
  return jsonb_build_object('enabled', true, 'shift_id', v, 'opened', true);
end $$;

-- the late count: the hand-in of a shift that is already closed. To the branch receiver (or the deputy when the cashier is the receiver)
create function clinic_finance.hand_in_late(p jsonb, p_token uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); s clinic_finance.shifts%rowtype; h clinic_finance.hand_ins%rowtype; c clinic_finance.hand_in_receivers%rowtype;
  amt numeric; expected numeric; at_ timestamptz; v_admin uuid; v_reg uuid;
begin
  perform clinic_finance.booking_access('create');
  perform clinic_finance.lock_day();
  amt := clinic_finance.hand_in_amount(p);
  if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
  select * into h from clinic_finance.hand_ins where giver_id = me and token = p_token;
  if found then return jsonb_build_object('status', 'sent', 'hand_in', clinic_finance.hand_in_mine(h)); end if;
  select * into s from clinic_finance.shifts where id = (p->>'shift_id')::uuid for update;
  if s.cashier_id is distinct from me then raise exception 'دي مش ورديتك' using errcode = '42501'; end if;
  if not exists (select 1 from clinic_finance.uncounted_closes where shift_id = s.id and settled_at is null) then raise exception 'فلوس الوردية دي اتعدّت خلاص' using hint = 'closed'; end if;
  select * into c from clinic_finance.hand_in_receivers where branch_id = s.branch_id;
  if c.receiver_admin <> me then v_admin := c.receiver_admin; v_reg := c.receiver_register; else v_admin := c.deputy_admin; v_reg := c.deputy_register; end if;
  if v_admin is null then raise exception 'لسه محدش متحدد يستلم في الفرع ده — كلّم الإدارة' using hint = 'no_receiver'; end if;
  expected := clinic_finance.shift_cash(s.id);
  if amt <> expected and (select k.expected_amount from clinic_finance.hand_in_counts k where k.shift_id = s.id and k.kind = 'recount' order by k.id desc limit 1) is distinct from expected then
    insert into clinic_finance.hand_in_counts(shift_id, actor, kind, amount, expected_amount) values (s.id, me, 'recount', amt, expected);
    return jsonb_build_object('status', 'recount'); end if;
  at_ := clock_timestamp();
  insert into clinic_finance.hand_ins(shift_id, branch_id, giver_id, to_branch, to_admin, to_register, sent_amount, expected_amount, counts, status, sent_at, due_at, token)
    values (s.id, s.branch_id, me, true, v_admin, v_reg, amt, expected, nullif(p->'counts', '{}'::jsonb), case when amt = 0 then 'nothing' else 'waiting' end, at_, clinic_finance.hand_in_due(at_), p_token) returning * into h;
  insert into clinic_finance.hand_in_counts(shift_id, actor, kind, amount, expected_amount) values (s.id, me, 'sent', amt, expected);
  update clinic_finance.shifts set end_counted = amt, end_expected = case when amt = 0 then expected end, end_counts = h.counts, counted = 0, denominations = '{"1":0}' where id = s.id;
  perform clinic_finance.hand_in_post('treasury_transfer_out', h.id, 'تسليم فلوس وردية اتقفلت من غير عدّ', s.id, '1119', '1111', amt, at_);
  if amt = 0 then insert into clinic_finance.cash_cases(shift_id, difference) values (s.id, -expected) on conflict (shift_id) do nothing; end if;
  update clinic_finance.uncounted_closes set settled_at = at_, settled_by = me where shift_id = s.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'hand_in_late_count', h.id, jsonb_build_object('shift', s.id, 'sent', amt, 'expected', expected, 'to', v_admin));
  return jsonb_build_object('status', 'sent', 'hand_in', clinic_finance.hand_in_mine(h));
end $$;

alter function public.clinic_finance_hand_in(text, jsonb, uuid) rename to clinic_finance_hand_in_before_late;
alter function public.clinic_finance_hand_in_before_late(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.clinic_finance_hand_in_before_late(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_hand_in(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb; me uuid := public.my_admin_id();
begin
  if p_action = 'send' then
    if exists (select 1 from clinic_finance.uncounted_closes where shift_id::text = p->>'shift_id') then return clinic_finance.hand_in_late(p, p_token); end if;
    -- the same drawer holds both: yesterday's money first, or the two counts mix
    if exists (select 1 from clinic_finance.uncounted_closes u join clinic_finance.shifts q on q.register_id = u.register_id where u.settled_at is null and u.cashier_id = me and q.id::text = p->>'shift_id') then
      raise exception 'فيه وردية قبلها اتقفلت من غير عدّ — عدّ فلوسها الأول' using hint = 'count_first'; end if;
  end if;
  v := clinic_finance.clinic_finance_hand_in_before_late(p_action, p, p_token);
  if p_action = 'state' then
    v := v || jsonb_build_object('uncounted', coalesce((select jsonb_agg(jsonb_build_object('id', u.shift_id, 'opened_at', s.opened_at, 'due_at', u.due_at,
        'to_name', clinic_finance.hand_in_name(case when c.receiver_admin = me then c.deputy_admin else c.receiver_admin end)) order by s.opened_at)
      from clinic_finance.uncounted_closes u join clinic_finance.shifts s on s.id = u.shift_id left join clinic_finance.hand_in_receivers c on c.branch_id = u.branch_id
     where u.cashier_id = me and u.settled_at is null), '[]'::jsonb));
  end if;
  return v;
end $$;

revoke all on function clinic_finance.simple_shift_auto_close(uuid) from public, anon, authenticated;
revoke all on function clinic_finance.simple_shift_auto_close_run() from public, anon, authenticated;
revoke all on function clinic_finance.uncounted_review_guard() from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_late(jsonb, uuid) from public, anon, authenticated;
revoke all on function public.clinic_finance_shift_ensure(uuid) from public, anon;
grant execute on function public.clinic_finance_shift_ensure(uuid) to authenticated;
revoke all on function public.clinic_finance_hand_in(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_hand_in(text, jsonb, uuid) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body 20261223170000 <<<
create function pg_temp.hi(p_who uuid, p_action text, p jsonb) returns jsonb language plpgsql as $f$
declare u text := (select user_id::text from public.admins where id = p_who); v jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
  begin v := public.clinic_finance_hand_in(p_action, p, gen_random_uuid());
  exception when others then v := jsonb_build_object('error', left(sqlerrm, 200)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
-- a throwaway reception account with its own drawer, made inside this transaction (rolled back), so the file runs at any hour and borrows nobody's drawer
create function pg_temp.drawer(p_branch uuid) returns table(reg uuid, who uuid, br uuid) language plpgsql as $f$
declare u uuid := gen_random_uuid(); a uuid; g uuid; acct text; tag text := left(u::text, 8);
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'ss-dryrun-' || tag || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'ss-dryrun-' || tag || '@invalid.test', 'تجربة ورديات (rollback) ' || tag, 'reception', true) returning id into a;
  select r.id into g from clinic_finance.registers r where r.assigned_to = a and r.treasury_kind = 'collection';
  if g is null then
    acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0');
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'درج تجربة ورديات (rollback) ' || tag, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
    values ('درج تجربة ورديات (rollback) ' || tag, 0, a, 'collection', acct, a, (select m.id from clinic_finance.registers m where m.treasury_kind = 'main' order by m.branch_id is not distinct from p_branch desc, m.created_at limit 1), p_branch) returning id into g;
  end if;
  if not clinic_finance.hand_in_drawer(g) or (select r.branch_id from clinic_finance.registers r where r.id = g) is distinct from p_branch then raise exception 'درج التجربة ما اتعملش صح'; end if;
  return query select g, a, p_branch;
end $f$;
do $$ declare b0 uuid; a1 record; a2 record; s uuid; s2 uuid; s3 uuid; e uuid; h uuid; v jsonb; x clinic_finance.shifts%rowtype; n0 bigint; ok_ boolean; msg text;
begin
  select r.branch_id into b0 from clinic_finance.registers r where clinic_finance.hand_in_drawer(r.id) order by r.created_at, r.id limit 1;
  select * into a1 from pg_temp.drawer(b0);
  select * into a2 from pg_temp.drawer(b0);
  insert into clinic_finance.hand_in_receivers(branch_id, receiver_admin, receiver_register) values (a1.br, a2.who, a2.reg);
  insert into t_res values ('01 OFF: the run does nothing', clinic_finance.simple_shift_auto_close_run() = '{"enabled":false}'::jsonb, '');
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (a1.reg, a1.who, gen_random_uuid(), 0, now() - interval '26 hours') returning id into s;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect', s, a1.who) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 10, 0), (e, '4110', 0, 10);
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (a2.reg, a2.who, gen_random_uuid(), 0, now() - interval '26 hours') returning id into s2;
  update clinic_finance.simple_shift_settings set enabled = true where id;
  select count(*) into n0 from clinic_finance.entries;
  ok_ := clinic_finance.simple_shift_auto_close(s); select * into x from clinic_finance.shifts where id = s;
  insert into t_res values ('02 closes with cash, count stays empty', ok_ and x.status = 'submitted' and x.counted is null and x.end_counted is null and x.closed_at is not null,
    coalesce((select reason from clinic_finance.auto_close_blocked where shift_id = s), x.status));
  insert into t_res select '03 one follow-up by name, no case', exists (select 1 from clinic_finance.uncounted_closes where shift_id = s and cashier_id = a1.who and settled_at is null) and not exists (select 1 from clinic_finance.cash_cases where shift_id = s), '';
  ok_ := clinic_finance.simple_shift_auto_close(s2); select * into x from clinic_finance.shifts where id = s2;
  insert into t_res values ('04 an empty drawer closes, count empty, no follow-up', ok_ and x.status <> 'open' and x.counted is null and not exists (select 1 from clinic_finance.uncounted_closes where shift_id = s2),
    coalesce((select reason from clinic_finance.auto_close_blocked where shift_id = s2), x.status));
  insert into t_res select '05 no ledger entry', (select count(*) from clinic_finance.entries) = n0, '';
  begin update clinic_finance.shifts set status = 'reviewed' where id = s; msg := 'it went through'; exception when others then msg := left(sqlerrm, 200); end;
  insert into t_res values ('06 cannot be reviewed before a count', msg like '%من غير عدّ%', msg);
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (a1.reg, a1.who, gen_random_uuid(), 0) returning id into s3;
  insert into t_res select '07 the next shift opens at zero', opening_book = 0 and status = 'open', '' from clinic_finance.shifts where id = s3;
  v := pg_temp.hi(a1.who, 'send', jsonb_build_object('shift_id', s3, 'amount', 0));
  insert into t_res values ('08 yesterday is counted first', coalesce(v->>'error', '') like '%عدّ فلوسها الأول%', coalesce(v->>'error', v->>'status'));
  v := pg_temp.hi(a1.who, 'send', jsonb_build_object('shift_id', s, 'amount', 10)); h := (v->'hand_in'->>'id')::uuid;
  insert into t_res values ('09 the late count is accepted', v->>'status' = 'sent' and v::text !~ 'expected|difference' and exists (select 1 from clinic_finance.uncounted_closes where shift_id = s and settled_at is not null), coalesce(v->>'error', v->>'status'));
  v := pg_temp.hi(a2.who, 'receive', jsonb_build_object('id', h, 'amount', 10));
  insert into t_res values ('10 received by somebody else, then reviewed', v->>'status' = 'received' and (select status from clinic_finance.shifts where id = s) = 'reviewed', coalesce(v->>'error', v->>'status'));
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
