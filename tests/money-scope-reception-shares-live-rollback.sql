-- Live dry-run for 20261205220500_money_scope_reception_shares.sql («فصل الأرقام المالية» PR2b). ONE transaction ending in ROLLBACK,
-- run as postgres AFTER PR1 + PR2 are applied. Nothing is kept. The migration body is copied verbatim between the markers.
-- Real accounts: a plain reception account (no extra finance role), general_manager, accountant, financial_manager, up to 2 accounts
-- with an EXTRA finance role. Real data: the reception account's latest finance shift (day movements), today's doctors board on the
-- live workspace and the detail of the first doctor on it, today's snapshot.
-- Expected: reception — day movements without doctor_fee / platform_share (shares_hidden) and otherwise identical; board without
-- payable / held / paid_today / pending|approved gross and otherwise identical; detail identical; snapshot without orders.net_revenue
-- and otherwise identical. Every other account: identical answers.
begin;
savepoint rs_guard;
select set_config('rs_live.in_txn', 'yes', true);
create temp table rs_res(n serial, step text, who text, expected text, actual text, ok boolean);
create temp table rs_calls(phase text, who text, call text, status text, val jsonb);
create temp table rs_people(label text, admin_id uuid, user_id uuid);
do $p$
declare fin text[] := array['super_admin', 'general_manager', 'financial_manager', 'accountant']; r record; ws uuid; rec uuid; sh uuid; prov uuid;
begin
  if current_setting('rs_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  if to_regprocedure('clinic_reception.snapshot_before_money_scope(uuid,date,date)') is null then raise exception 'طبّق PR2 (20261205210000) الأول'; end if;
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  insert into rs_people select 'reception', a.id, a.user_id from public.admins a
   where a.active and a.user_id is not null and (a.role = 'reception' or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = 'reception'))
     and a.role <> all(fin) and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin))
     and exists (select 1 from clinic_finance.shifts f where f.cashier_id = a.id)
   order by (select max(f.opened_at) from clinic_finance.shifts f where f.cashier_id = a.id) desc nulls last limit 1;
  select admin_id into rec from rs_people where label = 'reception';
  select f.id into sh from clinic_finance.shifts f where f.cashier_id = rec order by f.opened_at desc limit 1;
  for r in select unnest(array['general_manager', 'accountant', 'financial_manager']) role loop
    insert into rs_people select r.role, a.id, a.user_id from public.admins a
     where a.active and a.user_id is not null and (a.role = r.role or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = r.role))
       and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin) and x.role <> r.role)
     order by (a.role = r.role) desc, a.created_at limit 1;
  end loop;
  insert into rs_people select 'extra finance role (' || a.role || ' + ' || x.role || ')', a.id, a.user_id from public.admin_extra_roles x join public.admins a on a.id = x.admin_id
   where a.active and a.user_id is not null and x.role = any(fin) and a.role <> all(fin) limit 2;
  select pr.id into prov from clinic_reception.providers pr where pr.workspace_id = ws and pr.active and pr.doctor_key is not null
     and exists (select 1 from clinic_reception.appointments a where a.provider_id = pr.id and (a.starts_at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date)
   order by pr.name limit 1;
  perform set_config('rs_live.ws', coalesce(ws::text, ''), true); perform set_config('rs_live.sh', coalesce(sh::text, ''), true); perform set_config('rs_live.prov', coalesce(prov::text, ''), true);
  insert into rs_res(step, who, expected, actual, ok) values
    ('fixture', coalesce(rec::text, 'no reception'), 'a plain reception account with a finance shift + the live workspace (doctor may be none)',
     coalesce(sh::text, 'no shift') || ' / ' || coalesce(ws::text, 'no ws') || ' / ' || coalesce(prov::text, 'no doctor today'), rec is not null and sh is not null and ws is not null);
end
$p$;
create or replace function pg_temp.rs_probe(p_phase text) returns void language plpgsql as $probe$
declare p record; c text; v jsonb; st text; ws uuid := nullif(current_setting('rs_live.ws', true), '')::uuid;
  sh uuid := nullif(current_setting('rs_live.sh', true), '')::uuid; prov uuid := nullif(current_setting('rs_live.prov', true), '')::uuid;
  day date := (now() at time zone 'Africa/Cairo')::date;
begin
  for p in select * from rs_people loop
    foreach c in array array['day_movements', 'board', 'detail', 'snapshot'] loop
      if c = 'detail' and prov is null then continue; end if;
      st := 'ok'; v := null;
      begin
        perform set_config('request.jwt.claim.sub', p.user_id::text, true);
        perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        if c = 'day_movements' then v := public.clinic_finance_day_movements(sh, null, null, null);
        elsif c = 'board' then v := public.clinic_reception_doctor_payout('board', jsonb_build_object('workspace_id', ws, 'day', day), null);
        elsif c = 'detail' then v := public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'day', day), null);
        else v := public.clinic_reception_snapshot(ws, day, day); end if;
        execute 'reset role';
      exception when others then st := 'error ' || sqlstate; v := to_jsonb(left(sqlerrm, 100));
      end;
      execute 'reset role';
      insert into rs_calls values (p_phase, p.label, c, st, v);
    end loop;
  end loop;
