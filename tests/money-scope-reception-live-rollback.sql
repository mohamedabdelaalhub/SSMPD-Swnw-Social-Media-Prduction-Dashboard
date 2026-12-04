-- Live dry-run for 20261205210000_money_scope_reception.sql («فصل الأرقام المالية» PR2). ONE transaction ending in ROLLBACK, run as
-- postgres, AFTER PR1 (20261201140000) is applied (or applied inside the same transaction first). Nothing is kept.
-- The migration body is copied verbatim between the markers (tests/money-scope-reception-sql.cjs checks it).
-- Real accounts (primary role, no extra finance / reception role unless said): customer_service, nursing, head_nursing, sono_doctor,
-- doctor_assistant, reception, general_manager, accountant, financial_manager + up to 2 accounts with an EXTRA finance role.
-- Real data on the live workspace: today's snapshot, the doctors board, the latest visit with an invoice (print / supplies), the
-- latest active package (cancel quote), today's multi-payment receipts, the legacy packages list.
-- Expected:
--   reception / GM / accountant / FM / extra finance role: every answer identical to before (snapshot: + money_hidden false);
--   customer service: snapshot money_hidden = true, NO key that is money (clinic_reception.money_key) left with a number anywhere
--     except the list prices price / sale_price / unit_price; flags present; doctor board refused 42501; multi-payments empty;
--     print / legacy / cancel quote / supplies without money keys (or the same refusal as before);
--   nursing / head nursing / sono doctor / assistant: the same as customer service and no list price either.
--   «numeric keys left» rows (ok = true) list every other number key still sent to a money-free role — review them by eye.
begin;
savepoint mr_guard;
select set_config('mr_live.in_txn', 'yes', true);
create temp table mr_res(n serial, step text, who text, expected text, actual text, ok boolean);
create temp table mr_calls(phase text, who text, call text, status text, val jsonb);
create temp table mr_people(label text, admin_id uuid, user_id uuid, kind text);
do $p$
declare fin text[] := array['super_admin', 'general_manager', 'financial_manager', 'accountant']; r record; ws uuid; vis uuid; pkg uuid;
begin
  if current_setting('mr_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق PR1 (20261201140000) الأول أو جوه نفس الترانزاكشن'; end if;
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select i.visit_id into vis from clinic_reception.invoices i where i.workspace_id = ws and i.visit_id is not null order by i.created_at desc limit 1;
  select k.id into pkg from clinic_reception.packages k where k.workspace_id = ws and k.status = 'active' order by k.purchased_at desc limit 1;
  perform set_config('mr_live.ws', coalesce(ws::text, ''), true);
  perform set_config('mr_live.vis', coalesce(vis::text, ''), true);
  perform set_config('mr_live.pkg', coalesce(pkg::text, ''), true);
  for r in select * from (values ('customer_service', 'none_cs'), ('nursing', 'none'), ('head_nursing', 'none'), ('sono_doctor', 'none'), ('doctor_assistant', 'none'),
                                 ('reception', 'same'), ('general_manager', 'same'), ('accountant', 'same'), ('financial_manager', 'same')) v(role, kind) loop
    -- primary OR extra role (live: customer service is page_manager + extra customer_service); a money-free role must hold no
    -- finance / reception role at all, and only the customer-service account may hold customer_service (list prices)
    insert into mr_people select r.role, a.id, a.user_id, r.kind from public.admins a
     where a.active and a.user_id is not null
       and (a.role = r.role or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = r.role))
       and (r.kind = 'same' and (r.role = 'reception' or r.role = any(fin))
              and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin) and x.role <> r.role)
              and (r.role <> 'reception' or a.role <> all(fin))
            or r.kind like 'none%' and a.role <> all(fin || array['reception'])
              and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin || array['reception']))
              and (r.kind = 'none_cs' or (a.role <> 'customer_service' and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = 'customer_service'))))
     order by (a.role = r.role) desc, a.created_at limit 1;
  end loop;
  -- no active customer-service login without a finance / reception role on the server: borrow an active money-free account that is
  -- not already one of the accounts above and make it customer_service inside this transaction only (rolled back with everything else).
  -- guard_admin_changes() lets only a super admin change a role: act as the first active primary super admin for this one update.
  if not exists (select 1 from mr_people where kind = 'none_cs') then
    select a.id, a.user_id, a.role into r from public.admins a
     where a.active and a.user_id is not null and a.role <> all(fin || array['reception', 'customer_service'])
       and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin || array['reception']))
       and a.id not in (select admin_id from mr_people)
     order by a.created_at limit 1;
    if r.id is not null then
      perform set_config('request.jwt.claim.sub', (select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1)::text, true);
      perform set_config('request.jwt.claims', json_build_object('sub', (select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1), 'role', 'authenticated')::text, true);
      update public.admins set role = 'customer_service' where id = r.id;
      perform set_config('request.jwt.claim.sub', '', true); perform set_config('request.jwt.claims', '', true);
      insert into mr_people values ('customer_service', r.id, r.user_id, 'none_cs');
      insert into mr_res(step, who, expected, actual, ok) values ('fixture customer service', r.role || ' -> customer_service (in this transaction only)',
        'used because no real one exists without a finance / reception role', r.id::text, true);
    end if;
  end if;
  insert into mr_people select 'extra finance role (' || a.role || ' + ' || x.role || ')', a.id, a.user_id, 'same' from public.admin_extra_roles x join public.admins a on a.id = x.admin_id
   where a.active and a.user_id is not null and x.role = any(fin) and a.role <> all(fin) limit 2;
  insert into mr_res(step, who, expected, actual, ok) values
    ('fixture workspace / visit / package', coalesce(ws::text, 'none'), 'live workspace (visit / package may be none)', coalesce(ws::text, 'none') || ' / ' || coalesce(vis::text, '-') || ' / ' || coalesce(pkg::text, '-'), ws is not null),
    ('accounts', (select string_agg(label, ', ') from mr_people), 'customer_service + reception + one finance account at least', (select count(*)::text from mr_people),
     exists (select 1 from mr_people where kind = 'none_cs') and exists (select 1 from mr_people where label = 'reception') and exists (select 1 from mr_people where label in ('general_manager', 'accountant', 'financial_manager')));
