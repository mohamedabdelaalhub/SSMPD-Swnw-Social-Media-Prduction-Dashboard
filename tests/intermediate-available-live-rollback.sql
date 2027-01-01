-- LIVE DRY-RUN of 20261218210000_intermediate_available.sql — everything ROLLS BACK. Self-contained: an IDLE collection drawer is marked
-- intermediate inside the transaction (Mariam's real register is not touched), a throwaway shift gets 1000, then: two pending cash requests
-- (600 + 300) → available 100; a 500 request refused; a typed 150 handover refused; a counted handover and ending refused; the FM approves
-- the 600 within the reserve; a 150 spend refused, 100 accepted; the status as the FM; the week figure. Only claims are set (never the role),
-- so every result is written by the owner.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.intermediate_available(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.shift_available(uuid)') is null or to_regprocedure('clinic_finance.shift_in_transit(uuid)') is null
     or to_regprocedure('clinic_finance.intermediate_register_of(uuid)') is null or to_regprocedure('clinic_finance.intermediate_approver()') is null
     or to_regprocedure('clinic_finance.intermediate_week(uuid,date,date)') is null or to_regprocedure('public.clinic_finance_intermediate(text,jsonb,uuid)') is null
     or to_regclass('clinic_finance.month_end_settlements') is null or to_regclass('clinic_finance.month_end_parties') is null
     or to_regclass('clinic_finance.partner_moves') is null or to_regclass('clinic_finance.asset_classifications') is null then
    raise exception 'المكونات المطلوبة مش موجودة (المتاح في الدرج 20261218160000 / الخزينة الوسيطة / حسابات آخر الشهر / الشركاء / الأصول)'; end if;
end $$;

create table clinic_finance.intermediate_available_saved(name text primary key, def text not null);
alter table clinic_finance.intermediate_available_saved enable row level security;
revoke all on clinic_finance.intermediate_available_saved from public, anon, authenticated;
insert into clinic_finance.intermediate_available_saved values
  ('intermediate_week', pg_get_functiondef('clinic_finance.intermediate_week(uuid,date,date)'::regprocedure));

-- the cash a pending row would take out of its shift (null = not a cash payout)
create function clinic_finance.intermediate_out(p_table text, r jsonb) returns numeric
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  case p_table
    when 'doctor_payouts' then
      if r->>'method' = 'cash' then return (r->>'gross')::numeric - coalesce((r->>'withheld')::numeric, 0); end if;
    when 'requests' then
      if r->>'kind' in ('expense', 'deposit')
         or (r->>'kind' = 'general_expense' and r->'payload'->>'method' = 'cash')
         or (r->>'kind' = 'refund' and exists (select 1 from clinic_finance.payments p where p.id = nullif(r->>'payment_id', '')::uuid and p.method = 'cash')) then
        return (r->>'amount')::numeric; end if;
    when 'supplier_actions' then
      if r->>'kind' = 'supplier_payment' and r->>'method' = 'cash' then return (r->>'amount')::numeric; end if;
    when 'month_end_settlements' then
      if r->>'method' = 'cash' and coalesce((select pt.direction from clinic_finance.month_end_parties pt where pt.key = r->>'party'), 'payable') = 'payable' then
        return (r->>'amount')::numeric; end if;
    when 'partner_moves' then
      if r->>'kind' = 'withdrawal' and r->>'method' = 'cash' then return (r->>'amount')::numeric; end if;
    when 'asset_classifications' then
      if r->>'funding' = 'cash' then return (r->>'cost')::numeric; end if;
    else null;
  end case;
  return null;
end $$;

create function clinic_finance.intermediate_pending(p_shift uuid, p_except uuid default null) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select round(coalesce(sum(x.a), 0), 2) from (
    select clinic_finance.intermediate_out('doctor_payouts', to_jsonb(q)) a from clinic_finance.doctor_payouts q
     where q.shift_id = p_shift and q.status = 'pending' and q.id is distinct from p_except
    union all
    select clinic_finance.intermediate_out('requests', to_jsonb(r)) from clinic_finance.requests r
     where r.shift_id = p_shift and r.status = 'pending' and r.id is distinct from p_except
    union all
    select clinic_finance.intermediate_out('supplier_actions', to_jsonb(sa)) from clinic_finance.supplier_actions sa
     where sa.shift_id = p_shift and sa.status = 'pending' and sa.id is distinct from p_except
    union all
    select clinic_finance.intermediate_out('month_end_settlements', to_jsonb(st)) from clinic_finance.month_end_settlements st
     where st.shift_id = p_shift and st.status = 'pending' and st.id is distinct from p_except
    union all
    select clinic_finance.intermediate_out('partner_moves', to_jsonb(pm)) from clinic_finance.partner_moves pm
     where pm.shift_id = p_shift and pm.status = 'pending' and pm.id is distinct from p_except
    union all
    select clinic_finance.intermediate_out('asset_classifications', to_jsonb(ac)) from clinic_finance.asset_classifications ac
     where ac.shift_id = p_shift and ac.status = 'pending' and ac.id is distinct from p_except) x $$;

create function clinic_finance.intermediate_available(p_shift uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select round(clinic_finance.shift_available(p_shift) - clinic_finance.intermediate_pending(p_shift), 2) $$;

-- filing: a new pending cash payout on an intermediate shift reserves its amount
create function clinic_finance.intermediate_reserve_request() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare amt numeric;
begin
  if new.shift_id is null or new.status is distinct from 'pending' or clinic_finance.intermediate_register_of(new.shift_id) is null then return new; end if;
  amt := clinic_finance.intermediate_out(tg_table_name, to_jsonb(new));
  if amt is not null and amt > clinic_finance.intermediate_available(new.shift_id) + 0.001 then
    raise exception 'المبلغ أكبر من المتاح للصرف في الخزينة الوسيطة — فيه طلبات صرف تانية مستنية أو فلوس في الطريق' using hint = 'intermediate_available';
  end if;
  return new;
end $$;
create trigger zz_intermediate_reserve before insert on clinic_finance.doctor_payouts for each row execute function clinic_finance.intermediate_reserve_request();
create trigger zz_intermediate_reserve before insert on clinic_finance.requests for each row execute function clinic_finance.intermediate_reserve_request();
create trigger zz_intermediate_reserve before insert on clinic_finance.supplier_actions for each row execute function clinic_finance.intermediate_reserve_request();
create trigger zz_intermediate_reserve before insert on clinic_finance.month_end_settlements for each row execute function clinic_finance.intermediate_reserve_request();
create trigger zz_intermediate_reserve before insert on clinic_finance.partner_moves for each row execute function clinic_finance.intermediate_reserve_request();
create trigger zz_intermediate_reserve before insert on clinic_finance.asset_classifications for each row execute function clinic_finance.intermediate_reserve_request();

-- approval (and any other cash out): never into the cash the OTHER pending requests hold
create function clinic_finance.intermediate_reserve_line() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare e clinic_finance.entries%rowtype;
begin
  if coalesce(new.credit, 0) <= 0 or not clinic_finance.is_cash_account(new.account) then return new; end if;
  select * into e from clinic_finance.entries where id = new.entry_id;
  if e.shift_id is null or e.source in ('treasury_transfer_out', 'cash_case_settlement')
     or clinic_finance.intermediate_register_of(e.shift_id) is null then return new; end if;
  if new.credit > clinic_finance.shift_available(e.shift_id) - clinic_finance.intermediate_pending(e.shift_id, e.source_id) + 0.001 then
    raise exception 'الكاش المتاح للصرف في الخزينة الوسيطة أقل من المبلغ — فيه طلبات صرف تانية مستنية أو فلوس في الطريق' using hint = 'intermediate_available';
  end if;
  return new;
end $$;
create trigger zz_intermediate_reserve before insert on clinic_finance.lines for each row execute function clinic_finance.intermediate_reserve_line();

-- «سلّم للرئيسية» / to a colleague from the intermediate shift
create function clinic_finance.intermediate_reserve_handover() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if clinic_finance.intermediate_register_of(new.from_shift) is null then return new; end if;
  if new.counts is null then
    if new.amount > clinic_finance.intermediate_available(new.from_shift) + 0.001 then
      raise exception 'المبلغ أكبر من المتاح للتسليم — جزء من الكاش محجوز لطلبات صرف مستنية' using hint = 'intermediate_available'; end if;
  elsif clinic_finance.intermediate_pending(new.from_shift) > 0 then
    raise exception 'فيه طلبات صرف مستنية على الخزينة دي — تتعتمد أو تترفض الأول، أو سلّم مبلغ (جزء) بس' using hint = 'pending_payouts';
  end if;
  return new;
end $$;
create trigger ab_intermediate_reserve before insert on clinic_finance.peer_handovers for each row execute function clinic_finance.intermediate_reserve_handover();
create trigger ab_intermediate_reserve before insert on clinic_finance.treasury_transfers for each row execute function clinic_finance.intermediate_reserve_handover();

-- ending / closing the intermediate shift while payout requests still wait on it would orphan them
create function clinic_finance.intermediate_end_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if ((old.ended_at is null and new.ended_at is not null) or (old.status = 'open' and new.status <> 'open'))
     and clinic_finance.intermediate_register_of(new.id) is not null and clinic_finance.intermediate_pending(new.id) > 0 then
    raise exception 'فيه طلبات صرف مستنية على الخزينة دي — لازم تتعتمد أو تترفض قبل قفل الوردية' using hint = 'pending_payouts';
  end if;
  return new;
end $$;
create trigger zz_intermediate_end_guard before update on clinic_finance.shifts for each row execute function clinic_finance.intermediate_end_guard();

revoke all on function clinic_finance.intermediate_out(text, jsonb), clinic_finance.intermediate_pending(uuid, uuid), clinic_finance.intermediate_available(uuid),
  clinic_finance.intermediate_reserve_request(), clinic_finance.intermediate_reserve_line(), clinic_finance.intermediate_reserve_handover(),
  clinic_finance.intermediate_end_guard() from public, anon, authenticated;

-- the week card / Wednesday reminder: one figure per register, no doubling while an ended shift waits (T10)
do $$
declare d text := pg_get_functiondef('clinic_finance.intermediate_week(uuid,date,date)'::regprocedure);
  a constant text := $a$'cash', (select coalesce(sum(clinic_finance.cash_limit(s.id)), 0) from clinic_finance.shifts s where s.register_id = p_register and s.status = 'open'),$a$;
  b constant text := $b$'cash', (select coalesce(sum(clinic_finance.shift_available(s.id)), 0) from clinic_finance.shifts s where s.register_id = p_register and s.status = 'open' and s.ended_at is null and not s.is_main),
    'available', (select coalesce(sum(clinic_finance.intermediate_available(s.id)), 0) from clinic_finance.shifts s where s.register_id = p_register and s.status = 'open' and s.ended_at is null and not s.is_main),
    'pending_payouts', (select coalesce(sum(clinic_finance.intermediate_pending(s.id)), 0) from clinic_finance.shifts s where s.register_id = p_register and s.status = 'open'),$b$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في intermediate_week اتغيّرت (md5 %)', md5(d); end if;
  execute replace(d, a, b);
end $$;

-- the status: «المتاح للصرف» + what holds the rest
alter function public.clinic_finance_intermediate(text, jsonb, uuid) rename to intermediate_before_available;
alter function public.intermediate_before_available(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.intermediate_before_available(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_intermediate(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb; sid uuid; extra jsonb; rv boolean;
begin
  v := clinic_finance.intermediate_before_available(p_action, p, p_token);
  if p_action = 'status' and jsonb_typeof(v->'shift') = 'object' then
    sid := (v->'shift'->>'id')::uuid;
    rv := clinic_finance.allowed('review') or clinic_finance.intermediate_approver();
    extra := jsonb_build_object(
      'cash', greatest(clinic_finance.intermediate_available(sid), 0),
      'pending_payouts', clinic_finance.intermediate_pending(sid),
      'in_transit_out', clinic_finance.shift_in_transit(sid),
      'incoming_count', (select count(*) from clinic_finance.peer_handovers h where h.to_shift = sid and h.status = 'pending'));
    if rv then
      extra := extra || jsonb_build_object(
        'in_drawer', clinic_finance.shift_available(sid),
        'available', clinic_finance.intermediate_available(sid),
        'incoming_amount', (select coalesce(sum(h.amount), 0) from clinic_finance.peer_handovers h where h.to_shift = sid and h.status = 'pending'));
    end if;
    v := jsonb_set(v, '{shift}', (v->'shift') || extra);
  end if;
  return v;
end $$;
revoke all on function public.clinic_finance_intermediate(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_intermediate(text, jsonb, uuid) to authenticated;
-- <<< body <<<
do $$ declare a1 record; a2 record; fm record; s uuid; s2 uuid; e uuid; q1 uuid; q2 uuid; msg text; v jsonb; w jsonb; ok1 boolean := false; ok5 boolean := false;
  tk uuid := gen_random_uuid();
begin
  select rg.id reg, rg.assigned_to who into a1 from clinic_finance.registers rg where rg.treasury_kind = 'collection' and rg.assigned_to is not null
     and exists (select 1 from public.admins ad where ad.id = rg.assigned_to and ad.active)
     and not exists (select 1 from clinic_finance.intermediate_registers ir where ir.register_id = rg.id)
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = rg.assigned_to or x.register_id = rg.id) and x.status = 'open' and not x.is_main)
     and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = rg.id) order by rg.name limit 1;
  select rg.id reg, rg.assigned_to who into a2 from clinic_finance.registers rg where rg.treasury_kind = 'collection' and rg.id <> a1.reg and rg.assigned_to is not null and rg.assigned_to <> a1.who
     and exists (select 1 from public.admins ad where ad.id = rg.assigned_to and ad.active)
     and not exists (select 1 from clinic_finance.intermediate_registers ir where ir.register_id = rg.id)
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = rg.assigned_to or x.register_id = rg.id) and x.status = 'open' and not x.is_main)
     and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = rg.id) order by rg.name limit 1;
  select ad.id, ad.user_id into fm from public.admins ad where ad.active and ad.role = 'financial_manager' and ad.user_id is not null
     and ad.id is distinct from a1.who order by ad.created_at limit 1;
  if a1.reg is null or a2.reg is null or fm.id is null then raise exception 'محتاج خزنتين تحصيل فاضيين ومدير مالي للتجربة'; end if;
  insert into clinic_finance.intermediate_registers(register_id) values (a1.reg);
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (a1.reg, a1.who, gen_random_uuid(), 0) returning id into s;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (a2.reg, a2.who, gen_random_uuid(), 0) returning id into s2;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run receive', s, a1.who) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 1000, 0), (e, '4110', 0, 1000);
  -- 01 filing reserves: 600 + 300 → 100 left
  insert into clinic_finance.requests(kind, shift_id, amount, reason, evidence, payload, created_by, token)
    values ('general_expense', s, 600, 'dry-run كهربا', 'dry-run', '{"category":"electricity","method":"cash"}', a1.who, gen_random_uuid()) returning id into q1;
  insert into clinic_finance.requests(kind, shift_id, amount, reason, evidence, payload, created_by, token)
    values ('general_expense', s, 300, 'dry-run كهربا', 'dry-run', '{"category":"electricity","method":"cash"}', a1.who, gen_random_uuid()) returning id into q2;
  ok1 := clinic_finance.intermediate_available(s) = 100 and clinic_finance.intermediate_pending(s) = 900;
  insert into t_res values ('01 two pending cash requests reserve 900 → available 100', ok1,
    clinic_finance.intermediate_available(s)::text || ' / pending ' || clinic_finance.intermediate_pending(s));
  -- 02 a 500 request is refused at filing
  msg := null;
  begin insert into clinic_finance.requests(kind, shift_id, amount, reason, evidence, payload, created_by, token)
          values ('general_expense', s, 500, 'dry-run كهربا', 'dry-run', '{"category":"electricity","method":"cash"}', a1.who, gen_random_uuid());
  exception when others then msg := sqlerrm; end;
  insert into t_res values ('02 a 500 request refused at filing', ok1 and coalesce(msg, '') like '%المتاح للصرف%', coalesce(msg, 'NOT refused'));
  -- 03 typed handover 150 refused; 04 counted handover refused; 05 ending refused
  msg := null;
  begin insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token) values (s, s2, 150, false, 'dry-run', a1.who, gen_random_uuid());
  exception when others then msg := sqlerrm; end;
  insert into t_res values ('03 typed 150 handover refused (reserved)', ok1 and coalesce(msg, '') like '%محجوز%', coalesce(msg, 'NOT refused'));
  msg := null;
  begin perform set_config('swnw.handover_counts', '{"100":10}', true);
    insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token) values (s, s2, 1000, false, 'dry-run', a1.who, gen_random_uuid());
  exception when others then msg := sqlerrm; end;
  perform set_config('swnw.handover_counts', '', true);
  insert into t_res values ('04 counted handover refused while requests wait', ok1 and coalesce(msg, '') like '%طلبات صرف مستنية%', coalesce(msg, 'NOT refused'));
  msg := null;
  begin update clinic_finance.shifts set ended_at = now() where id = s; exception when others then msg := sqlerrm; end;
  insert into t_res values ('05 ending refused while requests wait', ok1 and coalesce(msg, '') like '%قبل قفل الوردية%', coalesce(msg, 'NOT refused'));
  -- 06 the FM approves the 600 (claims only, the role stays the owner's): posts inside the reserve
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fm.user_id::text, true);
  msg := null;
  begin
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('general_expense', q1, 'dry-run approve', s, fm.id) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '5219', 600, 0), (e, '1111', 0, 600);
    update clinic_finance.requests set status = 'approved' where id = q1;
  exception when others then msg := sqlerrm; end;
  ok5 := ok1 and msg is null and clinic_finance.intermediate_available(s) = 100;
  insert into t_res values ('06 FM approves 600 within the reserve', ok5, coalesce(msg, clinic_finance.intermediate_available(s)::text));
  -- 07 a 150 spend on the reserved cash is refused at the ledger line; 100 passes
  msg := null;
  begin
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run_out', gen_random_uuid(), 'dry-run out', s, fm.id) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '5219', 150, 0), (e, '1111', 0, 150);
  exception when others then msg := sqlerrm; end;
  insert into t_res values ('07 spending reserved cash refused (T1)', ok5 and coalesce(msg, '') like '%المتاح للصرف%', coalesce(msg, 'NOT refused'));
  -- 08 status as the FM: cash 100, pending 300, in_drawer 400
  msg := null;
  begin v := public.clinic_finance_intermediate('status', jsonb_build_object('register_id', a1.reg), null); exception when others then msg := sqlerrm; end;
  insert into t_res values ('08 status (FM): cash 100 / pending 300 / in_drawer 400', ok5 and msg is null and (v->'shift'->>'id')::uuid = s
      and (v->'shift'->>'cash')::numeric = 100 and (v->'shift'->>'pending_payouts')::numeric = 300 and (v->'shift'->>'in_drawer')::numeric = 400,
    coalesce(msg, (v->'shift')::text, 'no answer'));
  -- 09 the week figure: one per register
  w := clinic_finance.intermediate_week(a1.reg, current_date - 6, current_date);
  insert into t_res values ('09 week cash 400 / available 100 / pending 300', ok5 and (w->>'cash')::numeric = 400 and (w->>'available')::numeric = 100 and (w->>'pending_payouts')::numeric = 300,
    w::text);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
