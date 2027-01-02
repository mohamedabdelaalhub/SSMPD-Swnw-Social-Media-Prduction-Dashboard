-- LIVE DRY-RUN of 20270103800000_simple_shifts_amounts_visible.sql — everything ROLLS BACK. PASS/FAIL only: no names, no real figures.
-- Run the WHOLE file as postgres, before the apply. Every simple-shifts file up to 20261223233000 must already be live.
-- Throwaway people and drawers only. The simple-shifts switch changes inside this transaction only; the blind-count setting is only read.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
-- >>> body 20270103800000 >>>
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
-- <<< body 20270103800000 <<<
-- one call exactly as the browser makes it, signed in as that person
create function pg_temp.as_(p_admin uuid, p_sql text, a1 text, a2 jsonb) returns jsonb language plpgsql as $f$
declare u text; v jsonb;
begin
  select user_id::text into u from public.admins where id = p_admin;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
  begin execute p_sql into v using a1, a2, gen_random_uuid();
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
do $$ declare b0 uuid; g uuid; blind0 boolean; b1 boolean; b2 boolean; a1 record; a2 record; s uuid; t uuid; s2 uuid; e uuid; h uuid; v jsonb; q jsonb; x clinic_finance.shifts%rowtype;
  hin constant text := 'select public.clinic_finance_hand_in($1, $2, $3)'; ph constant text := 'select public.clinic_finance_peer_handover($1, $2, $3)';
  day constant date := (now() at time zone 'Africa/Cairo')::date;