end
$p$;
create or replace function pg_temp.mr_probe(p_phase text) returns void language plpgsql as $probe$
declare p record; c text; v jsonb; st text;
  ws uuid := nullif(current_setting('mr_live.ws', true), '')::uuid; vis uuid := nullif(current_setting('mr_live.vis', true), '')::uuid;
  pkg uuid := nullif(current_setting('mr_live.pkg', true), '')::uuid; day date := (now() at time zone 'Africa/Cairo')::date;
  calls text[] := array['snapshot', 'doctor_board', 'invoice_print', 'multi_payments', 'legacy_packages', 'cancel_quote', 'visit_supplies'];
begin
  for p in select * from mr_people loop
    foreach c in array calls loop
      st := 'ok'; v := null;
      if c = 'invoice_print' and vis is null or c = 'cancel_quote' and pkg is null or c = 'visit_supplies' and vis is null then continue; end if;
      begin
        perform set_config('request.jwt.claim.sub', p.user_id::text, true);
        perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        if c = 'snapshot' then v := public.clinic_reception_snapshot(ws, day, day);
        elsif c = 'doctor_board' then v := public.clinic_reception_doctor_payout('board', jsonb_build_object('workspace_id', ws, 'day', day), null);
        elsif c = 'invoice_print' then v := public.clinic_reception_invoice_print(ws, vis);
        elsif c = 'multi_payments' then v := public.clinic_reception_multi_payments(jsonb_build_object('from', day - 30, 'to', day));
        elsif c = 'legacy_packages' then v := public.clinic_reception_legacy_packages(ws, null);
        elsif c = 'cancel_quote' then v := public.clinic_reception_package_cancel_quote(ws, pkg);
        else v := public.clinic_reception_visit_supplies(ws, 'list', jsonb_build_object('visit_id', vis)); end if;
        execute 'reset role';
      exception when others then st := 'error ' || sqlstate; v := to_jsonb(left(sqlerrm, 100));
      end;
      execute 'reset role';
      insert into mr_calls values (p_phase, p.label, c, st, v);
    end loop;
  end loop;
