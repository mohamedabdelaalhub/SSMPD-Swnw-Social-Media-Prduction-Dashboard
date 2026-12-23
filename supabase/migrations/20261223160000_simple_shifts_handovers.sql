-- Simple shifts, step 4b (owner 2026-12-23): a mid-shift handover nobody confirmed yet no longer blocks «سلّمت الفلوس».
-- Before: «سلّم كاش لزميل» or «للرئيسية» still waiting for its receiver blocked the close of BOTH people's shifts.
-- After, only when the switch is ON and only at the close: each waiting handover of that shift (sent, or sent to me) becomes one item «فلوس في الطريق»:
--   close     the old row is closed («اتحوّلت لفلوس في الطريق»), Dr 1119 / Cr giver's drawer = what the giver wrote. So the drawer's book is what is in the drawer.
--   receive   the receiver counts, blind, from «فلوس مستنية استلامك», with or without an open shift: Dr receiver / Cr 1119 = what arrived.
--   take_back the giver took it back: Dr the giver's current drawer / Cr 1119.
--   a difference (sent − arrived) stays in 1119 under the giver's name until they have an open shift, then moves to that drawer's book.
--             Nobody is charged and no case is opened here: their next count shows it, and it is reviewed like any difference.
-- Not changed: the owner's rule of 2026-12-14 (no close while holding pre-service cash), and an opening balance waiting for approval.
-- Still blocks: a colleague's whole OLD-style end of shift waiting for me (it closes their shift). It can only exist at the switch-over.
-- If the later parts of «send» ask for a recount, the item stays «في الطريق»: the shift is still open and both sides stay true.
-- No existing function is patched except hand_in_clear and clinic_finance_hand_in, both new in this stack and not live yet.
-- Rollback: supabase/rollbacks/20261223160000_simple_shifts_handovers.rollback.sql — live dry-run: tests/simple-shifts-handovers-live-rollback.sql
begin;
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
commit;
