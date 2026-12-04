-- Live dry-run for 20261205010000_movement_payer_name.sql («جهة التعاقد أو سونو»). ONE transaction ending in ROLLBACK, run as postgres.
-- Nothing is kept. The migration body is copied verbatim between the markers (tests/movement-payer-name-sql.cjs checks it).
-- Real accounts, live workspace dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3: the reception user Mazen (auth f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb —
-- own open shift + his latest shift by id) and the first active 'financial_manager', 'general_manager' and 'super_admin' (all movements of the
-- last 7 days, the card «كل الحركات بالتفصيل»).
-- Expected: same status as before for every call; removing 'payer_names' gives EXACTLY the old answer; every receipt that already carried an
-- insurance claim («insurance») now has payer_names; amounts unchanged; Mazen still sees only his own shifts; the helper stays closed.
begin;
savepoint pn_guard;
select set_config('pn_live.in_txn', 'yes', true);
create temp table pn_res(n serial, step text, who text, expected text, actual text, ok boolean);
create temp table pn_calls(phase text, who text, call text, status text, val jsonb);
create temp table pn_people(label text, user_id uuid);
create temp table pn_args(call text, shift uuid, day date);
create or replace function pg_temp.pn_as(p_user uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
do $p$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; mz_admin uuid; d0 date := (now() at time zone 'Africa/Cairo')::date; r text;
begin
  if current_setting('pn_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  select id into mz_admin from public.admins where user_id = mazen and active;
  if mz_admin is null then raise exception 'dry-run: Mazen (f0891d2c…) not found / not active'; end if;
  insert into pn_people values ('reception Mazen', mazen);
  foreach r in array array['financial_manager', 'general_manager', 'super_admin'] loop
    insert into pn_people select r, a.user_id from public.admins a where a.active and a.user_id is not null and a.role = r order by a.created_at limit 1;
    if not exists (select 1 from pn_people where label = r) then raise exception 'dry-run: no active %', r; end if;
  end loop;
  insert into pn_args values ('movements: own (no args)', null, null), ('movements: last 7 days (manager args)', null, d0);
  insert into pn_args select 'movements: Mazen''s latest shift', s.id, null from clinic_finance.shifts s where s.cashier_id = mz_admin order by s.opened_at desc limit 1;
  insert into pn_res(step, who, expected, actual, ok) values ('targets', 'Mazen admin ' || mz_admin, 'Mazen + FM + GM + SA',
    (select string_agg(label, ' | ') from pn_people), (select count(*) from pn_people) = 4);
end
$p$;
create or replace function pg_temp.pn_probe(p_phase text) returns void language plpgsql as $probe$
declare p record; t record; v jsonb; st text;
begin
  for p in select * from pn_people loop
    for t in select * from pn_args loop
      st := 'ok'; v := null;
      begin
        perform pg_temp.pn_as(p.user_id);
        v := case when t.shift is not null then public.clinic_finance_shift_movements(t.shift)
                  when t.day is not null then public.clinic_finance_shift_movements(null, t.day - 6, t.day)
                  else public.clinic_finance_shift_movements() end;
        execute 'reset role';
      exception when others then st := 'error ' || sqlstate; v := to_jsonb(left(sqlerrm, 100));
      end;
      execute 'reset role';
      insert into pn_calls values (p_phase, p.label, t.call, st, v);
    end loop;
  end loop;
end
$probe$;
select pg_temp.pn_probe('before');
-- >>> body >>>
do $$ begin
  if to_regprocedure('clinic_finance.movement_people(uuid)') is null then raise exception 'طبّق اسم المريض / القسم / الطبيب (20261204100000) أولًا'; end if;
  if position('payer_names' in pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure)) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into clinic_finance.movement_people_saved_defs values ('movement_people_before_payer', pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure));

