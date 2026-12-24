-- LIVE dry-run of 20261224130000_shift_spend_1000_total — everything ROLLS BACK. As postgres. No names, invented amounts.
-- A throwaway cashier with a throwaway drawer and a throwaway approver (@invalid.test); every step through the RPC the screen calls.
-- ONLY AFTER CLOSING: it holds the finance day lock until its rollback (the last row prints the seconds).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.fh(o oid) returns text language sql as $f$   -- the body and who may run it
  select md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(a.grantee::text || a.privilege_type, ',' order by a.grantee::text, a.privilege_type) from aclexplode(p.proacl) a), '') from pg_proc p where p.oid = o $f$;
create temp table _before on commit drop as select p.oid, pg_temp.fh(p.oid) h, p.oid::regprocedure::text sig
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_finance', 'public') and p.prokind = 'f' and p.proname !~ '^ro_';
create temp table _lim on commit drop as select id, shift_expense_allowance a, shift_expense_max m from clinic_finance.registers union all select id, null, per_spend_max from clinic_finance.drawer_floats;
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

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.shift_expense_before_transport(text,jsonb)') is null or to_regprocedure('clinic_finance.spend_threshold_for(uuid)') is null
     or to_regprocedure('clinic_finance.spend_open_limits(uuid)') is null or to_regprocedure('public.clinic_finance_spend_approval(text,jsonb)') is null
     or to_regprocedure('public.clinic_finance_drawer_float(text,jsonb,uuid)') is null or to_regclass('clinic_finance.float_moves') is null then
    raise exception 'طبّق مصروفات الوردية واعتماد الصرف وعهدة الدرج ومواصلات الزيارة المنزلية الأول'; end if;
  if to_regclass('clinic_finance.spend_total_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.spend_total_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.spend_total_saved_defs enable row level security;
revoke all on clinic_finance.spend_total_saved_defs from public, anon, authenticated;
create table clinic_finance.spend_total_saved_limits(kind text not null, id uuid not null, allowance numeric, max_one numeric, primary key (kind, id));
alter table clinic_finance.spend_total_saved_limits enable row level security;
revoke all on clinic_finance.spend_total_saved_limits from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the shift's free money
create function clinic_finance.shift_spent_free(p_shift uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select sum(q.amount) from clinic_finance.requests q
                    where q.shift_id = p_shift and q.payload->>'source' = 'shift_allowance' and q.status = 'approved' and q.reviewed_by is null), 0)
       + coalesce((select sum(m.amount) from clinic_finance.float_moves m
                    where m.shift_id = p_shift and m.kind = 'spend' and m.status = 'posted'
                      and not exists (select 1 from clinic_finance.requests q where q.created_by = m.created_by and q.token = m.token and q.payload->>'source' = 'float_spend')), 0)
$$;
revoke all on function clinic_finance.shift_spent_free(uuid) from public, anon, authenticated;

