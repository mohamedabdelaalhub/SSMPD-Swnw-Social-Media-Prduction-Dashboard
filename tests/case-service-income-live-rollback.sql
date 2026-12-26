-- LIVE dry-run of 20261224230000_case_service_income — everything ROLLS BACK. As postgres. No names, no amounts printed.
-- A throwaway owner login and a throwaway finance manager (@invalid.test). The case is invented too: a throwaway cashier with 500 in the drawer counts 700 and hands it to a throwaway colleague.
-- It takes the finance day lock until its rollback (the last row prints the seconds): run it after closing.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.fh(o oid) returns text language sql as $f$   -- the body and who may run it
  select md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(a.grantee::text || a.privilege_type, ',' order by a.grantee::text, a.privilege_type) from aclexplode(p.proacl) a), '') from pg_proc p where p.oid = o $f$;
create temp table _before on commit drop as select p.oid, pg_temp.fh(p.oid) h, p.oid::regprocedure::text sig
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_finance', 'clinic_reception', 'public', 'ro_inner') and p.prokind = 'f' and p.proname !~ '^ro_';
create temp table _con on commit drop as select conname, pg_get_constraintdef(oid) d from pg_constraint where conrelid = 'clinic_finance.cash_cases'::regclass;
create function pg_temp.desk(p_who uuid, p_sql text, p_action text, p jsonb) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p_action, p, gen_random_uuid();
  exception when others then get stacked diagnostics m = message_text; v := jsonb_build_object('error', left(m, 300)); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create function pg_temp.rpc(p_who uuid, p_action text, p jsonb, p_token uuid default gen_random_uuid()) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin v := public.clinic_finance_owner_case_service(p_action, p, p_token);
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;

-- >>> body >>>
set local lock_timeout = '5s';
do $$
declare con text;
begin
  if to_regprocedure('public.clinic_finance_owner_case_service(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.case_settle_amount(uuid)') is null or to_regclass('clinic_finance.cross_shift_settlements') is null
     or not exists (select 1 from clinic_finance.accounts where code = '4110' and kind = 'income') then raise exception 'تسوية فروق الخزن مش موجودة'; end if;
  select c.conname into strict con from pg_constraint c where c.conrelid = 'clinic_finance.cash_cases'::regclass and c.contype = 'c' and pg_get_constraintdef(c.oid) like '%surplus_income%';
  if con <> 'cash_cases_settle_kind_check' then raise exception 'قيد طريقة التسوية اسمه مختلف: %', con; end if;
end $$;
alter table clinic_finance.cash_cases drop constraint cash_cases_settle_kind_check;
alter table clinic_finance.cash_cases add constraint cash_cases_settle_kind_check
  check (settle_kind in ('surplus_income', 'shortage_expense', 'shortage_employee', 'service_income'));

create function public.clinic_finance_owner_case_service(p_action text, p_payload jsonb default '{}', p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); p jsonb := coalesce(p_payload, '{}'); k clinic_finance.cash_cases%rowtype; op clinic_finance.journal_operations%rowtype;
  sh clinic_finance.shifts%rowtype; g clinic_finance.registers%rowtype; room numeric; book numeric; amt numeric; why text; ent uuid; res jsonb;
