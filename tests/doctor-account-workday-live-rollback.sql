-- Live dry-run for 20261207740000_doctor_account_workday.sql («حساب الطبيب» بيوم الشغل, owner 2026-12-07 «نفّذ شكل يوم الشغل»).
-- ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept. The migration body is copied verbatim between the markers.
-- Real accounts: a plain reception account (docs/LIVE-TESTS.md pick), an accountant, a plain customer-service account.
-- Real data: the live workspace and the doctor with the most payable cases right now.
-- Checks: every case / payout has a work day, and a shift name + owner whenever a shift was found; a case after midnight maps to the
-- previous work day (a real one when there is, and a 2020 fixture shift inside this transaction); the work-day filter; customer
-- service refused; money identical before and after (payable, held, paid today, state, every case fee, payouts, desk_payable / held).
begin;
savepoint wd_guard;
select set_config('wd_live.in_txn', 'yes', true);
create temp table wd_res(n serial, step text, expected text, actual text, ok boolean);
create temp table wd_calls(phase text, who text, call text, status text, val jsonb);
create temp table wd_people(label text, admin_id uuid, user_id uuid);
do $p$
declare ws uuid; prov uuid; rec_admin uuid; rec_uid uuid; acc_admin uuid; acc_uid uuid; cs_admin uuid; cs_uid uuid;
begin
  if current_setting('wd_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  if to_regprocedure('clinic_finance.doctor_payout_before_money_scope(text,jsonb,uuid)') is null then raise exception 'طبّق فصل الأرقام (20261205210000) الأول'; end if;
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md), widened: there is no plain customer_service login on live, so ANY active signed-in account
  -- whose role AND extra roles give no access to this screen (money_scope() = 'none': not super / GM / FM / accountant / reception)
  select xr_a.id, xr_a.user_id into cs_admin, cs_uid
    from public.admins xr_a
   where xr_a.active and xr_a.user_id is not null
     and xr_a.role not in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception')
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception'))
   order by (xr_a.role in ('customer_service','page_manager','designer','approver')) desc, xr_a.created_at, xr_a.id
   limit 1;
  if cs_admin is null then raise exception 'no account without access to «حساب الطبيب» to test the refusal with'; end if;
  select xr_a.id, xr_a.user_id into acc_admin, acc_uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'accountant' and xr_a.user_id is not null order by xr_a.created_at, xr_a.id limit 1;
  insert into wd_people values ('reception', rec_admin, rec_uid), ('accountant', acc_admin, acc_uid), ('no_access', cs_admin, cs_uid);
  select pr.id into prov from clinic_reception.providers pr
   where pr.workspace_id = ws and pr.active and pr.doctor_key is not null
   order by (select count(*) from clinic_finance.desk_payable(pr.doctor_key)) desc,
            (select count(*) from clinic_finance.desk_payouts dp where dp.provider_id = pr.id) desc, pr.name
   limit 1;
  perform set_config('wd_live.ws', coalesce(ws::text, ''), true); perform set_config('wd_live.prov', coalesce(prov::text, ''), true);
  insert into wd_res(step, expected, actual, ok) values ('fixture', 'live workspace + plain reception + accountant + a linked doctor',
    coalesce(ws::text, 'no ws') || ' / ' || coalesce(rec_admin::text, '-') || ' / ' || coalesce(acc_admin::text, 'no accountant') || ' / ' || coalesce(cs_admin::text, 'no account without access') || ' / ' || coalesce(prov::text, 'no doctor'),
    ws is not null and rec_admin is not null and acc_admin is not null and cs_admin is not null and prov is not null);