end
$probe$;
select pg_temp.mr_probe('before');
-- a second call before the migration: whatever differs between the two calls (a clock, a token, an unordered list) is volatile
-- and is not counted as a change made by the migration
select pg_temp.mr_probe('before2');
-- >>> body >>>
do $$ begin
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق فصل الأرقام PR1 (20261201140000) أولًا'; end if;
  if to_regprocedure('clinic_reception.snapshot_before_money_scope(uuid,date,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_snapshot(uuid,date,date)') is null
     or to_regprocedure('public.clinic_reception_doctor_payout(text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_reception_invoice_print(uuid,uuid)') is null
     or to_regprocedure('public.clinic_reception_multi_payments(jsonb)') is null
     or to_regprocedure('public.clinic_reception_legacy_packages(uuid,uuid)') is null
     or to_regprocedure('public.clinic_reception_package_cancel_quote(uuid,uuid)') is null
     or to_regprocedure('public.clinic_reception_visit_supplies(uuid,text,jsonb)') is null then
    raise exception 'دالة من دوال الاستقبال مش موجودة — راجع الترتيب';
  end if;
end $$;

-- ---------- helpers ----------
-- a money key: an amount / due / credit / price / cost / fee / revenue / balance … (not a percentage, not a count); a key holding a
-- true/false value (has_due, unpaid, is_paid …) is a flag and is always kept
create function clinic_reception.money_key(k text) returns boolean language sql immutable parallel safe set search_path = pg_catalog as $$
  select k ~ '^(amount|due|paid|price|unit_price|sale_price|cost|unit_cost|highest_cost|fee|doctor_fee|total|subtotal|credit|credited_total|balance|gross|net|funded|refund|refundable|value|allocated_value|expected|difference|opening_book|collected|collected_here|collected_total|applied|contract_price|payable|held|paid_today|claim|shortfall|prorata_refund|conditional_refund|forfeited_discount|consumed_at_package|consumed_at_standard|platform_share|recognized|outstanding|counted|contractual|allowance|markup|paid_before|shift_expense_max)$'
      or k ~ '(_amount|_total|_price|_cost|_fee|_revenue|_coverage|_balance|_refund|_value|_allowance|_due|_credit)$'
$$;
-- remove money keys from an object (and from objects / arrays nested up to p_depth levels); p_keep = keys kept anyway
create function clinic_reception.money_strip(j jsonb, p_keep text[] default '{}', p_depth int default 2) returns jsonb
language sql immutable parallel safe set search_path = pg_catalog, public as $$
  select case jsonb_typeof(j)
    when 'object' then coalesce((select jsonb_object_agg(e.key,
        case when p_depth > 0 and jsonb_typeof(e.value) in ('object', 'array') then clinic_reception.money_strip(e.value, p_keep, p_depth - 1) else e.value end)
      from jsonb_each(j) e where not (clinic_reception.money_key(e.key) and jsonb_typeof(e.value) <> 'boolean') or e.key = any(p_keep)), '{}'::jsonb)
    when 'array' then coalesce((select jsonb_agg(
        case when jsonb_typeof(x) in ('object', 'array') then clinic_reception.money_strip(x, p_keep, p_depth) else x end order by n)
      from jsonb_array_elements(j) with ordinality t(x, n)), '[]'::jsonb)
    else j end
$$;
revoke all on function clinic_reception.money_key(text) from public, anon, authenticated;
revoke all on function clinic_reception.money_strip(jsonb, text[], int) from public, anon, authenticated;
-- remove the named keys at every depth (used where a key is an amount in one payload and a percentage in another)
create function clinic_reception.drop_keys(j jsonb, k text[]) returns jsonb language sql immutable parallel safe set search_path = pg_catalog as $$
  select case jsonb_typeof(j)
    when 'object' then coalesce((select jsonb_object_agg(e.key, clinic_reception.drop_keys(e.value, k)) from jsonb_each(j) e where not (e.key = any(k))), '{}'::jsonb)
    when 'array' then coalesce((select jsonb_agg(clinic_reception.drop_keys(x, k) order by n) from jsonb_array_elements(j) with ordinality t(x, n)), '[]'::jsonb)
    else j end
$$;
revoke all on function clinic_reception.drop_keys(jsonb, text[]) from public, anon, authenticated;

-- add a boolean flag to every element of a top-level array: flag = (element ->> src)::numeric > 0
create function clinic_reception.money_flag(j jsonb, p_key text, p_src text, p_flag text) returns jsonb
language sql immutable parallel safe set search_path = pg_catalog as $$
  select case when jsonb_typeof(j -> p_key) = 'array' then jsonb_set(j, array[p_key], coalesce((
      select jsonb_agg(case when jsonb_typeof(x) = 'object'
          then x || jsonb_build_object(p_flag, coalesce(case when jsonb_typeof(x -> p_src) = 'number' then (x ->> p_src)::numeric > 0 end, false))
          else x end order by n)
        from jsonb_array_elements(j -> p_key) with ordinality t(x, n)), '[]'::jsonb))
    else j end
