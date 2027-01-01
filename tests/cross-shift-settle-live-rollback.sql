-- LIVE DRY-RUN of 20261223237000_cross_shift_settle.sql — everything ROLLS BACK. As postgres. No names, no real amounts printed.
-- Throwaway patient, visit, drawer, shift and three throwaway staff; no real person's shift or case is used. Every row must be ok = true.
begin;
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m, coalesce(p.proacl::text, '') a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where p.prokind = 'f' and n.nspname = 'clinic_finance' and (p.proname = 'ended_shift_entry_guard' or p.proname like 'cross\_shift\_%');
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.cross_shift_settlements') is not null or to_regprocedure('clinic_finance.cross_shift_collect_settle(uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.cross_shift_collects') is null or to_regprocedure('clinic_reception.cross_shift_accounts()') is null
     or to_regprocedure('clinic_finance.case_settle_amount(uuid)') is null or to_regprocedure('clinic_finance.ended_shift_entry_guard()') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'cash_cases' and column_name = 'carried_duplicate') then
    raise exception 'طبّق «الفلوس اتسلمت في وردية حد تاني» وتسوية فروق الخزن الأول'; end if;
end $$;

-- one row per request: the second press stops here, and the surplus already used is counted from here
create table clinic_finance.cross_shift_settlements(
  request_id uuid primary key references clinic_reception.cross_shift_collects(id),
  case_id uuid not null references clinic_finance.cash_cases(id),
  shift_id uuid not null references clinic_finance.shifts(id),
  payment_id uuid references clinic_reception.payments(id),
  amount numeric(14,2) not null check (amount > 0),
  actor_id uuid not null references public.admins(id),
  created_at timestamptz not null default now());
create index cross_shift_settlements_case on clinic_finance.cross_shift_settlements(case_id);
alter table clinic_finance.cross_shift_settlements enable row level security;
revoke all on clinic_finance.cross_shift_settlements from public, anon, authenticated;
create table clinic_finance.cross_shift_settle_saved_defs(name text primary key, def text not null);
alter table clinic_finance.cross_shift_settle_saved_defs enable row level security;
revoke all on clinic_finance.cross_shift_settle_saved_defs from public, anon, authenticated;

