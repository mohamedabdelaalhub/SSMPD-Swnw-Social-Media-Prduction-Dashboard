-- LIVE DRY-RUN: one whole day of the reception with BOTH new ways on — simple shifts (20270103800000) and «التسجيل عند إنهاء الزيارة». Everything ROLLS BACK.
-- PASS/FAIL only, no names, no real figures. Run the WHOLE file as postgres BEFORE the apply (it carries the migration body). If the migration is already applied,
-- delete the block between the two «body» lines. ONLY WHEN THE DESK IS QUIET: it holds the finance day lock while it runs (row 30 prints the seconds; limit 60).
-- A throwaway branch with its own main safe, four drawers and five throwaway people, one throwaway doctor, services and patients (all invented). Every step goes through
-- the call the screen makes, signed in as that person. Every guard stays on. Both switches change inside this transaction only. Nobody's real shift is closed or counted
-- here: the automatic close is called for the throwaway shifts alone.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _was on commit drop as select (select count(*) from clinic_finance.shifts where status = 'open') open_, (select enabled from clinic_finance.blind_count_settings where id) blind;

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

create function pg_temp.rpc(p_who uuid, p_sql text, p_action text, p jsonb, p_token uuid, p_ws uuid default null) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p_action, p, p_token, p_ws;
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
-- one open visit with one waiting service of the throwaway doctor
create function pg_temp.open_visit(p_ws uuid, p_by uuid, p_prov uuid, p_svc uuid, p_n int, out pt uuid, out vi uuid, out od uuid) language plpgsql as $f$
declare ap uuid; t0 timestamptz := ((current_date - 40)::timestamp + make_interval(mins => 180 + p_n * 30)) at time zone 'Africa/Cairo'; begin
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (p_ws, 'ZZ-DAY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة يتلغي', '', p_by) returning id into pt;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by) values (p_ws, pt, p_prov, p_svc, t0, t0 + interval '10 minutes', 'arrived', p_by) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (p_ws, ap, pt, 'open', p_by, now()) returning id into vi;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
    select p_ws, vi, s.id, p_prov, s.price, to_jsonb(s), 'ordered', p_by from clinic_reception.services s where s.id = p_svc returning id into od;
