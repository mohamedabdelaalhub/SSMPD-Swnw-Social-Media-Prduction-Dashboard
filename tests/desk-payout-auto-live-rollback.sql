-- LIVE dry-run of 20261224110000_desk_payout_auto — everything ROLLS BACK. As postgres. No names, no real amounts printed.
-- Throwaway doctor, patients, two drawers and three staff (@invalid.test); every step goes through the RPC the screen calls, signed in as that
-- person. The real doctors are only read (rows 2, 3).
-- ONLY AFTER CLOSING: it holds the finance day lock and the reception workspace row until its rollback (the last row prints the seconds).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.fh(o oid) returns text language sql as $f$   -- the body and who may run it, whatever the order the grants were given in
  select md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(a.grantee::text || a.privilege_type, ',' order by a.grantee::text, a.privilege_type) from aclexplode(p.proacl) a), '') from pg_proc p where p.oid = o $f$;
create temp table _before on commit drop as select p.oid, pg_temp.fh(p.oid) h, p.oid::regprocedure::text sig
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_finance', 'public', 'ro_inner') and p.prokind = 'f' and p.proname !~ '^ro_';
create temp table _acc(phase text, j jsonb, ms numeric) on commit drop;

create function pg_temp.rpc(p_who uuid, p_sql text, p_action text, p jsonb, p_token uuid, p_ws uuid default null) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p_action, p, p_token, p_ws;
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', h); end;
  perform set_config('role', home, true);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
-- the reception's own posting, signed in as the throwaway receptionist
create function pg_temp.fee(p_by uuid, p_ws uuid, p_source text, p_debit text, p_credit text, p_amount numeric, p_prov uuid, p_inv uuid) returns void language plpgsql as $f$
declare u text; begin
  select user_id::text into u from public.admins where id = p_by;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform clinic_reception.post(p_ws, p_source, gen_random_uuid(), 'تجربة أتعاب — يتلغي', p_debit, p_credit, p_amount, jsonb_build_object('provider_id', p_prov, 'invoice_id', p_inv));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $f$;
-- a finished visit of the throwaway doctor with a paid or unpaid invoice and the doctor's fee, as the service posts it
create function pg_temp.visit(p_ws uuid, p_by uuid, p_prov uuid, p_amount numeric, p_fee numeric, p_n int, out pt uuid, out inv uuid) language plpgsql as $f$
declare svc uuid; ap uuid; vi uuid; t0 timestamptz := ((current_date - 30)::timestamp + make_interval(mins => 180 + p_n * 30)) at time zone 'Africa/Cairo'; begin
  select s.id into svc from clinic_reception.services s where s.workspace_id = p_ws and s.active order by s.id limit 1;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (p_ws, 'ZZ-DPA-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', p_by) returning id into pt;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (p_ws, pt, p_prov, svc, t0, t0 + interval '10 minutes', 'completed', p_by) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (p_ws, ap, pt, 'open', p_by, now()) returning id into vi;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (p_ws, pt, vi, 'service', p_amount, 'تجربة — يتلغي') returning id into inv;
  perform pg_temp.fee(p_by, p_ws, 'doctor_fee', '5111', '2120', p_fee, p_prov, inv);
end $f$;
create function pg_temp.accounts(p_phase text) returns void language plpgsql as $f$
declare u text; j jsonb; t0 timestamptz := clock_timestamp(); begin
  u := current_setting('dpa.reader');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  j := clinic_finance.doctor_accounts();
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into _acc values (p_phase, j, round(extract(epoch from clock_timestamp() - t0)::numeric * 1000));
end $f$;
do $$ declare u uuid := gen_random_uuid(); begin   -- a throwaway reader who sees every branch
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'dpa-' || left(u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'dpa-' || left(u::text, 8) || '@invalid.test', 'تجربة قراءة (rollback)', 'super_admin', true);
  perform set_config('dpa.reader', u::text, true);
