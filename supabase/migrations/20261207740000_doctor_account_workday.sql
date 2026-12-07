-- «حساب الطبيب» by work day (owner 2026-12-07 «نفّذ شكل يوم الشغل», mockup PR #1262; Dr. Dina: the work passes midnight and people
-- get confused). READ-ONLY: public.clinic_reception_doctor_payout keeps its name, arguments, grants and every answer it gave; it only
-- ADDS keys to 'detail' and 'pending_list':
--   * every case (invoices[] of detail, and of each payout) and every payout: shift_id, shift_name (the register), shift_owner (the
--     cashier), work_day (the business day of that shift: clinic_reception.business_day(shift opened_at)), after_midnight (the Cairo
--     calendar date of the case / payout is not its work day).
--       case shift = the workspace reception shift open when the case's invoice was made, the executing employee's first
--       (orders.executed_by), then the main one, then the latest opened; else the shift of the first payment on that invoice; with no
--       shift, work_day = business_day(time of the case).
--       payout shift = doctor_payouts.shift_id (clinic_finance.shifts → registers), shown through its reception shift when linked.
--   * detail: work_today (the caller's open reception shift's work day, else business_day(now())), work_from / work_to (payload,
--     optional, «النهارده / امبارح / من … لـ …»), in_range per case, work_days[] (each work day with payable cases: count, fee, owners)
--     for «اصرف حالات يوم فات».
-- NOT changed: payable / held / paid_today / state / the cases themselves / request / approve / reject / handover / receipt / limits /
-- posting. The cases outside the chosen work days stay in invoices[] (in_range = false): the request keeps covering what it covered.
-- The previous body is kept as clinic_finance.doctor_payout_before_workday (revoked from public/anon/authenticated), like 20261205210000.
-- Rollback: supabase/rollbacks/20261207740000_doctor_account_workday.rollback.sql
-- Live dry-run (rolled back): tests/doctor-account-workday-live-rollback.sql
begin;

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

notify pgrst, 'reload schema';
commit;
