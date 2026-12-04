-- Live dry-run for 20261201230000_treasury_statement_details.sql (كشف الخزينة — المريض / الطبيب / الخدمة / غير النقدي). ONE transaction
-- ending in ROLLBACK, run as postgres. Nothing is kept. The migration body is copied verbatim between the markers
-- (tests/treasury-statement-details-sql.cjs checks it).
-- Real data: the collection register with the latest cash collection (e.g. a reception treasury) on its latest day, the main treasury on
-- its latest day, and the general ledger of that collection register's account on the same day.
-- Real accounts: financial_manager, accountant (primary role), up to 2 accounts with an extra finance role, and an account that is not
-- a finance role (expected: refused exactly as before, or the same answer as before if it can review).
-- Expected for a finance role: every row identical to before except the added payment_method / patient_name / doctor_names /
-- service_names; every reception collection row (debit > 0) has a patient; the treasury statements carry «noncash» whose count / total
-- equal a direct count of that register's non-cash payments in the period; the cash balances / totals unchanged.
begin;
savepoint td_guard;
select set_config('td_live.in_txn', 'yes', true);
create temp table td_res(n serial, step text, who text, expected text, actual text, ok boolean);
create temp table td_calls(phase text, who text, call text, status text, val jsonb);
create temp table td_people(label text, user_id uuid, kind text);
create temp table td_targets(call text, code text, reg uuid, day date);
create or replace function pg_temp.td_as(p_user uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
do $p$
declare fin text[] := array['super_admin', 'general_manager', 'financial_manager', 'accountant']; r record; sc text;
begin
  if current_setting('td_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق فصل الأرقام PR1 الأول'; end if;
  -- the collection register with the latest cash collection, the main treasury
  -- خزينة مازن (by name) when it exists, else the collection register with the latest cash collection
  insert into td_targets
  select 'collection register', null, fs.register_id, (max(p.created_at) at time zone 'Africa/Cairo')::date
    from clinic_reception.payments p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
    join clinic_reception.shifts rs on rs.id = p.shift_id join clinic_finance.shifts fs on fs.id = rs.finance_shift_id
    join clinic_finance.registers g on g.id = fs.register_id
   where p.method = 'cash' group by fs.register_id, g.name order by (g.name like '%مازن%') desc, max(p.created_at) desc limit 1;
  insert into td_targets
  select 'main treasury', null, g.id, coalesce((select max(e.business_date) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where l.account = g.account_code), current_date)
    from clinic_finance.registers g where g.treasury_kind = 'main' order by g.created_at limit 1;
  insert into td_targets select 'general ledger (collection register account)', g.account_code, null, t.day
    from td_targets t join clinic_finance.registers g on g.id = t.reg where t.call = 'collection register';
  -- the finance account the main chat named (cfa7a0c3…), with its real scope
  insert into td_people select 'cfa7a0c3 (' || a.role || ')', a.user_id, 'pending' from public.admins a where a.id::text like 'cfa7a0c3%' and a.user_id is not null;
  -- a plain reception account (no extra finance role): refused, or the previous answer without names
  insert into td_people select 'reception', a.user_id, 'other' from public.admins a where a.active and a.user_id is not null and a.role = 'reception'
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin)) order by a.created_at limit 1;
  for r in select * from (values ('financial_manager'), ('accountant')) v(role) loop
    insert into td_people select r.role, a.user_id, 'all' from public.admins a where a.active and a.user_id is not null and a.role = r.role order by a.created_at limit 1;
  end loop;
  insert into td_people select 'extra finance role (' || a.role || ' + ' || x.role || ')', a.user_id, 'all' from public.admin_extra_roles x join public.admins a on a.id = x.admin_id
   where a.active and a.user_id is not null and x.role = any(fin) and a.role <> all(fin) limit 2;
  insert into td_people select 'not a finance role (' || a.role || ')', a.user_id, 'other' from public.admins a
   where a.active and a.user_id is not null and a.role <> all(fin) and a.role in ('customer_service', 'page_manager')
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin)) order by a.created_at limit 1;
  for r in select * from td_people where kind = 'pending' loop
    perform pg_temp.td_as(r.user_id);
    sc := public.money_scope();   -- read as that user, write the temp table after reset role
    execute 'reset role';
    update td_people set kind = case when sc = 'all' then 'all' else 'other' end where user_id = r.user_id and kind = 'pending';
  end loop;
  insert into td_res(step, who, expected, actual, ok) values
    ('cfa7a0c3 is a finance account', coalesce((select label || ' → ' || kind from td_people where label like 'cfa7a0c3%'), 'not found'), 'present with scope all',
     coalesce((select kind from td_people where label like 'cfa7a0c3%'), 'none'), exists (select 1 from td_people where label like 'cfa7a0c3%' and kind = 'all')),
    ('targets', (select string_agg(call || ' ' || coalesce(reg::text, code) || ' @ ' || day, ' | ') from td_targets), 'a collection register + the main treasury', (select count(*)::text from td_targets),
     exists (select 1 from td_targets where call = 'collection register') and exists (select 1 from td_targets where call = 'main treasury')),
    ('accounts', (select string_agg(label, ', ') from td_people), 'one finance account at least', (select count(*)::text from td_people), exists (select 1 from td_people where kind = 'all'));