-- the ONLY door through the ended-shift guard for this feature: a journal row of this settlement, not mirrored yet, on the settled shift
create function clinic_finance.cross_shift_ok(p_source text, p_journal uuid, p_shift uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select p_source in ('reception_invoice_payment', 'reception_invoice_payment_multi') and exists (
    select 1 from clinic_reception.journal j join clinic_finance.cross_shift_settlements x on x.request_id::text = j.dimensions->>'cross_shift_request'
     where j.id = p_journal and j.finance_entry_id is null and 'reception_' || j.source = p_source
       and x.shift_id = p_shift and x.payment_id::text = j.dimensions->>'payment_id')
$$;
revoke all on function clinic_finance.cross_shift_ok(text, uuid, uuid) from public, anon, authenticated;

do $$
declare d text := pg_get_functiondef('clinic_finance.ended_shift_entry_guard()'::regprocedure);
  a constant text := $a$new.source not in('treasury_transfer_out','treasury_binding','cash_case_settlement')$a$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في ended_shift_entry_guard مش موجودة مرة واحدة (md5 %)', md5(d); end if;
  insert into clinic_finance.cross_shift_settle_saved_defs values ('ended_shift_entry_guard', d);
  execute replace(d, a, a || ' and not clinic_finance.cross_shift_ok(new.source,new.source_id,new.shift_id)');
end $$;

create function clinic_finance.cross_shift_collect_settle(p_request uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r clinic_reception.cross_shift_collects%rowtype; rs clinic_reception.shifts%rowtype;
  fs clinic_finance.shifts%rowtype; k clinic_finance.cash_cases%rowtype; i clinic_reception.invoices%rowtype;
  room numeric; owed numeric; rest numeric; part numeric; n int; pay uuid; al uuid; j uuid; e uuid; src text; ids uuid[] := '{}';
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  if not (me in (select clinic_reception.cross_shift_accounts()) or public.has_role('super_admin') or public.has_role('general_manager')) then
    raise exception 'التسوية على وردية اتسلّمت للحسابات بس' using errcode = '42501'; end if;
  perform clinic_finance.lock_day();
  select * into r from clinic_reception.cross_shift_collects where id = p_request for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  if me in (r.presser_id, r.target_cashier_id) then raise exception 'التسوية لازم من شخص غير اللي قدّم الطلب وغير صاحبة الوردية' using errcode = '42501'; end if;
  if exists (select 1 from clinic_finance.cross_shift_settlements where request_id = r.id) then raise exception 'الطلب ده اتسوّى قبل كده'; end if;
  if r.status <> 'confirmed_closed' then raise exception 'التسوية بعد ما صاحبة الوردية تقول «أيوه استلمتها» بس'; end if;
  if not exists (select 1 from clinic_reception.workspaces where id = r.workspace_id and mode = 'live') then raise exception 'التسوية للشغل الفعلي بس'; end if;
  select * into rs from clinic_reception.shifts where id = r.target_shift_id and workspace_id = r.workspace_id;
  select * into fs from clinic_finance.shifts where id = rs.finance_shift_id;
  if fs.id is null then raise exception 'الوردية مش مربوطة بخزينة'; end if;
  if rs.status = 'open' or fs.status = 'open' then raise exception 'الوردية لسه ما اتقفلتش — استنى استلام فلوسها الأول'; end if;

  select * into k from clinic_finance.cash_cases where shift_id = fs.id for update;
  if k.id is null or k.difference <= 0 then raise exception 'الوردية دي مفيهاش زيادة تتسوّى منها'; end if;
  if k.carried_duplicate or k.settle_status in ('pending', 'approved') then raise exception 'زيادة الوردية دي عليها تسوية بالفعل — راجعها الأول'; end if;
  room := greatest(0, least(k.difference - coalesce((select sum(x.amount) from clinic_finance.cross_shift_settlements x where x.case_id = k.id), 0),
                            coalesce(clinic_finance.case_settle_amount(k.id), 0)));
  if r.amount > room then raise exception 'المبلغ % ج أكبر من اللي فاضل من زيادة الوردية (% ج)', r.amount, round(room, 2); end if;

  -- the visit must owe it on real invoices (locked before any money row)
  perform 1 from clinic_reception.invoices where visit_id = r.visit_id and workspace_id = r.workspace_id order by id for update;
  select coalesce(sum(z.due), 0), count(*) into owed, n from (select clinic_reception.due(v.id) due from clinic_reception.invoices v
    where v.visit_id = r.visit_id and v.workspace_id = r.workspace_id and v.package_id is null) z where z.due > 0;
  if r.amount > owed then raise exception 'المطلوب على فواتير الزيارة % ج بس — نفّذ الخدمة الأول وبعدين سوّي', round(owed, 2); end if;

  insert into clinic_reception.payments(workspace_id, patient_id, method, shift_id, amount, reference, created_by, note)
    values (r.workspace_id, r.patient_id, 'cash', rs.id, r.amount, 'وردية-' || left(r.id::text, 8), r.target_cashier_id,
            'اتحصلت في وردية اتسلّمت — سوّتها الحسابات') returning id into pay;
  insert into clinic_finance.cross_shift_settlements(request_id, case_id, shift_id, payment_id, amount, actor_id) values (r.id, k.id, fs.id, pay, r.amount, me);
  rest := r.amount;
  for i in select v.* from clinic_reception.invoices v where v.visit_id = r.visit_id and v.workspace_id = r.workspace_id and v.package_id is null
            order by v.created_at, v.id loop
    exit when rest <= 0;
    part := least(rest, clinic_reception.due(i.id));
    continue when part <= 0;
    insert into clinic_reception.allocations(workspace_id, invoice_id, payment_id, source, amount) values (r.workspace_id, i.id, pay, 'payment', part) returning id into al;
    -- the same two sources the normal collect uses, so receipts, statements and reports read it as a collection
    src := case when n = 1 then 'invoice_payment' else 'invoice_payment_multi' end;
    insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions, actor_id)
      values (r.workspace_id, src, case when n = 1 then pay else al end, 'تحصيل اتسلّم في وردية سابقة', jsonb_build_object('patient_id', i.patient_id, 'payment_id', pay,
        'invoice_id', i.id, 'shift_id', rs.id, 'register_id', rs.register_id, 'cross_shift_request', r.id, 'cash_case', k.id), me) returning id into j;
    insert into clinic_reception.journal_lines values (j, '1111', part, 0), (j, '1122', 0, part);
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
      values ('reception_' || src, j, 'تحصيل اتسلّم في وردية سابقة', fs.id, me) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit)
      values (e, clinic_reception.account('1111'), part, 0), (e, clinic_reception.account('1122'), 0, part);
    update clinic_reception.journal set finance_entry_id = e where id = j;
    ids := ids || e; rest := rest - part;
  end loop;
  if rest <> 0 then raise exception 'المبلغ ما اتوزعش على فواتير الزيارة'; end if;

  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cross_shift_settled', k.id,
    jsonb_build_object('request_id', r.id, 'shift_id', fs.id, 'payment_id', pay, 'entries', to_jsonb(ids), 'amount', r.amount, 'surplus_left', room - r.amount));
  return jsonb_build_object('case_id', k.id, 'payment_id', pay, 'receipt_no', (select receipt_no from clinic_reception.payments where id = pay),
    'entries', to_jsonb(ids), 'amount', r.amount, 'surplus_left', room - r.amount);
