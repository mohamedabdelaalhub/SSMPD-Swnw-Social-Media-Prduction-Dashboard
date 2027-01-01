-- LIVE dry-run of 20270103430000_receipt_photo_check.sql. ONE transaction, everything is rolled back; no photo is uploaded, nothing is sent.
-- Fixture: one throwaway patient, a throwaway cashier with an own drawer, a throwaway colleague and a throwaway super admin, on the live workspace. The photo
-- rows are paths only. Money goes through the REAL clinic_reception_command('collect'). Invented numbers. Real drawers, payments and the ledger are only read.
-- Output: step / ok / detail rows only (no names, no phones).
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create temp table _md5(name text primary key, h text) on commit drop;
insert into _md5 select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname in ('public', 'ro_inner', 'clinic_reception', 'clinic_finance') and p.prokind = 'f';
create function pg_temp.sign_in(p_uid uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true); end $f$;

-- >>> body >>>
do $$ begin
  if to_regprocedure('clinic_reception.payment_numbering()') is null or to_regprocedure('clinic_reception.business_day(timestamptz)') is null or to_regclass('clinic_reception.payment_proofs') is null then raise exception 'المتطلبات ناقصة: 20261119030000'; end if;
  if to_regprocedure('public.clinic_reception_receipt_used(uuid,text,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- who it is open for: '{}' = nobody, null = everyone
create table clinic_reception.receipt_check_settings(
  id boolean primary key default true check (id),
  is_on boolean not null default false,
  only_users uuid[] default '{}',
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now(),
  check (not is_on or only_users is null or cardinality(only_users) > 0)
);
insert into clinic_reception.receipt_check_settings default values;
alter table clinic_reception.receipt_check_settings enable row level security;
revoke all on clinic_reception.receipt_check_settings from public, anon, authenticated;
create function clinic_reception.receipt_check_on(p_admin uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select s.is_on and (s.only_users is null or p_admin = any(s.only_users)) from clinic_reception.receipt_check_settings s), false) $$;
revoke all on function clinic_reception.receipt_check_on(uuid) from public, anon, authenticated;