end
$probe$;
select pg_temp.rs_probe('before');
-- a second call before the migration: what differs between the two (a clock, a token, an unordered list) is volatile, not counted
select pg_temp.rs_probe('before2');
-- >>> body >>>
do $$ begin
  if to_regprocedure('clinic_reception.snapshot_before_money_scope(uuid,date,date)') is null then raise exception 'طبّق فصل الأرقام PR2 (20261205210000) أولًا'; end if;
  if to_regprocedure('clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- ---------- 1) day movements ----------
alter function public.clinic_finance_day_movements(uuid, date, date, uuid) rename to day_movements_before_money_scope;
alter function public.day_movements_before_money_scope(uuid, date, date, uuid) set schema clinic_finance;
create function public.clinic_finance_day_movements(p_shift uuid default null, p_from date default null, p_to date default null, p_cashier uuid default null)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_finance.day_movements_before_money_scope(p_shift, p_from, p_to, p_cashier);
  if public.money_scope() = 'all' or jsonb_typeof(r) <> 'object' then return r; end if;
  if jsonb_typeof(r -> 'visits') = 'array' then
    r := jsonb_set(r, '{visits}', coalesce((select jsonb_agg(case when jsonb_typeof(v -> 'services') = 'array'
             then jsonb_set(v, '{services}', coalesce((select jsonb_agg(s - 'doctor_fee' order by m) from jsonb_array_elements(v -> 'services') with ordinality u(s, m)), '[]'::jsonb))
             else v end order by n)
           from jsonb_array_elements(r -> 'visits') with ordinality t(v, n)), '[]'::jsonb));
  end if;
  if jsonb_typeof(r -> 'channels') = 'object' then
    r := jsonb_set(r, '{channels}', coalesce((select jsonb_object_agg(k, case when jsonb_typeof(x) = 'object' then x - 'platform_share' else x end)
           from jsonb_each(r -> 'channels') e(k, x)), '{}'::jsonb));
  end if;
  return r || jsonb_build_object('shares_hidden', true);
end $$;

-- ---------- 2) doctor payout board ----------
create or replace function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare out jsonb;
begin
  if public.money_scope() = 'none' then
    raise exception 'حساب الطبيب متاح للاستقبال والحسابات بس' using errcode = '42501';
  end if;
  out := clinic_finance.doctor_payout_before_money_scope(p_action, p_payload, p_token);
  -- PR2b (answer 2): reception sees the payout of the doctor in front of it (detail / request / handover) but not every
  -- doctor's dues on the board: payable / held / paid today and the pending / approved gross leave the board rows
  if p_action = 'board' and public.money_scope() = 'reception' and jsonb_typeof(out -> 'doctors') = 'array' then
    out := jsonb_set(out, '{doctors}', coalesce((select jsonb_agg((x - 'payable' - 'held' - 'paid_today')
             || case when jsonb_typeof(x -> 'pending') = 'object' then jsonb_build_object('pending', (x -> 'pending') - 'gross') else '{}'::jsonb end
             || case when jsonb_typeof(x -> 'approved') = 'object' then jsonb_build_object('approved', (x -> 'approved') - 'gross') else '{}'::jsonb end order by n)
           from jsonb_array_elements(out -> 'doctors') with ordinality t(x, n)), '[]'::jsonb)) || jsonb_build_object('amounts_hidden', true);
  end if;
  return out;
end $$;