end $$;
revoke all on function clinic_finance.cross_shift_collect_settle(uuid) from public, anon, authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
create function pg_temp.entry(p_shift uuid, p_src text, p_v numeric, p_who uuid) returns void language plpgsql as $f$ declare e uuid := gen_random_uuid(); begin
  insert into clinic_finance.entries(id, source, source_id, description, shift_id, created_by) values (e, p_src, gen_random_uuid(), 'dry-run', p_shift, p_who);
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', greatest(p_v, 0), greatest(-p_v, 0)), (e, case when p_v > 0 then '4119' else '5227' end, greatest(-p_v, 0), greatest(p_v, 0));
end $f$;
create function pg_temp.act(p_user uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', p_user::text, true); end $f$;
create function pg_temp.xs(ws uuid, p_act text, p jsonb) returns jsonb language plpgsql as $f$ declare v jsonb; begin
  perform set_config('role', 'authenticated', true); v := public.clinic_reception_cross_shift(ws, p_act, p, gen_random_uuid()); perform set_config('role', 'postgres', true); return v;
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 140)); end $f$;
-- the cash of every other drawer and safe, the surplus income, and the number of cases: none of them may move
create function pg_temp.others(p_reg uuid) returns text language sql as $f$ select concat_ws('/',
  (select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id left join clinic_finance.shifts s on s.id = e.shift_id
    where clinic_finance.is_cash_account(l.account) and s.register_id is distinct from p_reg),
  (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '4119'), (select count(*) from clinic_finance.cash_cases)) $f$;
do $$
declare res jsonb := '[]'; at text := 'fixture'; u uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid()]; a uuid[] := '{}'; g uuid; rol text[] := array['reception', 'reception', 'accountant']; i int;
  ws uuid; prov uuid; svc uuid; pt uuid; ap uuid; vi uuid; src clinic_finance.registers%rowtype; reg uuid := gen_random_uuid(); acct text; rreg uuid; fs uuid; rs uuid; kase uuid; rq uuid; v jsonb; b0 text; msg text; bal numeric; n int;