-- 'mine' → is it open for me · 'set' (super admin): {"on": true, "only_users": [..]} | {"on": true, "everyone": true} | {"on": false}
create function public.clinic_reception_receipt_check(p_workspace uuid, p_action text default 'mine', p_payload jsonb default '{}'::jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view'); p jsonb := coalesce(p_payload, '{}'::jsonb); u uuid[] := '{}'; yes boolean;
begin
  if p_action = 'mine' then return jsonb_build_object('on', clinic_reception.receipt_check_on(me)); end if;
  if p_action <> 'set' or p_action is null or jsonb_typeof(p) <> 'object' or p->>'on' is null or p->>'on' not in ('true', 'false') then raise exception 'طلب غير صالح'; end if;
  if not public.has_role('super_admin') then raise exception 'الإعداد ده للسوبر أدمن بس' using errcode = '42501'; end if;
  yes := (p->>'on')::boolean;
  if yes then
    if (p ? 'only_users') = (coalesce(p->>'everyone', '') = 'true') then raise exception 'اختار موظف بالاسم أو «الكل»'; end if;
    if p ? 'only_users' then
      begin select array_agg(distinct x::uuid) into u from jsonb_array_elements_text(p->'only_users') x; exception when others then raise exception 'رقم الحساب غير صالح'; end;
      if u is null or (select count(*) from public.admins a where a.id = any(u) and a.active) <> cardinality(u) then raise exception 'فيه حساب مش موجود أو موقوف'; end if;
    else u := null; end if;
  end if;
  update clinic_reception.receipt_check_settings set is_on = yes, only_users = u, updated_by = me, updated_at = now();
  insert into clinic_reception.audit(workspace_id, actor_id, action, detail) values (p_workspace, me, 'receipt_check_setting', jsonb_build_object('on', yes, 'everyone', yes and u is null, 'only_users', to_jsonb(u)));
  return jsonb_build_object('on', yes, 'everyone', yes and u is null, 'only_users', to_jsonb(u));
end $$;
revoke all on function public.clinic_reception_receipt_check(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_receipt_check(uuid, text, jsonb) to authenticated;

alter table clinic_reception.payment_proofs add column details jsonb;
alter table clinic_reception.payments add column receipt_details jsonb;
-- one machine operation = one payment, even when two cashiers save at the same second
create unique index reception_payment_receipt_long on clinic_reception.payments(workspace_id, (receipt_details->>'long')) where method = 'pos' and receipt_details->>'long' is not null;

-- who recorded this receipt before (either of its two numbers), or null
create function clinic_reception.receipt_used(p_workspace uuid, p_reference text, p_long text) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('at', to_char(p.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD'), 'by', a.name, 'receipt_no', p.receipt_no)
    from clinic_reception.payments p left join public.admins a on a.id = p.created_by
   where p.workspace_id = p_workspace and p.method = 'pos'
     and (trim(p.reference) in (nullif(trim(coalesce(p_reference, '')), ''), nullif(p_long, ''))
       or p.receipt_details->>'long' in (nullif(trim(coalesce(p_reference, '')), ''), nullif(p_long, '')))
   order by p.created_at limit 1 $$;
revoke all on function clinic_reception.receipt_used(uuid, text, text) from public, anon, authenticated;

create function public.clinic_reception_receipt_used(p_workspace uuid, p_reference text, p_long text default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if not clinic_reception.receipt_check_on(clinic_reception.access(p_workspace, 'collect')) then return null; end if;
  return clinic_reception.receipt_used(p_workspace, p_reference, p_long);
end $$;
revoke all on function public.clinic_reception_receipt_used(uuid, text, text) from public, anon;
grant execute on function public.clinic_reception_receipt_used(uuid, text, text) to authenticated;

create function clinic_reception.receipt_refusal(p_used jsonb) returns text language sql immutable set search_path = pg_catalog as $$
  select 'الإيصال ده متسجل قبل كده: ' || to_char((p_used->>'at')::date, 'DD/MM/YYYY') || coalesce('، سجّله ' || (p_used->>'by'), '') $$;
revoke all on function clinic_reception.receipt_refusal(jsonb) from public, anon, authenticated;

-- the facts read from the photo, saved on the cashier's own unused photo row. Only the keys below are kept: a card number has nowhere to go.
create function public.clinic_reception_receipt_details(p_workspace uuid, p_path text, p_details jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'collect'); pf clinic_reception.payment_proofs%rowtype; d jsonb; used jsonb;
begin
  if not clinic_reception.receipt_check_on(me) then return jsonb_build_object('off', true); end if;
  if jsonb_typeof(p_details) is distinct from 'object' or octet_length(p_details::text) > 2000 then raise exception 'بيانات الإيصال غير صالحة'; end if;
  select * into pf from clinic_reception.payment_proofs where path = p_path and workspace_id = p_workspace and admin_id = me and payment_id is null for update;
  if not found then raise exception 'صورة الإيصال مش موجودة — ارفعها تاني'; end if;
  if p_details->>'status' = 'failed' then raise exception 'العملية مش ناجحة. ماينفعش تتسجل.'; end if;
  if p_details->>'service' = 'other' then raise exception 'ده مش إيصال دفع بالكارت.'; end if;
  d := jsonb_strip_nulls(jsonb_build_object(
    'source', case when p_details->>'source' = 'machine' then 'machine' else 'photo' end,
    'long', case when p_details->>'long' ~ '^[0-9]{20,30}$' then p_details->>'long' end,
    'device', case when p_details->>'device' ~ '^[0-9]{6,12}$' then p_details->>'device' end,
    'day', case when p_details->>'day' ~ '^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$' then p_details->>'day' end,
    'time', case when p_details->>'time' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then p_details->>'time' end,
    'status', case when p_details->>'status' in ('ok', 'unclear') then p_details->>'status' end,
    'service', case when p_details->>'service' in ('ok', 'unclear') then p_details->>'service' end,
    'amount', case when p_details->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (p_details->>'amount')::numeric end,
    'fee', case when p_details->>'fee' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (p_details->>'fee')::numeric end,
    'reason', nullif(left(trim(coalesce(p_details->>'reason', '')), 200), '')));
  if d ? 'day' and (d->>'day') not in (to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD'), to_char(clinic_reception.business_day(now()), 'YYYY-MM-DD')) and length(coalesce(d->>'reason', '')) < 3 then raise exception 'الإيصال من يوم تاني — اكتب السبب'; end if;
  used := clinic_reception.receipt_used(p_workspace, pf.reference, d->>'long');
  if used is not null then raise exception '%', clinic_reception.receipt_refusal(used); end if;
  update clinic_reception.payment_proofs set details = d where id = pf.id;
  return jsonb_build_object('id', pf.id);
end $$;
revoke all on function public.clinic_reception_receipt_details(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_receipt_details(uuid, text, jsonb) to authenticated;

-- runs after payment_numbering (triggers fire in name order), which picked the photo
create function clinic_reception.payment_receipt_details() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare d jsonb; used jsonb;
begin
  if new.method <> 'pos' or new.proof_path is null or not clinic_reception.receipt_check_on(new.created_by) then return new; end if;
  select details into d from clinic_reception.payment_proofs where path = new.proof_path and workspace_id = new.workspace_id;
  used := clinic_reception.receipt_used(new.workspace_id, new.reference, d->>'long');
  if used is not null then raise exception '%', clinic_reception.receipt_refusal(used); end if;
  if d is null then return new; end if;
  if (d->>'amount')::numeric <> new.amount then raise exception 'الإيصال فيه % ج.م والمطلوب % ج.م. ماينفعش يتسجل كده.', to_char((d->>'amount')::numeric, 'FM999,999,990.00'), to_char(new.amount, 'FM999,999,990.00'); end if;
  new.receipt_details := d;
  return new;
end $$;
revoke all on function clinic_reception.payment_receipt_details() from public, anon, authenticated;
create trigger payment_receipt_details before insert on clinic_reception.payments for each row execute function clinic_reception.payment_receipt_details();
notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

-- as the cashier: the message of a refused call, or null when it went through
create function pg_temp.run(p_sql text) returns text language plpgsql as $f$ begin
  execute 'set local role authenticated'; execute p_sql; execute 'reset role'; return null;
exception when others then return sqlerrm; end $f$;

do $t$
declare ws uuid; sh record; pt uuid; m text; p jsonb; x jsonb; today text := to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD'); base text;
  n int; kk text; m2 text; acc text; u uuid; i uuid; frg uuid; rrg uuid; fsh uuid; rsh uuid; cash_u uuid; cash_a uuid; root_u uuid; two_a uuid; n0 int; l0 numeric; l00 numeric;
  l1 text := '90010020030040050061'; r1 text := '90203040501'; r2 text := '90203040502'; r3 text := '90203040503'; r0 text := '90203040500';
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.created_at limit 1;
  foreach kk in array array['cash:reception:موظف تجربة أول', 'two:reception:موظف تجربة تاني', 'root:super_admin:مدير تجربة أول'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'rc-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(id, user_id, email, name, role, active) values (u, u, 'rc-' || left(u::text, 8) || '@invalid.test', split_part(kk, ':', 3), split_part(kk, ':', 2), true) returning id into i;
    if kk like 'cash%' then cash_u := u; cash_a := i; elsif kk like 'two%' then two_a := i; else root_u := u; end if;
  end loop;
  if exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'registers' and column_name = 'branch_id') then
    -- an own collection drawer on an own throwaway account (written straight in: the setup screens are not what is tried here)
    frg := gen_random_uuid(); acc := '9' || lpad((floor(random() * 1e9))::bigint::text, 9, '0');
    execute 'set local session_replication_role = replica';
    insert into clinic_finance.accounts(code, name, kind) values (acc, 'درج تجربة تراجع', 'asset');
    execute 'insert into clinic_finance.account_config(code) values ($1)' using acc; execute 'insert into clinic_finance.cash_accounts values ($1)' using acc;
    execute 'insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, operation_mode, branch_id) select $1, $2, 0, $3, ''collection'', $4, $3, ''receive'', w.branch_id from clinic_reception.workspaces w where w.id = $5'
      using frg, 'درج تجربة تراجع ' || left(frg::text, 6), cash_a, acc, ws;
    execute 'set local session_replication_role = origin';
  else insert into clinic_finance.registers(name, petty_limit, created_by) values ('درج تجربة تراجع', 0, cash_a) returning id into frg; end if;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (frg, cash_a, gen_random_uuid(), 0) returning id into fsh;
  insert into clinic_reception.registers(workspace_id, name, direction) values (ws, 'درج تجربة تراجع ' || left(gen_random_uuid()::text, 6), 'both') returning id into rrg;
  insert into clinic_reception.shifts(workspace_id, register_id, cashier_id, status, finance_shift_id) values (ws, rrg, cash_a, 'open', fsh) returning id into rsh;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, cash_a, array['view', 'book', 'execute', 'collect']), (ws, root_u, array['view']);
  select rsh id, cash_a cashier_id, cash_u user_id into sh;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'DRY-' || substr(md5(random()::text), 1, 8), 'مريض تجربة تراجع', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), sh.cashier_id) returning id into pt;
  select count(*) into n0 from clinic_reception.payments; select coalesce(sum(l.debit - l.credit), 0) into l00 from clinic_finance.lines l;
  perform pg_temp.sign_in(sh.user_id);
  base := ws::text || '/' || sh.cashier_id::text || '/dry-';
  insert into _r(step, ok, detail) values ('01 fixture', rsh is not null, 'a throwaway cashier with an own drawer');
  -- off: the same calls do nothing and the save is as today
  m := pg_temp.run(format('select public.clinic_reception_payment_proof(%L, %L, %L)', ws, r0, base || '0.jpg'));
  m := pg_temp.run(format('select public.clinic_reception_receipt_details(%L, %L, %L)', ws, base || '0.jpg', jsonb_build_object('day', '2020-01-01', 'amount', 7)));
  select details into x from clinic_reception.payment_proofs where path = base || '0.jpg';
  insert into _r(step, ok, detail) values ('01b off: nothing is stored, nothing is refused', m is null and x is null and not clinic_reception.receipt_check_on(cash_a), coalesce(m, 'ok'));
  m := pg_temp.run(format('select public.clinic_reception_command(%L, %L, %L, gen_random_uuid())', ws, 'collect', jsonb_build_object('patient_id', pt, 'amount', 6, 'method', 'pos', 'reference', r0, 'shift_id', sh.id)));
  insert into _r(step, ok, detail) values ('01c off: another amount than the photo is saved as today', m is null and exists (select 1 from clinic_reception.payments where reference = r0 and receipt_details is null), coalesce(m, 'ok'));
  m := pg_temp.run(format('select public.clinic_reception_receipt_check(%L, %L, %L)', ws, 'set', '{"on": true, "everyone": true}')); perform pg_temp.sign_in(root_u);
  m2 := pg_temp.run(format('select public.clinic_reception_receipt_check(%L, %L, %L)', ws, 'set', '{"on": true}'));
  insert into _r(step, ok, detail) values ('01d only the super admin opens it, and never by silence', m like '%سوبر%' and m2 like '%الكل%', concat_ws(' / ', m, m2));
  m := pg_temp.run(format('select public.clinic_reception_receipt_check(%L, %L, %L)', ws, 'set', jsonb_build_object('on', true, 'only_users', jsonb_build_array(cash_a)))); perform pg_temp.sign_in(sh.user_id);
  insert into _r(step, ok, detail) values ('01e open for the named cashier only', m is null and clinic_reception.receipt_check_on(cash_a) and not clinic_reception.receipt_check_on(two_a), coalesce(m, 'ok'));

  m := pg_temp.run(format('select public.clinic_reception_payment_proof(%L, %L, %L)', ws, r1, base || '1.jpg'));
  insert into _r(step, ok, detail) values ('02 photo registered (existing function)', m is null, coalesce(m, 'ok'));
  m := pg_temp.run(format('select public.clinic_reception_receipt_details(%L, %L, %L)', ws, base || '1.jpg', jsonb_build_object('long', l1, 'device', '1000200030', 'day', today, 'time', '14:05', 'status', 'ok', 'service', 'ok', 'amount', 7, 'fee', 0, 'card', '4111111111111111')));
  insert into _r(step, ok, detail) values ('03 details saved', m is null, coalesce(m, 'ok'));
  select details into x from clinic_reception.payment_proofs where path = base || '1.jpg';
  insert into _r(step, ok, detail) values ('04 only the known keys are kept', x->>'long' = l1 and not x ? 'card', (select string_agg(k, ',' order by k) from jsonb_object_keys(x) k));
  m := pg_temp.run(format('select public.clinic_reception_command(%L, %L, %L, gen_random_uuid())', ws, 'collect', jsonb_build_object('patient_id', pt, 'amount', 8, 'method', 'pos', 'reference', r1, 'shift_id', sh.id)));
  insert into _r(step, ok, detail) values ('05 another amount than the photo: refused', coalesce(m, '') like 'الإيصال فيه 7.00%', coalesce(m, 'WENT THROUGH'));
  m := pg_temp.run(format('select public.clinic_reception_command(%L, %L, %L, gen_random_uuid())', ws, 'collect', jsonb_build_object('patient_id', pt, 'amount', 7, 'method', 'pos', 'reference', r1, 'shift_id', sh.id)));
  insert into _r(step, ok, detail) values ('06 the right amount: saved', m is null, coalesce(m, 'ok'));
  select count(*) into n from clinic_reception.payments where patient_id = pt and reference = r1 and receipt_details->>'long' = l1 and proof_path = base || '1.jpg';
  insert into _r(step, ok, detail) values ('07 both numbers and the photo on the payment', n = 1, n::text);
  execute 'set local role authenticated'; x := public.clinic_reception_receipt_used(ws, r2, l1); execute 'reset role';
  insert into _r(step, ok, detail) values ('08 the long number is found again', x->>'at' = today and x->>'receipt_no' is not null, 'at ' || coalesce(x->>'at', '—'));
  execute 'set local role authenticated'; x := public.clinic_reception_receipt_used(ws, r2, null); execute 'reset role';
  insert into _r(step, ok, detail) values ('09 a new number is free', x is null, 'ok');
  m := pg_temp.run(format('select public.clinic_reception_payment_proof(%L, %L, %L)', ws, r2, base || '2.jpg'));
  m := pg_temp.run(format('select public.clinic_reception_receipt_details(%L, %L, %L)', ws, base || '2.jpg', jsonb_build_object('long', l1, 'day', today, 'amount', 7)));
  insert into _r(step, ok, detail) values ('10 same receipt under another number: refused', coalesce(m, '') like 'الإيصال ده متسجل قبل كده%', case when m like 'الإيصال ده متسجل قبل كده%' then 'refused' else coalesce(m, 'WENT THROUGH') end);
  m := pg_temp.run(format('select public.clinic_reception_receipt_details(%L, %L, %L)', ws, base || '2.jpg', jsonb_build_object('day', '2020-01-01', 'amount', 9)));
  insert into _r(step, ok, detail) values ('11 another day without a reason: refused', coalesce(m, '') like 'الإيصال من يوم تاني%', coalesce(m, 'WENT THROUGH'));
  m := pg_temp.run(format('select public.clinic_reception_receipt_details(%L, %L, %L)', ws, base || '2.jpg', jsonb_build_object('status', 'failed')));
  insert into _r(step, ok, detail) values ('12 a failed operation: refused', coalesce(m, '') like 'العملية مش ناجحة%', coalesce(m, 'WENT THROUGH'));
  m := pg_temp.run(format('select public.clinic_reception_command(%L, %L, %L, gen_random_uuid())', ws, 'collect', jsonb_build_object('patient_id', pt, 'amount', 9, 'method', 'pos', 'reference', r2, 'shift_id', sh.id)));
  insert into _r(step, ok, detail) values ('13 a photo without details saves as today', m is null, coalesce(m, 'ok'));
  -- money: what this run put in is exactly the three saved payments, the books balance, and no older payment moved
  select count(*) into n from clinic_reception.payments; select coalesce(sum(l.debit - l.credit), 0) into l0 from clinic_finance.lines l;
  insert into _r(step, ok, detail) values ('13b three payments of 22 in all, debit = credit in the ledger, the cash drawer got nothing', n = n0 + 3 and l0 = l00
    and (select sum(amount) from clinic_reception.payments where patient_id = pt) = 22 and not exists (select 1 from clinic_reception.payments where patient_id = pt and method = 'cash'), (n - n0)::text);
exception when others then insert into _r(step, ok, detail) values ('99 stopped', false, sqlerrm);
end $t$;

-- >>> rollback >>>
drop trigger if exists payment_receipt_details on clinic_reception.payments;
drop function if exists clinic_reception.payment_receipt_details();
drop function if exists public.clinic_reception_receipt_details(uuid, text, jsonb);
drop function if exists public.clinic_reception_receipt_used(uuid, text, text);
drop function if exists clinic_reception.receipt_refusal(jsonb);
drop function if exists clinic_reception.receipt_used(uuid, text, text);
drop function if exists public.clinic_reception_receipt_check(uuid, text, jsonb);
drop function if exists clinic_reception.receipt_check_on(uuid);
drop table if exists clinic_reception.receipt_check_settings;
drop index if exists clinic_reception.reception_payment_receipt_long;
alter table clinic_reception.payments drop column if exists receipt_details;
alter table clinic_reception.payment_proofs drop column if exists details;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '14 rollback body: every function as before', count(*) = 0, count(*) || ' differ' from (
  select name, h from _md5 except select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'ro_inner', 'clinic_reception', 'clinic_finance') and p.prokind = 'f') z;
select step, case when ok then 'PASS' else 'FAIL' end result, ok, detail from _r order by n;
rollback;