$$;
revoke all on function clinic_reception.money_flag(jsonb, text, text, text) from public, anon, authenticated;

-- ---------- 1) snapshot ----------
alter function public.clinic_reception_snapshot(uuid, date, date) rename to snapshot_before_money_scope;
alter function public.snapshot_before_money_scope(uuid, date, date) set schema clinic_reception;

create function public.clinic_reception_snapshot(p_workspace uuid, p_from date default current_date, p_to date default current_date)
returns jsonb language plpgsql volatile security definer set search_path = pg_catalog, public as $$
declare r jsonb; out jsonb := '{}'::jsonb; e record; keep text[]; list_keep text[];
begin
  r := clinic_reception.snapshot_before_money_scope(p_workspace, p_from, p_to);   -- access check first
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
    out := out || jsonb_build_object(e.key, case when jsonb_typeof(e.value) in ('object', 'array') then clinic_reception.money_strip(e.value, keep, 8) else e.value end);
  end loop;
  return out || jsonb_build_object('money_hidden', true);
end $$;

-- ---------- 2) doctor payout desk ----------
alter function public.clinic_reception_doctor_payout(text, jsonb, uuid) rename to doctor_payout_before_money_scope;
alter function public.doctor_payout_before_money_scope(text, jsonb, uuid) set schema clinic_finance;
create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if public.money_scope() = 'none' then
    raise exception 'حساب الطبيب متاح للاستقبال والحسابات بس' using errcode = '42501';
  end if;
  return clinic_finance.doctor_payout_before_money_scope(p_action, p_payload, p_token);
end $$;