end $f$;
-- what the throwaway staff touched outside their own drawers: must be nothing
create function pg_temp.outside(p_regs uuid[], p_who uuid[]) returns int language sql as $f$ select (
  (select count(*) from clinic_finance.entries e left join clinic_finance.shifts s on s.id = e.shift_id where e.created_by = any(p_who) and e.shift_id is not null and not coalesce(s.register_id = any(p_regs), false))
  + (select count(*) from clinic_finance.shifts s where s.cashier_id = any(p_who) and not s.register_id = any(p_regs))
  + (select count(*) from clinic_finance.uncounted_closes u where not u.register_id = any(p_regs) and u.closed_at >= now()))::int $f$;

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; ws uuid; br uuid := gen_random_uuid(); who uuid[] := '{}'; us uuid[] := '{}'; regs uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid()]; lbr uuid;
  roles constant text[] := array['reception', 'reception', 'reception', 'financial_manager', 'super_admin', 'reception'];   -- 1, 2 cashiers; 3 the receiver (own drawer); 4 the deputy, holds the main safe; 5 management; 6 a cashier of the real branch (the doctor is paid from a drawer of the reception's own branch)
  u uuid; g uuid; i int; acct text; pre text; prov uuid; svc uuid; svc2 uuid; dk constant text := 'day-' || left(gen_random_uuid()::text, 8); a record; b record; c record; fv record; n int; n2 int; s0 uuid; s1 uuid; s2 uuid; s3 uuid; sx uuid; e uuid;
  v jsonb; w jsonb; x jsonb; y jsonb; z jsonb; h1 uuid; h2 uuid; h3 uuid; ev text; cash0 numeric; txt text; blind0 boolean;
  hin constant text := 'select public.clinic_finance_hand_in($1, $2, $3) where $4 is null';
  ens constant text := 'select public.clinic_finance_shift_ensure($3) where $1 is null or $2 is null or $4 is null or true';
  hol constant text := 'select public.clinic_reception_holds($4, $1, $2, $3)';
  desk constant text := 'select to_jsonb(public.clinic_reception_command($4, $1, $2, $3))';
  spend constant text := 'select public.clinic_finance_shift_expense($1, $2) where $3 is null and $4 is null';
  peer constant text := 'select public.clinic_finance_peer_handover($1, $2, $3) where $4 is null';
  pay constant text := 'select public.clinic_reception_doctor_payout($1, $2, $3) where $4 is null';
  hold_ constant text := 'select public.clinic_finance_money_holders($1, $2) where $3 is null and $4 is null';
  way constant text := 'select public.clinic_finance_cash_on_way() where $1 is null and $2 is null and $3 is null and $4 is null';
  safes constant text := 'select public.clinic_finance_safes($1, $2, $3) where $4 is null';
  mstat constant text := 'select public.clinic_finance_main_count_status() where $1 is null and $2 is null and $3 is null and $4 is null';
  mcount constant text := 'select to_jsonb(public.clinic_finance_main_count($2, $1, $3)) where $4 is null';
  shift_ constant text := 'select to_jsonb(public.clinic_booking_shift($1, $2, $3)) where $4 is null';
  old_ constant text := 'select to_jsonb(public.clinic_finance_treasury_command($1, $2, $3)) where $4 is null';
  sw constant text := 'select public.clinic_finance_simple_shifts_switch($1) where $2 is null and $3 is null and $4 is null';
begin
begin
  select id, clinic_finance.ws_branch(id) into ws, lbr from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select blind into blind0 from _was;
  insert into public.inventory_branches(id, name) values (br, 'فرع تجربة يتلغي ' || left(br::text, 8));
  select 'Z' || chr(65 + q) || chr(65 + r) into pre from generate_series(25, 0, -1) q, generate_series(25, 0, -1) r where not exists (select 1 from public.branch_settings k where k.doc_prefix = 'Z' || chr(65 + q) || chr(65 + r)) limit 1;
  insert into public.branch_settings(branch_id, doc_prefix) values (br, pre);
  for i in 1..6 loop
    u := gen_random_uuid(); us := us || u;
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'day-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'day-' || left(u::text, 8) || '@invalid.test', (array['كاشير تجربة أول', 'كاشير تجربة تاني', 'مستلم تجربة', 'نايب تجربة', 'إدارة تجربة', 'كاشير تجربة تالت'])[i], roles[i], true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, case when i = 6 then lbr else br end) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i not in (4, 5) then array['view', 'book', 'execute', 'collect'] else array['view'] end) on conflict do nothing;
    if i in (4, 5) then
      insert into public.admin_active_branch(admin_id, branch_id) values (g, br) on conflict (admin_id) do update set branch_id = excluded.branch_id;
      insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (g, 'accounting', true, true, true, false) on conflict do nothing; end if;
  end loop;
  at := 'drawers';
  for i in reverse 5..1 loop
    loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts k where k.code = acct); end loop;
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'DAY dry-run (rollback) ' || i, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
      values (regs[i], 'DAY dry-run (rollback) ' || regs[i], 0, who[4], case when i = 4 then 'main' else 'collection' end, acct, who[case when i = 5 then 6 else i end], case when i < 4 then regs[4] when i = 5 then (select m.id from clinic_finance.registers m where m.treasury_kind = 'main' and m.branch_id = lbr order by m.created_at limit 1) end, case when i = 5 then lbr else br end);
  end loop;
  insert into clinic_finance.hand_in_receivers(branch_id, receiver_admin, receiver_register, deputy_admin, deputy_register) values (br, who[3], regs[3], who[4], regs[4]);
  insert into clinic_reception.providers(workspace_id, name, department, branch, doctor_key) values (ws, 'طبيب تجربة يتلغي', 'تجربة', 'تجربة', dk) returning id into prov;
  insert into clinic_reception.services(workspace_id, code, name, department, price, minutes) values (ws, 'ZZ-' || left(gen_random_uuid()::text, 8), 'خدمة تجربة يتلغي', 'تجربة', 200, 10) returning id into svc;
  insert into clinic_reception.services(workspace_id, code, name, department, price, minutes) values (ws, 'ZZ-' || left(gen_random_uuid()::text, 8), 'خدمة تجربة تانية', 'تجربة', 70, 10) returning id into svc2;
  insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, payload, created_by, token, status)
    select dk, 'طبيب تجربة يتلغي', k.code, current_date - 60, current_date + 60, 50, 'performed', 'service', 'none', 'proportional_revenue', 'DAY dry-run', '{}', who[5], gen_random_uuid(), 'active' from clinic_reception.services k where k.id in (svc, svc2);
  ev := us[1]::text || '/day-dry-run.jpg'; insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', ev);

  -- the second cashier's shift of yesterday was left open with 40 in it, from the OLD way: opened before the switch
  at := 'yesterday';
  v := pg_temp.rpc(who[2], shift_, 'open', jsonb_build_object('register_id', regs[2]), gen_random_uuid()); if v ? 'error' then raise exception 'old open: %', v->>'error'; end if;
  select id into s0 from clinic_finance.shifts where register_id = regs[2]; update clinic_finance.shifts set opened_at = now() - interval '26 hours' where id = s0;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by, created_at) values ('dry_run', gen_random_uuid(), 'dry-run collect', s0, who[2], now() - interval '25 hours') returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 40, 0), (e, '4110', 0, 40);

  at := '01 switch';
  -- exactly what the switch-on file does, as the system: no login
  update clinic_finance.simple_shift_settings set enabled = true, updated_by = null, updated_at = now() where id and not enabled; get diagnostics n = row_count;
  insert into public.org_audit(actor_id, table_name, action, record_id, before_data, after_data) values (null, 'clinic_finance.simple_shift_settings', 'simple_shifts_on', 'dry-run', '{}', '{}');
  res := res || jsonb_build_array(jsonb_build_array('01 switched ON as the system; blind count stays as it was (OFF); nobody''s open shift is touched',
    n = 1 and clinic_finance.simple_shifts_on() and not blind0 and (select enabled from clinic_finance.blind_count_settings where id) is not distinct from blind0 and (select status = 'open' from clinic_finance.shifts where id = s0)
    and not exists (select 1 from clinic_finance.simple_shifts_checks() k where k.level = 'stop' and br::text = any(k.names)), concat_ws(' / ', n, 'blind ' || blind0)));
  execute 'create or replace function clinic_reception.post_at_finish_on() returns boolean language sql stable as $x$ select true $x$';   -- this transaction only
  -- «real» ledger cash of these four places: nothing is made or lost by moving it
  at := '02 first receipt opens';
  v := pg_temp.rpc(who[1], ens, 'x', '{}', gen_random_uuid()); w := pg_temp.rpc(who[1], ens, 'x', '{}', gen_random_uuid());
  s1 := (v->>'shift_id')::uuid; perform clinic_reception.sync_native_links(ws);
  res := res || jsonb_build_array(jsonb_build_array('02 the first payment opens the shift by itself, once', (v->>'opened')::boolean and not (w->>'opened')::boolean and w->>'shift_id' = s1::text and (select count(*) from clinic_finance.shifts where register_id = regs[1]) = 1, concat_ws(' / ', v->>'error', w->>'error')));
  if s1 is null then raise exception 'not opened: %', v; end if;

  at := '03 before the service';
  select * into a from pg_temp.open_visit(ws, who[1], prov, svc, 1);
  v := pg_temp.rpc(who[1], hol, 'take', jsonb_build_object('patient_id', a.pt, 'visit_id', a.vi, 'amount', 200), gen_random_uuid(), ws);
  x := pg_temp.rpc(who[1], hin, 'state', '{}', null);
  res := res || jsonb_build_array(jsonb_build_array('03 200 taken before the service: on the cashier''s name, not in the drawer count; the screen says both', not v ? 'error' and (x#>>'{shift,expected}')::numeric = 0 and (x#>>'{advance,amount}')::numeric = 200,
    concat_ws(' / ', v->>'error', x->>'error', x#>>'{shift,expected}', x#>>'{advance,amount}')));
  at := '04 done'; select count(*) into n from clinic_finance.entries where created_by = any(who);
  v := pg_temp.rpc(who[1], desk, 'execute', jsonb_build_object('id', a.od, 'provider_id', prov, 'materials', '[]'::jsonb), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('04 the service is done: nothing posted yet, the drawer is still 0', coalesce((v->>'deferred')::boolean, false) and (select count(*) from clinic_finance.entries where created_by = any(who)) = n and clinic_finance.shift_available(s1) = 0, coalesce(v->>'error', 'kept')));
  at := '05 finish';
  v := pg_temp.rpc(who[1], desk, 'visit_close', jsonb_build_object('id', a.vi), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('05 «إنهاء الزيارة»: the service is posted, the 200 becomes a receipt in the same shift, nothing left on the name', (v->>'posted_at_finish')::int = 1 and (v#>>'{holds,converted}')::numeric = 200 and clinic_finance.shift_available(s1) = 200
    and clinic_reception.holds_of(who[1]) = 0 and clinic_reception.visit_owed(a.vi) = 0, concat_ws(' / ', v->>'error', (v->'holds')::text, clinic_finance.shift_available(s1))));

  at := '06 collect, spend, doctor';
  select * into b from pg_temp.open_visit(ws, who[1], prov, svc, 2);
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (ws, b.pt, b.vi, 'service', 300, 'تجربة — يتلغي') returning id into g;
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', b.pt, 'invoice_id', g, 'method', 'cash', 'amount', '300', 'reference', 'DAY-1', 'shift_id', (select id from clinic_reception.shifts where finance_shift_id = s1)), gen_random_uuid(), ws);
  w := pg_temp.rpc(who[1], spend, 'spend', jsonb_build_object('shift_id', s1, 'item', 'cleaning', 'amount', '150', 'reason', 'تجربة مصروف', 'receipt_path', ev, 'token', gen_random_uuid()), null);
  x := pg_temp.rpc(who[1], spend, 'spend', jsonb_build_object('shift_id', s1, 'item', 'tips', 'amount', '50', 'reason', 'تجربة إكرامية لعامل', 'token', gen_random_uuid()), null);
  res := res || jsonb_build_array(jsonb_build_array('06 300 more collected, 150 spent with its photo and 50 of tips without one: no approval, 300 in the drawer', not v ? 'error' and not w ? 'error' and not x ? 'error' and not coalesce((w->>'pending')::boolean, false) and not coalesce((x->>'pending')::boolean, false)
    and clinic_finance.shift_available(s1) = 300, concat_ws(' / ', v->>'error', w->>'error', x->>'error', clinic_finance.shift_available(s1))));
  at := '07 doctor';
  y := pg_temp.rpc(who[6], ens, 'x', '{}', gen_random_uuid()); sx := (y->>'shift_id')::uuid; perform clinic_reception.sync_native_links(ws);
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (ws, b.pt, b.vi, 'service', 250, 'تجربة — يتلغي') returning id into g;
  w := pg_temp.rpc(who[6], desk, 'collect', jsonb_build_object('patient_id', b.pt, 'invoice_id', g, 'method', 'cash', 'amount', '250', 'reference', 'DAY-5', 'shift_id', (select id from clinic_reception.shifts where finance_shift_id = sx)), gen_random_uuid(), ws);
  v := pg_temp.rpc(who[6], pay, 'request', jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'expected', 100), gen_random_uuid()); x := pg_temp.rpc(who[6], hin, 'state', '{}', null);
  res := res || jsonb_build_array(jsonb_build_array('07 the doctor''s 100 for the service posted at «إنهاء», at the system''s figure: paid at once from the drawer, no approval; 150 left and the count expects 150', v->>'status' = 'approved' and clinic_finance.shift_available(sx) = 150 and (x#>>'{shift,expected}')::numeric = 150,
    concat_ws(' / ', y->>'error', w->>'error', v->>'error', v->>'status', v->>'auto_reason', clinic_finance.shift_available(sx))));

  -- the second cashier comes in: yesterday's shift was never counted, and no 04:00 job ran
  at := '08 no 04:00 job';
  v := pg_temp.rpc(who[2], ens, 'x', '{}', gen_random_uuid()); s2 := (v->>'shift_id')::uuid; perform clinic_reception.sync_native_links(ws);
  x := pg_temp.rpc(who[2], hin, 'state', '{}', null);
  res := res || jsonb_build_array(jsonb_build_array('08 yesterday''s open shift (40) closes by itself at the first payment, without a count; today''s shift is new; the cashier is asked for the 40 first and sees the figure',
    (v->>'opened')::boolean and s2 <> s0 and (select status = 'submitted' and counted is null from clinic_finance.shifts where id = s0) and exists (select 1 from clinic_finance.uncounted_closes where shift_id = s0 and settled_at is null)
    and (x#>>'{uncounted,0,expected}')::numeric = 40 and (x#>>'{shift,expected}')::numeric = 0, concat_ws(' / ', v->>'error', x->>'error', x#>>'{uncounted,0,expected}', x#>>'{shift,expected}')));
  at := '09 zero limit';
  select * into c from pg_temp.open_visit(ws, who[2], prov, svc, 3);
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (ws, c.pt, c.vi, 'service', 120, 'تجربة — يتلغي') returning id into g;
  v := pg_temp.rpc(who[2], desk, 'collect', jsonb_build_object('patient_id', c.pt, 'invoice_id', g, 'method', 'cash', 'amount', '120', 'reference', 'DAY-2', 'shift_id', (select id from clinic_reception.shifts where finance_shift_id = s2)), gen_random_uuid(), ws);
  w := pg_temp.rpc(who[2], spend, 'status', '{}', null);
  res := res || jsonb_build_array(jsonb_build_array('09 THE OLD WARNING: after a close without a count the next shift may use ALL it collected (120, not 0), and the drawer''s book is 160 = 40 + 120', not v ? 'error' and clinic_finance.cash_limit(s2) = 120
    and clinic_finance.shift_available(s2) = 120 and (w->>'cash')::numeric = 120 and clinic_finance.treasury_balance(regs[2]) = 160, concat_ws(' / ', v->>'error', 'limit ' || clinic_finance.cash_limit(s2), 'screen ' || (w->>'cash'), 'book ' || clinic_finance.treasury_balance(regs[2]))));

  at := '10 a part to a colleague';
  v := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', s1, 'to_shift', s2, 'amount', 100), gen_random_uuid());
  select * into fv from pg_temp.open_visit(ws, who[1], prov, svc2, 4);
  w := pg_temp.rpc(who[1], hol, 'take', jsonb_build_object('patient_id', fv.pt, 'visit_id', fv.vi, 'amount', 70), gen_random_uuid(), ws);
  x := pg_temp.rpc(who[1], hin, 'state', '{}', null);
  res := res || jsonb_build_array(jsonb_build_array('10 100 on its way to a colleague and 70 taken for a visit not finished yet: the count expected is 200, and 70 is shown apart', not v ? 'error' and not w ? 'error' and (x#>>'{shift,expected}')::numeric = 200 and (x#>>'{advance,amount}')::numeric = 70,
    concat_ws(' / ', v->>'error', w->>'error', x#>>'{shift,expected}', x#>>'{advance,amount}')));
  at := '11 hand in'; u := gen_random_uuid();
  y := pg_temp.rpc(who[1], hin, 'send', jsonb_build_object('shift_id', s1, 'amount', 300, 'seen', 300), gen_random_uuid());
  v := pg_temp.rpc(who[1], hin, 'send', jsonb_build_object('shift_id', s1, 'amount', 200, 'seen', 200), u); w := pg_temp.rpc(who[1], hin, 'send', jsonb_build_object('shift_id', s1, 'amount', 200, 'seen', 200), u);
  select id into h1 from clinic_finance.hand_ins where shift_id = s1; select count(*) into n from clinic_finance.hand_ins where shift_id = s1;
  res := res || jsonb_build_array(jsonb_build_array('11 «سلّمت الفلوس»: an old figure is asked again and records nothing; 200 goes, pressed twice = once; the shift closes without waiting; the 70 stays on the name',
    y->>'status' = 'changed' and (y->>'expected')::numeric = 200 and v->>'status' = 'sent' and w->>'status' = 'sent' and n = 1 and (select status <> 'open' and ended_at is not null from clinic_finance.shifts where id = s1)
    and clinic_reception.holds_of(who[1]) = 70, concat_ws(' / ', y->>'error', y->>'status', v->>'error', v->>'status', w->>'status', n)));
  if h1 is null then raise exception 'no hand-in'; end if;
  at := '12 figures for everybody';
  v := pg_temp.rpc(who[3], hin, 'inbox', '{}', null); w := pg_temp.rpc(who[4], hold_, 'list', '{}', null); x := pg_temp.rpc(who[4], way, null, null, null); y := pg_temp.rpc(who[1], hin, 'receive', jsonb_build_object('id', h1, 'amount', 200), null);
  res := res || jsonb_build_array(jsonb_build_array('12 no hidden figure: the receiver sees 200 before counting, the deputy sees every amount and the total; the giver cannot receive their own',
    (select (q->>'amount')::numeric = 200 from jsonb_array_elements(v->'incoming') q where q->>'id' = h1::text) and w->>'total' is not null and not exists (select 1 from jsonb_array_elements(coalesce(w->'items', '[]') || coalesce(w->'working', '[]')) q where q->>'amount' is null)
    and x->>'amount' is not null and y ? 'error', concat_ws(' / ', v->>'error', w->>'error', x->>'error', coalesce(y->>'error', 'accepted'))));
  at := '13 receive';
  v := pg_temp.rpc(who[3], hin, 'receive', jsonb_build_object('id', h1, 'amount', 200), gen_random_uuid()); select id into s3 from clinic_finance.shifts where register_id = regs[3] and status = 'open';
  res := res || jsonb_build_array(jsonb_build_array('13 the receiver counts 200: received, the cashier''s shift is finished by itself, no approval, no difference; the 200 is in the receiver''s drawer', v->>'status' = 'received' and (select status = 'reviewed' from clinic_finance.shifts where id = s1)
    and not exists (select 1 from clinic_finance.cash_cases where shift_id = s1) and clinic_finance.shift_available(s3) = 200, concat_ws(' / ', v->>'error', v->>'status', (select status from clinic_finance.shifts where id = s1), clinic_finance.shift_available(s3))));
  at := '14 the part';
  v := pg_temp.rpc(who[2], hin, 'state', '{}', null);
  w := pg_temp.rpc(who[2], hin, 'receive', jsonb_build_object('id', (select id from clinic_finance.hand_in_parts where from_shift = s1), 'amount', 100), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('14 the 100 sent before closing is still confirmed by the colleague: 220 in their drawer', not w ? 'error' and clinic_finance.shift_available(s2) = 220, concat_ws(' / ', w->>'error', clinic_finance.shift_available(s2))));
  at := '15 old money first';
  y := pg_temp.rpc(who[2], hin, 'send', jsonb_build_object('shift_id', s2, 'amount', 220, 'seen', 220), gen_random_uuid());
  v := pg_temp.rpc(who[2], hin, 'send', jsonb_build_object('shift_id', s0, 'amount', 40, 'seen', 40), gen_random_uuid()); select id into h2 from clinic_finance.hand_ins where shift_id = s0;
  w := pg_temp.rpc(who[4], hin, 'receive', jsonb_build_object('id', h2, 'amount', 40), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('15 yesterday''s 40 is counted first (today''s count waits for it), the deputy takes it into the main safe; the next shift still has its 220', y->>'hint' = 'count_first' and v->>'status' = 'sent' and w->>'status' = 'received'
    and clinic_finance.cash_limit(s2) = 220 and clinic_finance.treasury_balance(regs[2]) = 220 and clinic_finance.treasury_balance(regs[4]) = 40, concat_ws(' / ', coalesce(y->>'error', 'accepted'), v->>'error', w->>'error', clinic_finance.cash_limit(s2), clinic_finance.treasury_balance(regs[2]))));
  at := '16 a difference';
  y := pg_temp.rpc(who[2], hin, 'send', jsonb_build_object('shift_id', s2, 'amount', 215, 'seen', 220), gen_random_uuid()); n := (select count(*) from clinic_finance.hand_ins where shift_id = s2);
  v := pg_temp.rpc(who[2], hin, 'send', jsonb_build_object('shift_id', s2, 'amount', 215, 'seen', 220, 'sure', true), gen_random_uuid()); select id into h3 from clinic_finance.hand_ins where shift_id = s2;
  res := res || jsonb_build_array(jsonb_build_array('16 215 against 220: asked once («الفرق 5»), nothing recorded; confirmed: sent', y->>'status' = 'differs' and n = 0 and v->>'status' = 'sent', concat_ws(' / ', y->>'error', y->>'status', v->>'error', v->>'status')));

  at := '17 OFF with money on its way';
  update clinic_finance.simple_shift_settings set enabled = false, updated_by = null, updated_at = now() where id and enabled;
  y := pg_temp.rpc(who[1], ens, 'x', '{}', gen_random_uuid());
  v := pg_temp.rpc(who[3], hin, 'receive', jsonb_build_object('id', h3, 'amount', 215), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('17 switched OFF while 215 is on its way: blind count still OFF, the receiver still takes it, one case of -5 for a decision', not clinic_finance.simple_shifts_on() and (select enabled from clinic_finance.blind_count_settings where id) is not distinct from blind0 and not (y->>'enabled')::boolean
    and v->>'status' = 'received' and (select difference = -5 from clinic_finance.cash_cases where shift_id = s2) and clinic_finance.shift_available(s3) = 415, concat_ws(' / ', y->>'error', v->>'error', clinic_finance.shift_available(s3))));
  at := '18 the old way';
  v := pg_temp.rpc(who[2], shift_, 'open', jsonb_build_object('register_id', regs[2]), gen_random_uuid()); select id into sx from clinic_finance.shifts where register_id = regs[2] and status = 'open'; perform clinic_reception.sync_native_links(ws);
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (ws, c.pt, c.vi, 'service', 30, 'تجربة — يتلغي') returning id into g;
  w := pg_temp.rpc(who[2], desk, 'collect', jsonb_build_object('patient_id', c.pt, 'invoice_id', g, 'method', 'cash', 'amount', '30', 'reference', 'DAY-3', 'shift_id', (select id from clinic_reception.shifts where finance_shift_id = sx)), gen_random_uuid(), ws);
  z := pg_temp.rpc(who[2], peer, 'options', '{}', null);
  x := pg_temp.rpc(who[2], old_, 'end_shift', jsonb_build_object('shift_id', sx, 'counts', '{"20": 1, "10": 1}'::jsonb), gen_random_uuid());
  y := pg_temp.rpc(who[4], old_, 'transfer_review', jsonb_build_object('id', (select id from clinic_finance.treasury_transfers where from_shift = sx), 'approve', true, 'counted', 30, 'note', 'عدّيت واستلمت'), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('18 the old way works after OFF: open, collect 30, its window shows 30, hand over, received; the undecided -5 takes nothing from it', not v ? 'error' and not w ? 'error' and (z#>>'{shift,expected}')::numeric = 30 and not x ? 'error' and not y ? 'error'
    and clinic_finance.treasury_balance(regs[4]) = 70 and not exists (select 1 from clinic_finance.cash_cases where shift_id = sx), concat_ws(' / ', v->>'error', w->>'error', z#>>'{shift,expected}', x->>'error', y->>'error', clinic_finance.treasury_balance(regs[4]))));

  at := '19 next day';
  update clinic_finance.simple_shift_settings set enabled = true, updated_by = null, updated_at = now() where id and not enabled;
  v := pg_temp.rpc(who[1], desk, 'execute', jsonb_build_object('id', fv.od, 'provider_id', prov, 'materials', '[]'::jsonb), gen_random_uuid(), ws);
  w := pg_temp.rpc(who[1], desk, 'visit_close', jsonb_build_object('id', fv.vi), gen_random_uuid(), ws);
  select id into sx from clinic_finance.shifts where register_id = regs[1] and status = 'open';
  res := res || jsonb_build_array(jsonb_build_array('19 ON again, next day: finishing that visit opens the cashier''s new shift by itself and the 70 from the name goes into it', not v ? 'error' and (w#>>'{holds,converted}')::numeric = 70 and sx <> s1 and clinic_finance.shift_available(sx) = 70 and clinic_reception.holds_of(who[1]) = 0,
    concat_ws(' / ', v->>'error', w->>'error', (w->'holds')::text, clinic_finance.shift_available(sx))));
  at := '20 the 04:00 close';
  update clinic_finance.shifts set opened_at = now() - interval '26 hours' where id = sx; select count(*) into n from clinic_finance.entries;
  i := clinic_finance.simple_shift_auto_close(sx)::int; s3 := sx;
  v := pg_temp.rpc(who[1], ens, 'x', '{}', gen_random_uuid()); sx := (v->>'shift_id')::uuid; perform clinic_reception.sync_native_links(ws);
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (ws, b.pt, b.vi, 'service', 25, 'تجربة — يتلغي') returning id into g;
  n2 := (select count(*) from clinic_finance.entries) - n;
  w := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', b.pt, 'invoice_id', g, 'method', 'cash', 'amount', '25', 'reference', 'DAY-4', 'shift_id', (select id from clinic_reception.shifts where finance_shift_id = sx)), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('20 what the 04:00 job does, on this one shift: closed without a count, no entry made; the next shift collects 25 and may use 25; the book is 95', i = 1 and n2 = 0 and not w ? 'error' and clinic_finance.cash_limit(sx) = 25 and clinic_finance.treasury_balance(regs[1]) = 95,
    concat_ws(' / ', i, n2, w->>'error', clinic_finance.cash_limit(sx), clinic_finance.treasury_balance(regs[1]))));
  v := pg_temp.rpc(who[1], hin, 'send', jsonb_build_object('shift_id', s3, 'amount', 70, 'seen', 70), gen_random_uuid()); w := pg_temp.rpc(who[1], hin, 'send', jsonb_build_object('shift_id', sx, 'amount', 25, 'seen', 25), gen_random_uuid());
  x := pg_temp.rpc(who[3], hin, 'receive', jsonb_build_object('id', (select id from clinic_finance.hand_ins where shift_id = s3), 'amount', 70), gen_random_uuid()); y := pg_temp.rpc(who[3], hin, 'receive', jsonb_build_object('id', (select id from clinic_finance.hand_ins where shift_id = sx), 'amount', 25), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('21 both are counted and received, each on its own: that drawer''s book is 0', x->>'status' = 'received' and y->>'status' = 'received' and clinic_finance.treasury_balance(regs[1]) = 0, concat_ws(' / ', v->>'error', w->>'error', x->>'error', y->>'error')));
  at := '22 finished by somebody else';
  select * into fv from pg_temp.open_visit(ws, who[1], prov, svc2, 5); n2 := (select count(*) from clinic_finance.shifts where register_id = regs[1] and status = 'open');
  v := pg_temp.rpc(who[1], hol, 'take', jsonb_build_object('patient_id', fv.pt, 'visit_id', fv.vi, 'amount', 70), gen_random_uuid(), ws);
  select id into sx from clinic_finance.shifts where register_id = regs[1] and status = 'open';
  y := pg_temp.rpc(who[2], ens, 'x', '{}', gen_random_uuid()); perform clinic_reception.sync_native_links(ws);
  w := pg_temp.rpc(who[2], desk, 'execute', jsonb_build_object('id', fv.od, 'provider_id', prov, 'materials', '[]'::jsonb), gen_random_uuid(), ws); x := pg_temp.rpc(who[2], desk, 'visit_close', jsonb_build_object('id', fv.vi), gen_random_uuid(), ws);
  n := (select count(*) from clinic_reception.pre_service_holds where visit_id = fv.vi and holder_id = who[1] and status = 'pending'); cash0 := clinic_finance.shift_available((y->>'shift_id')::uuid);
  z := pg_temp.rpc(who[1], hol, 'convert', jsonb_build_object('visit_id', fv.vi), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('22 no open shift: cash taken before the service opens it by itself. A colleague finishes the visit: the 70 stays on the name of the one who took it, nothing in the colleague''s drawer; the one who took it makes it a receipt in their own shift', not v ? 'error' and not w ? 'error' and not x ? 'error' and n2 = 0 and sx is not null and n = 1 and cash0 = 0
    and (z->>'converted')::numeric = 70 and clinic_finance.shift_available(sx) = 70 and clinic_reception.visit_owed(fv.vi) = 0, concat_ws(' / ', v->>'error', w->>'error', x->>'error', n, cash0, z->>'error', z->>'converted')));
  v := pg_temp.rpc(who[1], hin, 'send', jsonb_build_object('shift_id', sx, 'amount', 70, 'seen', 70), gen_random_uuid()); w := pg_temp.rpc(who[3], hin, 'receive', jsonb_build_object('id', (select id from clinic_finance.hand_ins where shift_id = sx), 'amount', 70), gen_random_uuid());
  x := pg_temp.rpc(who[2], hin, 'send', jsonb_build_object('shift_id', (y->>'shift_id')::uuid, 'amount', 0, 'seen', 0), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('23 that 70 is handed in and received; a day with no cash at all closes with 0 and waits for nobody', w->>'status' = 'received' and x->>'status' = 'sent' and (select status <> 'open' from clinic_finance.shifts where id = (y->>'shift_id')::uuid)
    and not exists (select 1 from clinic_finance.hand_ins where shift_id = (y->>'shift_id')::uuid and status = 'waiting'), concat_ws(' / ', v->>'error', w->>'error', x->>'error', (select status from clinic_finance.shifts where id = (y->>'shift_id')::uuid))));
  at := '24 the receiver hands in';
  select id into sx from clinic_finance.shifts where register_id = regs[3] and status = 'open'; v := pg_temp.rpc(who[3], hin, 'state', '{}', null);
  w := pg_temp.rpc(who[3], hin, 'send', jsonb_build_object('shift_id', sx, 'amount', 580, 'seen', 580), gen_random_uuid());
  x := pg_temp.rpc(who[4], hin, 'receive', jsonb_build_object('id', (select id from clinic_finance.hand_ins where shift_id = sx), 'amount', 580), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('24 the receiver''s own drawer (580) goes to the deputy, never to themselves; the main safe has 650', (v#>>'{shift,expected}')::numeric = 580 and v#>>'{receiver,name}' = 'نايب تجربة' and w->>'status' = 'sent' and x->>'status' = 'received' and clinic_finance.treasury_balance(regs[4]) = 650,
    concat_ws(' / ', v->>'error', v#>>'{shift,expected}', w->>'error', x->>'error', clinic_finance.treasury_balance(regs[4]))));
  at := '25 the main safe';
  v := pg_temp.rpc(who[4], mstat, null, null, null); w := pg_temp.rpc(who[4], safes, 'list', '{}', null);
  x := pg_temp.rpc(who[4], mcount, 'عدّ الأسبوع', '{"200": 3, "50": 1}', gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('25 the main safe: one person counts it with the figure in front of them (650); equal = finished, no second person, no review', (v->>'expected')::numeric = 650 and exists (select 1 from jsonb_array_elements(w->'safes') q where q->>'id' = regs[4]::text and (q->>'balance')::numeric = 650)
    and (x->>'difference')::numeric = 0 and (select status = 'reviewed' from clinic_finance.shifts where id = (x->>'closed_shift')::uuid), concat_ws(' / ', v->>'error', v->>'expected', w->>'error', x->>'error', x->>'difference')));

  at := '26 the button'; v := pg_temp.rpc(who[5], sw, 'off', null, null); w := pg_temp.rpc(who[5], sw, 'on', null, null); x := pg_temp.rpc(who[1], sw, 'off', null, null);
  res := res || jsonb_build_array(jsonb_build_array('26 the management''s own button OFF and ON: blind count never moves; reception cannot press it', not v ? 'error' and not (v->>'enabled')::boolean and not w ? 'error' and (w->>'enabled')::boolean and x ? 'error' and (select enabled from clinic_finance.blind_count_settings where id) is not distinct from blind0,
    concat_ws(' / ', v->>'error', w->>'error')));
  at := '30 the books';
  select count(*) into n from (select q.id from clinic_finance.entries q join clinic_finance.lines l on l.entry_id = q.id where q.created_by = any(who) group by 1 having sum(l.debit) <> sum(l.credit)) k;
  select coalesce(sum(l.debit - l.credit), 0) into cash0 from clinic_finance.lines l join clinic_finance.entries q on q.id = l.entry_id join clinic_finance.shifts s on s.id = q.shift_id where s.register_id = any(regs) and l.account = '1119';
  -- in: 40 + 200 + 300 + 120 + 70 + 30 + 25 + 70 = 855; out: 150 + 50 = 200; the safe 650 + the undecided 5 = 655. The doctor's drawer apart: 250 - 100 = 150
  res := res || jsonb_build_array(jsonb_build_array('30 855 came in, 200 went out: 650 in the safe and 5 waiting for a decision, nothing on its way; every entry balances; no real drawer, shift or count touched', n = 0 and cash0 = 0
    and (select sum(clinic_finance.treasury_balance(r)) from unnest(regs[1:4]) r) = 655 and clinic_finance.treasury_balance(regs[5]) = 150 and clinic_finance.treasury_balance(regs[2]) = 5 and pg_temp.outside(regs, who) = 0 and extract(epoch from clock_timestamp() - now()) < 60
    and (select count(*) from clinic_finance.shifts where status = 'open' and not register_id = any(regs)) = (select open_ from _was),
    concat_ws(' / ', n, cash0, (select sum(clinic_finance.treasury_balance(r)) from unnest(regs[1:4]) r), 'outside ' || pg_temp.outside(regs, who), 'took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s')));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z2.x->>0, coalesce((z2.x->>1)::boolean, false), z2.x->>2 from jsonb_array_elements(res) with ordinality z2(x, o) order by o;
end $$;
select case when ok then 'PASS' else 'FAIL' end result, step, detail from _r order by n;
rollback;
