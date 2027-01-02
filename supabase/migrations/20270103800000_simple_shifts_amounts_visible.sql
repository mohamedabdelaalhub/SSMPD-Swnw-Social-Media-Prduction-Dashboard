-- Simple shifts, step 12: nobody's amount is hidden (owner 2026-12-23 «خلّي المبلغ المتوقع يظهر للكاشير وقت التسليم», then «موضوع المبلغ اللي بيختفي دا قلتلك كذا مرة
-- ما تعملوش»). It replaces every «counts blind» rule of steps 1–8. Who may OPEN a screen does not change here; only what an open screen shows.
--   1. The switch leaves the manual «العدّ الأعمى» setting alone, ON or OFF: the trigger simple_shifts_blind goes. The setting itself, its button and the older
--      screens that follow it are not touched (it is OFF on live since 2026-12-18).
--   2. clinic_finance_hand_in('state')  adds shift.expected and uncounted[].expected: exactly what «سلّمت الفلوس» will compare the count with
--        (drawer cash − handovers nobody confirmed yet − the platform share that leaves first). mine[] carries expected while the count can still be fixed.
--        ('inbox') adds amount: what the giver counted and handed over. unconfirmed_in_rows = the same for handovers waiting for the cashier.
--   3. clinic_finance_hand_in('send') from a screen that showed the figure sends it back as p.seen: a movement in between answers {status:'changed', expected} and a count
--        that differs without p.sure answers {status:'differs', expected}; both record nothing. Without p.seen (an older screen) the single recount works as before.
--        A difference is still only recorded, never accepted by itself.
--   4. clinic_finance_money_holders, clinic_finance_cash_on_way: the amounts and the total, always.
--   5. clinic_finance_safes: the balance, the waiting difference and «دفتر الأيام» for the person who counts too, and expected = what the count is compared with.
--        ('count') takes p.seen / p.sure like 3. Who decides does not change: neither the counter nor the holder, and no decision button for whoever may count that safe.
--   6. clinic_finance_main_count_status adds expected: the book cash of the open main shift, the figure «جرد الخزينة الرئيسية» compares with.
--   7. clinic_finance_peer_handover('options') adds shift.expected for the end-of-shift count of the old window (it follows the manual setting like the rest of that window).
--   8. «استلمت كاش قبل الخدمة» opens the shift by itself while the switch is ON, as a receipt does (2027-01-02: with «التسجيل عند إنهاء الزيارة» it is the first money
--        of the day). Taking it, or turning it into a receipt, never uses a shift left open from another work day: that one closes without a count first. OFF: as before.
-- Reading only, except for 8 and that a count screen may ask once more: no count, shift, hand-in, case or entry is changed by this file, and neither setting is touched.
-- Bodies are patched at anchors found exactly once, otherwise nothing is applied; the old ones are in clinic_finance.show_expected_saved_defs.
-- Rollback: supabase/rollbacks/20270103800000_simple_shifts_amounts_visible.rollback.sql — live dry-run: tests/simple-shifts-show-expected-live-rollback.sql
begin;
set local lock_timeout = '5s';

-- >>> body >>>
do $$ begin
  if to_regclass('clinic_finance.show_expected_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.send_advance_saved_defs') is null or to_regprocedure('clinic_finance.blind_on()') is null or to_regprocedure('clinic_finance.simple_shifts_blind()') is null then
    raise exception 'طبّق ملف «سلّمت الفلوس» مع كاش قبل الخدمة (20261223233000) الأول'; end if;
  if clinic_finance.simple_shifts_on() then raise exception 'الورديات البسيطة شغّالة. ارجع للنظام القديم الأول عشان إعداد «العدّ الأعمى» يرجع زي ما كان'; end if;
end $$;