begin
begin
  res := res || jsonb_build_array(jsonb_build_array('01 applied, both functions closed to users', not has_function_privilege('authenticated', 'clinic_finance.cross_shift_collect_settle(uuid)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_finance.cross_shift_ok(text,uuid,uuid)', 'execute') and not has_table_privilege('authenticated', 'clinic_finance.cross_shift_settlements', 'select'), ''));
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() order by created_at limit 1;
  for i in 1..3 loop
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u[i], 'authenticated', 'authenticated', 'xs-' || left(u[i]::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u[i], 'xs-' || left(u[i]::text, 8) || '@invalid.test', 'تجربة ' || i || ' (rollback)', rol[i], true) returning id into g;
    a := a || g;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i = 3 then array['view'] else array['view','book','execute','collect'] end) on conflict do nothing;
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update) values (a[3], 'accounting', true, true, true);
  at := 'patient and visit';
  select o.provider_id, o.service_id into prov, svc from clinic_reception.orders o where o.workspace_id = ws and o.status = 'completed' and o.provider_id is not null order by o.created_at desc limit 1;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DRY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', a[1]) returning id into pt;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (ws, pt, prov, svc, ((current_date - 30)::timestamp + time '03:00') at time zone 'Africa/Cairo', ((current_date - 30)::timestamp + time '03:10') at time zone 'Africa/Cairo', 'completed', a[1]) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, ap, pt, 'open', a[1], now()) returning id into vi;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (ws, pt, vi, 'service', 250, 'تجربة — يتلغي');
  at := 'drawer';
  execute 'set local session_replication_role = replica';
  select * into src from clinic_finance.registers r where r.treasury_kind = 'collection' and r.account_code is not null order by r.created_at limit 1;
  acct := src.account_code || '91'; while exists (select 1 from clinic_finance.accounts x where x.code = acct) loop acct := acct || '9'; end loop;
  insert into clinic_finance.accounts select (jsonb_populate_record(null::clinic_finance.accounts, to_jsonb(x) || jsonb_build_object('code', acct, 'name', 'XS dry-run'))).* from clinic_finance.accounts x where x.code = src.account_code;
  insert into clinic_finance.account_config select (jsonb_populate_record(null::clinic_finance.account_config, to_jsonb(x) || jsonb_build_object('code', acct, 'is_system', false))).* from clinic_finance.account_config x where x.code = src.account_code;
  insert into clinic_finance.cash_accounts(code) values (acct);
  insert into clinic_finance.registers select (jsonb_populate_record(null::clinic_finance.registers, to_jsonb(src) || jsonb_build_object('id', reg, 'name', 'XS dry-run ' || reg, 'account_code', acct, 'assigned_to', a[2]))).*;
  insert into clinic_reception.registers(workspace_id, name, direction, finance_register_id) values (ws, 'XS dry-run ' || reg, 'both', reg) returning id into rreg;
  execute 'set local session_replication_role = origin';
  at := 'the shift: 390 on the books, 590 handed over';
  perform pg_temp.act(u[2]);
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (reg, a[2], gen_random_uuid(), 0, now() - interval '20 hours') returning id into fs;
  perform pg_temp.entry(fs, 'dry_run', 390, a[2]);
  perform pg_temp.entry(fs, 'treasury_transfer_out', -590, a[2]);
  execute 'set local session_replication_role = replica';
  update clinic_finance.shifts set status = 'submitted', counted = 0, ended_at = now(), closed_at = now(), end_counted = 590, end_expected = 390 where id = fs;
  insert into clinic_finance.cash_cases(shift_id, difference) values (fs, 200) returning id into kase;
  insert into clinic_reception.shifts(workspace_id, register_id, cashier_id, status, opened_at, closed_at, finance_shift_id) values (ws, rreg, a[2], 'reviewed', now() - interval '20 hours', now(), fs) returning id into rs;
  execute 'set local session_replication_role = origin';
  bal := clinic_finance.treasury_balance(reg); b0 := pg_temp.others(reg);
  res := res || jsonb_build_array(jsonb_build_array('02 fixture: the drawer''s book is 200 short, the case is +200', bal = -200 and clinic_finance.case_settle_amount(kase) = 200, bal || ' / ' || coalesce(clinic_finance.case_settle_amount(kase)::text, 'null')));
  at := 'request and «أيوه»';
  perform pg_temp.act(u[1]); v := pg_temp.xs(ws, 'request', jsonb_build_object('visit_id', vi, 'shift_id', rs, 'amount', 200)); rq := (v->>'id')::uuid;
  perform pg_temp.act(u[2]); v := coalesce(v->'error', pg_temp.xs(ws, 'confirm', jsonb_build_object('id', rq)));
  res := res || jsonb_build_array(jsonb_build_array('03 the cashier''s «أيوه» alone posts nothing: it goes to the accounts', coalesce(v->>'status' = 'confirmed_closed', false)
    and not exists (select 1 from clinic_reception.payments where patient_id = pt) and clinic_finance.treasury_balance(reg) = -200, v::text));
  v := pg_temp.xs(ws, 'decide', jsonb_build_object('id', rq, 'approve', true));
  res := res || jsonb_build_array(jsonb_build_array('04 she cannot settle it herself', v ? 'error' and clinic_finance.treasury_balance(reg) = -200, v::text));
  perform pg_temp.act(u[3]);
  update clinic_reception.cross_shift_collects set amount = 201 where id = rq; v := pg_temp.xs(ws, 'decide', jsonb_build_object('id', rq, 'approve', true)); update clinic_reception.cross_shift_collects set amount = 200 where id = rq;
  res := res || jsonb_build_array(jsonb_build_array('05 one pound above the surplus is refused', coalesce(v->>'error' like '%زيادة الوردية%', false), v::text));
  update clinic_finance.cash_cases set settle_status = 'pending' where id = kase; v := pg_temp.xs(ws, 'decide', jsonb_build_object('id', rq, 'approve', true)); update clinic_finance.cash_cases set settle_status = null where id = kase;
  res := res || jsonb_build_array(jsonb_build_array('06 a case with a settlement waiting is refused', coalesce(v->>'error' like '%تسوية بالفعل%', false), v::text));
  at := 'the settlement';
  v := pg_temp.xs(ws, 'decide', jsonb_build_object('id', rq, 'approve', true)); bal := clinic_finance.treasury_balance(reg);
  res := res || jsonb_build_array(jsonb_build_array('07 «سوّيها»: her drawer back to 0, 1122 credited 200 on her shift, the visit owes 50, a receipt', coalesce(v->>'status' = 'settled', false) and bal = 0
    and (select sum(l.credit) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.shift_id = fs and l.account = '1122') = 200
    and (select sum(clinic_reception.due(x.id)) from clinic_reception.invoices x where x.visit_id = vi) = 50
    and exists (select 1 from clinic_reception.payments p where p.patient_id = pt and p.amount = 200 and p.shift_id = rs and p.receipt_no is not null), v::text || ' / drawer ' || bal));
  res := res || jsonb_build_array(jsonb_build_array('08 every other drawer and safe, the surplus income and the cases did not move', pg_temp.others(reg) = b0 and clinic_finance.case_settle_amount(kase) = 0, ''));
  v := pg_temp.xs(ws, 'decide', jsonb_build_object('id', rq, 'approve', true)); msg := null;
  begin perform clinic_finance.cross_shift_collect_settle(rq); exception when others then msg := sqlerrm; end;
  res := res || jsonb_build_array(jsonb_build_array('09 the second press is refused twice over', v ? 'error' and coalesce(msg like '%اتسوّى قبل كده%', false), coalesce(msg, 'accepted')));
  n := 0;
  foreach msg in array array['dry_run', 'reception_invoice_payment'] loop
    begin insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values (msg, gen_random_uuid(), 'dry-run', fs, a[3]);
    exception when others then if sqlerrm like '%انتهت الوردية%' then n := n + 1; end if; end;
  end loop;
  res := res || jsonb_build_array(jsonb_build_array('10 any other entry on the ended shift is still refused', n = 2, n::text));