-- ---------- 3) invoice print / legacy packages / package cancel quote / visit supplies ----------
alter function public.clinic_reception_invoice_print(uuid, uuid) rename to invoice_print_before_money_scope;
alter function public.invoice_print_before_money_scope(uuid, uuid) set schema clinic_reception;
create function public.clinic_reception_invoice_print(p_workspace uuid, p_visit uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_reception.invoice_print_before_money_scope(p_workspace, p_visit);
  -- «discount» / «insurer» on the printed invoice are amounts (discount pounds, insurer share), not percentages
  if public.money_scope() = 'none' then return clinic_reception.drop_keys(clinic_reception.money_strip(r, '{}', 8), array['discount', 'insurer']) || jsonb_build_object('money_hidden', true); end if;
  return r;
end $$;

alter function public.clinic_reception_legacy_packages(uuid, uuid) rename to legacy_packages_before_money_scope;
alter function public.legacy_packages_before_money_scope(uuid, uuid) set schema clinic_reception;
create function public.clinic_reception_legacy_packages(p_workspace uuid, p_patient uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_reception.legacy_packages_before_money_scope(p_workspace, p_patient);
  if public.money_scope() = 'none' then return clinic_reception.money_strip(r, '{}', 8); end if;
  return r;
end $$;

alter function public.clinic_reception_package_cancel_quote(uuid, uuid) rename to package_cancel_quote_before_money_scope;
alter function public.package_cancel_quote_before_money_scope(uuid, uuid) set schema clinic_reception;
create function public.clinic_reception_package_cancel_quote(p_workspace uuid, p_package uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_reception.package_cancel_quote_before_money_scope(p_workspace, p_package);
  if public.money_scope() = 'none' then return clinic_reception.money_strip(r, '{}', 8); end if;
  return r;
end $$;

alter function public.clinic_reception_visit_supplies(uuid, text, jsonb) rename to visit_supplies_before_money_scope;
alter function public.visit_supplies_before_money_scope(uuid, text, jsonb) set schema clinic_reception;
create function public.clinic_reception_visit_supplies(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_reception.visit_supplies_before_money_scope(p_workspace, p_action, p_payload);
  if public.money_scope() = 'none' then return clinic_reception.money_strip(r, '{}', 8); end if;
  return r;
end $$;

-- ---------- 4) multi-payment receipts ----------
alter function public.clinic_reception_multi_payments(jsonb) rename to multi_payments_before_money_scope;
alter function public.multi_payments_before_money_scope(jsonb) set schema clinic_reception;
create function public.clinic_reception_multi_payments(p jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is not null and public.money_scope() = 'none' then
    return jsonb_build_object('receipts', 0, 'multi', 0, 'multi_visits', 0, 'rows', '[]'::jsonb, 'money_hidden', true);
  end if;
  return clinic_reception.multi_payments_before_money_scope(p);
end $$;

-- ---------- grants: each new public function gets exactly the grants the previous one had; the kept body is closed ----------
do $g$
declare pair text[]; r record;
begin
  foreach pair slice 1 in array array[
    ['clinic_reception.snapshot_before_money_scope(uuid,date,date)', 'public.clinic_reception_snapshot(uuid,date,date)'],
    ['clinic_finance.doctor_payout_before_money_scope(text,jsonb,uuid)', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)'],
    ['clinic_reception.invoice_print_before_money_scope(uuid,uuid)', 'public.clinic_reception_invoice_print(uuid,uuid)'],
    ['clinic_reception.legacy_packages_before_money_scope(uuid,uuid)', 'public.clinic_reception_legacy_packages(uuid,uuid)'],
    ['clinic_reception.package_cancel_quote_before_money_scope(uuid,uuid)', 'public.clinic_reception_package_cancel_quote(uuid,uuid)'],
    ['clinic_reception.visit_supplies_before_money_scope(uuid,text,jsonb)', 'public.clinic_reception_visit_supplies(uuid,text,jsonb)'],
    ['clinic_reception.multi_payments_before_money_scope(jsonb)', 'public.clinic_reception_multi_payments(jsonb)']] loop
    execute format('revoke all on function %s from public, anon, authenticated', pair[2]);
    for r in select a.grantee, a.privilege_type from pg_proc pp, aclexplode(coalesce(pp.proacl, acldefault('f', pp.proowner))) a
              where pp.oid = pair[1]::regprocedure and a.grantee <> pp.proowner loop
      execute format('grant %s on function %s to %s', r.privilege_type, pair[2], case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
    end loop;
    execute format('revoke all on function %s from public, anon, authenticated', pair[1]);
  end loop;
end
$g$;

notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.mr_probe('after');

-- every leaf of a payload, with its path
-- arrays are compared as sets: every array is sorted by its elements' canonical text (no fixed order on the server)
create or replace function pg_temp.mr_canon(j jsonb) returns jsonb language sql immutable as $c$
  select case jsonb_typeof(j)
    when 'object' then coalesce((select jsonb_object_agg(e.key, pg_temp.mr_canon(e.value)) from jsonb_each(j) e), '{}'::jsonb)
    when 'array' then coalesce((select jsonb_agg(c order by c::text) from (select pg_temp.mr_canon(x) c from jsonb_array_elements(j) x) t), '[]'::jsonb)
    else j end
$c$;
create or replace function pg_temp.mr_flat(j jsonb) returns table(p text, v jsonb) language sql as $f$
  with recursive t(p, v) as (
    select '', j
    union all
    select t.p || '/' || e.k, e.v from t, lateral (
      select key as k, value as v from jsonb_each(case when jsonb_typeof(t.v) = 'object' then t.v end)
      union all
      select (n - 1)::text, x from jsonb_array_elements(case when jsonb_typeof(t.v) = 'array' then t.v end) with ordinality a(x, n)) e)
  select p, v from t where jsonb_typeof(v) not in ('object', 'array') or v in ('{}'::jsonb, '[]'::jsonb)
$f$;
create temp table mr_flat_all as
select c.phase, c.who, c.call, x.p, x.v from mr_calls c, pg_temp.mr_flat(pg_temp.mr_canon(c.val)) x where c.status = 'ok';
create temp table mr_volatile as
select coalesce(b.who, c.who) who, coalesce(b.call, c.call) call, coalesce(b.p, c.p) p
  from (select * from mr_flat_all where phase = 'before') b
  full join (select * from mr_flat_all where phase = 'before2') c on c.who = b.who and c.call = b.call and c.p = b.p
 where b.v is distinct from c.v;
create temp table mr_diff as
select coalesce(a.who, b.who) who, coalesce(a.call, b.call) call, coalesce(a.p, b.p) p
  from (select * from mr_flat_all where phase = 'after') a
  full join (select * from mr_flat_all where phase = 'before') b on b.who = a.who and b.call = a.call and b.p = a.p
 where a.v is distinct from b.v and coalesce(a.p, b.p) <> '/money_hidden'
   and not exists (select 1 from mr_volatile o where o.who = coalesce(a.who, b.who) and o.call = coalesce(a.call, b.call) and o.p = coalesce(a.p, b.p));

-- every number still sent, with its key (to check money-free roles)
create temp table mr_leaves as
select a.who, a.call, kv ->> 'key' as k
  from mr_calls a, jsonb_path_query(a.val, 'strict $.**') o, jsonb_path_query(o, '$.keyvalue()') kv
 where a.phase = 'after' and a.status = 'ok' and jsonb_typeof(o) = 'object' and jsonb_typeof(kv -> 'value') = 'number';

insert into mr_res(step, who, expected, actual, ok)
select a.call, a.who,
  case when p.kind = 'same' then 'identical to before (volatile fields ignored)' when a.call = 'doctor_board' then 'refused 42501'
       when a.call = 'multi_payments' then 'empty (money_hidden)' when a.call = 'snapshot' then 'money_hidden = true, flags, no money key'
       else 'no money key (or the same refusal as before)' end,
  a.status || case when p.kind = 'same' then ' | changed: ' || coalesce((select string_agg(d.p, ', ' order by d.p) from (select d.p from mr_diff d where d.who = a.who and d.call = a.call order by d.p limit 5) d), 'none')
                   || ' | volatile: ' || (select count(*) from mr_volatile o where o.who = a.who and o.call = a.call)
              else ' | money keys left: ' || coalesce((select string_agg(distinct l.k, ', ') from mr_leaves l where l.who = a.who and l.call = a.call
                     and (clinic_reception.money_key(l.k) or (a.call = 'invoice_print' and l.k in ('discount', 'insurer')))
                     and not (p.kind = 'none_cs' and a.call = 'snapshot' and l.k in ('price', 'sale_price', 'unit_price'))), 'none') end
    || ' ' || left(coalesce(a.val::text, ''), 60),
  case when p.kind = 'same' then
         a.status = b.status and not exists (select 1 from mr_diff d where d.who = a.who and d.call = a.call)
         and (a.call <> 'snapshot' or a.status <> 'ok' or a.val -> 'money_hidden' = 'false'::jsonb)
       when a.call = 'doctor_board' then a.status = 'error 42501'
       when a.call = 'multi_payments' then a.status = 'ok' and (a.val ->> 'receipts')::int = 0 and a.val -> 'money_hidden' = 'true'::jsonb
       when a.call = 'snapshot' then a.status = 'ok' and a.val -> 'money_hidden' = 'true'::jsonb
         and not exists (select 1 from mr_leaves l where l.who = a.who and l.call = a.call and clinic_reception.money_key(l.k)
                           and not (p.kind = 'none_cs' and l.k in ('price', 'sale_price', 'unit_price')))
       else (a.status <> 'ok' and a.status = b.status)
         or (a.status = 'ok' and not exists (select 1 from mr_leaves l where l.who = a.who and l.call = a.call
                                              and (clinic_reception.money_key(l.k) or (a.call = 'invoice_print' and l.k in ('discount', 'insurer'))))) end
  from mr_calls a join mr_people p on p.label = a.who left join mr_calls b on b.who = a.who and b.call = a.call and b.phase = 'before'
 where a.phase = 'after';
insert into mr_res(step, who, expected, actual, ok)
select 'flags present (snapshot)', p.label, 'has_due / has_credit / unpaid / billable_priced present where those lists are not empty',
       concat_ws(' ', 'patients:' || jsonb_array_length(coalesce(a.val -> 'patients', '[]')), 'invoices:' || jsonb_array_length(coalesce(a.val -> 'invoices', '[]'))),
       coalesce((select bool_and(x ? 'has_due' and x ? 'has_credit') from jsonb_array_elements(coalesce(a.val -> 'patients', '[]')) x), true)
       and coalesce((select bool_and(x ? 'unpaid') from jsonb_array_elements(coalesce(a.val -> 'invoices', '[]')) x), true)
  from mr_calls a join mr_people p on p.label = a.who where a.phase = 'after' and a.call = 'snapshot' and a.status = 'ok' and p.kind like 'none%';
insert into mr_res(step, who, expected, actual, ok)
select 'numeric keys left (review)', who || ' / ' || call, 'counts / percentages / numbers only', string_agg(distinct k, ', '), true
  from mr_leaves where who in (select label from mr_people where kind like 'none%') group by who, call;
insert into mr_res(step, who, expected, actual, ok)
select 'VERDICT', count(*) || ' checks', 'all ok', count(*) filter (where not coalesce(ok, false)) || ' failed', bool_and(coalesce(ok, false)) from mr_res;
select n, step, who, expected, actual, ok from mr_res order by coalesce(ok, false), n;
rollback;
