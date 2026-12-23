-- Simple shifts, step 12 (owner 2026-12-23 «خلّي المبلغ المتوقع يظهر للكاشير وقت التسليم»): the cashier sees what should be in their OWN drawer before counting it.
-- It replaces the cashier half of «nobody sees the expected amount». The receiver half stays: whoever receives still counts blind, and no receiver answer changes here.
--   1. clinic_finance_hand_in('state')  adds shift.expected and uncounted[].expected: exactly what «سلّمت الفلوس» will compare the count with
--        (drawer cash − handovers nobody confirmed yet − the platform share that leaves first). mine[] carries expected while the count can still be fixed.
--   2. clinic_finance_hand_in('send') from a screen that showed the figure sends it back as p.seen: a movement in between answers {status:'changed', expected} and a count
--        that differs without p.sure answers {status:'differs', expected}; both record nothing. Without p.seen (an older screen) the single recount works as before.
--        A difference is still only recorded, never accepted by itself.
--   3. Blind count ON hides from the receiver only. clinic_finance.sees_expected(shift) = the caller's own shift on their own reception drawer (the main treasury and the
--        branch safe stay blind for their holder: their weekly count is another decision). Used by blind_mask (own handovers), the two snapshots (close-shift windows),
--        «تسليمات هذه الوردية» and «حركات اليوم». Blind count OFF: every one of these answers as today.
--   4. clinic_finance_peer_handover('options') adds shift.expected for the end-of-shift count of the old window, blind ON or OFF.
-- Reading only: no count, shift, hand-in, case or entry is changed by this file, and neither switch is touched.
-- Bodies are patched at anchors found exactly once, otherwise nothing is applied; the old ones are in clinic_finance.show_expected_saved_defs.
-- Rollback: supabase/rollbacks/20261223235000_simple_shifts_cashier_sees_expected.rollback.sql — live dry-run: tests/simple-shifts-show-expected-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.show_expected_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.send_advance_saved_defs') is null or to_regprocedure('clinic_finance.blind_on()') is null or to_regprocedure('clinic_finance.blind_reveal(jsonb,uuid)') is null then
    raise exception 'طبّق ملف «سلّمت الفلوس» مع كاش قبل الخدمة (20261223233000) الأول'; end if;
end $$;

create table clinic_finance.show_expected_saved_defs (sig text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.show_expected_saved_defs enable row level security;
revoke all on clinic_finance.show_expected_saved_defs from public, anon, authenticated;

-- may the caller see what should be in this shift's drawer before it is counted?
create function clinic_finance.sees_expected(p_shift uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select not clinic_finance.blind_on() or not s.is_main and clinic_finance.hand_in_drawer(s.register_id)
                     from clinic_finance.shifts s where s.id = p_shift and s.cashier_id = public.my_admin_id()), false)
$$;
revoke all on function clinic_finance.sees_expected(uuid) from public, anon, authenticated;

-- one row of an answer about the caller's own drawer: a handover they sent, or the shift itself
create function clinic_finance.blind_own(p jsonb) returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare t text := coalesce(p->>'from_shift', p->>'id');
begin
  if t is null or t !~ '^[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$' then return false; end if;
  return clinic_finance.sees_expected(t::uuid);
end $$;
revoke all on function clinic_finance.blind_own(jsonb) from public, anon, authenticated;

-- the platform share platform_share_out() would take from this drawer now; p_less = cash that leaves the drawer before it
create function clinic_finance.platform_share_next(p_shift uuid, p_less numeric default 0) returns numeric language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s clinic_finance.shifts%rowtype; due numeric;
begin
  if to_regprocedure('clinic_finance.platform_share_due(uuid)') is null or to_regprocedure('clinic_finance.platform_custody_register()') is null then return 0; end if;
  select * into s from clinic_finance.shifts where id = p_shift;
  if s.id is null or s.status <> 'open' or s.ended_at is not null or s.is_main or not clinic_finance.hand_in_drawer(s.register_id) then return 0; end if;
  if clinic_finance.platform_custody_register() is null then return 0; end if;
  select coalesce(sum(x.due), 0) into due from clinic_finance.platform_share_due(s.register_id) x where x.due > 0;
  return least(due, greatest(0, clinic_finance.cash_limit(s.id) - p_less));