-- ---------- 3) snapshot: no net revenue for reception ----------
create or replace function public.clinic_reception_snapshot(p_workspace uuid, p_from date default current_date, p_to date default current_date)
returns jsonb language plpgsql volatile security definer set search_path = pg_catalog, public as $$
declare r jsonb; out jsonb := '{}'::jsonb; e record; keep text[]; list_keep text[];
begin
  r := clinic_reception.snapshot_before_money_scope(p_workspace, p_from, p_to);   -- access check first
  if jsonb_typeof(r) = 'object' and public.money_scope() = 'reception' and jsonb_typeof(r -> 'orders') = 'array' then
    -- PR2b: reception does not get the centre's net revenue per order (answer 2: no centre revenue / doctor dues for reception)
    r := jsonb_set(r, '{orders}', coalesce((select jsonb_agg(x - 'net_revenue' - 'doctor_fee' - 'cost' order by n)
                                               from jsonb_array_elements(r -> 'orders') with ordinality t(x, n)), '[]'::jsonb));
  end if;
  if public.money_scope() <> 'none' or jsonb_typeof(r) <> 'object' then
    return case when jsonb_typeof(r) = 'object' then r || jsonb_build_object('money_hidden', false) else r end;
  end if;
  -- money-free flags the screens need (computed before the amounts go)
  r := clinic_reception.money_flag(r, 'patients', 'due', 'has_due');
  r := clinic_reception.money_flag(r, 'patients', 'credit', 'has_credit');
  r := clinic_reception.money_flag(r, 'invoices', 'due', 'unpaid');
  r := clinic_reception.money_flag(r, 'packages', 'due', 'has_due');
  r := clinic_reception.money_flag(r, 'items', 'sale_price', 'billable_priced');
  -- customer service keeps the list prices (owner answer 1); every other 'none' role gets no price at all
  list_keep := case when public.has_role('customer_service') then array['price', 'sale_price', 'unit_price'] else '{}'::text[] end;
  for e in select key, value from jsonb_each(r) loop
    if clinic_reception.money_key(e.key) and jsonb_typeof(e.value) <> 'boolean' then continue; end if;
    keep := case when e.key in ('services', 'orders', 'templates', 'items') then list_keep else '{}'::text[] end;
    out := out || jsonb_build_object(e.key, case when jsonb_typeof(e.value) in ('object', 'array') then clinic_reception.money_strip(e.value, keep, 2) else e.value end);
  end loop;
  return out || jsonb_build_object('money_hidden', true);
end $$;

-- ---------- grants: the new day-movements function gets the grants of the previous one; the kept body is closed ----------
do $g$
declare r record;
begin
  execute 'revoke all on function public.clinic_finance_day_movements(uuid,date,date,uuid) from public, anon, authenticated';
  for r in select a.grantee, a.privilege_type from pg_proc pp, aclexplode(coalesce(pp.proacl, acldefault('f', pp.proowner))) a
            where pp.oid = 'clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)'::regprocedure and a.grantee <> pp.proowner loop
    execute format('grant %s on function public.clinic_finance_day_movements(uuid,date,date,uuid) to %s', r.privilege_type,
                   case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid) from public, anon, authenticated';
end
$g$;

notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.rs_probe('after');
-- what reception's answer must equal: the "before" answer minus the trimmed keys
create or replace function pg_temp.rs_trim(c text, j jsonb) returns jsonb language sql as $t$
  select case
    when jsonb_typeof(j) <> 'object' then j
    when c = 'day_movements' then (j || jsonb_build_object('shares_hidden', true))
      || jsonb_build_object('visits', coalesce((select jsonb_agg(case when jsonb_typeof(v -> 'services') = 'array'
             then jsonb_set(v, '{services}', coalesce((select jsonb_agg(s - 'doctor_fee' order by m) from jsonb_array_elements(v -> 'services') with ordinality u(s, m)), '[]'::jsonb)) else v end order by n)
           from jsonb_array_elements(coalesce(j -> 'visits', '[]'::jsonb)) with ordinality t(v, n)), '[]'::jsonb),
         'channels', coalesce((select jsonb_object_agg(k, case when jsonb_typeof(x) = 'object' then x - 'platform_share' else x end) from jsonb_each(coalesce(j -> 'channels', '{}'::jsonb)) e(k, x)), '{}'::jsonb))
    when c = 'board' then j || jsonb_build_object('amounts_hidden', true, 'doctors', coalesce((select jsonb_agg((x - 'payable' - 'held' - 'paid_today')
             || case when jsonb_typeof(x -> 'pending') = 'object' then jsonb_build_object('pending', (x -> 'pending') - 'gross') else '{}'::jsonb end
             || case when jsonb_typeof(x -> 'approved') = 'object' then jsonb_build_object('approved', (x -> 'approved') - 'gross') else '{}'::jsonb end order by n)
           from jsonb_array_elements(coalesce(j -> 'doctors', '[]'::jsonb)) with ordinality t(x, n)), '[]'::jsonb))
    when c = 'snapshot' then case when jsonb_typeof(j -> 'orders') = 'array' then jsonb_set(j, '{orders}', coalesce((select jsonb_agg(x - 'net_revenue' - 'doctor_fee' - 'cost' order by n)
           from jsonb_array_elements(j -> 'orders') with ordinality t(x, n)), '[]'::jsonb)) else j end
    else j end
