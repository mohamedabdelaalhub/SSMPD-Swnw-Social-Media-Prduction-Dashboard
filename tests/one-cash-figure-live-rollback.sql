-- LIVE dry-run of 20261224300000_one_cash_figure.sql - everything ROLLS BACK. As postgres. No names, invented amounts; about the real drawers it prints counts only.
-- Two throwaway cashiers with throwaway drawers and a throwaway finance manager (@invalid.test); every step through the RPC the screen calls. Needs 20261224120000 applied.
-- ONLY AFTER CLOSING: it holds the finance day lock until its rollback (the last row prints the seconds).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.fh(o oid) returns text language sql as $f$   -- the body and who may run it
  select md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(a.grantee::text || a.privilege_type, ',' order by a.grantee::text, a.privilege_type) from aclexplode(p.proacl) a), '') from pg_proc p where p.oid = o $f$;
create temp table _before on commit drop as select p.oid, pg_temp.fh(p.oid) h, p.oid::regprocedure::text sig
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_finance', 'clinic_reception', 'public', 'ro_inner') and p.prokind = 'f' and p.proname !~ '^ro_';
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

-- the reception's own posting, signed in as the throwaway receptionist
create function pg_temp.fee(p_by uuid, p_ws uuid, p_source text, p_debit text, p_credit text, p_amount numeric, p_prov uuid, p_inv uuid) returns void language plpgsql as $f$
declare u text; begin
  select user_id::text into u from public.admins where id = p_by;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform clinic_reception.post(p_ws, p_source, gen_random_uuid(), 'تجربة أتعاب — يتلغي', p_debit, p_credit, p_amount, jsonb_build_object('provider_id', p_prov, 'invoice_id', p_inv));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $f$;
-- a finished visit of the throwaway doctor with a paid or unpaid invoice and the doctor's fee, as the service posts it
create function pg_temp.visit(p_ws uuid, p_by uuid, p_prov uuid, p_amount numeric, p_fee numeric, p_n int, out pt uuid, out inv uuid) language plpgsql as $f$
declare svc uuid; ap uuid; vi uuid; t0 timestamptz := ((current_date - 40)::timestamp + make_interval(mins => 180 + p_n * 30)) at time zone 'Africa/Cairo'; begin
  select s.id into svc from clinic_reception.services s where s.workspace_id = p_ws and s.active order by s.id limit 1;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (p_ws, 'ZZ-OCF-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', p_by) returning id into pt;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (p_ws, pt, p_prov, svc, t0, t0 + interval '10 minutes', 'completed', p_by) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (p_ws, ap, pt, 'open', p_by, now()) returning id into vi;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (p_ws, pt, vi, 'service', p_amount, 'تجربة — يتلغي') returning id into inv;
  perform pg_temp.fee(p_by, p_ws, 'doctor_fee', '5111', '2120', p_fee, p_prov, inv);
end $f$;

create temp table _open on commit drop as select s.id, s.register_id reg, clinic_finance.cash_limit(s.id) lim, clinic_finance.shift_available(s.id) av from clinic_finance.shifts s where s.status = 'open';