end
$p$;
create or replace function pg_temp.td_probe(p_phase text) returns void language plpgsql as $probe$
declare p record; t record; v jsonb; st text;
begin
  for p in select * from td_people loop
    for t in select * from td_targets loop
      st := 'ok'; v := null;
      begin
        perform pg_temp.td_as(p.user_id);
        v := public.clinic_finance_account_statement(t.code, t.day, t.day, true, t.reg, 0, 500, null);
        execute 'reset role';
      exception when others then st := 'error ' || sqlstate; v := to_jsonb(left(sqlerrm, 100));
      end;
      execute 'reset role';
      insert into td_calls values (p_phase, p.label, t.call, st, v);
    end loop;
  end loop;
end
$probe$;
select pg_temp.td_probe('before');
-- >>> body >>>
do $$ begin
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق فصل الأرقام PR1 (20261201140000) أولًا'; end if;
  if to_regprocedure('clinic_finance.account_statement_before_details(text,date,date,boolean,uuid,integer,integer,bigint)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint)') is null then raise exception 'clinic_finance_account_statement مش موجودة'; end if;
end $$;

alter function public.clinic_finance_account_statement(text, date, date, boolean, uuid, integer, integer, bigint) rename to account_statement_before_details;
alter function public.account_statement_before_details(text, date, date, boolean, uuid, integer, integer, bigint) set schema clinic_finance;

