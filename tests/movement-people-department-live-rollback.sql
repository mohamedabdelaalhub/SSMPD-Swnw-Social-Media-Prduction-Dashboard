-- Live dry-run for 20261204100000_movement_people_department.sql («اسم المريض / القسم / الطبيب»). ONE transaction ending in ROLLBACK,
-- run as postgres. Nothing is kept. The migration body is copied verbatim between the markers (tests/movement-people-department-sql.cjs
-- checks it).
-- Real accounts: the reception user Mazen (auth f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb, workspace dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3) —
-- his own movements (no arguments = his open shift) and his latest shift by id; the financial manager — all movements of the last 7 days
-- and «كشف الخزينة» of Mazen's register (else the collection register with the latest cash collection) on its latest collection day.
-- Expected: no error that was not there before; removing the new keys (patient_name / doctor_names / department_names / branch on the
-- movements, department_names on the statement rows) gives EXACTLY the old answer; every movement from a reception payment has
-- patient_name = its patient; amounts / balances unchanged; Mazen still cannot open the statement if he could not before.
begin;
savepoint mp_guard;
select set_config('mp_live.in_txn', 'yes', true);
create temp table mp_res(n serial, step text, who text, expected text, actual text, ok boolean);
create temp table mp_calls(phase text, who text, call text, status text, val jsonb);
create temp table mp_people(label text, user_id uuid);
create temp table mp_args(call text, shift uuid, reg uuid, day date);
create or replace function pg_temp.mp_as(p_user uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
do $p$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; mz_admin uuid; d0 date := (now() at time zone 'Africa/Cairo')::date;
begin
  if current_setting('mp_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  select id into mz_admin from public.admins where user_id = mazen and active;
  if mz_admin is null then raise exception 'dry-run: Mazen (f0891d2c…) not found / not active'; end if;
  insert into mp_people values ('reception Mazen', mazen);
  insert into mp_people select 'financial_manager', a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'financial_manager' order by a.created_at limit 1;
  if (select count(*) from mp_people) < 2 then raise exception 'dry-run: no active financial manager'; end if;
  insert into mp_args values ('movements: own (no args)', null, null, null), ('movements: last 7 days (manager args)', null, null, d0);
  insert into mp_args select 'movements: Mazen''s latest shift', s.id, null, null from clinic_finance.shifts s where s.cashier_id = mz_admin order by s.opened_at desc limit 1;
  insert into mp_args
  select 'statement: collection register', null, fs.register_id, (max(p.created_at) at time zone 'Africa/Cairo')::date
    from clinic_reception.payments p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
    join clinic_reception.shifts rs on rs.id = p.shift_id join clinic_finance.shifts fs on fs.id = rs.finance_shift_id
   where p.method = 'cash' group by fs.register_id order by bool_or(fs.cashier_id = mz_admin) desc, max(p.created_at) desc limit 1;
  insert into mp_res(step, who, expected, actual, ok) values ('targets', 'Mazen admin ' || mz_admin, 'own shift + a statement register',
    (select string_agg(call || coalesce(' ' || shift::text, '') || coalesce(' ' || reg::text || ' @ ' || day, ''), ' | ') from mp_args), exists (select 1 from mp_args where reg is not null));
end
$p$;
create or replace function pg_temp.mp_probe(p_phase text) returns void language plpgsql as $probe$
declare p record; t record; v jsonb; st text;
begin
  for p in select * from mp_people loop
    for t in select * from mp_args loop
      st := 'ok'; v := null;
      begin
        perform pg_temp.mp_as(p.user_id);
        v := case when t.reg is not null then public.clinic_finance_account_statement(null, t.day, t.day, true, t.reg, 0, 500, null)
                  when t.shift is not null then public.clinic_finance_shift_movements(t.shift)
                  when t.day is not null then public.clinic_finance_shift_movements(null, t.day - 6, t.day)
                  else public.clinic_finance_shift_movements() end;
        execute 'reset role';
      exception when others then st := 'error ' || sqlstate; v := to_jsonb(left(sqlerrm, 100));
      end;
      execute 'reset role';
      insert into mp_calls values (p_phase, p.label, t.call, st, v);
    end loop;
  end loop;
end
$probe$;
select pg_temp.mp_probe('before');
-- >>> body >>>

do $$ begin
  if to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') is null then raise exception 'حركات الخزن غير موجودة'; end if;
  if to_regprocedure('clinic_finance.statement_invoice_people(uuid)') is null then raise exception 'طبّق تفاصيل كشف الخزينة (20261201230000) أولًا'; end if;
  if to_regprocedure('clinic_finance.movement_people(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.movement_people_saved_defs(name text primary key, def text not null);
revoke all on clinic_finance.movement_people_saved_defs from public, anon, authenticated;

-- one movement source (reception payment id or reception journal id) → patient / doctors / departments / branch
create function clinic_finance.movement_people(p_source uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with pay as (select rp.id, rp.patient_id from clinic_reception.payments rp where rp.id = p_source),
  jr as (select j.id, j.dimensions from clinic_reception.journal j where j.id = p_source and not exists (select 1 from pay)),
  inv as (
    select a.invoice_id id from pay join clinic_reception.allocations a on a.payment_id = pay.id
    union
    select nullif(jr.dimensions ->> 'invoice_id', '')::uuid from jr where nullif(jr.dimensions ->> 'invoice_id', '') is not null),
  o as (
    select od.provider_id, od.service_id, od.snapshot ->> 'department' dep from inv join clinic_reception.invoices i on i.id = inv.id
      join clinic_reception.orders od on od.id = i.order_id
    union
    select od.provider_id, od.service_id, od.snapshot ->> 'department' from inv join clinic_reception.invoices i on i.id = inv.id
      join clinic_reception.orders od on od.visit_id = i.visit_id where i.order_id is null and od.status <> 'cancelled'
    union
    select nullif(jr.dimensions ->> 'provider_id', '')::uuid, null::uuid, nullif(jr.dimensions ->> 'department', '') from jr
     where not exists (select 1 from inv) and nullif(jr.dimensions ->> 'provider_id', '') is not null)
  select case when exists (select 1 from pay) or exists (select 1 from jr) then jsonb_build_object(
    'patient_name', coalesce((select pt.name from pay join clinic_reception.patients pt on pt.id = pay.patient_id),
                             (select pt.name from jr join clinic_reception.patients pt on pt.id = nullif(jr.dimensions ->> 'patient_id', '')::uuid)),
    'doctor_names', (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id),
    'department_names', (select string_agg(distinct coalesce(nullif(o.dep, ''), sv.department, pr.department), '، ') from o
                          left join clinic_reception.services sv on sv.id = o.service_id left join clinic_reception.providers pr on pr.id = o.provider_id),
    'branch', (select string_agg(distinct pr.branch, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id)) end
$$;
revoke all on function clinic_finance.movement_people(uuid) from public, anon, authenticated;

-- 1) movements: + patient / doctors / departments / branch (anchor = the wallet_kind key, the last key of every row)
do $$ declare d text; n int;
  a constant text := $a$'wallet_kind',(select rp.wallet_kind from clinic_reception.payments rp where rp.id = a.source_id))$a$;
  b constant text := $b$'wallet_kind',(select rp.wallet_kind from clinic_reception.payments rp where rp.id = a.source_id)) || coalesce(clinic_finance.movement_people(a.source_id), '{}'::jsonb)$b$;
begin
  d := pg_get_functiondef('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)'::regprocedure);
  if position('movement_people' in d) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في حركات الخزن موجودة % مرة (md5 %)', n, md5(d); end if;
  insert into clinic_finance.movement_people_saved_defs values ('shift_movements', d);
  execute replace(d, a, b);
end $$;

-- 2) statement: + department_names (same orders as doctor_names / service_names)
do $$ begin
  insert into clinic_finance.movement_people_saved_defs values ('statement_invoice_people', pg_get_functiondef('clinic_finance.statement_invoice_people(uuid)'::regprocedure));
end $$;
create or replace function clinic_finance.statement_invoice_people(p_invoice uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with o as (
    select od.provider_id, od.service_id, od.snapshot ->> 'department' dep from clinic_reception.invoices i join clinic_reception.orders od on od.id = i.order_id where i.id = p_invoice
    union
    select od.provider_id, od.service_id, od.snapshot ->> 'department' from clinic_reception.invoices i join clinic_reception.orders od on od.visit_id = i.visit_id
     where i.id = p_invoice and i.order_id is null and od.status <> 'cancelled')
  select jsonb_build_object(
    'doctor_names', (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id),
    'service_names', (select string_agg(distinct sv.name, '، ') from o join clinic_reception.services sv on sv.id = o.service_id),
    'department_names', (select string_agg(distinct coalesce(nullif(o.dep, ''), sv.department, pr.department), '، ') from o
                          left join clinic_reception.services sv on sv.id = o.service_id left join clinic_reception.providers pr on pr.id = o.provider_id))
$$;
revoke all on function clinic_finance.statement_invoice_people(uuid) from public, anon, authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.mp_probe('after');

create or replace function pg_temp.mp_plain(j jsonb) returns jsonb language sql as $$
  select case when jsonb_typeof(j) <> 'object' then j
    when j ? 'movements' then j || jsonb_build_object('movements', coalesce((select jsonb_agg(x - 'patient_name' - 'doctor_names' - 'department_names' - 'branch' order by n)
      from jsonb_array_elements(coalesce(j -> 'movements', '[]'::jsonb)) with ordinality t(x, n)), '[]'::jsonb))
    when j ? 'rows' then j || jsonb_build_object('rows', coalesce((select jsonb_agg(x - 'department_names' order by n)
      from jsonb_array_elements(coalesce(j -> 'rows', '[]'::jsonb)) with ordinality t(x, n)), '[]'::jsonb))
    else j end
$$;
insert into mp_res(step, who, expected, actual, ok)
select a.call, a.who, 'same status; without the new keys identical to before',
  a.status || ' / before ' || b.status || ' — rows:' || coalesce(jsonb_array_length(coalesce(a.val -> 'movements', a.val -> 'rows'))::text, '-'),
  a.status = b.status and (a.status <> 'ok' or pg_temp.mp_plain(a.val) = b.val)
  from mp_calls a join mp_calls b on b.who = a.who and b.call = a.call and b.phase = 'before' where a.phase = 'after';
insert into mp_res(step, who, expected, actual, ok)
select 'patient on every reception receipt', a.who || ' / ' || a.call, 'patient_name = the payment''s patient; department when it has a doctor',
  count(*) || ' receipts, ' || count(*) filter (where x ->> 'patient_name' is distinct from pt.name) || ' wrong patient, '
    || count(*) filter (where x ->> 'doctor_names' is not null and x ->> 'department_names' is null) || ' doctor without department, '
    || count(*) filter (where x ->> 'department_names' is not null) || ' with department',
  count(*) filter (where x ->> 'patient_name' is distinct from pt.name) = 0 and count(*) filter (where x ->> 'doctor_names' is not null and x ->> 'department_names' is null) = 0
  from mp_calls a, jsonb_array_elements(case when jsonb_typeof(a.val -> 'movements') = 'array' then a.val -> 'movements' end) x
  join clinic_reception.payments p on p.id::text = x ->> 'source_id' join clinic_reception.patients pt on pt.id = p.patient_id
 where a.phase = 'after' and a.status = 'ok' and x ->> 'direction' = 'in' group by a.who, a.call;
insert into mp_res(step, who, expected, actual, ok)
select 'Mazen sees only his own shifts', 'reception Mazen', 'every movement row on one of his shifts',
  count(*) filter (where s.cashier_id is distinct from (select id from public.admins where user_id = 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb')) || ' foreign of ' || count(*),
  count(*) filter (where s.cashier_id is distinct from (select id from public.admins where user_id = 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb')) = 0
  from mp_calls a, jsonb_array_elements(case when jsonb_typeof(a.val -> 'movements') = 'array' then a.val -> 'movements' end) x
  left join clinic_finance.shifts s on s.id::text = x ->> 'shift_id'
 where a.phase = 'after' and a.status = 'ok' and a.who = 'reception Mazen';
insert into mp_res(step, who, expected, actual, ok)
select 'workspace dc6e99a1 receipts', 'all calls', 'receipts of the live workspace in the answers (info)',
  count(*) || ' receipts, ' || count(*) filter (where x ->> 'department_names' is not null) || ' with department', true
  from mp_calls a, jsonb_array_elements(case when jsonb_typeof(a.val -> 'movements') = 'array' then a.val -> 'movements' end) x
  join clinic_reception.payments p on p.id::text = x ->> 'source_id' and p.workspace_id = 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'
 where a.phase = 'after' and a.status = 'ok';
insert into mp_res(step, who, expected, actual, ok)
select 'statement department', a.who || ' / ' || a.call, 'collection rows with a doctor have department_names',
  count(*) filter (where x ->> 'doctor_names' is not null) || ' with doctor, ' || count(*) filter (where x ->> 'doctor_names' is not null and x ->> 'department_names' is null) || ' missing',
  count(*) filter (where x ->> 'doctor_names' is not null and x ->> 'department_names' is null) = 0
  from mp_calls a, jsonb_array_elements(case when jsonb_typeof(a.val -> 'rows') = 'array' then a.val -> 'rows' end) x
 where a.phase = 'after' and a.status = 'ok' group by a.who, a.call;
insert into mp_res(step, who, expected, actual, ok)
select 'grants', 'helpers', 'movement_people / statement_invoice_people closed; movements still callable',
  concat_ws(' / ', has_function_privilege('authenticated', 'clinic_finance.movement_people(uuid)', 'execute'), has_function_privilege('authenticated', 'clinic_finance.statement_invoice_people(uuid)', 'execute'),
    has_function_privilege('authenticated', 'public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', 'execute')),
  not has_function_privilege('authenticated', 'clinic_finance.movement_people(uuid)', 'execute') and not has_function_privilege('authenticated', 'clinic_finance.statement_invoice_people(uuid)', 'execute')
  and has_function_privilege('authenticated', 'public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', 'execute');
insert into mp_res(step, who, expected, actual, ok)
select 'sample (review)', a.who || ' / ' || a.call, 'first receipts: department | doctors | branch (patient names not printed here)',
  left(coalesce((select string_agg(concat_ws(' | ', x ->> 'department_names', x ->> 'doctor_names', x ->> 'branch'), ' ;; ')
    from (select x from jsonb_array_elements(a.val -> 'movements') x where x ->> 'direction' = 'in' limit 3) z), 'none'), 300), true
  from mp_calls a where a.phase = 'after' and a.status = 'ok' and a.val ? 'movements';
insert into mp_res(step, who, expected, actual, ok)
select 'VERDICT', count(*) || ' checks', 'all ok', count(*) filter (where not coalesce(ok, false)) || ' failed', bool_and(coalesce(ok, false)) from mp_res;
select n, step, who, expected, actual, ok from mp_res order by coalesce(ok, false), n;
rollback;