create table clinic_finance.show_expected_saved_defs (sig text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.show_expected_saved_defs enable row level security;
revoke all on clinic_finance.show_expected_saved_defs from public, anon, authenticated;

-- the switch no longer touches «العدّ الأعمى»; the column blind_before stays, empty
drop trigger simple_shifts_blind on clinic_finance.simple_shift_settings;
drop function clinic_finance.simple_shifts_blind();

-- the platform share platform_share_out() would take from this drawer now. cash_limit already leaves out money on its way (20261224300000), exactly as it does
-- at the hand-in itself, when that money has left the drawer: it is not subtracted a second time here
create function clinic_finance.platform_share_next(p_shift uuid) returns numeric language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s clinic_finance.shifts%rowtype; due numeric;
begin
  if to_regprocedure('clinic_finance.platform_share_due(uuid)') is null or to_regprocedure('clinic_finance.platform_custody_register()') is null then return 0; end if;
  select * into s from clinic_finance.shifts where id = p_shift;
  if s.id is null or s.status <> 'open' or s.ended_at is not null or s.is_main or not clinic_finance.hand_in_drawer(s.register_id) then return 0; end if;
  if clinic_finance.platform_custody_register() is null then return 0; end if;
  select coalesce(sum(x.due), 0) into due from clinic_finance.platform_share_due(s.register_id) x where x.due > 0;
  return least(due, clinic_finance.cash_limit(s.id));
end $$;
revoke all on function clinic_finance.platform_share_next(uuid) from public, anon, authenticated;

-- «سلّمت الفلوس»: what the count will be compared with. A shift closed without a count: all of its cash, as in hand_in_late
create function clinic_finance.hand_in_expected(p_shift uuid) returns numeric language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from clinic_finance.uncounted_closes where shift_id = p_shift) then return clinic_finance.shift_cash(p_shift); end if;
  return round(clinic_finance.shift_cash(p_shift) - clinic_finance.shift_in_transit(p_shift) - clinic_finance.platform_share_next(p_shift), 2);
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
    ('clinic_finance.clinic_finance_hand_in_before_parts(text,jsonb,uuid)',
     $a$clinic_finance.hand_in_name(y.giver_id), 'sent_at', y.sent_at,$a$,
     $b$clinic_finance.hand_in_name(y.giver_id), 'amount', y.sent_amount, 'sent_at', y.sent_at,$b$),
    ('clinic_finance.clinic_finance_hand_in_before_late(text,jsonb,uuid)',
     $a$clinic_finance.hand_in_name(y.giver_id), 'sent_at', y.sent_at,$a$,
     $b$clinic_finance.hand_in_name(y.giver_id), 'amount', y.sent_amount, 'sent_at', y.sent_at,$b$),
    ('clinic_finance.clinic_finance_hand_in_before_late(text,jsonb,uuid)',
     $a$      'unconfirmed_in', coalesce(($a$,
     $b$      'unconfirmed_in_rows', coalesce((select jsonb_agg(jsonb_build_object('name', clinic_finance.hand_in_name(f.cashier_id), 'amount', h.amount) order by h.created_at)
          from clinic_finance.peer_handovers h join clinic_finance.shifts f on f.id = h.from_shift where h.to_shift = sid and h.status = 'pending'), '[]'::jsonb),
      'unconfirmed_in', coalesce(($b$),
    ('public.clinic_finance_money_holders(text,jsonb)',
     $a$i.kind not in ('platform', 'remainder') and (me = i.giver or me is not distinct from i.receiver or i.branch_id = any(counter)) as hid$a$,
     $b$false as hid$b$),
    ('public.clinic_finance_money_holders(text,jsonb)',
     $a$me = s.cashier_id or s.branch_id = any(counter),$a$,
     $b$false,$b$),
    ('public.clinic_finance_cash_on_way()',
     $a$case when not hid then round(amt, 2) end$a$,
     $b$round(amt, 2)$b$),
    ('public.clinic_finance_safes(text,jsonb,uuid)',
     $a$'can_book', boss and not q.cnt,$a$,
     $b$'can_book', boss,$b$),
    ('public.clinic_finance_safes(text,jsonb,uuid)',
     $a$'balance', case when boss and not q.cnt then clinic_finance.treasury_balance(q.register_id) end,$a$,
     $b$'balance', clinic_finance.treasury_balance(q.register_id),
        'expected', case when q.cnt then round(case when q.shift_id is null then clinic_finance.treasury_balance(q.register_id) else clinic_finance.shift_available(q.shift_id) end, 2) end,$b$),
    ('public.clinic_finance_safes(text,jsonb,uuid)',
     $a$when q.last_status = 'waiting' and boss and not q.cnt then$a$,
     $b$when q.last_status = 'waiting' then$b$),
    ('public.clinic_finance_safes(text,jsonb,uuid)',
     $a$'can_decide', reviewer and me <> w.counted_by$a$,
     $b$'can_decide', reviewer and not q.cnt and me <> w.counted_by$b$),
    ('public.clinic_finance_safes(text,jsonb,uuid)',
     $a$    if clinic_finance.safe_counter(z.main, z.branch_id, z.holder) then raise exception 'إنت اللي بتعدّ الخزنة دي، فالأرقام مخفية عنك' using hint = 'blind'; end if;
$a$,
     ''),
    ('public.clinic_finance_safes(text,jsonb,uuid)',
     $a$    if st = 'waiting' and not exists (select 1 from clinic_finance.safe_counts c$a$,
     $b$    if p ? 'seen' and clinic_finance.hand_in_doubt(p, amt, expected) is not null then
      return jsonb_build_object('status', clinic_finance.hand_in_doubt(p, amt, expected), 'expected', expected); end if;
    if not p ? 'seen' and st = 'waiting' and not exists (select 1 from clinic_finance.safe_counts c$b$),
    ('public.clinic_finance_main_count_status()',
     $a$  return v;$a$,
     $b$  if jsonb_typeof(v->'open_shift') = 'object' then v := v || jsonb_build_object('expected', round(clinic_finance.shift_cash((v->'open_shift'->>'id')::uuid), 2)); end if;
  return v;$b$),
    -- cash taken before the service is the first money of most days: it opens the shift by itself like a receipt, and never goes on a shift of another day
    (case when to_regprocedure('ro_inner.clinic_reception_holds(uuid,text,jsonb,uuid)') is not null then 'ro_inner' else 'public' end || '.clinic_reception_holds(uuid,text,jsonb,uuid)',
     $a$    if v_sh.id is null then raise exception 'افتح ورديتك الأول — الفلوس بتبقى معاك على ورديتك'$a$,
     $b$    if clinic_finance.simple_shifts_on() then v_sh := clinic_reception.advance_shift(p_workspace); end if;
    if v_sh.id is null then raise exception 'افتح ورديتك الأول — الفلوس بتبقى معاك على ورديتك'$b$),
    ('clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)',
     $a$f.id = v_sh.finance_shift_id and (f.status <> 'open' or f.ended_at is not null)$a$,
     $b$f.id = v_sh.finance_shift_id and (f.status <> 'open' or f.ended_at is not null or clinic_reception.business_day(f.opened_at) < clinic_reception.business_day(now()))$b$),
    ('public.clinic_finance_peer_handover(text,jsonb,uuid)',
     $a$  if clinic_finance.blind_on() or jsonb_typeof(v) is distinct from 'object' then return v; end if;$a$,
     $b$  if clinic_finance.blind_on() or jsonb_typeof(v) is distinct from 'object' then return v; end if;
  if p_action = 'options' and jsonb_typeof(v->'shift') = 'object' then
    v := jsonb_set(v, '{shift,expected}', to_jsonb(greatest(0, clinic_finance.shift_available((v->'shift'->>'id')::uuid) - clinic_finance.platform_share_next((v->'shift'->>'id')::uuid)))); end if;$b$)) t(sig, a, b)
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
-- <<< body <<<

commit;