begin
  if me is null or not public.has_role('super_admin') then raise exception 'التسجيل ده لصاحب المركز بس' using errcode = '42501'; end if;
  if p_action is null or p_action not in ('preview', 'apply') then raise exception 'إجراء غير معروف'; end if;
  if p_action = 'apply' then
    if p_token is null then raise exception 'ناقص مفتاح العملية'; end if;
    perform clinic_finance.lock_day();
    select * into op from clinic_finance.journal_operations o where o.actor = me and o.token = p_token;
    if found then
      if op.action <> 'cash_case_service' or op.payload <> p then raise exception 'مفتاح مكرر لبيانات مختلفة'; end if;
      return op.result;
    end if;
    perform 1 from clinic_finance.cash_cases c where c.id::text = p->>'case_id' for update;
  end if;
  select * into k from clinic_finance.cash_cases c where c.id::text = p->>'case_id';
  if k.id is null then raise exception 'ملف الفرق غير موجود'; end if;
  select * into sh from clinic_finance.shifts s where s.id = k.shift_id;
  select * into g from clinic_finance.registers r where r.id = sh.register_id;
  if not clinic_finance.branch_visible(g.branch_id) then raise exception 'ملف الفرق غير موجود'; end if;
  if k.difference <= 0 then raise exception 'ده عجز مش زيادة'; end if;
  if k.carried_duplicate or k.settle_status in ('pending', 'approved') then raise exception 'الفرق ده عليه تسوية بالفعل'; end if;
  if sh.status = 'open' then raise exception 'الوردية لسه ما اتقفلتش'; end if;
  room := round(greatest(0, least(k.difference - coalesce((select sum(x.amount) from clinic_finance.cross_shift_settlements x where x.case_id = k.id), 0),
                                  coalesce(clinic_finance.case_settle_amount(k.id), 0))), 2);
  if room <= 0 then raise exception 'مفيش زيادة فاضلة على الملف ده'; end if;
  book := clinic_finance.treasury_balance(g.id);
  if p_action = 'preview' then
    return jsonb_build_object('case_id', k.id, 'place', g.name, 'at', coalesce(sh.ended_at, sh.closed_at, sh.opened_at), 'amount', room, 'book', book, 'after', book + room);
  end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then raise exception 'اكتب المبلغ' using hint = 'amount'; end if;
  amt := (p->>'amount')::numeric;
  if amt <> room then raise exception 'اللي فاضل من الزيادة % ج.م — راجع الرقم', room using hint = 'moved'; end if;
  why := btrim(coalesce(p->>'note', ''));
  if length(why) not between 5 and 500 then raise exception 'اكتب البيان (5 حروف على الأقل)' using hint = 'note'; end if;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
    values ('cash_case_settlement', k.id, 'إيراد خدمة ما اتسجلتش وقتها — ' || g.name, sh.id, me) returning id into ent;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (ent, '1111', amt, 0), (ent, '4110', 0, amt);
  -- an undecided case is closed as a system mistake; a decision someone already wrote stays as it is
  update clinic_finance.cash_cases c set
      responsibility = case when c.status = 'decided' then c.responsibility else 'process_error' end,
      decision = case when c.status = 'decided' then c.decision else 'correct_records' end,
      decision_note = case when c.status = 'decided' then c.decision_note else why end, status = 'decided',
      settle_status = 'approved', settle_kind = 'service_income', settle_note = why, settle_by = me, settle_at = now(), settle_reviewed_by = me, settle_reviewed_at = now(),
      settle_review_note = why, settle_entry_id = ent, updated_by = me, updated_at = now() where c.id = k.id;
  if clinic_finance.treasury_balance(g.id) <> book + amt then raise exception 'رصيد الدرج ما اتظبطش — مفيش حاجة اتسجلت'; end if;
  res := jsonb_build_object('case_id', k.id, 'entry_id', ent, 'amount', amt, 'book', book, 'after', book + amt);
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cash_case_service', k.id, res || jsonb_build_object('note', why, 'before', to_jsonb(k)));
  insert into clinic_finance.journal_operations(actor, token, action, payload, result, created_at) values (me, p_token, 'cash_case_service', p, res, now());
  return res;