end $$;
select pg_temp.accounts('before');

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_doctor_payout(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.desk_payout_from_collection(uuid,uuid)') is null
     or to_regprocedure('clinic_finance.float_doctor_pay(uuid)') is null or to_regprocedure('clinic_finance.shift_in_transit(uuid)') is null
     or to_regprocedure('clinic_finance.doctor_payable_now(text,uuid[])') is null or to_regprocedure('clinic_finance.desk_payable(text,uuid[])') is null
     or to_regprocedure('clinic_finance.workday_case(uuid)') is null or to_regclass('clinic_finance.desk_payout_review') is null
     or to_regprocedure('clinic_finance.intermediate_alert()') is null or not exists (select 1 from pg_trigger where tgname = 'intermediate_alert_doctor' and tgrelid = 'clinic_finance.doctor_payouts'::regclass) then
    raise exception 'مكونات صرف حساب الطبيب من الاستقبال غير موجودة'; end if;
  if to_regclass('clinic_finance.desk_auto_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.desk_auto_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.desk_auto_saved_defs enable row level security;
revoke all on clinic_finance.desk_auto_saved_defs from public, anon, authenticated;

alter table clinic_finance.desk_payouts add column auto boolean not null default false;

create function clinic_finance.desk_auto_whole_days() returns boolean language sql immutable set search_path = pg_catalog as $$ select true $$;
revoke all on function clinic_finance.desk_auto_whole_days() from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ anchored patches
create function pg_temp.dpa_sub(d text, a text, b text, w text) returns text language plpgsql as $$
declare n int := (length(d) - length(replace(d, a, ''))) / length(a);
begin
  if n <> 1 then raise exception '%: الجملة المتوقعة موجودة % مرة بدل مرة واحدة (md5 %)', w, n, md5(d); end if;
  return replace(d, a, b);
end $$;

-- entry_people: since 20261218610000 the public name is a thin read-only shell and the body sits in ro_inner → the body is the one patched
insert into clinic_finance.desk_auto_saved_defs(sig, def)
select s, pg_get_functiondef(s::regprocedure) from unnest(array[
  'clinic_finance.desk_payout_from_collection(uuid,uuid)', 'clinic_finance.desk_payout_json(clinic_finance.doctor_payouts)',
  'public.clinic_finance_doctor_payout_receipt(uuid)', case when to_regprocedure('ro_inner.clinic_finance_entry_people(uuid[])') is not null then 'ro_inner.clinic_finance_entry_people(uuid[])'
    else 'public.clinic_finance_entry_people(uuid[])' end, 'clinic_finance.doctor_accounts()']) s;

do $$
declare d text; w text;
begin
  -- a collection drawer pays a desk payout inside its approval — or inside the automatic one, for the employee's own request
  w := 'clinic_finance.desk_payout_from_collection(uuid,uuid)'; select def into d from clinic_finance.desk_auto_saved_defs where sig = w;
  d := pg_temp.dpa_sub(d, 'and p_shift is not null and clinic_finance.desk_approver() and exists (', 'and p_shift is not null and exists (', w);
  d := pg_temp.dpa_sub(d, 'and q.created_by is distinct from public.my_admin_id())',
    'and ((clinic_finance.desk_approver() and q.created_by is distinct from public.my_admin_id()) or (d.auto and q.created_by = public.my_admin_id())))', w);
  execute d;

  w := 'clinic_finance.desk_payout_json(clinic_finance.doctor_payouts)'; select def into d from clinic_finance.desk_auto_saved_defs where sig = w;
  d := pg_temp.dpa_sub(d, '''reviewed_by'', (select coalesce(nullif(a.name, ''''), a.email) from public.admins a where a.id = q.reviewed_by),',
    '''auto'', d.auto, ''reviewed_by'', case when d.auto then ''السيستم — المبلغ مطابق'' else (select coalesce(nullif(a.name, ''''), a.email) from public.admins a where a.id = q.reviewed_by) end,', w);
  execute d;

  w := 'public.clinic_finance_doctor_payout_receipt(uuid)'; select def into d from clinic_finance.desk_auto_saved_defs where sig = w;
  d := pg_temp.dpa_sub(d, '''reviewed_by_name'', (select a.name from public.admins a where a.id = q.reviewed_by),',
    '''reviewed_by_name'', case when exists (select 1 from clinic_finance.desk_payouts da where da.payout_id = q.id and da.auto) then ''السيستم — المبلغ مطابق'' else (select a.name from public.admins a where a.id = q.reviewed_by) end,', w);
  execute d;

  select sig, def into w, d from clinic_finance.desk_auto_saved_defs where sig like '%.clinic_finance_entry_people(uuid[])';
  d := pg_temp.dpa_sub(d, '''approved_by'', case when o.ap is not null',
    '''approved_by'', case when exists (select 1 from clinic_finance.desk_payouts da where da.payout_id = e.source_id and da.auto) then ''السيستم — المبلغ مطابق''
                                 when o.ap is not null', w);
  execute d;

  w := 'clinic_finance.doctor_accounts()'; select def into d from clinic_finance.desk_auto_saved_defs where sig = w;
  d := pg_temp.dpa_sub(d, 'clinic_finance.doctor_balance(k.doctor_key, clinic_finance.doctor_view_branches()) balance,',
    'clinic_finance.doctor_balance(k.doctor_key, clinic_finance.doctor_view_branches()) balance,
      clinic_finance.doctor_held_fees_before_rx(k.doctor_key, clinic_finance.doctor_view_branches()) + rxw.fees held, rxw.n rx_waiting,', w);
  d := pg_temp.dpa_sub(d, 'left join pay on pay.doctor_key = k.doctor_key)',
    'left join pay on pay.doctor_key = k.doctor_key
    left join lateral (select coalesce(sum(rr.fee), 0) fees, count(*) filter (where rr.fee > 0) n
                         from clinic_finance.desk_rx_fees(k.doctor_key, clinic_finance.doctor_view_branches()) rr where not rr.paid) rxw on true)', w);
  d := pg_temp.dpa_sub(d, '''waiting'', round(r.waiting, 2), ''waiting_invoices'', r.waiting_invoices,', '''waiting'', round(r.held, 2), ''waiting_invoices'', r.waiting_invoices + r.rx_waiting,', w);
  d := pg_temp.dpa_sub(d, 'round(greatest(0, r.balance - r.waiting), 2)', 'round(greatest(0, r.balance - r.held), 2)', w);
  d := pg_temp.dpa_sub(d, 'order by greatest(0, r.balance - r.waiting) desc', 'order by greatest(0, r.balance - r.held) desc', w);
  execute d;
end $$;

-- ------------------------------------------------------------------------------------------------ the alert only when it waits
-- the setting is '1' while a request that may pay itself is being saved, '2' when that request turned out to wait (then the same alert is sent)
drop trigger intermediate_alert_doctor on clinic_finance.doctor_payouts;
create trigger intermediate_alert_doctor after insert on clinic_finance.doctor_payouts for each row
  when (coalesce(current_setting('swnw.desk_payout_auto', true), '') <> '1') execute function clinic_finance.intermediate_alert();
create trigger intermediate_alert_doctor_waits after update of status on clinic_finance.doctor_payouts for each row
  when (coalesce(current_setting('swnw.desk_payout_auto', true), '') = '2' and new.status = 'pending') execute function clinic_finance.intermediate_alert();

-- ------------------------------------------------------------------------------------------------ the request that pays
alter function public.clinic_reception_doctor_payout(text, jsonb, uuid) rename to doctor_payout_before_auto;
alter function public.doctor_payout_before_auto(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.doctor_payout_before_auto(text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- automatic desk payout (20261224110000)
declare me uuid := public.my_admin_id(); out jsonb; q clinic_finance.doctor_payouts%rowtype; rv clinic_finance.desk_payout_review%rowtype;
  v_expected numeric; v_from date; v_to date; v_key text; v_branch uuid; v_desk numeric; v_cap numeric; v_why text; v_whole boolean; v_net numeric; v_have numeric;
  v_mark constant text := 'صُرف تلقائي — مطابق للسيستم';
begin
  if p_action is distinct from 'request' or jsonb_typeof(p_payload) is distinct from 'object' or nullif(p_payload->>'expected', '') is null then
    return clinic_finance.doctor_payout_before_auto(p_action, p_payload, p_token);
  end if;
  if me is null then raise exception 'سجل الدخول'; end if;
  begin
    v_expected := (p_payload->>'expected')::numeric;
    v_from := nullif(p_payload->>'work_from', '')::date; v_to := nullif(p_payload->>'work_to', '')::date;
  exception when others then raise exception 'راجع المبلغ أو يوم الشغل'; end;
  p_payload := p_payload - 'expected' - 'work_from' - 'work_to';
  perform clinic_finance.lock_day();   -- one payout at a time: a second press or a second person waits here, then sees the first one
  if p_token is not null and exists (select 1 from clinic_finance.doctor_payouts x where x.created_by = me and x.token = p_token) then
    return clinic_finance.doctor_payout_before_auto(p_action, p_payload, p_token);   -- same press again: the first answer
  end if;
  select nullif(btrim(pr.doctor_key), ''), clinic_finance.ws_branch(pr.workspace_id) into v_key, v_branch from clinic_reception.providers pr
   where pr.id = clinic_finance.uuid_or_null(p_payload->>'provider_id') and pr.workspace_id = clinic_finance.uuid_or_null(p_payload->>'workspace_id');
  if v_key is not null then
    select coalesce(sum(x.fee), 0) into v_desk from clinic_finance.desk_payable(v_key, array[v_branch]) x;
    v_cap := clinic_finance.doctor_payable_now(v_key, array[v_branch]);
  end if;

  perform set_config('swnw.desk_payout_auto', '1', true);
  out := clinic_finance.doctor_payout_before_auto(p_action, p_payload, p_token);   -- every check as before; the request is saved pending
  perform set_config('swnw.desk_payout_auto', '', true);
  select * into q from clinic_finance.doctor_payouts x where x.id = (out->>'id')::uuid for update;
  if not found or q.status <> 'pending' or q.created_by <> me then return out; end if;
  if v_expected is distinct from q.gross then
    raise exception 'المبلغ اتغيّر من وقت ما فتحت الشاشة (كان % وبقى %) — راجع الحالات واضغط تاني', trim_scale(v_expected), trim_scale(q.gross) using hint = 'amount_changed'; end if;

  select * into rv from clinic_finance.desk_payout_review x where x.payout_id = q.id;
  if found then
    v_whole := clinic_finance.desk_auto_whole_days() and v_from is not null and v_to is not null and rv.requested_gross = rv.kept
      and not exists (select 1 from jsonb_array_elements(rv.removed) e
                       where coalesce(((clinic_finance.workday_case((e->>'invoice_id')::uuid))->>'work_day')::date between v_from and v_to, true))
      and not exists (select 1 from (select k.invoice_id inv from clinic_finance.doctor_payout_invoices k where k.payout_id = q.id
                                     union all select k.rx_invoice_id from clinic_finance.desk_payout_rx k where k.payout_id = q.id) c
                       where ((clinic_finance.workday_case(c.inv))->>'work_day')::date not between v_from and v_to);
    if not v_whole then v_why := 'edited'; end if;
  end if;
  if v_why is null and v_desk is distinct from v_cap then v_why := 'figures'; end if;
  if v_why is not null then
    perform set_config('swnw.desk_payout_auto', '2', true);
    update clinic_finance.doctor_payouts set status = status where id = q.id;   -- sends the alert the insert held back
    perform set_config('swnw.desk_payout_auto', '', true);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'desk_payout_needs_approval', q.id,
      jsonb_build_object('why', v_why, 'desk', v_desk, 'accounts', v_cap, 'gross', q.gross));
    return out || jsonb_build_object('auto', false, 'auto_reason', v_why);
  end if;

  v_net := q.gross - q.withheld;
  v_have := least(clinic_finance.shift_cash(q.shift_id), clinic_finance.cash_limit(q.shift_id)) - clinic_finance.shift_in_transit(q.shift_id);
  update clinic_finance.desk_payouts set auto = true where payout_id = q.id;
  if v_have >= v_net then
    perform clinic_finance.post('doctor_payment', q.id, 'صرف مستحقات طبيب — ' || q.reference || ' — ' || v_mark, q.shift_id, '2120', '1111', v_net);
  else
    begin
      perform clinic_finance.float_doctor_pay(q.id);
    exception when raise_exception then
      raise exception 'الكاش اللي معاك في الدرج % والمطلوب للدكتور % — ناقص %، والعهدة مش مغطياه. كمّل الكاش وبعدين اصرف',
        trim_scale(greatest(v_have, 0)), trim_scale(v_net), trim_scale(v_net - greatest(v_have, 0)) using hint = 'cash_short', detail = sqlerrm;
    end;
    update clinic_finance.float_moves set reviewed_by = null, review_note = v_mark where payout_id = q.id;
  end if;
  update clinic_finance.doctor_payouts set status = 'approved', reviewed_by = null, reviewed_at = now(), review_note = v_mark where id = q.id returning * into q;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'desk_payout_auto', q.id,
    jsonb_build_object('gross', q.gross, 'expected', v_expected, 'accounts', v_cap, 'shift_id', q.shift_id, 'work_from', v_from, 'work_to', v_to));
  return out || clinic_finance.desk_review_merge(clinic_finance.desk_payout_json(q));
end $$;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<

insert into _r(step, ok, detail) select '1 five bodies patched, one wrapped, two added; nothing else changed',
    (select count(*) from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h) = 6
    and (select count(*) from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_finance', 'public', 'ro_inner') and p.prokind = 'f' and p.proname !~ '^ro_' and not exists (select 1 from _before b where b.oid = p.oid)) = 2
    and not has_function_privilege('anon', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)', 'execute') and has_function_privilege('authenticated', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_finance.doctor_payout_before_auto(text,jsonb,uuid)', 'execute'),
    (select string_agg(b.sig, ', ') from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h);
select pg_temp.accounts('after');
insert into _r(step, ok, detail) select '2 «حسابات الأطباء»: every doctor''s «يتصرف له دلوقتي» = the payout limit; only that and «مستني فلوس» changed',
    not exists (select 1 from jsonb_array_elements((select j from _acc where phase = 'after')->'doctors') d where (d->>'payable_now')::numeric <> round(clinic_finance.doctor_payable_now(d->>'doctor_key', null), 2))
    and not exists (select 1 from jsonb_array_elements((select j from _acc where phase = 'after')->'doctors') d join jsonb_array_elements((select j from _acc where phase = 'before')->'doctors') b on b->>'doctor_key' = d->>'doctor_key'
                     where d - 'payable_now' - 'waiting' - 'waiting_invoices' <> b - 'payable_now' - 'waiting' - 'waiting_invoices')
    and (select ms from _acc where phase = 'after') < 6000,
    (select count(*) from jsonb_array_elements((select j from _acc where phase = 'after')->'doctors') d join jsonb_array_elements((select j from _acc where phase = 'before')->'doctors') b on b->>'doctor_key' = d->>'doctor_key' where d->'payable_now' <> b->'payable_now')
      || ' doctors corrected; ms ' || (select string_agg(phase || ' ' || ms, ', ' order by phase desc) from _acc);
insert into _r(step, ok, detail) select '3 doctors whose desk figure still differs from the accounts (would go to approval)', null, count(*) filter (where x.desk <> x.cap) || ' of ' || count(*) filter (where greatest(x.desk, x.cap) > 0) || ' with money'
  from (select k.doctor_key, clinic_finance.doctor_payable_now(k.doctor_key, array[k.br]) cap, coalesce((select sum(y.fee) from clinic_finance.desk_payable(k.doctor_key, array[k.br]) y), 0) desk
          from (select distinct p.doctor_key, clinic_finance.ws_branch(p.workspace_id) br from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live' where nullif(btrim(p.doctor_key), '') is not null) k) x;

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; ws uuid; br uuid; main uuid; who uuid[] := '{}'; regs uuid[] := array[gen_random_uuid(), gen_random_uuid()]; u uuid; g uuid; i int; acct text;
  roles text[] := array['reception', 'reception', 'financial_manager']; prov uuid; dk text := 'ZZ-DPA-' || left(gen_random_uuid()::text, 8); s1 uuid; s2 uuid; r1 uuid; r2 uuid; a record; b record; c record; v jsonb; w jsonb; t uuid := gen_random_uuid(); n int; n2 int; m numeric; e record;
  shift_ constant text := 'select to_jsonb(public.clinic_booking_shift($1, $2, $3)) where $4 is null';
  desk constant text := 'select to_jsonb(public.clinic_reception_command($4, $1, $2, $3))';
  peer constant text := 'select to_jsonb(public.clinic_finance_peer_handover($1, $2, $3)) where $4 is null';
  pay constant text := 'select public.clinic_reception_doctor_payout($1, $2, $3) where $4 is null';
begin
begin
  select id, clinic_finance.ws_branch(id) into ws, br from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into main from clinic_finance.registers where treasury_kind = 'main' and branch_id = br order by created_at limit 1;
  for i in 1..3 loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'dpa-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'dpa-' || left(u::text, 8) || '@invalid.test', 'تجربة صرف ' || i || ' (rollback)', roles[i], true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i <= 2 then array['view', 'book', 'execute', 'collect'] else array['view'] end) on conflict do nothing;
    if i = 3 then insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (g, 'accounting', true, true, true, false) on conflict do nothing;
      insert into public.admin_active_branch(admin_id, branch_id) values (g, br) on conflict (admin_id) do update set branch_id = excluded.branch_id; end if;
  end loop;
  at := 'drawers';
  for i in 1..2 loop
    loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts x where x.code = acct); end loop;
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'DPA dry-run (rollback) ' || i, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
      values (regs[i], 'DPA dry-run (rollback) ' || regs[i], 0, who[3], 'collection', acct, who[i], main, br);
    v := pg_temp.rpc(who[i], shift_, 'open', jsonb_build_object('register_id', regs[i]), gen_random_uuid()); if v ? 'error' then raise exception 'open: %', v->>'error'; end if;
  end loop;
  perform clinic_reception.sync_native_links(ws);
  select id into s1 from clinic_finance.shifts where register_id = regs[1]; select id into s2 from clinic_finance.shifts where register_id = regs[2];
  select id into r1 from clinic_reception.shifts where finance_shift_id = s1; select id into r2 from clinic_reception.shifts where finance_shift_id = s2;
  at := 'doctor';
  insert into clinic_reception.providers(workspace_id, name, doctor_key, department, branch) values (ws, 'طبيب تجربة (rollback)', dk, 'تجربة', 'تجربة') returning id into prov;
  select * into a from pg_temp.visit(ws, who[1], prov, 600, 300, 1); select * into b from pg_temp.visit(ws, who[1], prov, 400, 200, 2);

  at := '4 collect';
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', a.pt, 'invoice_id', a.inv, 'method', 'cash', 'amount', '600', 'reference', 'DPA-1', 'shift_id', r1), gen_random_uuid(), ws);
  w := pg_temp.rpc(who[1], pay, 'detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov), null);
  res := res || jsonb_build_array(jsonb_build_array('4 600 collected: the doctor window shows 300 to pay, 200 waiting', not v ? 'error' and (w->>'payable')::numeric = 300 and (w->>'held')::numeric = 200, concat_ws(' ', v->>'error', w->>'error', w->>'payable', w->>'held')));

  at := '5 wrong amount';
  v := pg_temp.rpc(who[1], pay, 'request', jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'expected', 500), gen_random_uuid());
  select count(*) into n from clinic_finance.doctor_payouts where doctor_key = dk;
  res := res || jsonb_build_array(jsonb_build_array('5 the screen showed another amount: refused, nothing saved', v->>'hint' = 'amount_changed' and n = 0, v->>'error'));

  at := '6 matching';
  v := pg_temp.rpc(who[1], pay, 'request', jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'expected', 300), t);
  w := pg_temp.rpc(who[1], pay, 'request', jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'expected', 300), t);
  select count(*), max(x.created_by::text) cb, bool_and(x.shift_id = s1) sh, max(x.description) ds into e from clinic_finance.entries x where x.source = 'doctor_payment' and x.source_id = (v->>'id')::uuid;
  res := res || jsonb_build_array(jsonb_build_array('6 matching amount: paid at once from his drawer, one entry although pressed twice, no other name on it',
    v->>'status' = 'approved' and (v->>'auto')::boolean and w->>'id' = v->>'id' and e.count = 1 and e.cb = who[1]::text and e.sh and clinic_finance.shift_cash(s1) = 300
      and exists (select 1 from clinic_finance.doctor_payouts q where q.id = (v->>'id')::uuid and q.reviewed_by is null and q.created_by = who[1]), concat_ws(' ', v->>'error', v->>'auto_reason', e.ds)));
  if v ? 'error' then raise exception 'pay: %', v->>'error'; end if;
  w := pg_temp.rpc(who[3], 'select public.clinic_finance_entry_people(array[($2->>''e'')::uuid]) where $1 is not null and $3 is null and $4 is null', 'x',
    jsonb_build_object('e', (select x.id from clinic_finance.entries x where x.source = 'doctor_payment' and x.source_id = (v->>'id')::uuid)), null);
  res := res || jsonb_build_array(jsonb_build_array('7 accounts see it as approved by the system', w::text like '%السيستم — المبلغ مطابق%', w->>'error'));
  w := pg_temp.rpc(who[1], pay, 'handover', jsonb_build_object('workspace_id', ws, 'id', v->>'id'), null);
  v := pg_temp.rpc(who[2], pay, 'request', jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'expected', 300), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('8 handed over; the colleague presses for the same money: refused', w->>'handed_at' is not null and v ? 'error', concat_ws(' / ', w->>'error', v->>'error')));

  at := '9 short cash';
  v := pg_temp.rpc(who[2], desk, 'collect', jsonb_build_object('patient_id', b.pt, 'invoice_id', b.inv, 'method', 'cash', 'amount', '400', 'reference', 'DPA-2', 'shift_id', r2), gen_random_uuid(), ws);
  if v ? 'error' then raise exception 'collect 2: %', v->>'error'; end if;
  update clinic_finance.drawer_floats set active = false where active;   -- only inside this rollback: without the float the drawer alone must cover it
  v := pg_temp.rpc(who[2], peer, 'request', jsonb_build_object('from_shift', s2, 'to_shift', s1, 'amount', 300), gen_random_uuid());
  m := clinic_finance.shift_in_transit(s2);
  w := pg_temp.rpc(who[2], pay, 'request', jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'expected', 200), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('9 400 in the drawer, 300 of it on its way to a colleague: 200 refused, 100 missing', m = 300 and w->>'hint' = 'cash_short', concat_ws(' / ', v->>'error', 'transit ' || m, w->>'error', w->>'status', w->>'auto_reason', (select detail->>'desk' || ' desk, accounts ' || (detail->>'accounts') from clinic_finance.audit where entity_id = (w->>'id')::uuid and action = 'desk_payout_needs_approval'))));

  at := '10 changed';
  v := pg_temp.rpc(who[1], pay, 'request', jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'expected', 150, 'gross', 150, 'note', 'تجربة مبلغ أقل'), gen_random_uuid());
  m := clinic_finance.shift_cash(s1);
  w := pg_temp.rpc(who[3], pay, 'approve', jsonb_build_object('id', v->>'id'), null);
  res := res || jsonb_build_array(jsonb_build_array('10 a lower amount waits for approval; the manager approves and it is posted as before', v->>'status' = 'pending' and v->>'auto_reason' = 'edited' and m = 300 and w->>'status' = 'approved' and not (w->>'auto')::boolean and clinic_finance.shift_cash(s1) = 150,
    concat_ws(' / ', v->>'error', w->>'error')));

  select count(*) into n from clinic_finance.intermediate_reminders x where x.source_id in (select q.id from clinic_finance.doctor_payouts q join clinic_finance.desk_payouts d on d.payout_id = q.id where d.auto and q.doctor_key = dk);
  select count(*) into n2 from clinic_finance.doctor_payouts q where q.doctor_key = dk and q.status = 'pending';
  res := res || jsonb_build_array(jsonb_build_array('10b no «waiting for approval» alert for the automatic payout, nothing left reserved', n = 0 and n2 = 0, null));

  at := '11 cancelled later';
  select * into c from pg_temp.visit(ws, who[1], prov, 300, 100, 3);
  perform pg_temp.fee(who[1], ws, 'doctor_credit_note', '2120', '5111', 300, prov, a.inv);
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', c.pt, 'invoice_id', c.inv, 'method', 'cash', 'amount', '300', 'reference', 'DPA-3', 'shift_id', r1), gen_random_uuid(), ws);
  w := pg_temp.rpc(who[1], pay, 'request', jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'expected', 100), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('11 the paid 300 case is cancelled: the doctor owes, so the next 100 is not paid', not v ? 'error' and w ? 'error' and clinic_finance.shift_cash(s1) = 450, concat_ws(' / ', v->>'error', w->>'error', clinic_finance.shift_cash(s1))));

  select count(*) into n from (select x.id from clinic_finance.entries x join clinic_finance.lines l on l.entry_id = x.id where x.created_by = any(who) group by 1 having sum(l.debit) <> sum(l.credit)) z;
  select count(*) into n2 from clinic_finance.entries x join clinic_finance.shifts s on s.id = x.shift_id where x.created_by = any(who) and not s.register_id = any(regs);
  res := res || jsonb_build_array(jsonb_build_array('12 every entry balances, nothing written in a real drawer', n = 0 and n2 = 0, 'took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s'));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select x->>0, coalesce((x->>1)::boolean, false), x->>2 from jsonb_array_elements(res) with ordinality y(x, o) order by o;
end $$;

-- >>> rollback >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.desk_auto_saved_defs') is null then raise exception 'الملف مش مطبق'; end if;
  if position('automatic desk payout (20261224110000)' in pg_get_functiondef('public.clinic_reception_doctor_payout(text,jsonb,uuid)'::regprocedure)) = 0 then
    raise exception 'في ملف اتطبّق بعد ده ولفّ حساب الطبيب تاني — ارجعه الأول'; end if;
end $$;

drop function public.clinic_reception_doctor_payout(text, jsonb, uuid);
alter function clinic_finance.doctor_payout_before_auto(text, jsonb, uuid) set schema public;
alter function public.doctor_payout_before_auto(text, jsonb, uuid) rename to clinic_reception_doctor_payout;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;

do $$ declare r record; begin
  for r in select def from clinic_finance.desk_auto_saved_defs order by sig loop execute r.def; end loop;
end $$;
drop trigger intermediate_alert_doctor_waits on clinic_finance.doctor_payouts;
drop trigger intermediate_alert_doctor on clinic_finance.doctor_payouts;
create trigger intermediate_alert_doctor after insert on clinic_finance.doctor_payouts for each row execute function clinic_finance.intermediate_alert();
drop function clinic_finance.desk_auto_whole_days();
alter table clinic_finance.desk_payouts drop column auto;
drop table clinic_finance.desk_auto_saved_defs;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into _r(step, ok, detail) select '13 the rollback file puts every function back', count(*) = 0, string_agg(b.sig, ', ')
  from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h;
select step, ok, detail from _r order by n;
rollback;