-- >>> body >>>
do $$ begin
  if to_regprocedure('clinic_finance.drawer_now(uuid)') is null then raise exception 'طبّق 20261224120000 (الحساب الواحد — الخطوة الأولى) الأول'; end if;
  if to_regclass('clinic_finance.one_figure_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- every body this file changes, exactly as it was: the rollback puts them back
create table clinic_finance.one_figure_saved_defs (sig text primary key, def text not null);
alter table clinic_finance.one_figure_saved_defs enable row level security;
revoke all on clinic_finance.one_figure_saved_defs from public, anon, authenticated;
insert into clinic_finance.one_figure_saved_defs(sig, def)
  select x, pg_get_functiondef(x::regprocedure) from unnest(array['clinic_finance.cash_limit(uuid)', 'clinic_finance.shift_available(uuid)']) x;

-- the one figure. Below zero it shows as below zero in shift_available; nobody can spend from it.
create or replace function clinic_finance.shift_available(p_shift uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$ select (clinic_finance.drawer_now(p_shift)).amount $$;
-- the body of today under another name: the last count of the place plus what moved since, never above its book
do $$ declare d text := pg_get_functiondef('clinic_finance.cash_limit(uuid)'::regprocedure); begin
  if (length(d) - length(replace(d, 'clinic_finance.cash_limit(', ''))) / length('clinic_finance.cash_limit(') <> 1 then raise exception 'cash_limit changed (md5 %): nothing applied', md5(d); end if;
  execute replace(d, 'clinic_finance.cash_limit(', 'clinic_finance.cash_limit_counted('); end $$;
revoke all on function clinic_finance.cash_limit_counted(uuid) from public, anon, authenticated;
create or replace function clinic_finance.cash_limit(p_shift uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, coalesce((select case when clinic_finance.carries_cash(s.register_id)
           then least(clinic_finance.shift_available(s.id), clinic_finance.cash_limit_counted(s.id) - n.on_its_way + n.differences) else clinic_finance.shift_available(s.id) end
    from clinic_finance.shifts s cross join lateral clinic_finance.drawer_now(s.id) n where s.id = p_shift), 0)) $$;
-- both keep the rights they have (create or replace)
-- grant-decision: clinic_finance.shift_available
-- grant-decision: clinic_finance.cash_limit

-- receiving a hand-over that already left the figure: refused only when what was promised is no longer covered.
-- While a hand-over to the main safe is being received, its row still has the amount that was SENT and already has the difference the receiver counted (the
-- correction pair comes after the approval), so what the receiver added to
-- it is not taken off a second time here (amount - expected_amount = the sender's own difference: that one stays). A hand-over to a colleague has the counted amount and
-- the difference together, and the two make the sent amount: it stays as it is. Only this test changes; the figure and the limit do not.
create function clinic_finance.promised_is_there(p_shift uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(clinic_finance.shift_available(p_shift), -1)
       - coalesce((select sum(t.difference - (t.amount - coalesce(t.expected_amount, t.amount))) from clinic_finance.treasury_transfers t where t.from_shift = p_shift and t.status = 'pending'), 0) >= 0 $$;
revoke all on function clinic_finance.promised_is_there(uuid) from public, anon, authenticated;

create function clinic_finance.in_transit_text() returns text
language sql immutable set search_path = pg_catalog, public as $$
  select ' فيه تسليم من الدرج ده لسه ما اتستلمش، وفلوسه مش محسوبة في المتاح. ألغِ التسليم أو استنى استلامه أو رفضه، وبعدها كمّل.'::text $$;
revoke all on function clinic_finance.in_transit_text() from public, anon, authenticated;

do $one$
-- A later file may rename a body and put a wrapper in front of it, so the name below is where the body was when this was written. The body is found
-- by its text: the one function of the same family (same stem in its name, same arguments) that holds all the anchors. None or two = nothing applied.
declare r record; f regprocedure; d text; n int; hits regprocedure[]; stem text; args text;
begin
  for r in select v.*, array_agg(v.a) over (partition by v.sig) anchors from (values
    ('clinic_finance.cash_short_text(uuid,numeric)', 1, $a$declare r clinic_finance.registers%rowtype; av numeric; book numeric; counted_at timestamptz;$a$, $b$declare r clinic_finance.registers%rowtype; av numeric; book numeric; counted_at timestamptz; way numeric := clinic_finance.shift_in_transit(p_shift);$b$),
    ('clinic_finance.cash_short_text(uuid,numeric)', 2, $a$return 'الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا'; end if;$a$, $b$return 'الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا' || case when way > 0 then clinic_finance.in_transit_text() else '' end; end if;$b$),
    ('clinic_finance.cash_short_text(uuid,numeric)', 3, $a$case when av < book and counted_at is not null then$a$, $b$case when way > 0 then clinic_finance.in_transit_text() else '' end
    || case when av < book - way and counted_at is not null and clinic_finance.carries_cash(r.id) then$b$),
    ('clinic_finance.cash_check()', 1, $a$o.f_limit is distinct from greatest(0, o.amount)$a$, $b$(o.f_limit > greatest(0, o.amount) or (o.f_limit < greatest(0, o.amount) and not o.keeps))$b$),
    ('clinic_reception.event_post(uuid,text,uuid,text,text,text,numeric,jsonb)', 1, $a$if p_credit='1111' and p_amount>clinic_finance.cash_limit(sh.finance_shift_id) then raise exception 'الكاش الفعلي لا يكفي؛ لا يسمح برصيد سالب';end if;$a$, $b$if p_credit='1111' and p_amount>clinic_finance.cash_limit(sh.finance_shift_id) then
   if clinic_finance.shift_in_transit(sh.finance_shift_id)>0 then raise exception 'الكاش الفعلي لا يكفي؛ لا يسمح برصيد سالب.%',clinic_finance.in_transit_text() using hint='in_transit';end if;
   raise exception 'الكاش الفعلي لا يكفي؛ لا يسمح برصيد سالب';end if;$b$),
    ('clinic_finance.handover_command_base(text,jsonb,uuid)', 1, $a$ select coalesce(sum(x.amount),0) into reserved from clinic_finance.treasury_transfers x where x.from_shift=s.id and x.status='pending';
$a$, $b$$b$),
    ('clinic_finance.handover_command_base(text,jsonb,uuid)', 2, $a$amount+reserved>clinic_finance.cash_limit(s.id)$a$, $b$amount>clinic_finance.cash_limit(s.id)$b$),
    ('clinic_finance.handover_command_base(text,jsonb,uuid)', 3, $a$(s.ended_at is null and t.amount>clinic_finance.cash_limit(s.id))$a$, $b$(s.ended_at is null and not clinic_finance.promised_is_there(s.id))$b$),
    ('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)', 1, $a$    select coalesce(sum(amount), 0) into reserved from clinic_finance.peer_handovers where from_shift = s.id and status = 'pending';
    return jsonb_build_object('shift',$a$, $b$    return jsonb_build_object('shift',$b$),
    ('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)', 2, $a$'cash', clinic_finance.shift_cash(s.id), 'available', greatest(0, clinic_finance.cash_limit(s.id) - reserved)),$a$, $b$'cash', clinic_finance.cash_limit(s.id), 'available', clinic_finance.cash_limit(s.id)),$b$),
    ('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)', 3, $a$      select coalesce(sum(amount), 0) into reserved from clinic_finance.peer_handovers where from_shift = s.id and status = 'pending';
      if amt is null$a$, $b$      if amt is null$b$),
    ('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)', 4, $a$if amt + reserved > clinic_finance.cash_limit(s.id) then raise exception 'المبلغ أكبر من الكاش اللي في ورديتك (المتاح %)', greatest(0, clinic_finance.cash_limit(s.id) - reserved); end if;$a$, $b$if amt > clinic_finance.cash_limit(s.id) then raise exception 'المبلغ أكبر من الكاش اللي في ورديتك (المتاح %)', clinic_finance.cash_limit(s.id); end if;$b$),
    ('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)', 5, $a$if not h.end_of_shift and h.amount > clinic_finance.cash_limit(s.id) then$a$, $b$if not h.end_of_shift and not clinic_finance.promised_is_there(s.id) then$b$),
    ('public.clinic_reception_doctor_payout(text,jsonb,uuid)', 1, $a$least(clinic_finance.shift_cash(q.shift_id), clinic_finance.cash_limit(q.shift_id)) - clinic_finance.shift_in_transit(q.shift_id)$a$, $b$clinic_finance.cash_limit(q.shift_id)$b$),
    ('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)', 1, $a$if clinic_finance.shift_cash(q.shift_id) >= q.gross - q.withheld then$a$, $b$if clinic_finance.cash_limit(q.shift_id) >= q.gross - q.withheld then$b$),
    ('clinic_finance.desk_payout_json(clinic_finance.doctor_payouts)', 1, $a$when clinic_finance.shift_cash(q.shift_id) >= q.gross - q.withheld then 'shift'$a$, $b$when clinic_finance.cash_limit(q.shift_id) >= q.gross - q.withheld then 'shift'$b$),
    ('clinic_finance.float_doctor_pay(uuid)', 1, $a$clinic_finance.shift_cash(q.shift_id), bal$a$, $b$clinic_finance.cash_limit(q.shift_id), bal$b$),
    ('clinic_finance.review_request_base(uuid,boolean,text)', 1, $a$if cc='1111' and clinic_finance.shift_cash(r.shift_id)<r.amount then raise exception 'رصيد الخزينة لا يكفي للصرف';end if;$a$, $b$if cc='1111' and clinic_finance.cash_limit(r.shift_id)<r.amount then raise exception 'رصيد الخزينة لا يكفي للصرف';end if;$b$),
    ('public.clinic_finance_spend_approval(text,jsonb)', 1, $a$cash := clinic_finance.shift_cash(sh.id);$a$, $b$cash := clinic_finance.cash_limit(sh.id);$b$),
    ('clinic_finance.shift_expense_before_transport(text,jsonb)', 1, $a$'cash', clinic_finance.shift_cash(sh.id), 'items'$a$, $b$'cash', clinic_finance.cash_limit(sh.id), 'items'$b$),
    ('clinic_finance.shift_expense_before_transport(text,jsonb)', 2, $a$cash := clinic_finance.shift_cash(sh.id) - clinic_finance.shift_expense_pending(sh.id);$a$, $b$cash := clinic_finance.cash_limit(sh.id) - clinic_finance.shift_expense_pending(sh.id);$b$),
    ('public.clinic_finance_drawer_float(text,jsonb,uuid)', 1, $a$'register', r.name, 'cash', clinic_finance.shift_cash(s.id),$a$, $b$'register', r.name, 'cash', clinic_finance.cash_limit(s.id),$b$),
    ('public.clinic_finance_drawer_float(text,jsonb,uuid)', 2, $a$'cashier', a.name, 'cash', clinic_finance.shift_cash(s.id))$a$, $b$'cashier', a.name, 'cash', clinic_finance.cash_limit(s.id))$b$),
    ('public.clinic_finance_drawer_float(text,jsonb,uuid)', 3, $a$if clinic_finance.shift_cash(sh) >= amt then$a$, $b$if clinic_finance.cash_limit(sh) >= amt then$b$),
    ('public.clinic_finance_drawer_float(text,jsonb,uuid)', 4, $a$if clinic_finance.shift_cash(src) < amt then raise exception 'كاش الوردية (% جنيه) أقل من مبلغ التعويض', clinic_finance.shift_cash(src); end if;$a$, $b$if clinic_finance.cash_limit(src) < amt then raise exception 'كاش الوردية (% جنيه) أقل من مبلغ التعويض', clinic_finance.cash_limit(src); end if;$b$),
    ('public.clinic_finance_open_drawers()', 1, $a$'cash', clinic_finance.shift_cash(x.id),$a$, $b$'cash', clinic_finance.cash_limit(x.id),$b$),
    ('clinic_reception.shift_guard_state()', 1, $a$clinic_finance.shift_cash(sh.id) as expected$a$, $b$clinic_finance.cash_limit(sh.id) as expected$b$),
    ('clinic_reception.shift_watch_before_handover_ask()', 1, $a$clinic_finance.shift_cash(sh.id) as expected$a$, $b$clinic_finance.cash_limit(sh.id) as expected$b$),
    ('public.clinic_reception_handover_ask(uuid)', 1, $a$clinic_finance.shift_cash(sh.id) as expected$a$, $b$clinic_finance.cash_limit(sh.id) as expected$b$)
  ) v(sig, step, a, b) order by sig, step loop
    if r.step = 1 then
      if f is not null then execute d; end if;
      stem := regexp_replace(split_part(split_part(r.sig, '(', 1), '.', 2), '(_before_.*|_pre_main|_base)$', '');
      args := replace(rtrim(split_part(r.sig, '(', 2), ')'), 'clinic_finance.', '');
      select array_agg(p.oid::regprocedure order by p.oid) into hits from pg_proc p join pg_namespace s on s.oid = p.pronamespace
       where s.nspname in ('clinic_finance', 'clinic_reception', 'public', 'ro_inner') and p.prokind = 'f' and position(stem in p.proname) > 0
         and replace(replace(oidvectortypes(p.proargtypes), ', ', ','), 'clinic_finance.', '') = args
         and (select bool_and(position(x in p.prosrc) > 0) from unnest(r.anchors) x);
      if coalesce(cardinality(hits), 0) <> 1 then
        raise exception 'the body of % was found % times by its text (%; md5 under its own name %): nothing applied', r.sig, coalesce(cardinality(hits), 0), hits,
          (select md5(pg_get_functiondef(o)) from to_regprocedure(r.sig) o where o is not null);
      end if;
      f := hits[1]; d := pg_get_functiondef(f);
      insert into clinic_finance.one_figure_saved_defs(sig, def) values (f::text, d);
    end if;
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'anchor % of % found % times (md5 %): the live body changed, nothing applied', r.step, r.sig, n, md5(d); end if;
    d := replace(d, r.a, r.b);
  end loop;
  execute d;
end $one$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<

insert into _r(step, ok, detail) select '1 only the listed functions changed, and nobody''s rights',
    count(*) = 19 and count(*) = (select count(*) from clinic_finance.one_figure_saved_defs) and bool_and(right(pg_temp.fh(b.oid), -32) = right(b.h, -32)), count(*)::text
  from _before b join pg_proc p on p.oid = b.oid where pg_temp.fh(p.oid) <> b.h;
insert into _r(step, ok, detail) select '2 the real open shifts now: limit = figure on every drawer; a safe with an open short count keeps its counted cash, and no safe may spend more than today (counts only)',
    coalesce(bool_and((clinic_finance.cash_limit(o.id) = greatest(0, clinic_finance.shift_available(o.id)) or (clinic_finance.carries_cash(o.reg) and clinic_finance.cash_limit(o.id) < clinic_finance.shift_available(o.id))) and (clinic_finance.cash_limit(o.id) <= o.lim or not clinic_finance.carries_cash(o.reg)) and clinic_finance.shift_available(o.id) = d.amount), true),
    concat_ws(' ', 'open', count(*), '/ held by an open short count', count(*) filter (where clinic_finance.cash_limit(o.id) < greatest(0, clinic_finance.shift_available(o.id))), '/ limit higher on', count(*) filter (where clinic_finance.cash_limit(o.id) > o.lim), '/ limit changes on', count(*) filter (where clinic_finance.cash_limit(o.id) <> o.lim), '/ figure changes on', count(*) filter (where clinic_finance.shift_available(o.id) <> o.av),
      '/ below zero', count(*) filter (where d.amount < 0), '/ money on its way', count(*) filter (where d.on_its_way > 0))
  from _open o cross join lateral clinic_finance.drawer_now(o.id) d;

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; ws uuid; br uuid; main uuid; who uuid[] := '{}'; reg uuid[] := '{}'; u uuid; us uuid[] := '{}'; g uuid; i int; acct text;
  sa uuid; sb uuid; r1 uuid; svc uuid; prov uuid; pt uuid; ap uuid; vi uuid; inv1 uuid; inv2 uuid; pay2 uuid; h uuid; v jsonb; w jsonb; x jsonb; y jsonb; ev text; n int; okk boolean;
  shift_ constant text := 'select to_jsonb(public.clinic_booking_shift($1, $2, $3)) where $4 is null';
  desk constant text := 'select to_jsonb(public.clinic_reception_command($4, $1, $2, $3))';
  spend constant text := 'select public.clinic_finance_shift_expense($1, $2) where $3 is null and $4 is null';
  fixc constant text := 'select public.clinic_reception_self_fix($4, $1, $2, $3)';
  proof constant text := 'select public.clinic_reception_payment_proof($4, $1, $2->>''path'') where $3 is null';
  peer constant text := 'select public.clinic_finance_peer_handover($1, $2, $3) where $4 is null';
  pay constant text := 'select public.clinic_reception_doctor_payout($1, $2, $3) where $4 is null';
  spend_ok constant text := 'select public.clinic_finance_spend_approval($1, $2) where $3 is null and $4 is null';
  float_ constant text := 'select public.clinic_finance_drawer_float($1, $2, $3) where $4 is null';
  dk constant text := 'ocf-' || left(gen_random_uuid()::text, 8); a record; need numeric; fl uuid; z jsonb;
  drawers constant text := 'select public.clinic_finance_open_drawers() where $1 is null and $2 is null and $3 is null and $4 is null';
begin
begin
  select id, clinic_finance.ws_branch(id) into ws, br from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into main from clinic_finance.registers where treasury_kind = 'main' and branch_id = br order by created_at limit 1;
  for i in 1..3 loop
    u := gen_random_uuid(); us := us || u;
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'ocf-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'ocf-' || left(u::text, 8) || '@invalid.test', 'تجربة درج ' || i || ' (rollback)', (array['reception', 'reception', 'financial_manager'])[i], true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i < 3 then array['view', 'book', 'execute', 'collect'] else array['view'] end) on conflict do nothing;
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (who[3], 'accounting', true, true, true, false) on conflict do nothing;
  insert into public.admin_active_branch(admin_id, branch_id) values (who[3], br) on conflict (admin_id) do update set branch_id = excluded.branch_id;
  at := 'drawers';
  for i in 1..2 loop
    reg := reg || gen_random_uuid();
    loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts z where z.code = acct); end loop;
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'OCF dry-run (rollback)', 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
      values (reg[i], 'OCF dry-run (rollback) ' || reg[i], 0, who[3], 'collection', acct, who[i], main, br);
    v := pg_temp.rpc(who[i], shift_, 'open', jsonb_build_object('register_id', reg[i]), gen_random_uuid()); if v ? 'error' then raise exception 'open %: %', i, v->>'error'; end if;
  end loop;
  perform clinic_reception.sync_native_links(ws);
  select id into sa from clinic_finance.shifts where register_id = reg[1]; select id into sb from clinic_finance.shifts where register_id = reg[2]; select id into r1 from clinic_reception.shifts where finance_shift_id = sa;
  at := 'cash';
  select s.id into svc from clinic_reception.services s where s.workspace_id = ws and s.active order by s.id limit 1;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws, 'تجربة (rollback)', 'تجربة', 'تجربة') returning id into prov;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-OCF-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', who[1]) returning id into pt;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (ws, pt, prov, svc, now() - interval '30 days', now() - interval '30 days' + interval '10 minutes', 'completed', who[1]) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, ap, pt, 'open', who[1], now()) returning id into vi;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (ws, pt, vi, 'service', 200, 'تجربة — يتلغي') returning id into inv1;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (ws, pt, vi, 'service', 400, 'تجربة — يتلغي') returning id into inv2;
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', pt, 'invoice_id', inv1, 'method', 'cash', 'amount', '200', 'reference', 'OCF-1', 'shift_id', r1), gen_random_uuid(), ws); if v ? 'error' then raise exception 'collect 1: %', v->>'error'; end if;
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', pt, 'invoice_id', inv2, 'method', 'cash', 'amount', '400', 'reference', 'OCF-2', 'shift_id', r1), gen_random_uuid(), ws); if v ? 'error' then raise exception 'collect 2: %', v->>'error'; end if; pay2 := (v->>'id')::uuid;
  v := pg_temp.rpc(who[1], peer, 'options', '{}', null); w := pg_temp.rpc(who[1], spend, 'status', '{}', null);
  res := res || jsonb_build_array(jsonb_build_array('3 600 collected: limit, figure, the hand-over screen and the spending screen all say 600',
    clinic_finance.cash_limit(sa) = 600 and clinic_finance.shift_available(sa) = 600 and (v#>>'{shift,cash}')::numeric = 600 and coalesce((v#>>'{shift,available}')::numeric, 600) = 600 and (w->>'cash')::numeric = 600, concat_ws(' / ', clinic_finance.cash_limit(sa), clinic_finance.shift_available(sa), v#>>'{shift,cash}', w->>'error', w->>'cash')));

  at := '4 sent';
  v := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', sa, 'to_shift', sb, 'amount', '400'), gen_random_uuid()); if v ? 'error' then raise exception 'send: %', v->>'error'; end if; h := (v->>'id')::uuid;
  v := pg_temp.rpc(who[1], peer, 'options', '{}', null); w := pg_temp.rpc(who[1], spend, 'status', '{}', null); x := pg_temp.rpc(who[3], drawers, null, null, null);
  res := res || jsonb_build_array(jsonb_build_array('4 400 sent, not received yet: every one of them says 200, the reviewer''s list too',
    clinic_finance.cash_limit(sa) = 200 and clinic_finance.shift_available(sa) = 200 and (v#>>'{shift,cash}')::numeric = 200 and coalesce((v#>>'{shift,available}')::numeric, 200) = 200 and (w->>'cash')::numeric = 200
    and (select (e->>'cash')::numeric = 200 from jsonb_array_elements(x->'drawers') e where e->>'shift_id' = sa::text), concat_ws(' / ', clinic_finance.cash_limit(sa), v#>>'{shift,cash}', w->>'cash', w->>'error', x->>'error')));

  at := '5 not spendable';
  ev := us[1]::text || '/ocf-dry-run.jpg'; insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', ev);
  v := pg_temp.rpc(who[1], spend, 'spend', jsonb_build_object('shift_id', sa, 'item', 'cleaning', 'amount', '300', 'reason', 'تجربة مصروف', 'receipt_path', ev, 'token', gen_random_uuid()), null);
  w := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', sa, 'to_shift', sb, 'amount', '250'), gen_random_uuid());
  x := pg_temp.rpc(who[1], proof, 'OCF-IP-1', jsonb_build_object('path', ws::text || '/' || who[1]::text || '/ocf-dry-run.jpg'), null, ws); if x ? 'error' then raise exception 'proof: %', x->>'error'; end if;
  y := pg_temp.rpc(who[1], fixc, 'method', jsonb_build_object('id', pay2, 'method', 'instapay', 'reference', 'OCF-IP-1', 'reason', 'المريض حوّل إنستا'), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('5 the money on its way: 300 not spent, 250 more not sent, a 400 receipt not changed to InstaPay (it says why); the drawer still 200',
    v->>'hint' = 'over_cash' and w->>'error' like '%المتاح 200%' and y->>'hint' = 'in_transit' and clinic_finance.shift_available(sa) = 200, concat_ws(' / ', v->>'error', w->>'error', y->>'error', clinic_finance.shift_available(sa))));

  at := '6 cancel, fix, send';
  v := pg_temp.rpc(who[1], peer, 'cancel', jsonb_build_object('id', h), null); okk := clinic_finance.cash_limit(sa) = 600;
  w := pg_temp.rpc(who[1], fixc, 'method', jsonb_build_object('id', pay2, 'method', 'instapay', 'reference', 'OCF-IP-1', 'reason', 'المريض حوّل إنستا'), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('6 cancelled: 600 again; now the receipt changes, the drawer says 200', not v ? 'error' and okk and not w ? 'error' and clinic_finance.cash_limit(sa) = 200, concat_ws(' / ', v->>'error', okk, w->>'error', clinic_finance.cash_limit(sa))));

  at := '7 all of it';
  v := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', sa, 'to_shift', sb, 'amount', '200'), gen_random_uuid()); okk := clinic_finance.cash_limit(sa) = 0;
  w := pg_temp.rpc(who[2], peer, 'accept', jsonb_build_object('id', v->>'id', 'counted', '200'), null);
  res := res || jsonb_build_array(jsonb_build_array('7 all of the drawer sent and received in full (not refused for its own amount): 0 here, 200 there', not v ? 'error' and okk and not w ? 'error'
    and clinic_finance.shift_available(sa) = 0 and clinic_finance.cash_limit(sb) = 200, concat_ws(' / ', v->>'error', okk, w->>'error', clinic_finance.shift_available(sa), clinic_finance.cash_limit(sb))));

  at := '8 spend';
  ev := us[2]::text || '/ocf-dry-run.jpg'; insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', ev);
  v := pg_temp.rpc(who[2], spend, 'spend', jsonb_build_object('shift_id', sb, 'item', 'cleaning', 'amount', '150', 'reason', 'تجربة مصروف', 'receipt_path', ev, 'token', gen_random_uuid()), null);
  select count(*) into n from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.created_by = any(who) group by 1 having sum(l.debit) <> sum(l.credit)) z;
  res := res || jsonb_build_array(jsonb_build_array('8 the colleague spends 150 of what they received: 50 left; every entry balances', not v ? 'error' and clinic_finance.cash_limit(sb) = 50 and n = 0,
    concat_ws(' / ', v->>'error', clinic_finance.cash_limit(sb), n, 'took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s')));

  -- the three buttons whose own cash check changed: the doctor's payout, «اعتماد صرف», «عهدة الدرج»
  at := '9 doctor';
  update clinic_finance.drawer_floats set active = false where active;   -- only inside this rollback: the drawer alone must cover it
  update clinic_reception.providers set doctor_key = dk where id = prov;
  select * into a from pg_temp.visit(ws, who[1], prov, 600, 300, 1);
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', a.pt, 'invoice_id', a.inv, 'method', 'cash', 'amount', '600', 'reference', 'OCF-3', 'shift_id', r1), gen_random_uuid(), ws); if v ? 'error' then raise exception 'collect 3: %', v->>'error'; end if;
  v := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', sa, 'to_shift', sb, 'amount', '400'), gen_random_uuid()); if v ? 'error' then raise exception 'send 3: %', v->>'error'; end if;
  w := pg_temp.rpc(who[1], pay, 'request', jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'expected', 300), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('9 the doctor''s 300 with 600 in the drawer and 400 of it on its way: refused, 100 missing', w->>'hint' = 'cash_short' and w->>'error' like '%ناقص 100%' and clinic_finance.cash_limit(sa) = 200,
    concat_ws(' / ', w->>'error', w->>'status', clinic_finance.cash_limit(sa))));
  at := '10 doctor approve';
  y := pg_temp.rpc(who[1], pay, 'request', jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'expected', 150, 'gross', 150, 'note', 'تجربة مبلغ أقل'), gen_random_uuid());
  z := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', sa, 'to_shift', sb, 'amount', '100'), gen_random_uuid());
  w := pg_temp.rpc(who[3], pay, 'approve', jsonb_build_object('id', y->>'id'), null);
  x := pg_temp.rpc(who[1], peer, 'cancel', jsonb_build_object('id', z->>'id'), null);
  z := pg_temp.rpc(who[3], pay, 'approve', jsonb_build_object('id', y->>'id'), null);
  res := res || jsonb_build_array(jsonb_build_array('10 a doctor request waiting for approval: refused while only 100 is free, approved once 100 more is back; 50 left',
    y->>'status' = 'pending' and w->>'error' like '%(100%' and not x ? 'error' and z->>'status' = 'approved' and clinic_finance.cash_limit(sa) = 50, concat_ws(' / ', y->>'error', w->>'error', x->>'error', z->>'error', clinic_finance.cash_limit(sa))));
  x := pg_temp.rpc(who[1], peer, 'cancel', jsonb_build_object('id', v->>'id'), null); if x ? 'error' or clinic_finance.cash_limit(sa) <> 450 then raise exception 'cancel 3: % %', x->>'error', clinic_finance.cash_limit(sa); end if;

  at := '11 spend approval';
  need := clinic_finance.spend_approval_threshold() + 100;
  select * into a from pg_temp.visit(ws, who[1], prov, need, 1, 2);
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', a.pt, 'invoice_id', a.inv, 'method', 'cash', 'amount', need::text, 'reference', 'OCF-4', 'shift_id', r1), gen_random_uuid(), ws); if v ? 'error' then raise exception 'collect 4: %', v->>'error'; end if;
  ev := us[1]::text || '/ocf-dry-run.jpg';
  y := pg_temp.rpc(who[1], spend, 'spend', jsonb_build_object('shift_id', sa, 'item', 'cleaning', 'amount', need::text, 'reason', 'تجربة مصروف كبير', 'receipt_path', ev, 'token', gen_random_uuid()), null);
  v := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', sa, 'to_shift', sb, 'amount', '451'), gen_random_uuid());
  w := pg_temp.rpc(who[3], spend_ok, 'approve', jsonb_build_object('id', y->>'id'), null); okk := clinic_finance.cash_limit(sa) = need - 1;
  x := pg_temp.rpc(who[1], peer, 'cancel', jsonb_build_object('id', v->>'id'), null);
  z := pg_temp.rpc(who[3], spend_ok, 'approve', jsonb_build_object('id', y->>'id'), null);
  res := res || jsonb_build_array(jsonb_build_array('11 a big spend waiting for «اعتماد صرف»: refused while it is 1 short because of money on its way, approved once that is back; 450 left',
    (y->>'pending')::boolean and w->>'hint' = 'over_cash' and okk and not x ? 'error' and z->>'status' = 'approved' and clinic_finance.cash_limit(sa) = 450, concat_ws(' / ', y->>'error', v->>'error', w->>'error', x->>'error', z->>'error', clinic_finance.cash_limit(sa))));

  at := '12 float refill';
  loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts q where q.code = acct); end loop;
  insert into clinic_finance.accounts(code, name, kind) values (acct, 'OCF float (rollback)', 'asset');
  insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
  insert into clinic_finance.drawer_floats(name, account_code, target, per_spend_max) values ('عهدة تجربة (rollback)', acct, 200, 100) returning id into fl;
  v := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', sa, 'to_shift', sb, 'amount', '300'), gen_random_uuid());
  w := pg_temp.rpc(who[1], float_, 'refill_request', jsonb_build_object('source', 'shift'), gen_random_uuid());
  x := pg_temp.rpc(who[1], float_, 'status', '{}', null);
  y := pg_temp.rpc(who[1], peer, 'cancel', jsonb_build_object('id', v->>'id'), null);
  y := pg_temp.rpc(who[1], float_, 'refill_request', jsonb_build_object('source', 'shift'), gen_random_uuid());
  z := pg_temp.rpc(who[3], float_, 'refill_decide', jsonb_build_object('id', y->>'id', 'approve', true), null);
  res := res || jsonb_build_array(jsonb_build_array('12 «عهدة الدرج» refilled with 200 from the drawer: refused while only 150 is free (its screen says 150), done once the rest is back; 250 left, 200 in the float',
    w->>'error' like '%(150%' and (x#>>'{shift,cash}')::numeric = 150 and not y ? 'error' and not z ? 'error' and clinic_finance.cash_limit(sa) = 250 and clinic_finance.float_balance(fl) = 200,
    concat_ws(' / ', v->>'error', w->>'error', x#>>'{shift,cash}', y->>'error', z->>'error', clinic_finance.cash_limit(sa), clinic_finance.float_balance(fl))));

  at := '13 float spend';
  v := pg_temp.rpc(who[2], float_, 'spend', jsonb_build_object('item', 'cleaning', 'amount', '30', 'reason', 'تجربة عهدة', 'receipt_path', us[2]::text || '/ocf-dry-run.jpg'), gen_random_uuid());
  w := pg_temp.rpc(who[2], peer, 'request', jsonb_build_object('from_shift', sb, 'to_shift', sa, 'amount', '40'), gen_random_uuid());
  x := pg_temp.rpc(who[2], float_, 'spend', jsonb_build_object('item', 'cleaning', 'amount', '30', 'reason', 'تجربة عهدة', 'receipt_path', us[2]::text || '/ocf-dry-run.jpg'), gen_random_uuid());
  select count(*) into n from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.created_by = any(who) group by 1 having sum(l.debit) <> sum(l.credit)) q;
  res := res || jsonb_build_array(jsonb_build_array('13 the float pays 30 only when the drawer cannot: refused with 50 free, paid with 40 of it on its way; 170 in the float; every entry balances',
    v->>'hint' = 'use_shift' and not w ? 'error' and not x ? 'error' and not coalesce((x->>'pending')::boolean, false) and clinic_finance.float_balance(fl) = 170 and clinic_finance.cash_limit(sb) = 10 and n = 0,
    concat_ws(' / ', v->>'error', w->>'error', x->>'error', x->>'pending', clinic_finance.float_balance(fl), clinic_finance.cash_limit(sb), 'took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s')));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z.x->>0, coalesce((z.x->>1)::boolean, false), z.x->>2 from jsonb_array_elements(res) with ordinality z(x, o) order by o;
end $$;

-- a whole drawer sent and counted differently on arrival (its own branch, main safe and people, all invented): the receipt is taken, the drawer shows what is right,
-- and the same cash is never promised twice
do $$
declare res jsonb := '[]'; at text := 'people'; home text := current_user; ws uuid; br uuid := gen_random_uuid(); m uuid := gen_random_uuid(); d uuid[] := '{}'; ac text[] := '{}'; who uuid[] := '{}'; us uuid[] := '{}';
  u uuid; g uuid; code text; i int; sm uuid := gen_random_uuid(); s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); en uuid; v jsonb; w jsonb; x jsonb; y jsonb; z jsonb; z2 jsonb; z3 jsonb; c record; got numeric; fm numeric; f2 numeric; mid1 numeric; n int; out_ text;
  cash constant text := 'select public.clinic_finance_treasury_command($1, $2, $3) where $4 is null';
  peer constant text := 'select public.clinic_finance_peer_handover($1, $2, $3) where $4 is null';
begin
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  insert into public.inventory_branches(id, name) values (br, 'OCF ' || br);
  for i in 1..3 loop
    u := gen_random_uuid(); us := us || u;
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'ocs-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'ocs-' || left(u::text, 8) || '@invalid.test', 'تجربة تسليم ' || i || ' (rollback)', (array['reception', 'reception', 'financial_manager'])[i], true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i < 3 then array['view', 'book', 'execute', 'collect'] else array['view'] end) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (g, br) on conflict (admin_id) do update set branch_id = excluded.branch_id;
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (who[3], 'accounting', true, true, true, false) on conflict do nothing;
  at := 'places';
  for i in 1..3 loop
    code := 'OCS' || i || left(replace(gen_random_uuid()::text, '-', ''), 6); ac := ac || code; d := d || gen_random_uuid();
    insert into clinic_finance.accounts(code, name, kind) values (code, 'OCF dry-run (rollback) ' || i, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (code, false, true);
  end loop;
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, branch_id) values (m, 'OCF main ' || m, 0, who[3], 'main', ac[3], br);
  for i in 1..2 loop
    insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id) values (d[i], 'OCF drawer ' || d[i], 0, who[3], 'collection', ac[i], who[i], m, br);
    insert into clinic_finance.shifts(id, register_id, cashier_id, token, status, opening_book, branch_id) values (case i when 1 then s1 else s2 end, d[i], who[i], gen_random_uuid(), 'open', 0, br);
  end loop;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', us[3], 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', us[3]::text, true);
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, status, opening_book, is_main, branch_id) values (sm, m, who[3], gen_random_uuid(), 'open', 0, true, br);
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);

  for c in select * from (values
      (1, 'main', 400, 400, 300, null::jsonb, 0), (2, 'main', 400, 400, 399, null, 0), (3, 'main', 400, 400, 400, null, 0), (4, 'main', 400, 400, 500, null, 0), (5, 'main', 600, 400, 300, null, 200),
      (6, 'main', 400, 300, 250, '{"100": 3}'::jsonb, 0),
      (7, 'colleague', 400, 400, 300, null, 0), (8, 'colleague', 400, 400, 399, null, 0), (9, 'colleague', 400, 400, 400, null, 0), (10, 'colleague', 400, 400, 500, null, 0), (11, 'colleague', 600, 400, 300, null, 200)
    ) q(k, to_, has, sent, cnt, counts, stays) order by k loop
    at := 'case ' || c.k;
    got := c.has - clinic_finance.shift_available(s1);
    if got <> 0 then
      insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('manual', gen_random_uuid(), 'OCF dry-run (rollback)', s1, who[3]) returning id into en;
      insert into clinic_finance.lines(entry_id, account, debit, credit) values (en, ac[1], got, 0), (en, '4110', 0, got);
    end if;
    fm := clinic_finance.shift_cash(sm); f2 := clinic_finance.shift_cash(s2);
    if c.to_ = 'main' then
      v := pg_temp.rpc(who[1], cash, 'transfer_request', jsonb_strip_nulls(jsonb_build_object('from_shift', s1, 'to_register', m, 'amount', c.sent, 'reference', 'OCS-' || c.k, 'reason', 'تجربة تسليم', 'counts', c.counts)), gen_random_uuid());
    else v := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', s1, 'to_shift', s2, 'amount', c.sent), gen_random_uuid()); end if;
    mid1 := clinic_finance.cash_limit(s1);
    -- the same cash again, to the main safe and to the colleague
    x := pg_temp.rpc(who[1], cash, 'transfer_request', jsonb_build_object('from_shift', s1, 'to_register', m, 'amount', c.stays + 1, 'reference', 'OCS-2-' || c.k, 'reason', 'تجربة تسليم'), gen_random_uuid());
    y := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', s1, 'to_shift', s2, 'amount', c.stays + 1), gen_random_uuid());
    if c.to_ = 'main' then w := pg_temp.rpc(who[3], cash, 'transfer_review', jsonb_build_object('id', v->>'id', 'approve', true, 'counted', c.cnt), gen_random_uuid());
    else w := pg_temp.rpc(who[2], peer, 'accept', jsonb_build_object('id', v->>'id', 'counted', c.cnt), null); end if;
    got := case when c.to_ = 'main' then clinic_finance.shift_cash(sm) - fm else clinic_finance.shift_cash(s2) - f2 end;
    -- and once more after the receipt: what is missing cannot be sent as if it were there
    out_ := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', s1, 'to_shift', s2, 'amount', c.stays + 1), gen_random_uuid())->>'error';
    res := res || jsonb_build_array(jsonb_build_array('15.' || c.k || ' ' || c.has || ' in the drawer, ' || c.sent || ' sent to the ' || case c.to_ when 'main' then 'main safe' else 'colleague' end || case when c.counts is not null then ' with the sender''s own count' else '' end
        || ', ' || c.cnt || ' counted: taken, ' || c.stays || ' left to spend, a second hand-over of the same cash refused',
      not v ? 'error' and not w ? 'error' and mid1 = c.stays and x ? 'error' and y ? 'error' and out_ is not null and got = c.cnt and clinic_finance.shift_available(s1) = c.stays and clinic_finance.cash_limit(s1) = c.stays,
      concat_ws(' / ', v->>'error', w->>'error', mid1, case when not x ? 'error' then 'SENT TWICE' end, case when not y ? 'error' then 'SENT TWICE' end, got, clinic_finance.shift_available(s1))));
  end loop;

  at := 'two at once';   -- 100 and 300 on their way to the colleague, both counted less (a drawer cannot have one to the main safe and one to a colleague together)
  got := 400 - clinic_finance.shift_available(s1); fm := clinic_finance.shift_cash(sm); f2 := clinic_finance.shift_cash(s2);
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('manual', gen_random_uuid(), 'OCF dry-run (rollback)', s1, who[3]) returning id into en;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (en, ac[1], got, 0), (en, '4110', 0, got);
  v := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', s1, 'to_shift', s2, 'amount', 100), gen_random_uuid());
  w := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', s1, 'to_shift', s2, 'amount', 300), gen_random_uuid());
  x := pg_temp.rpc(who[2], peer, 'accept', jsonb_build_object('id', w->>'id', 'counted', 200), null);
  y := pg_temp.rpc(who[2], peer, 'accept', jsonb_build_object('id', v->>'id', 'counted', 90), null);
  res := res || jsonb_build_array(jsonb_build_array('15.12 two on their way from one drawer, both counted less: both taken, 290 arrives, 0 left to spend',
    not v ? 'error' and not w ? 'error' and not x ? 'error' and not y ? 'error' and clinic_finance.shift_cash(sm) = fm and clinic_finance.shift_cash(s2) - f2 = 290 and clinic_finance.shift_available(s1) = 0 and clinic_finance.cash_limit(s1) = 0,
    concat_ws(' / ', v->>'error', w->>'error', x->>'error', y->>'error', clinic_finance.shift_cash(s2) - f2, clinic_finance.shift_available(s1))));

  at := 'not covered';   -- 50 of the promised 400 leaves the book by a line written straight in it: no count, higher or lower, may take the 400
  got := 400 - clinic_finance.shift_available(s1);
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('manual', gen_random_uuid(), 'OCF dry-run (rollback)', s1, who[3]) returning id into en;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (en, ac[1], got, 0), (en, '4110', 0, got);
  v := pg_temp.rpc(who[1], cash, 'transfer_request', jsonb_build_object('from_shift', s1, 'to_register', m, 'amount', 400, 'reference', 'OCS-N', 'reason', 'تجربة تسليم'), gen_random_uuid());
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('treasury_transfer_out', gen_random_uuid(), 'OCF dry-run (rollback)', s1, who[3]) returning id into en;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (en, ac[1], 0, 50), (en, '4110', 50, 0);
  w := pg_temp.rpc(who[3], cash, 'transfer_review', jsonb_build_object('id', v->>'id', 'approve', true, 'counted', 400), gen_random_uuid());
  x := pg_temp.rpc(who[3], cash, 'transfer_review', jsonb_build_object('id', v->>'id', 'approve', true, 'counted', 350), gen_random_uuid());
  y := pg_temp.rpc(who[3], cash, 'transfer_review', jsonb_build_object('id', v->>'id', 'approve', true, 'counted', 450), gen_random_uuid());
  -- the same when the sender's own count was already 100 short: that shortage stays counted, only what the receiver added is left out
  z := pg_temp.rpc(who[3], cash, 'transfer_review', jsonb_build_object('id', v->>'id', 'approve', false, 'note', 'رجوع'), gen_random_uuid());
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('manual', gen_random_uuid(), 'OCF dry-run (rollback)', s1, who[3]) returning id into en;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (en, ac[1], 50, 0), (en, '4110', 0, 50);
  z2 := pg_temp.rpc(who[1], cash, 'transfer_request', jsonb_build_object('from_shift', s1, 'to_register', m, 'amount', 300, 'counts', '{"100": 3}'::jsonb, 'reference', 'OCS-N2', 'reason', 'تجربة تسليم'), gen_random_uuid());
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('treasury_transfer_out', gen_random_uuid(), 'OCF dry-run (rollback)', s1, who[3]) returning id into en;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (en, ac[1], 0, 50), (en, '4110', 50, 0);
  z3 := pg_temp.rpc(who[3], cash, 'transfer_review', jsonb_build_object('id', z2->>'id', 'approve', true, 'counted', 250), gen_random_uuid());
  select count(*) into n from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.created_by = any(who) group by 1 having sum(l.debit) <> sum(l.credit)) q;
  select coalesce(sum(l.debit - l.credit), 0) into got from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.created_by = any(who) and l.account = '1119' and e.shift_id in (s1, s2, sm);
  res := res || jsonb_build_array(jsonb_build_array('16 a promise the drawer no longer covers is refused whatever is counted (400, 350, 450), also when the sender''s own count was already short; nothing stays in transit in the books and every entry balances',
    not v ? 'error' and w->>'error' like '%النقد المتاح تغير%' and x->>'error' like '%النقد المتاح تغير%' and y->>'error' like '%النقد المتاح تغير%' and not z ? 'error' and not z2 ? 'error' and z3->>'error' like '%النقد المتاح تغير%' and n = 0 and got = 0, concat_ws(' / ', v->>'error', w->>'error', x->>'error', y->>'error', z->>'error', z2->>'error', coalesce(z3->>'error', 'TAKEN'), n, got)));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z.x->>0, coalesce((z.x->>1)::boolean, false), z.x->>2 from jsonb_array_elements(res) with ordinality z(x, o) order by o;
end $$;

-- >>> rollback >>>
do $$ declare r record; begin
  if to_regclass('clinic_finance.one_figure_saved_defs') is null then raise exception 'الملف مش مطبق'; end if;
  for r in select def from clinic_finance.one_figure_saved_defs order by sig loop execute r.def; end loop;
end $$;
drop function clinic_finance.cash_limit_counted(uuid);
drop function clinic_finance.promised_is_there(uuid);
drop function clinic_finance.in_transit_text();
drop table clinic_finance.one_figure_saved_defs;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into _r(step, ok, detail) select '14 the rollback file puts every function back',
  not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h), null;
select step, ok, detail from _r order by n;
rollback;