$t$;
-- arrays are compared as sets: every array is sorted by its elements' canonical text (no fixed order on the server)
create or replace function pg_temp.rs_canon(j jsonb) returns jsonb language sql immutable as $c$
  select case jsonb_typeof(j)
    when 'object' then coalesce((select jsonb_object_agg(e.key, pg_temp.rs_canon(e.value)) from jsonb_each(j) e), '{}'::jsonb)
    when 'array' then coalesce((select jsonb_agg(c order by c::text) from (select pg_temp.rs_canon(x) c from jsonb_array_elements(j) x) t), '[]'::jsonb)
    else j end
$c$;
create or replace function pg_temp.rs_flat(j jsonb) returns table(p text, v jsonb) language sql as $f$
  with recursive t(p, v) as (
    select '', j
    union all
    select t.p || '/' || e.k, e.v from t, lateral (
      select key as k, value as v from jsonb_each(case when jsonb_typeof(t.v) = 'object' then t.v end)
      union all
      select (n - 1)::text, x from jsonb_array_elements(case when jsonb_typeof(t.v) = 'array' then t.v end) with ordinality a(x, n)) e)
  select p, v from t where jsonb_typeof(v) not in ('object', 'array') or v in ('{}'::jsonb, '[]'::jsonb)
$f$;
create temp table rs_flat_all as
select c.phase, c.who, c.call, x.p, x.v from rs_calls c, pg_temp.rs_flat(pg_temp.rs_canon(c.val)) x where c.status = 'ok' and c.phase in ('before', 'before2', 'after')
union all
select 'expected', c.who, c.call, x.p, x.v from rs_calls c, pg_temp.rs_flat(pg_temp.rs_canon(case when c.who = 'reception' then pg_temp.rs_trim(c.call, c.val) else c.val end)) x
 where c.status = 'ok' and c.phase = 'before';
create temp table rs_volatile as
select coalesce(b.who, c.who) who, coalesce(b.call, c.call) call, coalesce(b.p, c.p) p
  from (select * from rs_flat_all where phase = 'before') b full join (select * from rs_flat_all where phase = 'before2') c on c.who = b.who and c.call = b.call and c.p = b.p
 where b.v is distinct from c.v;
create temp table rs_diff as
select coalesce(a.who, b.who) who, coalesce(a.call, b.call) call, coalesce(a.p, b.p) p
  from (select * from rs_flat_all where phase = 'after') a full join (select * from rs_flat_all where phase = 'expected') b on b.who = a.who and b.call = a.call and b.p = a.p
 where a.v is distinct from b.v
   and not exists (select 1 from rs_volatile o where o.who = coalesce(a.who, b.who) and o.call = coalesce(a.call, b.call) and o.p = coalesce(a.p, b.p));
insert into rs_res(step, who, expected, actual, ok)
select a.call, a.who,
  case when a.who = 'reception' and a.call <> 'detail' then 'before minus the trimmed keys (volatile fields ignored)' else 'identical to before (volatile fields ignored)' end,
  a.status || ' | changed: ' || coalesce((select string_agg(d.p, ', ' order by d.p) from (select d.p from rs_diff d where d.who = a.who and d.call = a.call order by d.p limit 5) d), 'none')
    || ' | volatile: ' || (select count(*) from rs_volatile o where o.who = a.who and o.call = a.call),
  a.status = b.status and (a.status <> 'ok' or not exists (select 1 from rs_diff d where d.who = a.who and d.call = a.call))
  from rs_calls a join rs_calls b on b.who = a.who and b.call = a.call and b.phase = 'before' where a.phase = 'after';
insert into rs_res(step, who, expected, actual, ok)
select 'reception: nothing of the trimmed keys left', a.call, 'no doctor_fee / platform_share / payable / held / paid_today / net_revenue',
       coalesce(string_agg(distinct kv ->> 'key', ', '), 'none'), count(kv) = 0
  from rs_calls a left join lateral (select kv from jsonb_path_query(a.val, 'strict $.**') o, jsonb_path_query(o, '$.keyvalue()') kv
                                      where jsonb_typeof(o) = 'object' and kv ->> 'key' = any(case a.call when 'day_movements' then array['doctor_fee', 'platform_share']
                                                                                          when 'board' then array['payable', 'held', 'paid_today'] else array['net_revenue'] end)) z on true
 where a.phase = 'after' and a.who = 'reception' and a.call in ('day_movements', 'board', 'snapshot') and a.status = 'ok' group by a.call;
insert into rs_res(step, who, expected, actual, ok)
select 'VERDICT', count(*) || ' checks', 'all ok', count(*) filter (where not coalesce(ok, false)) || ' failed', bool_and(coalesce(ok, false)) from rs_res;
select n, step, who, expected, actual, ok from rs_res order by coalesce(ok, false), n;
rollback;