exception when others then
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z->>0, (z->>1)::boolean, z->>2 from jsonb_array_elements(res) with ordinality w(z, o) order by o;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.cross_shift_settle_saved_defs') is null then raise exception '20261223237000 مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.cross_shift_settlements) then
    create table if not exists clinic_finance.cross_shift_settlements_backup(like clinic_finance.cross_shift_settlements);
    alter table clinic_finance.cross_shift_settlements_backup enable row level security;
    revoke all on clinic_finance.cross_shift_settlements_backup from public, anon, authenticated;
    insert into clinic_finance.cross_shift_settlements_backup select * from clinic_finance.cross_shift_settlements;
  end if;
  execute (select def from clinic_finance.cross_shift_settle_saved_defs where name = 'ended_shift_entry_guard');
end $$;
drop function clinic_finance.cross_shift_collect_settle(uuid);
drop function clinic_finance.cross_shift_ok(text, uuid, uuid);
drop table clinic_finance.cross_shift_settlements;
drop table clinic_finance.cross_shift_settle_saved_defs;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into _r(step, ok, detail) select '11 rollback restores the exact bodies and grants', count(*) = 0, coalesce(string_agg(coalesce(d.sig, z.sig), ', '), 'exact')
  from _defs d full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m, coalesce(p.proacl::text, '') a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where p.prokind = 'f' and n.nspname = 'clinic_finance' and (p.proname = 'ended_shift_entry_guard' or p.proname like 'cross\_shift\_%')) z on z.sig = d.sig
  where d.sig is null or z.sig is null or d.m <> z.m or d.a <> z.a;
select step, ok, detail from _r order by n;
rollback;