create function clinic_finance.spend_free_left(p_shift uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select case when t.v = 0 then 0 else greatest(0, case when clinic_finance.spend_open_limits(p_shift) then t.v
      else least(t.v, (select r.shift_expense_allowance from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = p_shift)) end
      - clinic_finance.shift_spent_free(p_shift)) end
    from (select clinic_finance.spend_threshold_for(p_shift) v) t
$$;
revoke all on function clinic_finance.spend_free_left(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ anchored patches
do $$
declare d text; p text; i int; k int; n int; pairs text[][];
  sigs text[] := array['clinic_finance.shift_expense_before_transport(text,jsonb)', 'public.clinic_finance_drawer_float(text,jsonb,uuid)',
                       'public.clinic_finance_spend_approval(text,jsonb)', 'clinic_finance.shift_expense_items()'];
begin
  for k in 1 .. 4 loop
    pairs := case k when 1 then array[
        array[$a$'approval_threshold', clinic_finance.spend_threshold_for(sh.id), 'pending_total'$a$,
              $b$'approval_threshold', clinic_finance.spend_threshold_for(sh.id), 'free_left', clinic_finance.spend_free_left(sh.id), 'pending_total'$b$],
        array[$a$thr := clinic_finance.spend_threshold_for(sh.id);$a$,
              $b$thr := clinic_finance.spend_free_left(sh.id);   -- 20261224130000: the total of the shift, not one spend
    if not clinic_finance.spend_open_limits(sh.id) then thr := least(thr, sh.m); end if;$b$],
        array[$a$if amt > sh.m and not clinic_finance.spend_open_limits(sh.id) then$a$, $b$if false then   -- 20261224130000: above the limit it waits for approval, not refused
     $b$],
        array[$a$if amt > left_ and not clinic_finance.spend_open_limits(sh.id) then$a$, $b$if false then   -- 20261224130000
     $b$],
        array[$a$اكتب سبب الإكرامية بالتفصيل (لمين وليه)$a$, $b$اكتب السبب بالتفصيل (لمين وليه)$b$],
        array[$a$'left', case when not clinic_finance.spend_open_limits(sh.id) then left_ - amt end$a$, $b$'left', clinic_finance.spend_free_left(sh.id)$b$]]
      when 2 then array[
        array[$a$'approval_threshold', clinic_finance.spend_threshold_for(s.id)$a$, $b$'approval_threshold', clinic_finance.spend_threshold_for(s.id), 'free_left', clinic_finance.spend_free_left(s.id)$b$],
        array[$a$if amt > f.per_spend_max and amt <= clinic_finance.spend_threshold_for(sh) then$a$, $b$if false then   -- 20261224130000
     $b$],
        array[$a$if amt > clinic_finance.spend_threshold_for(sh) then$a$, $b$if amt > least(clinic_finance.spend_free_left(sh), f.per_spend_max) then$b$]]
      when 3 then array[
        array[$a$if q.amount > sh.m then$a$, $b$if false then   -- 20261224130000: a person approves it, the drawer's smaller limit does not refuse
     $b$],
        array[$a$if q.amount > left_ then$a$, $b$if false then   -- 20261224130000
     $b$]]
      else array[array[$a$    {"key":"other"$a$, $b$    {"key":"charity","label":"فلوس لله","account":"5216","no_receipt":true},
    {"key":"other"$b$]] end;
    d := pg_get_functiondef(sigs[k]::regprocedure);
    insert into clinic_finance.spend_total_saved_defs values (sigs[k], d);
    p := d;
    for i in 1 .. array_length(pairs, 1) loop
      n := (length(p) - length(replace(p, pairs[i][1], ''))) / length(pairs[i][1]);
      if n <> 1 then raise exception '% anchor % found % times (expected 1, md5 %)', sigs[k], i, n, md5(d); end if;
      p := replace(p, pairs[i][1], pairs[i][2]);
    end loop;
    execute p;
  end loop;
  if not exists (select 1 from jsonb_array_elements(clinic_finance.shift_expense_items()) e where e->>'key' = 'charity' and (e->>'no_receipt')::boolean) then raise exception 'item patch failed'; end if;
end $$;

-- ------------------------------------------------------------------------------------------------ the limits themselves: 1000
insert into clinic_finance.spend_total_saved_limits select 'register', id, shift_expense_allowance, shift_expense_max from clinic_finance.registers
 where treasury_kind = 'collection' and shift_expense_allowance > 0 and shift_expense_max > 0 and (shift_expense_allowance < 1000 or shift_expense_max < 1000);
update clinic_finance.registers r set shift_expense_allowance = greatest(r.shift_expense_allowance, 1000), shift_expense_max = greatest(r.shift_expense_max, 1000)
  from clinic_finance.spend_total_saved_limits s where s.kind = 'register' and s.id = r.id;
insert into clinic_finance.spend_total_saved_limits select 'float', id, null, per_spend_max from clinic_finance.drawer_floats where per_spend_max < 1000;
update clinic_finance.drawer_floats f set per_spend_max = 1000 from clinic_finance.spend_total_saved_limits s where s.kind = 'float' and s.id = f.id;
alter table clinic_finance.registers alter column shift_expense_allowance set default 1000, alter column shift_expense_max set default 1000;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<

insert into _r(step, ok, detail) select '1 four bodies patched, two added; no drawer or float below 1000 any more, a drawer that was off stays off',
    (select count(*) from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h) = 4
    and not exists (select 1 from clinic_finance.registers where treasury_kind = 'collection' and shift_expense_allowance > 0 and shift_expense_max > 0 and least(shift_expense_allowance, shift_expense_max) < 1000)
    and not exists (select 1 from clinic_finance.registers r join _lim l on l.id = r.id where (l.a = 0) <> (r.shift_expense_allowance = 0)),
    (select count(*) from clinic_finance.spend_total_saved_limits) || ' limits raised (old kept): ' || (select string_agg(coalesce(allowance::text, '-') || '/' || max_one, ', ') from clinic_finance.spend_total_saved_limits);

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; ws uuid; br uuid; main uuid; who uuid[] := '{}'; reg uuid := gen_random_uuid(); u uuid; us uuid[] := '{}'; g uuid; i int; acct text; s1 uuid; r1 uuid;
  svc uuid; prov uuid; pt uuid; ap uuid; vi uuid; inv uuid; v jsonb; w jsonb; x jsonb; ev text; n int; c numeric;
  shift_ constant text := 'select to_jsonb(public.clinic_booking_shift($1, $2, $3)) where $4 is null';
  desk constant text := 'select to_jsonb(public.clinic_reception_command($4, $1, $2, $3))';
  spend constant text := 'select public.clinic_finance_shift_expense($1, $2) where $3 is null and $4 is null';
  appr constant text := 'select public.clinic_finance_spend_approval($1, $2) where $3 is null and $4 is null';
begin
begin
  select id, clinic_finance.ws_branch(id) into ws, br from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into main from clinic_finance.registers where treasury_kind = 'main' and branch_id = br order by created_at limit 1;
  for i in 1..2 loop
    u := gen_random_uuid(); us := us || u;
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'sst-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'sst-' || left(u::text, 8) || '@invalid.test', 'تجربة مصروف ' || i || ' (rollback)', (array['reception', 'financial_manager'])[i], true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i = 1 then array['view', 'book', 'execute', 'collect'] else array['view'] end) on conflict do nothing;
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (who[2], 'accounting', true, true, true, false) on conflict do nothing;
  insert into public.admin_active_branch(admin_id, branch_id) values (who[2], br) on conflict (admin_id) do update set branch_id = excluded.branch_id;
  at := 'drawer';
  loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts z where z.code = acct); end loop;
  insert into clinic_finance.accounts(code, name, kind) values (acct, 'SST dry-run (rollback)', 'asset');
  insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
    values (reg, 'SST dry-run (rollback) ' || reg, 0, who[2], 'collection', acct, who[1], main, br);
  v := pg_temp.rpc(who[1], shift_, 'open', jsonb_build_object('register_id', reg), gen_random_uuid()); if v ? 'error' then raise exception 'open: %', v->>'error'; end if;
  perform clinic_reception.sync_native_links(ws);
  select id into s1 from clinic_finance.shifts where register_id = reg; select id into r1 from clinic_reception.shifts where finance_shift_id = s1;
  at := 'cash';
  select s.id into svc from clinic_reception.services s where s.workspace_id = ws and s.active order by s.id limit 1;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws, 'تجربة (rollback)', 'تجربة', 'تجربة') returning id into prov;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-SST-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', who[1]) returning id into pt;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (ws, pt, prov, svc, now() - interval '30 days', now() - interval '30 days' + interval '10 minutes', 'completed', who[1]) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, ap, pt, 'open', who[1], now()) returning id into vi;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (ws, pt, vi, 'service', 5000, 'تجربة — يتلغي') returning id into inv;
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', pt, 'invoice_id', inv, 'method', 'cash', 'amount', '5000', 'reference', 'SST-1', 'shift_id', r1), gen_random_uuid(), ws);
  if v ? 'error' then raise exception 'collect: %', v->>'error'; end if;
  ev := us[1]::text || '/sst-dry-run.jpg';
  insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', ev);

  at := '2 within';
  v := pg_temp.rpc(who[1], spend, 'spend', jsonb_build_object('shift_id', s1, 'item', 'cleaning', 'amount', '600', 'reason', 'تجربة مصروف', 'receipt_path', ev, 'token', gen_random_uuid()), null);
  w := pg_temp.rpc(who[1], spend, 'spend', jsonb_build_object('shift_id', s1, 'item', 'charity', 'amount', '400', 'reason', 'تجربة فلوس لله', 'receipt_path', '', 'token', gen_random_uuid()), null);
  c := clinic_finance.shift_cash(s1);
  res := res || jsonb_build_array(jsonb_build_array('2 600 with a receipt + 400 «فلوس لله» without one: out at once, 4000 left in the drawer', not v ? 'error' and not w ? 'error' and coalesce((v->>'pending')::boolean, false) = false and coalesce((w->>'pending')::boolean, false) = false and c = 4000, concat_ws(' / ', v->>'error', w->>'error', c)));
  at := '3 beyond';
  v := pg_temp.rpc(who[1], spend, 'spend', jsonb_build_object('shift_id', s1, 'item', 'cleaning', 'amount', '1', 'reason', 'تجربة مصروف', 'receipt_path', ev, 'token', gen_random_uuid()), null);
  x := pg_temp.rpc(who[1], spend, 'spend', jsonb_build_object('shift_id', s1, 'item', 'cleaning', 'amount', '2500', 'reason', 'تجربة مصروف كبير', 'receipt_path', ev, 'token', gen_random_uuid()), null);
  c := clinic_finance.shift_cash(s1);
  res := res || jsonb_build_array(jsonb_build_array('3 the 1001st pound and a large one wait for approval, nothing leaves the drawer', (v->>'pending')::boolean and (x->>'pending')::boolean and c = 4000, concat_ws(' / ', v->>'error', x->>'error', c)));
  at := '4 decide';
  w := pg_temp.rpc(who[1], appr, 'approve', jsonb_build_object('id', x->>'id'), null);
  v := pg_temp.rpc(who[1], appr, 'cancel', jsonb_build_object('id', v->>'id'), null);
  x := pg_temp.rpc(who[2], appr, 'approve', jsonb_build_object('id', x->>'id'), null);
  c := clinic_finance.shift_cash(s1);
  res := res || jsonb_build_array(jsonb_build_array('4 the cashier cannot approve his own, can cancel; the manager approves 2500 and it is posted; the shift''s 1000 is untouched by it',
    w ? 'error' and v->>'status' = 'cancelled' and x->>'status' = 'approved' and c = 1500 and clinic_finance.shift_spent_free(s1) = 1000, concat_ws(' / ', w->>'error', v->>'error', x->>'error', c)));
  at := '5 receipt';
  v := pg_temp.rpc(who[1], spend, 'spend', jsonb_build_object('shift_id', s1, 'item', 'cleaning', 'amount', '5', 'reason', 'تجربة مصروف', 'receipt_path', '', 'token', gen_random_uuid()), null);
  w := pg_temp.rpc(who[1], spend, 'spend', jsonb_build_object('shift_id', s1, 'item', 'cleaning', 'amount', '1501', 'reason', 'تجربة مصروف', 'receipt_path', ev, 'token', gen_random_uuid()), null);
  res := res || jsonb_build_array(jsonb_build_array('5 no photo → refused; more than the drawer holds → refused', v ? 'error' and w->>'hint' = 'over_cash', concat_ws(' / ', v->>'error', w->>'error')));
  select count(*) into n from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.created_by = any(who) group by 1 having sum(l.debit) <> sum(l.credit)) z;
  res := res || jsonb_build_array(jsonb_build_array('6 every entry balances', n = 0, 'took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s'));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select y.x->>0, coalesce((y.x->>1)::boolean, false), y.x->>2 from jsonb_array_elements(res) with ordinality y(x, o) order by o;
end $$;

-- >>> rollback >>>
set local lock_timeout = '5s';

do $$ declare r record; begin
  if to_regclass('clinic_finance.spend_total_saved_defs') is null then raise exception 'الملف مش مطبق'; end if;
  for r in select def from clinic_finance.spend_total_saved_defs order by sig loop execute r.def; end loop;
end $$;
update clinic_finance.registers r set shift_expense_allowance = s.allowance, shift_expense_max = s.max_one from clinic_finance.spend_total_saved_limits s
 where s.kind = 'register' and s.id = r.id and r.shift_expense_allowance = greatest(s.allowance, 1000) and r.shift_expense_max = greatest(s.max_one, 1000);
update clinic_finance.drawer_floats f set per_spend_max = s.max_one from clinic_finance.spend_total_saved_limits s where s.kind = 'float' and s.id = f.id and f.per_spend_max = 1000;
alter table clinic_finance.registers alter column shift_expense_allowance set default 500, alter column shift_expense_max set default 300;
drop function clinic_finance.spend_free_left(uuid);
drop function clinic_finance.shift_spent_free(uuid);
drop table clinic_finance.spend_total_saved_limits;
drop table clinic_finance.spend_total_saved_defs;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into _r(step, ok, detail) select '7 the rollback file puts every function and every limit back',
  not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h)
  and not exists (select 1 from _lim l join clinic_finance.registers r on r.id = l.id where r.shift_expense_allowance <> l.a or r.shift_expense_max <> l.m)
  and not exists (select 1 from _lim l join clinic_finance.drawer_floats f on f.id = l.id where f.per_spend_max <> l.m), null;
select step, ok, detail from _r order by n;
rollback;