begin
  select r.branch_id into b0 from clinic_finance.registers r where clinic_finance.hand_in_drawer(r.id) order by r.created_at, r.id limit 1;
  select * into a1 from pg_temp.drawer(b0); select * into a2 from pg_temp.drawer(b0);
  insert into public.admin_branches(admin_id, branch_id) values (a1.who, a1.br), (a2.who, a2.br) on conflict do nothing;
  insert into clinic_finance.hand_in_receivers(branch_id, receiver_admin, receiver_register) values (a1.br, a2.who, a2.reg)
    on conflict (branch_id) do update set receiver_admin = excluded.receiver_admin, receiver_register = excluded.receiver_register, deputy_admin = null, deputy_register = null;
  -- the manual setting stays as it is when the switch goes ON or OFF, whichever way it stands
  select enabled into blind0 from clinic_finance.blind_count_settings where id;
  update clinic_finance.simple_shift_settings set enabled = true where id; select enabled into b1 from clinic_finance.blind_count_settings where id;
  update clinic_finance.simple_shift_settings set enabled = false where id; select enabled into b2 from clinic_finance.blind_count_settings where id;
  insert into t_res values ('02 the switch leaves the manual blind-count setting alone', b1 is not distinct from blind0 and b2 is not distinct from blind0, format('before %s, on %s, off %s', blind0, b1, b2));
  update clinic_finance.simple_shift_settings set enabled = true where id;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (a1.reg, a1.who, gen_random_uuid(), 0, now() - interval '2 hours') returning id into s;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (a2.reg, a2.who, gen_random_uuid(), 0, now() - interval '2 hours') returning id into t;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by, created_at) values ('dry_run', gen_random_uuid(), 'dry-run collect', s, a1.who, now() - interval '1 hour') returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 100, 0), (e, '4110', 0, 100);
  v := pg_temp.as_(a1.who, hin, 'state', '{}');
  insert into t_res values ('01 the cashier sees what should be in the drawer', (v->'shift'->>'expected')::numeric = 100, coalesce(v->>'error', v->'shift'->>'expected'));
  v := pg_temp.as_(a1.who, ph, 'options', '{}');
  insert into t_res values ('03 the old window shows it too', blind0 or (v->'shift'->>'expected')::numeric = 100 and v->'shift' ? 'available', coalesce(v->>'error', v->'shift'->>'expected', 'blind on'));
  v := pg_temp.as_(a1.who, 'select public.clinic_finance_money_holders($1, $2) where $3 is not null', 'list', '{}'); q := pg_temp.as_(a1.who, 'select public.clinic_finance_safes($1, $2, $3)', 'list', '{}');
  insert into t_res values ('04 reception still cannot open the management screens', v ? 'error' and coalesce(jsonb_array_length(q->'safes'), 0) = 0, coalesce(v->>'error', 'opened'));
  v := pg_temp.as_(a1.who, ph, 'request', jsonb_build_object('from_shift', s, 'to_shift', t, 'amount', 10)); h := (v->>'id')::uuid;
  q := pg_temp.as_(a2.who, ph, 'inbox', '{}');
  insert into t_res values ('05 a handover: the colleague sees the amount before counting', jsonb_array_length(q->'incoming') = 1 and (blind0 or (q->'incoming'->0->>'amount')::numeric = 10),
    coalesce(v->>'error', q->>'error', 'ok'));
  v := pg_temp.as_(a1.who, hin, 'state', '{}');
  insert into t_res values ('06 what is already on its way is not counted', (v->'shift'->>'expected')::numeric = 90, coalesce(v->>'error', v->'shift'->>'expected'));
  v := pg_temp.as_(a1.who, hin, 'send', jsonb_build_object('shift_id', s, 'amount', 100, 'seen', 100));
  q := pg_temp.as_(a1.who, hin, 'send', jsonb_build_object('shift_id', s, 'amount', 80, 'seen', 90)); select * into x from clinic_finance.shifts where id = s;
  insert into t_res values ('07 an old figure or an unconfirmed difference: asked again, nothing recorded', v->>'status' = 'changed' and (v->>'expected')::numeric = 90 and q->>'status' = 'differs' and x.status = 'open' and x.ended_at is null
    and not exists (select 1 from clinic_finance.hand_in_counts where shift_id = s) and (select status from clinic_finance.peer_handovers where id = h) = 'pending', coalesce(v->>'error', q->>'error', concat_ws('/', v->>'status', q->>'status')));
  v := pg_temp.as_(a1.who, hin, 'send', jsonb_build_object('shift_id', s, 'amount', 80, 'seen', 90, 'sure', true)); q := pg_temp.as_(a2.who, hin, 'inbox', '{}');
  insert into t_res values ('08 confirmed: sent, and the receiver sees what was handed over', v->>'status' = 'sent' and (select expected_amount from clinic_finance.hand_ins where shift_id = s) = 90 and jsonb_array_length(q->'incoming') = 2
    and (select sum((z->>'amount')::numeric) from jsonb_array_elements(q->'incoming') z) = 90, coalesce(v->>'error', q->>'error', v->>'status'));
  -- the management screens with the caller as the receiver of this branch: the one who used to get «مخفي»
  select a.id into g from public.admins a where a.role = 'super_admin' and a.active and a.user_id is not null order by a.id limit 1;
  update clinic_finance.hand_in_receivers set deputy_admin = g, deputy_register = (select m.id from clinic_finance.registers m where m.treasury_kind = 'main' order by m.branch_id is not distinct from a1.br desc, m.created_at limit 1) where branch_id = a1.br;
  v := pg_temp.as_(g, 'select public.clinic_finance_money_holders($1, $2) where $3 is not null', 'list', '{}');
  insert into t_res values ('11 who holds money: every amount and the total', v->>'total' is not null and jsonb_array_length(v->'items') > 0 and not exists (select 1 from jsonb_array_elements((v->'items') || (v->'working')) z where z->>'amount' is null), coalesce(v->>'error', 'ok'));
  v := pg_temp.as_(g, 'select public.clinic_finance_cash_on_way() where $1 is not null and $2 is not null and $3 is not null', 'x', '{}');
  insert into t_res values ('12 cash on its way: the figure', v->>'amount' is not null and (v->>'count')::int > 0, coalesce(v->>'error', 'ok'));
  v := pg_temp.as_(g, 'select public.clinic_finance_safes($1, $2, $3)', 'list', '{}');
  insert into t_res values ('13 the safes: the balance always, and the figure to compare with for whoever counts', jsonb_array_length(v->'safes') > 0 and not exists (select 1 from jsonb_array_elements(v->'safes') z where z->>'balance' is null or (z->>'can_count')::boolean and z->>'expected' is null),
    coalesce(v->>'error', concat(jsonb_array_length(v->'safes'), ' safes')));
  v := pg_temp.as_(g, 'select public.clinic_finance_main_count_status() where $1 is not null and $2 is not null and $3 is not null', 'x', '{}');
  insert into t_res values ('14 the main count: the book cash while it is open', not v ? 'error' and (jsonb_typeof(v->'open_shift') is distinct from 'object' or v->>'expected' is not null), coalesce(v->>'error', jsonb_typeof(v->'open_shift')));
  v := pg_temp.as_(a2.who, hin, 'receive', jsonb_build_object('id', (select id from clinic_finance.hand_ins where shift_id = s), 'amount', 80));
  insert into t_res values ('09 the difference waits for a decision', v->>'status' = 'received' and (select difference from clinic_finance.cash_cases where shift_id = s) = -10, coalesce(v->>'error', v->>'status'));
  -- yesterday's shift, closed without a count
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (a1.reg, a1.who, gen_random_uuid(), 0, now() - interval '30 hours') returning id into s2;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by, created_at) values ('dry_run', gen_random_uuid(), 'dry-run collect', s2, a1.who, now() - interval '29 hours') returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 30, 0), (e, '4110', 0, 30);
  perform clinic_finance.simple_shift_auto_close(s2); v := pg_temp.as_(a1.who, hin, 'state', '{}'); q := pg_temp.as_(a1.who, hin, 'send', jsonb_build_object('shift_id', s2, 'amount', 30, 'seen', 30));
  insert into t_res values ('10 the late count shows it too', (v->'uncounted'->0->>'expected')::numeric = 30 and q->>'status' = 'sent', coalesce(v->>'error', q->>'error', q->>'status'));
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