-- one movement source (reception payment id or reception journal id) → patient / doctors / departments / branch / contracting entity
create or replace function clinic_finance.movement_people(p_source uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with pay as (select rp.id, rp.patient_id from clinic_reception.payments rp where rp.id = p_source),
  jr as (select j.id, j.dimensions from clinic_reception.journal j where j.id = p_source and not exists (select 1 from pay)),
  inv as (
    select a.invoice_id id from pay join clinic_reception.allocations a on a.payment_id = pay.id
    union
    select nullif(jr.dimensions ->> 'invoice_id', '')::uuid from jr where nullif(jr.dimensions ->> 'invoice_id', '') is not null),
  o as (
    select od.id oid, od.provider_id, od.service_id, od.snapshot ->> 'department' dep from inv join clinic_reception.invoices i on i.id = inv.id
      join clinic_reception.orders od on od.id = i.order_id
    union
    select od.id, od.provider_id, od.service_id, od.snapshot ->> 'department' from inv join clinic_reception.invoices i on i.id = inv.id
      join clinic_reception.orders od on od.visit_id = i.visit_id where i.order_id is null and od.status <> 'cancelled'
    union
    select null::uuid, nullif(jr.dimensions ->> 'provider_id', '')::uuid, null::uuid, nullif(jr.dimensions ->> 'department', '') from jr
     where not exists (select 1 from inv) and nullif(jr.dimensions ->> 'provider_id', '') is not null)
  select case when exists (select 1 from pay) or exists (select 1 from jr) then jsonb_build_object(
    'patient_name', coalesce((select pt.name from pay join clinic_reception.patients pt on pt.id = pay.patient_id),
                             (select pt.name from jr join clinic_reception.patients pt on pt.id = nullif(jr.dimensions ->> 'patient_id', '')::uuid)),
    'doctor_names', (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id),
    'department_names', (select string_agg(distinct coalesce(nullif(o.dep, ''), sv.department, pr.department), '، ') from o
                          left join clinic_reception.services sv on sv.id = o.service_id left join clinic_reception.providers pr on pr.id = o.provider_id),
    'branch', (select string_agg(distinct pr.branch, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id),
    'payer_names', coalesce(
      (select string_agg(distinct nullif(btrim(q.snapshot ->> 'entity_name'), ''), '، ') from o join clinic_reception.order_quotes q on q.order_id = o.oid),
      (select string_agg(distinct nullif(btrim(e.name), ''), '، ') from inv join clinic_reception.claims c on c.invoice_id = inv.id
         join clinic_reception.entities e on e.id = c.entity_id),
      (select string_agg(distinct nullif(btrim(ap.payer_entity_name), ''), '، ') from inv join clinic_reception.invoices i on i.id = inv.id
         join clinic_reception.visits v on v.id = i.visit_id join clinic_reception.appointments ap on ap.id = v.appointment_id
        where ap.payer_kind in ('contract', 'union')))) end
$$;
revoke all on function clinic_finance.movement_people(uuid) from public, anon, authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.pn_probe('after');

create or replace function pg_temp.pn_plain(j jsonb) returns jsonb language sql as $$
  select case when jsonb_typeof(j) = 'object' and j ? 'movements' then j || jsonb_build_object('movements', coalesce((select jsonb_agg(x - 'payer_names' order by n)
      from jsonb_array_elements(coalesce(j -> 'movements', '[]'::jsonb)) with ordinality t(x, n)), '[]'::jsonb)) else j end
$$;
insert into pn_res(step, who, expected, actual, ok)
select a.call, a.who, 'same status; without payer_names identical to before',
  a.status || ' / before ' || b.status || ' — rows:' || coalesce(jsonb_array_length(a.val -> 'movements')::text, '-'),
  a.status = b.status and (a.status <> 'ok' or pg_temp.pn_plain(a.val) = b.val)
  from pn_calls a join pn_calls b on b.who = a.who and b.call = a.call and b.phase = 'before' where a.phase = 'after';
insert into pn_res(step, who, expected, actual, ok)
select 'payer on receipts', a.who || ' / ' || a.call, 'every receipt with an insurance claim has payer_names; the rest show «سونو» in the UI',
  count(*) || ' receipts, ' || count(*) filter (where x ->> 'payer_names' is not null) || ' with an entity, '
    || count(*) filter (where x ->> 'payer_names' is null) || ' سونو, '
    || count(*) filter (where x -> 'insurance' is not null and jsonb_typeof(x -> 'insurance') = 'object' and x ->> 'payer_names' is null) || ' insured without entity',
  count(*) filter (where x -> 'insurance' is not null and jsonb_typeof(x -> 'insurance') = 'object' and x ->> 'payer_names' is null) = 0
  from pn_calls a, jsonb_array_elements(case when jsonb_typeof(a.val -> 'movements') = 'array' then a.val -> 'movements' end) x
 where a.phase = 'after' and a.status = 'ok' and x ->> 'direction' = 'in' group by a.who, a.call;
insert into pn_res(step, who, expected, actual, ok)
select 'no payer on non-patient rows', a.who || ' / ' || a.call, 'expenses / handover (no movement_people) carry no payer',
  count(*) filter (where x ->> 'payer_names' is not null and x ->> 'patient_name' is null and x ->> 'doctor_names' is null) || ' unexpected',
  count(*) filter (where x ->> 'payer_names' is not null and x ->> 'patient_name' is null and x ->> 'doctor_names' is null) = 0
  from pn_calls a, jsonb_array_elements(case when jsonb_typeof(a.val -> 'movements') = 'array' then a.val -> 'movements' end) x
 where a.phase = 'after' and a.status = 'ok' group by a.who, a.call;
insert into pn_res(step, who, expected, actual, ok)
select 'Mazen sees only his own shifts', 'reception Mazen', 'every movement row on one of his shifts',
  count(*) filter (where s.cashier_id is distinct from (select id from public.admins where user_id = 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb')) || ' foreign of ' || count(*),
  count(*) filter (where s.cashier_id is distinct from (select id from public.admins where user_id = 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb')) = 0
  from pn_calls a, jsonb_array_elements(case when jsonb_typeof(a.val -> 'movements') = 'array' then a.val -> 'movements' end) x
  left join clinic_finance.shifts s on s.id::text = x ->> 'shift_id'
 where a.phase = 'after' and a.status = 'ok' and a.who = 'reception Mazen';
insert into pn_res(step, who, expected, actual, ok)
select 'workspace dc6e99a1 receipts', 'all calls', 'receipts of the live workspace in the answers (info)',
  count(*) || ' receipts, ' || count(*) filter (where x ->> 'payer_names' is not null) || ' with an entity', true
  from pn_calls a, jsonb_array_elements(case when jsonb_typeof(a.val -> 'movements') = 'array' then a.val -> 'movements' end) x
  join clinic_reception.payments p on p.id::text = x ->> 'source_id' and p.workspace_id = 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'
 where a.phase = 'after' and a.status = 'ok';
insert into pn_res(step, who, expected, actual, ok)
select 'grants', 'helper', 'movement_people closed; movements still callable',
  concat_ws(' / ', has_function_privilege('authenticated', 'clinic_finance.movement_people(uuid)', 'execute'),
    has_function_privilege('authenticated', 'public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', 'execute')),
  not has_function_privilege('authenticated', 'clinic_finance.movement_people(uuid)', 'execute')
  and has_function_privilege('authenticated', 'public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', 'execute');
insert into pn_res(step, who, expected, actual, ok)
select 'sample (review)', a.who || ' / ' || a.call, 'entity names on the first receipts (no patient names printed)',
  left(coalesce((select string_agg(coalesce(x ->> 'payer_names', 'سونو') || ' | ' || coalesce(x ->> 'doctor_names', '-'), ' ;; ')
    from (select x from jsonb_array_elements(a.val -> 'movements') x where x ->> 'direction' = 'in' limit 5) z), 'none'), 300), true
  from pn_calls a where a.phase = 'after' and a.status = 'ok' and a.val ? 'movements' and a.who <> 'reception Mazen';
insert into pn_res(step, who, expected, actual, ok)
select 'VERDICT', count(*) || ' checks', 'all ok', count(*) filter (where not coalesce(ok, false)) || ' failed', bool_and(coalesce(ok, false)) from pn_res;
select n, step, who, expected, actual, ok from pn_res order by coalesce(ok, false), n;
rollback;