end $$;
revoke all on function clinic_finance.platform_share_next(uuid, numeric) from public, anon, authenticated;

-- «سلّمت الفلوس»: what the count will be compared with. A shift closed without a count: all of its cash, as in hand_in_late
create function clinic_finance.hand_in_expected(p_shift uuid) returns numeric language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare way numeric := clinic_finance.shift_in_transit(p_shift);
begin
  if exists (select 1 from clinic_finance.uncounted_closes where shift_id = p_shift) then return clinic_finance.shift_cash(p_shift); end if;
  return round(clinic_finance.shift_cash(p_shift) - way - clinic_finance.platform_share_next(p_shift, way), 2);
end $$;
revoke all on function clinic_finance.hand_in_expected(uuid) from public, anon, authenticated;

-- the screen showed p.seen: null = go on
create function clinic_finance.hand_in_doubt(p jsonb, p_amount numeric, p_expected numeric) returns text language plpgsql immutable set search_path = pg_catalog as $$
begin
  if coalesce(p->>'seen', '') !~ '^-?[0-9]{1,12}(\.[0-9]{1,4})?$' then return 'changed'; end if;
  if (p->>'seen')::numeric <> p_expected then return 'changed'; end if;
  if p_amount <> p_expected and p->>'sure' is distinct from 'true' then return 'differs'; end if;
  return null;
end $$;
revoke all on function clinic_finance.hand_in_doubt(jsonb, numeric, numeric) from public, anon, authenticated;

