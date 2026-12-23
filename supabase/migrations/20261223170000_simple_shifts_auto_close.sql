-- Simple shifts, step 5 (owner 2026-12-23): a shift nobody closed ends by itself at 04:00, WITHOUT a count, so nothing carries over.
--   simple_shift_auto_close_run()  what the job calls. Only while the switch is ON, only reception drawers, only shifts of an earlier business day.
--     drawer book = 0   → closed, count empty (null, never 0), reviewed by itself as today's empty close.
--     drawer book <> 0  → closed, count empty, and one open follow-up by name in uncounted_closes. No case, no difference, nobody charged:
--                         a difference exists only after somebody counts. The money stays on that shift's book. The next shift opens as usual.
--   It writes no ledger entry of its own. A handover still waiting for its receiver becomes money on its way, exactly as at the button (20261223160000).
--   What the owner's rules still hold open is not forced: pre-service cash in hand (2026-12-14) or an opening balance waiting for approval.
--     Such a shift stays open and its reason is kept in auto_close_blocked. One bad shift never stops the others.
--   If the job does not run: clinic_finance_shift_ensure closes the person's own old shift the same way at their next payment, then opens a new one.
--     Until then the old shift simply stays open, as today, and «سلّمت الفلوس» on it still works.
--   Late count: the cashier's «سلّمت الفلوس» on that closed shift. Same rules as the button: blind, one recount, received by somebody else.
--     Yesterday's money is counted before today's. The shift cannot be marked reviewed before it is counted.
-- THE JOB IS NOT CREATED HERE: supabase/ops/20261223_simple_shifts_auto_close_job.sql, only on the owner's words.
-- Rollback: supabase/rollbacks/20261223170000_simple_shifts_auto_close.rollback.sql — live dry-run: tests/simple-shifts-auto-close-live-rollback.sql
begin;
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
commit;