end
$p$;
create or replace function pg_temp.wd_call(p_phase text, p_who text, p_call text, p_payload jsonb) returns void language plpgsql as $probe$
declare who_uid uuid; v jsonb; st text := 'ok'; act text := split_part(p_call, ':', 1);
begin
  select user_id into who_uid from wd_people where label = p_who;
  if who_uid is null then insert into wd_calls values (p_phase, p_who, p_call, 'no account', null); return; end if;
  begin
    perform set_config('request.jwt.claim.sub', who_uid::text, true);
    perform set_config('request.jwt.claims', jsonb_build_object('sub', who_uid, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    v := public.clinic_reception_doctor_payout(act, p_payload, null);
    execute 'reset role';
  exception when others then st := 'error ' || sqlstate; v := to_jsonb(left(sqlerrm, 120));
  end;
  execute 'reset role';
  insert into wd_calls values (p_phase, p_who, p_call, st, v);
end
$probe$;
create or replace function pg_temp.wd_probe(p_phase text) returns void language plpgsql as $probe2$
declare ws uuid := nullif(current_setting('wd_live.ws', true), '')::uuid; prov uuid := nullif(current_setting('wd_live.prov', true), '')::uuid;
  base jsonb := jsonb_build_object('workspace_id', ws, 'provider_id', prov);
begin
  perform pg_temp.wd_call(p_phase, 'reception', 'detail', base);
  perform pg_temp.wd_call(p_phase, 'accountant', 'detail', base);
  perform pg_temp.wd_call(p_phase, 'accountant', 'pending_list', '{}'::jsonb);
  perform pg_temp.wd_call(p_phase, 'no_access', 'detail', base);
end
$probe2$;
create temp table wd_money(phase text, payable numeric, held numeric, cases int, fee numeric);
insert into wd_money select 'before', (select coalesce(sum(x.fee), 0) from clinic_finance.desk_payable(p.doctor_key) x), clinic_finance.desk_held(p.doctor_key),
  (select count(*) from clinic_finance.desk_payable(p.doctor_key)), clinic_finance.doctor_balance(p.doctor_key)
  from clinic_reception.providers p where p.id = nullif(current_setting('wd_live.prov', true), '')::uuid;
select pg_temp.wd_probe('before');
-- >>> body >>>

do $$ begin
  if to_regprocedure('public.clinic_reception_doctor_payout(text,jsonb,uuid)') is null
     or to_regprocedure('clinic_finance.doctor_payout_before_money_scope(text,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.business_day(timestamptz)') is null then
    raise exception 'مكونات حساب الطبيب أو يوم الشغل غير موجودة';
  end if;
  if to_regprocedure('clinic_finance.doctor_payout_before_workday(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the reception shift of the workspace open v_at p_at (executing employee first, then the main shift, then the latest opened)
create function clinic_finance.workday_rx_shift(p_ws uuid, p_at timestamptz, p_cashier uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select s.id from clinic_reception.shifts s
   where s.workspace_id = p_ws and s.opened_at <= p_at and coalesce(s.closed_at, s.opened_at + interval '20 hours') >= p_at
   order by (s.cashier_id = p_cashier) desc nulls last, s.is_main desc, s.opened_at desc, s.id
   limit 1
$$;

-- shift name / owner / work day of a moment, from a reception shift or a finance shift (or neither)
create function clinic_finance.workday_info(p_at timestamptz, p_rshift uuid, p_fshift uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare sid uuid; reg text; v_owner text; opened timestamptz; wd date;
begin
  if p_rshift is not null then
    select s.id, r.name, coalesce(nullif(btrim(a.name), ''), a.email), s.opened_at into sid, reg, v_owner, opened
      from clinic_reception.shifts s left join clinic_reception.registers r on r.id = s.register_id left join public.admins a on a.id = s.cashier_id
     where s.id = p_rshift;
  end if;
  if sid is null and p_fshift is not null then
    select s.id, r.name, coalesce(nullif(btrim(a.name), ''), a.email), s.opened_at into sid, reg, v_owner, opened
      from clinic_finance.shifts s left join clinic_finance.registers r on r.id = s.register_id left join public.admins a on a.id = s.cashier_id
     where s.id = p_fshift;
  end if;
  wd := clinic_reception.business_day(coalesce(opened, p_at));
  return jsonb_build_object('shift_id', sid, 'shift_name', reg, 'shift_owner', v_owner, 'work_day', wd,
    'after_midnight', p_at is not null and (p_at at time zone 'Africa/Cairo')::date <> wd);
end $$;

-- one case (a reception invoice RX-… or a finance invoice)
create function clinic_finance.workday_case(p_invoice uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare ws uuid; v_at timestamptz; who uuid; rs uuid; fs uuid;
begin
  select i.workspace_id, i.created_at, o.executed_by into ws, v_at, who
    from clinic_reception.invoices i left join clinic_reception.orders o on o.id = i.order_id where i.id = p_invoice;
  if found then
    rs := clinic_finance.workday_rx_shift(ws, v_at, who);
    if rs is null then
      select p.shift_id into rs from clinic_reception.allocations l join clinic_reception.payments p on p.id = l.payment_id
       where l.invoice_id = p_invoice and p.shift_id is not null order by p.created_at, p.id limit 1;
    end if;
    return clinic_finance.workday_info(v_at, rs, null);
  end if;
  select i.created_at, i.created_by into v_at, who from clinic_finance.invoices i where i.id = p_invoice;
  if not found then return '{}'::jsonb; end if;
  select s.id into fs from clinic_finance.shifts s
   where s.cashier_id = who and s.opened_at <= v_at and coalesce(s.closed_at, s.opened_at + interval '20 hours') >= v_at order by s.opened_at desc limit 1;
  if fs is null then
    select p.shift_id into fs from clinic_finance.payments p where p.invoice_id = p_invoice and p.shift_id is not null order by p.created_at, p.id limit 1;
  end if;
  select r.id into rs from clinic_reception.shifts r where fs is not null and r.finance_shift_id = fs limit 1;
  return clinic_finance.workday_info(v_at, rs, fs);
end $$;

-- one payout (doctor_payouts.shift_id), v_at the time it was approved (else asked)
create function clinic_finance.workday_payout(p_payout uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare fs uuid; v_at timestamptz; rs uuid;
begin
  select q.shift_id, coalesce(q.reviewed_at, q.created_at) into fs, v_at from clinic_finance.doctor_payouts q where q.id = p_payout;
  if not found then return '{}'::jsonb; end if;
  select r.id into rs from clinic_reception.shifts r where fs is not null and r.finance_shift_id = fs limit 1;
  return clinic_finance.workday_info(v_at, rs, fs);
end $$;

-- adds the work-day keys to each case of an array (a case keeps every key it had)
create function clinic_finance.workday_cases(p_list jsonb) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when jsonb_typeof(p_list) is distinct from 'array' then p_list else coalesce((
    select jsonb_agg(case when jsonb_typeof(e) = 'object' and nullif(e->>'invoice_id', '') is not null
                          then e || clinic_finance.workday_case((e->>'invoice_id')::uuid)
                          else e end order by n)
      from jsonb_array_elements(p_list) with ordinality t(e, n)), '[]'::jsonb) end
$$;

-- adds the work-day keys to a payout object and to its cases
create function clinic_finance.workday_payout_json(p jsonb) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when jsonb_typeof(p) is distinct from 'object' or nullif(p->>'id', '') is null then p
    else p || clinic_finance.workday_payout((p->>'id')::uuid)
           || case when jsonb_typeof(p->'invoices') = 'array' then jsonb_build_object('invoices', clinic_finance.workday_cases(p->'invoices')) else '{}'::jsonb end end
$$;

revoke all on function clinic_finance.workday_rx_shift(uuid, timestamptz, uuid), clinic_finance.workday_info(timestamptz, uuid, uuid),
  clinic_finance.workday_case(uuid), clinic_finance.workday_payout(uuid), clinic_finance.workday_cases(jsonb), clinic_finance.workday_payout_json(jsonb)
  from public, anon, authenticated;

alter function public.clinic_reception_doctor_payout(text, jsonb, uuid) rename to doctor_payout_before_workday;
alter function public.doctor_payout_before_workday(text, jsonb, uuid) set schema clinic_finance;

create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare out jsonb; me uuid; ws uuid; wf date; wt date; today date; opened timestamptz; list jsonb;
begin
  out := clinic_finance.doctor_payout_before_workday(p_action, p_payload, p_token);   -- every access check and every amount first
  if jsonb_typeof(out) is distinct from 'object' then return out; end if;   -- not an object (null, array, scalar): unchanged
  if p_action = 'detail' then
    begin
      wf := nullif(p_payload->>'work_from', '')::date;
      wt := nullif(p_payload->>'work_to', '')::date;
    exception when others then raise exception 'راجع يوم الشغل';
    end;
    if wf is null and wt is not null then wf := wt; end if;
    if wt is null and wf is not null then wt := wf; end if;
    if wf > wt then raise exception 'يوم الشغل «من» لازم يبقى قبل «لـ»'; end if;
    me := public.my_admin_id(); ws := nullif(p_payload->>'workspace_id', '')::uuid;
    select s.opened_at into opened from clinic_reception.shifts s
     where s.workspace_id = ws and s.cashier_id = me and s.status = 'open' order by s.opened_at desc limit 1;
    today := clinic_reception.business_day(coalesce(opened, now()));
    list := case when jsonb_typeof(out->'invoices') = 'array' then clinic_finance.workday_cases(out->'invoices') else '[]'::jsonb end;
    list := coalesce((select jsonb_agg(case when jsonb_typeof(e) = 'object' then e || jsonb_build_object('in_range', wf is null or e->>'work_day' is null or ((e->>'work_day')::date between wf and wt)) else e end order by n)
                        from jsonb_array_elements(list) with ordinality t(e, n)), '[]'::jsonb);
    out := out || case when jsonb_typeof(out->'invoices') = 'array' then jsonb_build_object('invoices', list) else '{}'::jsonb end || jsonb_build_object('work_today', today, 'work_from', wf, 'work_to', wt,
      'work_days', coalesce((select jsonb_agg(jsonb_build_object('day', d.day, 'count', d.n, 'fee', d.fee, 'owners', d.owners, 'in_range', d.in_range) order by d.day desc)
         from (select (e->>'work_day')::date as day, count(*) as n, sum(coalesce((e->>'fee')::numeric, 0)) as fee,
                      coalesce(jsonb_agg(distinct e->'shift_owner') filter (where e->>'shift_owner' is not null), '[]'::jsonb) as owners,
                      bool_and((e->>'in_range')::boolean) as in_range
                 from jsonb_array_elements(list) e where jsonb_typeof(e) = 'object' and e->>'work_day' is not null group by 1) d), '[]'::jsonb));
    if jsonb_typeof(out->'payouts') = 'array' then
      out := jsonb_set(out, '{payouts}', coalesce((select jsonb_agg(clinic_finance.workday_payout_json(e) order by n)
               from jsonb_array_elements(out->'payouts') with ordinality t(e, n)), '[]'::jsonb));
    end if;
  elsif p_action = 'pending_list' and jsonb_typeof(out->'items') = 'array' then
    out := jsonb_set(out, '{items}', coalesce((select jsonb_agg(clinic_finance.workday_payout_json(e) order by n)
             from jsonb_array_elements(out->'items') with ordinality t(e, n)), '[]'::jsonb));
  end if;
  return out;
end $$;

-- grants: the new public function gets exactly the grants the previous one had; the kept body is closed
do $g$
declare r record;
begin
  execute 'revoke all on function public.clinic_reception_doctor_payout(text,jsonb,uuid) from public, anon, authenticated';
  for r in select a.grantee, a.privilege_type from pg_proc pp, aclexplode(coalesce(pp.proacl, acldefault('f', pp.proowner))) a
            where pp.oid = 'clinic_finance.doctor_payout_before_workday(text,jsonb,uuid)'::regprocedure and a.grantee <> pp.proowner loop
    execute format('grant %s on function public.clinic_reception_doctor_payout(text,jsonb,uuid) to %s', r.privilege_type,
                   case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_finance.doctor_payout_before_workday(text,jsonb,uuid) from public, anon, authenticated';
end
$g$;

-- <<< body <<<
select pg_temp.wd_probe('after');
insert into wd_money select 'after', (select coalesce(sum(x.fee), 0) from clinic_finance.desk_payable(p.doctor_key) x), clinic_finance.desk_held(p.doctor_key),
  (select count(*) from clinic_finance.desk_payable(p.doctor_key)), clinic_finance.doctor_balance(p.doctor_key)
  from clinic_reception.providers p where p.id = nullif(current_setting('wd_live.prov', true), '')::uuid;
do $c$
declare d jsonb; b jsonb; x jsonb; y jsonb; n int; bad int; wd date; f jsonb; cnt int; ok_all boolean; rs uuid; info jsonb; reg uuid; sh uuid; me uuid; nm text;
  ws uuid := nullif(current_setting('wd_live.ws', true), '')::uuid; prov uuid := nullif(current_setting('wd_live.prov', true), '')::uuid;
begin
  -- 1) every case / payout has a work day, and a shift name + owner whenever a shift was found
  begin
    select val into d from wd_calls where phase = 'after' and who = 'reception' and call = 'detail' and status = 'ok';
    if d is null then raise exception 'reception detail failed: %', (select status || ' ' || coalesce(val::text, '') from wd_calls where phase = 'after' and who = 'reception' and call = 'detail'); end if;
    select count(*), count(*) filter (where e->>'work_day' is null or (e->>'shift_id' is not null and (e->>'shift_owner' is null or e->>'shift_name' is null)) or e->'in_range' is null)
      into n, bad from jsonb_array_elements(d->'invoices') e;
    select count(*) filter (where e->>'shift_id' is not null) into cnt from jsonb_array_elements(d->'invoices') e;
    insert into wd_res(step, expected, actual, ok) values ('cases: work day + shift name/owner', 'every case has work_day (and name + owner when a shift was found)',
      n || ' cases, ' || cnt || ' with a shift, ' || bad || ' bad', bad = 0);
    select count(*), count(*) filter (where e->>'work_day' is null or (e->>'shift_id' is not null and (e->>'shift_owner' is null or e->>'shift_name' is null)))
      into n, bad from jsonb_array_elements(coalesce(d->'payouts', '[]'::jsonb)) e;
    insert into wd_res(step, expected, actual, ok) values ('payouts: work day + shift name/owner', 'every payout has work_day (and name + owner)', n || ' payouts, ' || bad || ' bad', bad = 0);
    select count(*) filter (where (e->>'work_day')::date > ((e->>'created_at')::timestamptz at time zone 'Africa/Cairo')::date) into bad from jsonb_array_elements(d->'invoices') e;
    insert into wd_res(step, expected, actual, ok) values ('cases: work day never after the calendar day', '0', bad::text, bad = 0);
  exception when others then insert into wd_res(step, expected, actual, ok) values ('cases / payouts', 'no error', sqlerrm, false);
  end;
  -- 2) after midnight → previous work day: real cases (if any) and a 2020 fixture shift
  begin
    select count(*), count(*) filter (where (e->>'work_day')::date >= ((e->>'created_at')::timestamptz at time zone 'Africa/Cairo')::date)
      into n, bad from jsonb_array_elements(d->'invoices') e where (e->>'after_midnight')::boolean;
    insert into wd_res(step, expected, actual, ok) values ('real cases after midnight', 'each one on an earlier work day', n || ' after midnight, ' || bad || ' bad', bad = 0);
    select admin_id into me from wd_people where label = 'reception';
    insert into clinic_reception.registers(workspace_id, name, direction) values (ws, 'wd-live-test ' || gen_random_uuid(), 'both') returning id into reg;
    insert into clinic_reception.shifts(workspace_id, register_id, cashier_id, status, opened_at, closed_at)
      values (ws, reg, me, 'reviewed', '2020-01-05 16:00 Africa/Cairo', '2020-01-06 03:30 Africa/Cairo') returning id into sh;
    rs := clinic_finance.workday_rx_shift(ws, '2020-01-06 02:49 Africa/Cairo', me);
    info := clinic_finance.workday_info('2020-01-06 02:49 Africa/Cairo', rs, null);
    select coalesce(nullif(btrim(a.name), ''), a.email) into nm from public.admins a where a.id = me;
    insert into wd_res(step, expected, actual, ok) values ('fixture case 6 Jan 2:49 am', 'shift ' || sh || ', work day 2020-01-05, after midnight, owner ' || coalesce(nm, '?'),
      coalesce(rs::text, 'no shift') || ' / ' || info::text, rs = sh and info->>'work_day' = '2020-01-05' and (info->>'after_midnight')::boolean and info->>'shift_owner' = nm);
    info := clinic_finance.workday_info('2020-01-08 02:49 Africa/Cairo', null, null);
    insert into wd_res(step, expected, actual, ok) values ('no shift at 8 Jan 2:49 am', 'business day 2020-01-07 (cutoff ' || to_char(clinic_reception.business_day_cutoff(), 'HH24:MI') || ')', info::text,
      info->>'work_day' = case when clinic_reception.business_day_cutoff() > time '02:49' then '2020-01-07' else '2020-01-08' end);
  exception when others then insert into wd_res(step, expected, actual, ok) values ('after midnight', 'no error', sqlerrm, false);
  end;
  -- 3) the work-day filter
  begin
    wd := coalesce((select (e->>'work_day')::date from jsonb_array_elements(d->'invoices') e limit 1), (d->>'work_today')::date);
    perform pg_temp.wd_call('filter', 'reception', 'detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'work_from', wd, 'work_to', wd));
    select val into f from wd_calls where phase = 'filter' and status = 'ok';
    select count(*) filter (where (e->>'in_range')::boolean is distinct from ((e->>'work_day')::date = wd)) into bad from jsonb_array_elements(f->'invoices') e;
    insert into wd_res(step, expected, actual, ok) values ('filter ' || wd, 'in_range = (work_day = ' || wd || '), same cases, work_from/to echoed',
      coalesce(bad::text, 'no answer') || ' bad / ' || jsonb_array_length(coalesce(f->'invoices', '[]')) || ' vs ' || jsonb_array_length(d->'invoices') || ' cases / ' || coalesce(f->>'work_from', '-'),
      bad = 0 and jsonb_array_length(f->'invoices') = jsonb_array_length(d->'invoices') and f->>'work_from' = wd::text and f->>'work_to' = wd::text
      and f->'payable' = d->'payable' and f->'held' = d->'held');
    select count(*) filter (where (w->>'in_range')::boolean is distinct from ((w->>'day')::date = wd)) into bad from jsonb_array_elements(f->'work_days') w;
    insert into wd_res(step, expected, actual, ok) values ('work_days list', 'one row per work day, in_range only on ' || wd, jsonb_array_length(f->'work_days') || ' days, ' || bad || ' bad', bad = 0);
    perform pg_temp.wd_call('filter-bad', 'reception', 'detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'work_from', wd + 1, 'work_to', wd));
    insert into wd_res(step, expected, actual, ok) select 'filter from > to', 'refused', status || ' ' || coalesce(val::text, ''), status like 'error%' from wd_calls where phase = 'filter-bad';
  exception when others then insert into wd_res(step, expected, actual, ok) values ('filter', 'no error', sqlerrm, false);
  end;
  -- 4) a role without access to the screen is refused (before and after) — never skipped
  insert into wd_res(step, expected, actual, ok)
  select 'no-access role (' || coalesce((select a.role from public.admins a join wd_people pp on pp.admin_id = a.id where pp.label = 'no_access'), '?') || ') detail (' || ph.phase || ')',
         'error 42501 (money_scope = none)', coalesce(c.status, 'not called') || ' ' || coalesce(c.val::text, ''), coalesce(c.status = 'error 42501', false)
    from (values ('before'), ('after')) ph(phase) left join wd_calls c on c.who = 'no_access' and c.phase = ph.phase and c.call = 'detail';
  -- 5) money identical before and after
  for x in select to_jsonb(c) c from wd_calls c where phase = 'after' and who <> 'no_access' loop
    select val into b from wd_calls where phase = 'before' and who = x->>'who' and call = x->>'call';
    y := x->'val';
    begin
      if x->>'status' <> 'ok' or jsonb_typeof(y) is distinct from 'object' or jsonb_typeof(b) is distinct from 'object' then
        -- not an object answer (e.g. the account has no reception access to this workspace): the same answer before and after
        ok_all := x->>'status' = (select status from wd_calls where phase = 'before' and who = x->>'who' and call = x->>'call') and y is not distinct from b;
        insert into wd_res(step, expected, actual, ok) values ('money ' || (x->>'who') || ' ' || (x->>'call'), 'same answer before / after (not an object: ' || coalesce(jsonb_typeof(y), 'null') || ')',
          (x->>'status') || ' / before ' || coalesce((select status from wd_calls where phase = 'before' and who = x->>'who' and call = x->>'call'), '-') || ' ' || left(coalesce(y::text, ''), 80), coalesce(ok_all, false));
        continue;
      end if;
      if x->>'call' = 'detail' then
        ok_all := (y->'payable') = (b->'payable') and (y->'held') = (b->'held') and (y->'paid_today') = (b->'paid_today') and (y->'state') = (b->'state')
          and (select coalesce(jsonb_agg(jsonb_build_object('id', e->'invoice_id', 'fee', e->'fee', 'amount', e->'amount', 'ref', e->'reference') order by n2), '[]') from jsonb_array_elements(y->'invoices') with ordinality t(e, n2))
            = (select coalesce(jsonb_agg(jsonb_build_object('id', e->'invoice_id', 'fee', e->'fee', 'amount', e->'amount', 'ref', e->'reference') order by n2), '[]') from jsonb_array_elements(b->'invoices') with ordinality t(e, n2))
          and (select coalesce(jsonb_agg(jsonb_build_object('id', e->'id', 'gross', e->'gross', 'status', e->'status') order by n2), '[]') from jsonb_array_elements(y->'payouts') with ordinality t(e, n2))
            = (select coalesce(jsonb_agg(jsonb_build_object('id', e->'id', 'gross', e->'gross', 'status', e->'status') order by n2), '[]') from jsonb_array_elements(b->'payouts') with ordinality t(e, n2));
      else
        ok_all := (select coalesce(jsonb_agg(jsonb_build_object('id', e->'id', 'gross', e->'gross') order by n2), '[]') from jsonb_array_elements(y->'items') with ordinality t(e, n2))
            = (select coalesce(jsonb_agg(jsonb_build_object('id', e->'id', 'gross', e->'gross') order by n2), '[]') from jsonb_array_elements(b->'items') with ordinality t(e, n2))
          and (y->'approver') = (b->'approver');
      end if;
      -- and nothing of the previous answer changed: every key it had keeps its value (only keys are added)
      ok_all := ok_all and (select count(*) from jsonb_each(b) e where y->e.key is distinct from e.value and e.key not in ('invoices', 'payouts', 'items')) = 0;
      insert into wd_res(step, expected, actual, ok) values ('money ' || (x->>'who') || ' ' || (x->>'call'), 'identical amounts before / after',
        (x->>'status') || ' / before ' || coalesce((select status from wd_calls where phase = 'before' and who = x->>'who' and call = x->>'call'), '-'), coalesce(ok_all, false) and x->>'status' = 'ok');
    exception when others then insert into wd_res(step, expected, actual, ok) values ('money ' || (x->>'who') || ' ' || (x->>'call'), 'no error', sqlerrm, false);
    end;
  end loop;
  insert into wd_res(step, expected, actual, ok)
  select 'desk_payable / held / balance', 'identical', a.payable || '/' || a.held || '/' || a.cases || '/' || a.fee || ' vs ' || b2.payable || '/' || b2.held || '/' || b2.cases || '/' || b2.fee,
         a.payable = b2.payable and a.held = b2.held and a.cases = b2.cases and a.fee = b2.fee
    from wd_money a, wd_money b2 where a.phase = 'after' and b2.phase = 'before';
  -- 6) grants: same as before on the public name, the kept body closed
  insert into wd_res(step, expected, actual, ok) values ('grants', 'authenticated yes, anon no, kept body closed',
    has_function_privilege('authenticated', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)', 'execute') || '/' ||
    has_function_privilege('anon', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)', 'execute') || '/' ||
    has_function_privilege('authenticated', 'clinic_finance.doctor_payout_before_workday(text,jsonb,uuid)', 'execute'),
    has_function_privilege('authenticated', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)', 'execute')
    and not has_function_privilege('anon', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_finance.doctor_payout_before_workday(text,jsonb,uuid)', 'execute'));
end
$c$;
insert into wd_res(step, expected, actual, ok)
select 'VERDICT', count(*) || ' checks', count(*) filter (where ok is false) || ' failed, ' || count(*) filter (where ok is null) || ' skipped', bool_and(ok) filter (where ok is not null) from wd_res;
select n, step, expected, actual, case when ok is null then 'SKIP' when ok then 'PASS' else 'FAIL' end as result from wd_res order by ok nulls first, n;
rollback;