do $$
declare x record; d text; n int;
begin
  for x in select * from (values
    ('public.clinic_finance_hand_in(text,jsonb,uuid)',
     $a$  if p_action = 'state' then$a$,
     $b$  if p_action = 'state' then
    if jsonb_typeof(v->'shift') = 'object' then v := jsonb_set(v, '{shift,expected}', to_jsonb(clinic_finance.hand_in_expected((v->'shift'->>'id')::uuid))); end if;$b$),
    ('public.clinic_finance_hand_in(text,jsonb,uuid)',
     $a$jsonb_build_object('id', u.shift_id, 'opened_at', s.opened_at,$a$,
     $b$jsonb_build_object('id', u.shift_id, 'expected', clinic_finance.hand_in_expected(u.shift_id), 'opened_at', s.opened_at,$b$),
    ('clinic_finance.hand_in_mine(clinic_finance.hand_ins)',
     $a$'can_fix', h.status = 'waiting')$a$,
     $b$'can_fix', h.status = 'waiting', 'expected', case when h.status = 'waiting' then h.expected_amount end)$b$),
    -- asked before anything moves: handovers on their way stay as they are until the count is confirmed
    ('clinic_finance.clinic_finance_hand_in_before_parts(text,jsonb,uuid)',
     $a$    perform clinic_finance.hand_in_clear(s.id);$a$,
     $b$    if p ? 'seen' then
      expected := clinic_finance.hand_in_expected(s.id);
      if clinic_finance.hand_in_doubt(p, amt, expected) is not null then return jsonb_build_object('status', clinic_finance.hand_in_doubt(p, amt, expected), 'expected', expected); end if;
    end if;
    perform clinic_finance.hand_in_clear(s.id);$b$),
    ('clinic_finance.clinic_finance_hand_in_before_parts(text,jsonb,uuid)',
     $a$      if amt <> expected and (select k.expected_amount from clinic_finance.hand_in_counts k where k.shift_id = s.id and k.kind = 'recount' order by k.id desc limit 1) is distinct from expected then$a$,
     $b$      if p ? 'seen' and clinic_finance.hand_in_doubt(p, amt, expected) is not null
         or not p ? 'seen' and amt <> expected and (select k.expected_amount from clinic_finance.hand_in_counts k where k.shift_id = s.id and k.kind = 'recount' order by k.id desc limit 1) is distinct from expected then$b$),
    ('clinic_finance.clinic_finance_hand_in_before_parts(text,jsonb,uuid)',
     $a$    if again then
$a$,
     $b$    if again and p ? 'seen' then return jsonb_build_object('status', clinic_finance.hand_in_doubt(p, amt, expected), 'expected', expected); end if;
    if again then
$b$),
    ('clinic_finance.hand_in_late(jsonb,uuid)',
     $a$  if amt <> expected and (select k.expected_amount$a$,
     $b$  if p ? 'seen' and clinic_finance.hand_in_doubt(p, amt, expected) is not null then
    return jsonb_build_object('status', clinic_finance.hand_in_doubt(p, amt, expected), 'expected', expected); end if;
  if not p ? 'seen' and amt <> expected and (select k.expected_amount$b$),
    ('clinic_finance.blind_mask_before_switch(jsonb)',
     $a$  if jsonb_typeof(p) = 'object' then
$a$,
     $b$  if jsonb_typeof(p) = 'object' and clinic_finance.blind_own(p) then return p; end if;   -- 20261223235000: blind is for the receiver, not for one's own drawer
  if jsonb_typeof(p) = 'object' then
$b$),
    ('clinic_finance.blind_reveal(jsonb,uuid)',
     $a$fs.status = 'open' and fs.cashier_id = p_me$a$,
     $b$fs.status = 'open' and fs.cashier_id = p_me and clinic_finance.sees_expected(fs.id)$b$),
    ('public.clinic_finance_snapshot(date,date,integer)',
     $a$  if blind or me is null then return v; end if;$a$,
     $b$  if me is null then return v; end if;$b$),
    ('public.clinic_booking_snapshot(date,date)',
     $a$  if blind or me is null then return v; end if;$a$,
     $b$  if me is null then return v; end if;$b$),
    ('public.clinic_finance_peer_handover(text,jsonb,uuid)',
     $a$  if clinic_finance.blind_on() or jsonb_typeof(v) is distinct from 'object' then return v; end if;$a$,
     $b$  if p_action = 'options' and jsonb_typeof(v->'shift') = 'object' and clinic_finance.sees_expected((v->'shift'->>'id')::uuid) then
    v := jsonb_set(v, '{shift,expected}', to_jsonb(greatest(0, clinic_finance.shift_available((v->'shift'->>'id')::uuid) - clinic_finance.platform_share_next((v->'shift'->>'id')::uuid)))); end if;
  if clinic_finance.blind_on() or jsonb_typeof(v) is distinct from 'object' then return v; end if;$b$),
    ('public.clinic_reception_shift_handovers(uuid[])',
     $a$  if clinic_finance.blind_on() or jsonb_typeof(v) is distinct from 'array' then return v; end if;$a$,
     $b$  if jsonb_typeof(v) is distinct from 'array' then return v; end if;$b$),
    ('public.clinic_reception_shift_handovers(uuid[])',
     $a$    if jsonb_typeof(s->'items') = 'array' then$a$,
     $b$    if jsonb_typeof(s->'items') = 'array' and (not clinic_finance.blind_on() or clinic_finance.sees_expected(nullif(s->>'shift_id', '')::uuid)) then$b$),
    ('clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)',
     $a$case when manager or not blind then jsonb_build_object('opening_book'$a$,
     $b$case when manager or not blind or clinic_finance.sees_expected(fs.id) then jsonb_build_object('opening_book'$b$)) t(sig, a, b)
  loop
    if to_regprocedure(x.sig) is null then raise exception 'مش موجودة: %', x.sig; end if;
    d := pg_get_functiondef(x.sig::regprocedure); n := (length(d) - length(replace(d, x.a, ''))) / length(x.a);
    if n <> 1 then raise exception 'anchor in % found % times (md5 %): the live body changed, nothing applied', x.sig, n, md5(d); end if;
    insert into clinic_finance.show_expected_saved_defs(sig, def) values (x.sig, d) on conflict (sig) do nothing;
    execute replace(d, x.a, x.b);
  end loop;
end $$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