-- doctors / services of one invoice: its own order, else every live order of its visit
create function clinic_finance.statement_invoice_people(p_invoice uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with o as (
    select od.provider_id, od.service_id from clinic_reception.invoices i join clinic_reception.orders od on od.id = i.order_id where i.id = p_invoice
    union
    select od.provider_id, od.service_id from clinic_reception.invoices i join clinic_reception.orders od on od.visit_id = i.visit_id
     where i.id = p_invoice and i.order_id is null and od.status <> 'cancelled')
  select jsonb_build_object(
    'doctor_names', (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id),
    'service_names', (select string_agg(distinct sv.name, '، ') from o join clinic_reception.services sv on sv.id = o.service_id))
$$;
revoke all on function clinic_finance.statement_invoice_people(uuid) from public, anon, authenticated;

-- one finance entry → payment method / patient / doctors / services (null when the entry is not a reception collection)
create function clinic_finance.statement_entry_details(p_entry uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with j as (
    select jr.* from clinic_finance.entries e join clinic_reception.journal jr on jr.id = e.source_id
     where e.id = p_entry and e.source like 'reception\_%'),
  pay as (
    select p.* from j join clinic_reception.payments p on p.id = j.source_id and j.source in ('invoice_payment', 'package_payment')
    union all
    select p.* from j join clinic_reception.allocations a on a.id = j.source_id and j.source = 'package_ar_payment'
      join clinic_reception.payments p on p.id = a.payment_id),
  inv as (select nullif(j.dimensions ->> 'invoice_id', '')::uuid id from j)
  select case when exists (select 1 from pay) or (select id from inv) is not null then
    jsonb_strip_nulls(jsonb_build_object(
      'payment_method', (select method from pay limit 1),
      'patient_name', coalesce((select rp.name from pay join clinic_reception.patients rp on rp.id = pay.patient_id limit 1),
                               (select rp.name from inv join clinic_reception.invoices i on i.id = inv.id join clinic_reception.patients rp on rp.id = i.patient_id)))
      || coalesce((select clinic_finance.statement_invoice_people(id) from inv where id is not null), '{}'::jsonb)) end
$$;
revoke all on function clinic_finance.statement_entry_details(uuid) from public, anon, authenticated;

create function public.clinic_finance_account_statement(p_code text, p_from date, p_to date, p_children boolean default true, p_register uuid default null,
  p_offset integer default 0, p_limit integer default 200, p_asof bigint default null)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb; nc jsonb;
begin
  r := clinic_finance.account_statement_before_details(p_code, p_from, p_to, p_children, p_register, p_offset, p_limit, p_asof);   -- access check first
  if public.money_scope() <> 'all' or jsonb_typeof(r) <> 'object' then return r; end if;
  r := jsonb_set(r, '{rows}', coalesce((select jsonb_agg(x || coalesce(clinic_finance.statement_entry_details(nullif(x ->> 'entry_id', '')::uuid), '{}'::jsonb) order by n)
                                         from jsonb_array_elements(coalesce(r -> 'rows', '[]'::jsonb)) with ordinality t(x, n)), '[]'::jsonb));
  if p_register is not null then
    with p as (
      select p.id, p.method, p.amount, p.reference, p.created_at, rp.name patient_name,
             (select string_agg(distinct d ->> 'doctor_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) doctor_names,
             (select string_agg(distinct d ->> 'service_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) service_names
        from clinic_reception.payments p
        join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
        join clinic_reception.shifts rs on rs.id = p.shift_id
        join clinic_finance.shifts fs on fs.id = rs.finance_shift_id
        join clinic_reception.patients rp on rp.id = p.patient_id
       where fs.register_id = p_register and p.method <> 'cash'
         and (p.created_at at time zone 'Africa/Cairo')::date between p_from and p_to)
    select jsonb_build_object(
      'rows', coalesce((select jsonb_agg(jsonb_build_object('created_at', p.created_at, 'payment_method', p.method, 'patient_name', p.patient_name,
                 'doctor_names', p.doctor_names, 'service_names', p.service_names, 'amount', p.amount, 'reference', p.reference) order by p.created_at, p.id)
               from (select * from p order by created_at, id limit 2000) p), '[]'::jsonb),
      'totals', coalesce((select jsonb_object_agg(method, total) from (select method, sum(amount) total from p group by method) t), '{}'::jsonb),
      'total', coalesce((select sum(amount) from p), 0),
      'count', (select count(*) from p))
      into nc;
    r := r || jsonb_build_object('noncash', nc);
  end if;
  return r;
end $$;

-- the new function gets the grants of the previous one; the kept body is closed
do $g$
declare g record;
begin
  execute 'revoke all on function public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint) from public, anon, authenticated';
  for g in select a.grantee, a.privilege_type from pg_proc pp, aclexplode(coalesce(pp.proacl, acldefault('f', pp.proowner))) a
            where pp.oid = 'clinic_finance.account_statement_before_details(text,date,date,boolean,uuid,integer,integer,bigint)'::regprocedure and a.grantee <> pp.proowner loop
    continue when g.grantee <> 0 and pg_get_userbyid(g.grantee) = 'anon';
    execute format('grant %s on function public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint) to %s', g.privilege_type,
                   case when g.grantee = 0 then 'authenticated' else quote_ident(pg_get_userbyid(g.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_finance.account_statement_before_details(text,date,date,boolean,uuid,integer,integer,bigint) from public, anon, authenticated';
end
$g$;

notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.td_probe('after');

create or replace function pg_temp.td_plain(j jsonb) returns jsonb language sql as $$
  select case when jsonb_typeof(j) <> 'object' then j else (j - 'noncash') || jsonb_build_object('rows', coalesce((select jsonb_agg(x - 'payment_method' - 'patient_name' - 'doctor_names' - 'service_names' order by n)
    from jsonb_array_elements(coalesce(j -> 'rows', '[]'::jsonb)) with ordinality t(x, n)), '[]'::jsonb)) end
$$;
insert into td_res(step, who, expected, actual, ok)
select a.call, a.who, case when p.kind = 'all' then 'before + details only (amounts / balances unchanged)' else 'identical to before' end,
  a.status || ' rows:' || coalesce(jsonb_array_length(a.val -> 'rows')::text, '-') || ' with patient:' ||
    coalesce((select count(*)::text from jsonb_array_elements(case when jsonb_typeof(a.val -> 'rows') = 'array' then a.val -> 'rows' end) x where x ? 'patient_name'), '-'),
  a.status = b.status and (a.status <> 'ok' or case when p.kind = 'all' then pg_temp.td_plain(a.val) = b.val else a.val = b.val end)
  from td_calls a join td_people p on p.label = a.who join td_calls b on b.who = a.who and b.call = a.call and b.phase = 'before' where a.phase = 'after';
insert into td_res(step, who, expected, actual, ok)
select 'collections have a patient', a.who || ' / ' || a.call, 'every reception collection row (debit > 0) has patient_name',
  count(*) filter (where not (x ? 'patient_name')) || ' missing of ' || count(*), count(*) filter (where not (x ? 'patient_name')) = 0
  from td_calls a join td_people p on p.label = a.who, jsonb_array_elements(a.val -> 'rows') x
 where a.phase = 'after' and a.status = 'ok' and p.kind = 'all' and x ->> 'source' in ('reception_invoice_payment', 'reception_package_payment', 'reception_package_ar_payment') and (x ->> 'debit')::numeric > 0
 group by a.who, a.call;
insert into td_res(step, who, expected, actual, ok)
select 'noncash', a.who || ' / ' || a.call, 'count / total = direct count of the register''s non-cash payments that day',
  coalesce(a.val #>> '{noncash,count}', '-') || ' / ' || coalesce(a.val #>> '{noncash,total}', '-') || ' vs ' || d.n || ' / ' || d.total,
  case when t.reg is null then not (a.val ? 'noncash') else (a.val #>> '{noncash,count}')::bigint = d.n and (a.val #>> '{noncash,total}')::numeric = d.total end
  from td_calls a join td_people p on p.label = a.who join td_targets t on t.call = a.call
  cross join lateral (select count(*) n, coalesce(sum(py.amount), 0) total from clinic_reception.payments py join clinic_reception.workspaces w on w.id = py.workspace_id and w.mode = 'live'
      join clinic_reception.shifts rs on rs.id = py.shift_id join clinic_finance.shifts fs on fs.id = rs.finance_shift_id
     where fs.register_id = t.reg and py.method <> 'cash' and (py.created_at at time zone 'Africa/Cairo')::date = t.day) d
 where a.phase = 'after' and a.status = 'ok' and p.kind = 'all';
insert into td_res(step, who, expected, actual, ok)
select 'names never sent to a non-finance role', a.who || ' / ' || a.call, 'no patient_name / noncash', a.status,
  a.status <> 'ok' or not (a.val::text like '%patient_name%' or a.val ? 'noncash')
  from td_calls a join td_people p on p.label = a.who where a.phase = 'after' and p.kind = 'other';
insert into td_res(step, who, expected, actual, ok)
select 'grants', 'statement', 'new callable by authenticated, kept body / helpers not',
  concat_ws(' / ', has_function_privilege('authenticated', 'public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint)', 'execute'),
    has_function_privilege('authenticated', 'clinic_finance.account_statement_before_details(text,date,date,boolean,uuid,integer,integer,bigint)', 'execute'),
    has_function_privilege('authenticated', 'clinic_finance.statement_entry_details(uuid)', 'execute')),
  has_function_privilege('authenticated', 'public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint)', 'execute')
  and not has_function_privilege('authenticated', 'clinic_finance.account_statement_before_details(text,date,date,boolean,uuid,integer,integer,bigint)', 'execute')
  and not has_function_privilege('authenticated', 'clinic_finance.statement_entry_details(uuid)', 'execute');
insert into td_res(step, who, expected, actual, ok)
select 'sample (review)', a.who || ' / ' || a.call, 'first enriched rows: method | doctors | services (patient names not printed here)',
  left(coalesce((select string_agg(concat_ws(' | ', x ->> 'payment_method', x ->> 'doctor_names', x ->> 'service_names'), ' ;; ')
    from (select x from jsonb_array_elements(a.val -> 'rows') x where x ? 'patient_name' limit 3) z), 'none'), 300), true
  from td_calls a join td_people p on p.label = a.who where a.phase = 'after' and a.status = 'ok' and p.kind = 'all' and a.who = (select label from td_people where kind = 'all' limit 1);
insert into td_res(step, who, expected, actual, ok)
select 'VERDICT', count(*) || ' checks', 'all ok', count(*) filter (where not coalesce(ok, false)) || ' failed', bool_and(coalesce(ok, false)) from td_res;
select n, step, who, expected, actual, ok from td_res order by coalesce(ok, false), n;
rollback;