end $$;
revoke all on function public.clinic_finance_owner_case_service(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_owner_case_service(text, jsonb, uuid) to authenticated;
-- <<< body <<<

insert into _r(step, ok, detail) select '1 no existing function changed', count(*) = 0, string_agg(b.sig, ', ')
  from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h;

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; br uuid; reg uuid; kase uuid; sid uuid; who uuid[] := '{}'; u uuid; g uuid; i int;
  v jsonb; w jsonb; x jsonb; y jsonb; good jsonb; tok uuid := gen_random_uuid(); room numeric; book numeric; inc0 numeric; inc1 numeric; sur0 numeric; sur1 numeric; n int; m int;
  src clinic_finance.registers%rowtype; acct text; ws uuid; s2 uuid;
begin
begin
  -- a throwaway drawer; its shift ends with 200 more than its book. Nothing real is read or used.
  select r.* into src from clinic_finance.registers r where r.treasury_kind = 'main'
    and r.branch_id = (select clinic_finance.ws_branch(w.id) from clinic_reception.workspaces w where w.mode = 'live' order by w.created_at limit 1) order by r.created_at limit 1;
  if src.id is null then raise exception 'the branch has no main safe'; end if;
  br := src.branch_id; reg := gen_random_uuid();
  for i in 1..4 loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'csi-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'csi-' || left(u::text, 8) || '@invalid.test', 'تجربة إيراد ' || i || ' (rollback)', (array['super_admin', 'financial_manager', 'reception', 'reception'])[i], true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (g, br) on conflict (admin_id) do update set branch_id = excluded.branch_id;
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (who[2], 'accounting', true, true, true, true) on conflict do nothing;
  at := 'throwaway drawer';
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  for i in 3..4 loop
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, who[i], array['view', 'book', 'execute', 'collect']) on conflict do nothing;
    loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts q where q.code = acct); end loop;
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'CSI dry-run (rollback)', 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    g := case when i = 3 then reg else gen_random_uuid() end;
    insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
      values (g, 'CSI dry-run ' || left(g::text, 8), 0, who[1], 'collection', acct, who[i], src.id, br);
    v := pg_temp.desk(who[i], 'select to_jsonb(public.clinic_booking_shift($1, $2, $3))', 'open', jsonb_build_object('register_id', g)); if v ? 'error' then raise exception 'open %: %', i, v->>'error'; end if;
    if i = 4 then select s.id into s2 from clinic_finance.shifts s where s.register_id = g; end if;
  end loop;
  select s.id into sid from clinic_finance.shifts s where s.register_id = reg;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run', sid, who[3]) returning id into g;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (g, '1111', 500, 0), (g, '4110', 0, 500);
  v := pg_temp.desk(who[3], 'select public.clinic_finance_peer_handover($1, $2, $3)', 'request', jsonb_build_object('from_shift', sid, 'to_shift', s2, 'end_shift', true, 'counts', '{"200":3,"100":1}'::jsonb, 'note', 'زيادة في العدّ — تجربة'));
  if v ? 'error' then raise exception 'end the shift: %', v->>'error'; end if;
  v := pg_temp.desk(who[4], 'select public.clinic_finance_peer_handover($1, $2, $3)', 'accept', jsonb_build_object('id', v->>'id', 'counted', '700')); if v ? 'error' then raise exception 'receive: %', v->>'error'; end if;
  select c.id into kase from clinic_finance.cash_cases c where c.shift_id = sid;
  if kase is null or clinic_finance.case_settle_amount(kase) <> 200 then raise exception 'the throwaway surplus is not 200: % %', kase is not null, clinic_finance.case_settle_amount(kase); end if;
  at := 'preview';
  book := clinic_finance.treasury_balance(reg);
  select count(*) into n from clinic_finance.entries;
  v := pg_temp.rpc(who[1], 'preview', jsonb_build_object('case_id', kase)); room := (v->>'amount')::numeric;
  res := res || jsonb_build_array(jsonb_build_array('2 the owner sees what is left of the surplus (200, a throwaway drawer)', room = 200 and (v->>'after')::numeric = book + room, v->>'error'));
  good := jsonb_build_object('case_id', kase, 'amount', room::text, 'note', 'تجربة تتلغي');
  at := 'refusals';
  w := pg_temp.rpc(who[2], 'apply', good); x := pg_temp.rpc(who[1], 'apply', good || jsonb_build_object('amount', (room + 1)::text)); y := pg_temp.rpc(who[1], 'apply', good - 'note');
  select count(*) into m from clinic_finance.entries;
  res := res || jsonb_build_array(jsonb_build_array('3 the finance manager, another amount and an empty note are refused; nothing is written', w ? 'error' and x->>'hint' = 'moved' and y->>'hint' = 'note' and n = m,
    concat_ws(' / ', w->>'error', y->>'error')));
  at := 'apply';
  select coalesce(sum(l.credit - l.debit) filter (where l.account = '4110'), 0), coalesce(sum(l.credit - l.debit) filter (where l.account = '4119'), 0) into inc0, sur0 from clinic_finance.lines l;
  v := pg_temp.rpc(who[1], 'apply', good, tok);
  select coalesce(sum(l.credit - l.debit) filter (where l.account = '4110'), 0), coalesce(sum(l.credit - l.debit) filter (where l.account = '4119'), 0) into inc1, sur1 from clinic_finance.lines l;
  res := res || jsonb_build_array(jsonb_build_array('4 the drawer''s book goes up by the amount, as service income, not surplus income',
    not v ? 'error' and clinic_finance.treasury_balance(reg) = book + room and inc1 - inc0 = room and sur1 = sur0, v->>'error'));
  select count(*) into m from clinic_finance.entries e where e.id::text = v->>'entry_id' and e.shift_id = sid and e.source = 'cash_case_settlement'
     and (select sum(l.debit) = sum(l.credit) and count(*) = 2 from clinic_finance.lines l where l.entry_id = e.id);
  res := res || jsonb_build_array(jsonb_build_array('5 one balanced entry on the case''s own shift; the case is finished and nothing is left on it', m = 1
    and clinic_finance.case_todo(kase) is null and exists (select 1 from clinic_finance.cash_cases c where c.id = kase and c.status = 'decided' and c.settle_status = 'approved' and c.settle_kind = 'service_income'), null));
  at := 'again';
  select count(*) into n from clinic_finance.entries;
  w := pg_temp.rpc(who[1], 'apply', good, tok); x := pg_temp.rpc(who[1], 'apply', good);
  select count(*) into m from clinic_finance.entries;
  res := res || jsonb_build_array(jsonb_build_array('6 a second press gives the same answer, and the case is used once', w = v and x ? 'error' and n = m, x->>'error'));
  at := 'clean';
  update clinic_finance.cash_cases set settle_kind = 'surplus_income' where id = kase;   -- only so that the rollback file can run below
  res := res || jsonb_build_array(jsonb_build_array('7 time', true, 'took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s'));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select e.x->>0, coalesce((e.x->>1)::boolean, false), e.x->>2 from jsonb_array_elements(res) with ordinality e(x, o) order by o;
end $$;
set constraints all immediate;

-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.clinic_finance_owner_case_service(text,jsonb,uuid)') is null then raise exception 'الملف مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.cash_cases where settle_kind = 'service_income') then raise exception 'فيه زيادة اتسجلت إيراد خدمة — الرجوع ممنوع'; end if;
end $$;
drop function public.clinic_finance_owner_case_service(text, jsonb, uuid);
alter table clinic_finance.cash_cases drop constraint cash_cases_settle_kind_check;
alter table clinic_finance.cash_cases add constraint cash_cases_settle_kind_check
  check (settle_kind in ('surplus_income', 'shortage_expense', 'shortage_employee'));
-- <<< rollback <<<
insert into _r(step, ok, detail) select '8 the rollback file leaves nothing behind',
  not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h)
  and to_regprocedure('public.clinic_finance_owner_case_service(text,jsonb,uuid)') is null
  and not exists (select conname, d from _con except select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'clinic_finance.cash_cases'::regclass), null;
select step, ok, detail from _r order by n;
rollback;
