-- Live dry-run for 20261205200000_doctor_partial_payout.sql («صرف جزء من مستحقات الطبيب»). ONE transaction ending in ROLLBACK, run as
-- postgres. Nothing is kept (no money moves: the approval's ledger posting is rolled back with everything else). The migration body is
-- copied verbatim between the markers (tests/doctor-partial-payout-sql.cjs checks it).
-- Real accounts in the live workspace dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3: the reception user Mazen (auth f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb,
-- 'reception'), the first active 'financial_manager' (Mahmoud), 'general_manager' and 'super_admin'.
-- Target: the live doctor with the most payable reception fee lines (paid, left > 0) whose «available now» covers the test amount.
-- Flow: reception refused (request / cash / receipt) → GM reads the cash of an existing open shift whose cash is reserved inside this
-- transaction by a pending fixture payout (available 0) and is refused a cash request above it (the cash check runs before the shift owner check) → GM refused an amount above the ticked invoices → GM asks a PARTIAL bank payout
-- (first line whole + half of the second, or half of one line) → the cut line keeps the rest payable (rx_dues + the «اصرف» screen data)
-- → the GM cannot approve his own → the FM approves → the rest is still payable → receipt for FM / SA → SA refused above the ticked
-- invoices → grants. Patient names are never printed.
begin;
savepoint pp_guard;
select set_config('pp_live.in_txn', 'yes', true);
create temp table pp_res(n serial, step text, who text, expected text, actual text, ok boolean);
create temp table pp_ctx(k text primary key, v text);
-- the role calls below run as 'authenticated' and read the picked values: let that role read this temp table (rolled back)
grant select on pp_ctx to authenticated;
create or replace function pg_temp.pp_as(p_user uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create or replace function pg_temp.pp_put(k text, v text) returns void language sql as $$ insert into pp_ctx values (k, v) on conflict (k) do update set v = excluded.v $$;
create or replace function pg_temp.pp_get(k text) returns text language sql as $$ select v from pp_ctx where pp_ctx.k = $1 $$;
create or replace function pg_temp.pp_ok(p_step text, p_who text, p_expected text, p_actual text, p_ok boolean) returns void language sql as $$
  insert into pp_res(step, who, expected, actual, ok) values (p_step, p_who, p_expected, p_actual, p_ok) $$;
do $p$
declare r text; u uuid;
begin
  if current_setting('pp_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  perform pg_temp.pp_put('reception', 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb');
  if not exists (select 1 from public.admins where user_id = 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb' and active and role = 'reception') then raise exception 'dry-run: Mazen not an active reception user'; end if;
  foreach r in array array['financial_manager', 'general_manager', 'super_admin'] loop
    select a.user_id into u from public.admins a where a.active and a.user_id is not null and a.role = r order by a.created_at limit 1;
    if u is null then raise exception 'dry-run: no active %', r; end if;
    perform pg_temp.pp_put(r, u::text);
  end loop;
end
$p$;
-- >>> body >>>
do $$ begin
  if to_regprocedure('public.clinic_finance_doctor_payout_invoices(text,uuid[],numeric,numeric,text,uuid,text,date,date,uuid)') is null
     or to_regprocedure('clinic_finance.rx_dues(text)') is null or to_regclass('clinic_finance.desk_payout_rx') is null
     or to_regclass('clinic_finance.doctor_payout_invoices') is null or to_regprocedure('clinic_finance.cash_limit(uuid)') is null
     or to_regprocedure('public.clinic_finance_doctor_command(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.allowed(text)') is null then
    raise exception 'مكونات صرف الأطباء بالفواتير غير موجودة'; end if;
  if to_regprocedure('public.clinic_finance_doctor_payout_partial(text,uuid[],numeric,numeric,numeric,text,uuid,text,date,date,uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_finance.payout_cash(p_shift uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('shift_id', s.id, 'register_name', g.name, 'open', s.status = 'open', 'cash', c.cash, 'reserved', r.reserved,
                            'available', greatest(0, c.cash - r.reserved))
    from clinic_finance.shifts s join clinic_finance.registers g on g.id = s.register_id
    cross join lateral (select coalesce(clinic_finance.cash_limit(s.id), 0) cash) c
    cross join lateral (select coalesce(sum(q.gross - q.withheld), 0) reserved from clinic_finance.doctor_payouts q
                         where q.shift_id = s.id and q.method = 'cash' and q.status = 'pending') r
   where s.id = p_shift
$$;
revoke all on function clinic_finance.payout_cash(uuid) from public, anon, authenticated;

create function public.clinic_finance_doctor_payout_cash(p_shift_id uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb;
begin
  perform clinic_finance.require_access('create');
  v := clinic_finance.payout_cash(p_shift_id);
  if v is null or not (v->>'open')::boolean then raise exception 'اختر وردية نقدية مفتوحة'; end if;
  return v;
end $$;
revoke all on function public.clinic_finance_doctor_payout_cash(uuid) from public, anon;
grant execute on function public.clinic_finance_doctor_payout_cash(uuid) to authenticated;

create function public.clinic_finance_doctor_payout_partial(p_doctor_key text, p_invoice_ids uuid[], p_amount numeric, p_tax_pct numeric, p_withholding_pct numeric,
  p_method text, p_shift_id uuid, p_reference text, p_from date, p_to date, p_token uuid)
returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; v uuid; ex record; ids uuid[]; rx_ids uuid[]; one uuid; v_fee numeric; r record; l record; lines jsonb := '[]'::jsonb; v_total numeric := 0;
  v_left numeric; fees jsonb := '{}'::jsonb; rxfees jsonb := '{}'::jsonb; taken uuid[] := '{}'; taken_rx uuid[] := '{}'; cut_id uuid; cut_part numeric;
  tax_amt numeric; wh_amt numeric; v_cash jsonb; v_pl jsonb;
begin
  me := clinic_finance.require_access('create');
  if p_doctor_key is null or length(trim(p_doctor_key)) < 2 then raise exception 'اختر الطبيب'; end if;
  if p_invoice_ids is null or coalesce(array_length(p_invoice_ids, 1), 0) = 0 then raise exception 'اختر فاتورة واحدة على الأقل'; end if;
  if p_tax_pct is null or p_withholding_pct is null then raise exception 'حدد نسبة الضريبة ونسبة الاستقطاع (اكتب 0 إن لم تنطبق)'; end if;
  if p_amount is null or p_amount <= 0 or p_amount::text in ('NaN', 'Infinity', '-Infinity') or p_amount <> round(p_amount, 2) then
    raise exception 'اكتب المبلغ اللي هيتصرف دلوقتي (أكبر من صفر، بحد أقصى قرشين)'; end if;
  if p_method = 'cash' and p_shift_id is null then raise exception 'اختر الوردية النقدية'; end if;
  select array_agg(distinct x order by x) into ids from unnest(p_invoice_ids) x where x is not null;
  select array_agg(x order by x) into rx_ids from unnest(ids) x
   where exists (select 1 from clinic_reception.invoices i where i.id = x) and not exists (select 1 from clinic_finance.invoices f where f.id = x);
  perform pg_advisory_xact_lock(hashtext('doctor_payout_invoices'), hashtext(p_doctor_key));
  select id, payload into ex from clinic_finance.doctor_payouts where created_by = me and token = p_token;
  if found then   -- idempotent replay: the same token must mean the same request
    if ex.payload->'partial'->'selected_ids' is distinct from to_jsonb(ids) or ex.payload->>'doctor_key' is distinct from p_doctor_key
       or (ex.payload->>'gross')::numeric is distinct from p_amount then raise exception 'مفتاح طلب مختلف'; end if;
    return ex.id;
  end if;
  -- every ticked invoice: the same checks as the full payout, and what is still payable on it
  foreach one in array ids loop
    if rx_ids is not null and one = any(rx_ids) then
      select * into r from clinic_finance.rx_dues(p_doctor_key) q where q.invoice_id = one;
      if not found then raise exception 'إحدى فواتير الاستقبال ليست من أتعاب هذا الطبيب'; end if;
      if not r.paid then raise exception 'فاتورة % لم تُسدَّد بالكامل بعد (أو عليها مطالبة تأمين مفتوحة)؛ لا تُصرف أتعابها الآن', r.reference; end if;
      if r.left_fee <= 0 then raise exception 'فاتورة % مشمولة بطلب صرف سابق (معلّق أو معتمد)', r.reference; end if;
      lines := lines || jsonb_build_object('id', one, 'kind', 'rx', 'fee', r.left_fee, 'at', r.created_at);
      v_total := v_total + r.left_fee;
    else
      select coalesce(sum(delta), 0) into v_fee from clinic_finance.doctor_accruals where doctor_key = p_doctor_key and invoice_id = one;
      if v_fee <= 0 then raise exception 'إحدى الفواتير ليست من أتعاب هذا الطبيب'; end if;
      if exists(select 1 from clinic_finance.invoices where id = one and voided) then raise exception 'إحدى الفواتير ملغاة'; end if;
      if not clinic_finance.invoice_fully_paid(one) then raise exception 'إحدى الفواتير لم تُسدَّد بالكامل بعد؛ لا تُصرف أتعابها الآن'; end if;
      if exists(select 1 from clinic_finance.doctor_payout_invoices k join clinic_finance.doctor_payouts q on q.id = k.payout_id
                 where k.doctor_key = p_doctor_key and k.invoice_id = one and q.status in ('pending', 'approved')) then
        raise exception 'إحدى الفواتير مشمولة بطلب صرف سابق (معلّق أو معتمد)'; end if;
      lines := lines || jsonb_build_object('id', one, 'kind', 'fin', 'fee', v_fee, 'at', (select created_at from clinic_finance.invoices where id = one));
      v_total := v_total + v_fee;
    end if;
  end loop;
  if p_amount > v_total then raise exception 'المبلغ (%) أكبر من مجموع الفواتير المحددة (%)', p_amount, v_total; end if;
  -- spread the amount: finance invoices whole only, then reception invoices by date; the last one reached gets the part covered
  v_left := p_amount;
  for l in select * from jsonb_to_recordset(lines) as x(id uuid, kind text, fee numeric, at timestamptz) order by (x.kind = 'rx'), x.at, x.id loop
    exit when v_left <= 0;
    if l.fee <= v_left then
      if l.kind = 'rx' then rxfees := rxfees || jsonb_build_object(l.id::text, l.fee); taken_rx := taken_rx || l.id;
      else fees := fees || jsonb_build_object(l.id::text, l.fee); end if;
      taken := taken || l.id; v_left := v_left - l.fee;
    elsif l.kind = 'rx' then
      rxfees := rxfees || jsonb_build_object(l.id::text, v_left); taken_rx := taken_rx || l.id; taken := taken || l.id;
      cut_id := l.id; cut_part := v_left; v_left := 0;
    end if;   -- a finance invoice bigger than what is left is skipped (stays payable)
  end loop;
  if v_left > 0 then raise exception 'المبلغ ده مينفعش يتقسم على الفواتير المحددة — فواتير الحسابات بتتصرف كاملة بس. غيّر المبلغ أو حدد فواتير استقبال'; end if;
  tax_amt := round(p_amount * p_tax_pct / 100, 2); wh_amt := round(p_amount * p_withholding_pct / 100, 2);
  if p_method = 'cash' then
    v_cash := clinic_finance.payout_cash(p_shift_id);
    if v_cash is null or not (v_cash->>'open')::boolean then raise exception 'اختر وردية نقدية مفتوحة'; end if;
    if p_amount - tax_amt - wh_amt > (v_cash->>'available')::numeric then
      raise exception 'المبلغ أكبر من النقدية الموجودة في % (المتاح %)', v_cash->>'register_name', v_cash->>'available'; end if;
  end if;
  select array_agg(x order by x) into taken from unnest(taken) x;
  select array_agg(x order by x) into taken_rx from unnest(taken_rx) x;
  v_pl := jsonb_build_object('doctor_key', p_doctor_key, 'gross', p_amount, 'tax_pct', p_tax_pct, 'withholding_pct', p_withholding_pct, 'withheld', tax_amt + wh_amt,
    'method', p_method, 'reference', p_reference, 'from', p_from, 'to', p_to, 'invoice_ids', to_jsonb(taken),
    'partial', jsonb_build_object('selected_ids', to_jsonb(ids), 'selected_total', v_total, 'amount', p_amount, 'remaining', v_total - p_amount,
                                  'cut_invoice', cut_id, 'cut_part', cut_part));
  if taken_rx is not null then v_pl := v_pl || jsonb_build_object('reception_invoice_ids', to_jsonb(taken_rx)); end if;
  if p_shift_id is not null then v_pl := v_pl || jsonb_build_object('shift_id', p_shift_id); end if;
  v := public.clinic_finance_doctor_command('payout', v_pl, p_token);   -- every existing gate runs here (roles, payable-now cap, tax, own cash shift, review)
  insert into clinic_finance.doctor_payout_invoices(payout_id, invoice_id, doctor_key, fee) select v, k::uuid, p_doctor_key, (fees->>k)::numeric from jsonb_object_keys(fees) k;
  insert into clinic_finance.desk_payout_rx(payout_id, rx_invoice_id, doctor_key, fee) select v, k::uuid, p_doctor_key, (rxfees->>k)::numeric from jsonb_object_keys(rxfees) k;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'doctor_payout_partial', v,
    jsonb_build_object('doctor_key', p_doctor_key, 'selected', array_length(ids, 1), 'paid_invoices', array_length(taken, 1), 'selected_total', v_total,
                       'gross', p_amount, 'remaining', v_total - p_amount));
  return v;
end $$;
revoke all on function public.clinic_finance_doctor_payout_partial(text, uuid[], numeric, numeric, numeric, text, uuid, text, date, date, uuid) from public, anon;
grant execute on function public.clinic_finance_doctor_payout_partial(text, uuid[], numeric, numeric, numeric, text, uuid, text, date, date, uuid) to authenticated;

create function public.clinic_finance_doctor_payout_receipt(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare q record; v jsonb;
begin
  if not (clinic_finance.allowed('create') or clinic_finance.allowed('review')) then raise exception 'غير مصرح' using errcode = '42501'; end if;
  select * into q from clinic_finance.doctor_payouts where id = p_id;
  if not found then raise exception 'طلب الصرف غير موجود'; end if;
  select jsonb_build_object(
    'id', q.id, 'reference', q.reference, 'status', q.status, 'method', q.method, 'doctor_key', q.doctor_key,
    'doctor_name', coalesce((select p.name from clinic_reception.providers p where p.doctor_key = q.doctor_key order by p.name limit 1),
                            (select c.doctor_name from clinic_finance.doctor_contracts c where c.doctor_key = q.doctor_key order by c.created_at desc limit 1), q.doctor_key),
    'department', (select p.department from clinic_reception.providers p where p.doctor_key = q.doctor_key and p.department is not null order by p.name limit 1),
    'gross', q.gross, 'withheld', q.withheld, 'net', q.gross - q.withheld, 'created_at', q.created_at, 'reviewed_at', q.reviewed_at,
    'created_by_name', (select a.name from public.admins a where a.id = q.created_by), 'reviewed_by_name', (select a.name from public.admins a where a.id = q.reviewed_by),
    'register_name', (select g.name from clinic_finance.shifts s join clinic_finance.registers g on g.id = s.register_id where s.id = q.shift_id),
    'partial', q.payload->'partial',
    'lines', coalesce((select jsonb_agg(x order by x->>'reference') from (
        select jsonb_build_object('reference', i.reference, 'service', i.description, 'paid', k.fee) x
          from clinic_finance.doctor_payout_invoices k join clinic_finance.invoices i on i.id = k.invoice_id where k.payout_id = q.id
        union all
        select jsonb_build_object('reference', 'RX-' || i.invoice_no, 'service', coalesce((select o.snapshot->>'name' from clinic_reception.orders o where o.id = i.order_id), i.description),
                                  'paid', k.fee, 'fee', (select f.fee from clinic_finance.desk_rx_fees(q.doctor_key) f where f.invoice_id = k.rx_invoice_id))
          from clinic_finance.desk_payout_rx k join clinic_reception.invoices i on i.id = k.rx_invoice_id where k.payout_id = q.id) z), '[]'::jsonb)) into v;
  return v;
end $$;
revoke all on function public.clinic_finance_doctor_payout_receipt(uuid) from public, anon;
grant execute on function public.clinic_finance_doctor_payout_receipt(uuid) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

-- target doctor + lines (as postgres: read-only picks)
do $p$
declare d text; l1 record; l2 record; avail numeric; amt numeric; sel numeric; gm uuid; sh uuid; shcash numeric;
begin
  select q.doctor_key into d from (
    select p.doctor_key, count(*) n, sum(x.left_fee) s
      from (select distinct doctor_key from clinic_reception.providers pr join clinic_reception.workspaces w on w.id = pr.workspace_id and w.mode = 'live'
             where pr.doctor_key is not null and pr.workspace_id = 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3') p
      cross join lateral clinic_finance.rx_dues(p.doctor_key) x
     where x.paid and x.left_fee > 0.02
     group by p.doctor_key
    having clinic_finance.doctor_payable_now(p.doctor_key) - coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key = p.doctor_key and status = 'pending'), 0) > 0.02) q
   order by q.n desc, q.s desc limit 1;
  if d is null then raise exception 'dry-run: no live doctor with a payable reception line and available balance'; end if;
  select * into l1 from clinic_finance.rx_dues(d) x where x.paid and x.left_fee > 0.02 order by x.created_at, x.invoice_id limit 1;
  select * into l2 from clinic_finance.rx_dues(d) x where x.paid and x.left_fee > 0.02 and x.invoice_id <> l1.invoice_id order by x.created_at, x.invoice_id limit 1;
  avail := clinic_finance.doctor_payable_now(d) - coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key = d and status = 'pending'), 0);
  if l2.invoice_id is not null and l1.left_fee + round(l2.left_fee / 2, 2) <= avail then
    sel := l1.left_fee + l2.left_fee; amt := l1.left_fee + round(l2.left_fee / 2, 2);
    perform pg_temp.pp_put('cut', l2.invoice_id::text); perform pg_temp.pp_put('cut_fee', l2.left_fee::text); perform pg_temp.pp_put('cut_part', round(l2.left_fee / 2, 2)::text);
    perform pg_temp.pp_put('ids', array[l1.invoice_id, l2.invoice_id]::text); perform pg_temp.pp_put('whole', l1.invoice_id::text);
  else
    sel := l1.left_fee; amt := least(round(l1.left_fee / 2, 2), avail);
    perform pg_temp.pp_put('cut', l1.invoice_id::text); perform pg_temp.pp_put('cut_fee', l1.left_fee::text); perform pg_temp.pp_put('cut_part', amt::text);
    perform pg_temp.pp_put('ids', array[l1.invoice_id]::text);
  end if;
  perform pg_temp.pp_put('doctor', d); perform pg_temp.pp_put('amount', amt::text); perform pg_temp.pp_put('selected', sel::text);
  -- an EXISTING open cash shift (Mazen's first, else any open collection shift, else any open shift). Its available cash is
  -- reserved inside this transaction only by one pending fixture cash payout (doctor_key 'DRY-RUN-FIXTURE') → available 0.
  -- (A plain new register / shift is refused on live by clinic_finance.shift_assignment_guard / register_guard.)
  select id into gm from public.admins where user_id = pg_temp.pp_get('general_manager')::uuid;
  select s.id into sh from clinic_finance.shifts s join clinic_finance.registers g on g.id = s.register_id
   where s.status = 'open' and s.ended_at is null
   order by (s.cashier_id = (select id from public.admins where user_id = pg_temp.pp_get('reception')::uuid)) desc, (g.treasury_kind = 'collection') desc, s.opened_at desc limit 1;
  if sh is null then raise exception 'dry-run: no open finance shift on live'; end if;
  perform pg_temp.pp_put('shift', sh::text);
  shcash := ((clinic_finance.payout_cash(sh))->>'available')::numeric;
  perform pg_temp.pp_put('shift_cash_before', shcash::text);
  if shcash > 0 then
    insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, shift_id, reference, period_from, period_to, payload, created_by, token)
      values ('DRY-RUN-FIXTURE', shcash, 0, 'cash', sh, 'DRY-RUN-FIXTURE', current_date, current_date, '{"dry_run":true}', gm, gen_random_uuid());
  end if;
  perform pg_temp.pp_ok('target', 'doctor ' || d, 'a doctor with payable reception lines',
    'lines picked ' || array_length(pg_temp.pp_get('ids')::uuid[], 1) || ', selected ' || sel || ', amount ' || amt || ', available now ' || avail, amt > 0 and amt < sel);
end
$p$;

-- 1) reception (Mazen) refused everywhere — by the ROLE check (sqlstate 42501), values read before switching role
do $p$
declare st text; u uuid := pg_temp.pp_get('reception')::uuid; d text := pg_temp.pp_get('doctor'); ids uuid[] := pg_temp.pp_get('ids')::uuid[]; sh uuid := pg_temp.pp_get('shift')::uuid;
begin
  foreach st in array array['partial', 'cash', 'receipt'] loop
    begin
      perform pg_temp.pp_as(u);
      if st = 'partial' then perform public.clinic_finance_doctor_payout_partial(d, ids, 1, 0, 0, 'bank', null, 'DRY-RUN', current_date - 365, current_date, gen_random_uuid());
      elsif st = 'cash' then perform public.clinic_finance_doctor_payout_cash(sh);
      else perform public.clinic_finance_doctor_payout_receipt(gen_random_uuid()); end if;
      execute 'reset role';
      perform pg_temp.pp_ok('reception ' || st, 'reception Mazen', 'refused by the role check (42501)', 'ALLOWED', false);
    exception when others then execute 'reset role';
      perform pg_temp.pp_ok('reception ' || st, 'reception Mazen', 'refused by the role check (42501)', sqlstate || ' ' || left(sqlerrm, 80), sqlstate = '42501');
    end;
  end loop;
end
$p$;

-- 2) GM: cash of the chosen shift (reserved → 0) → a cash request is refused with the cash message
do $p$
declare v jsonb;
begin
  begin
    perform pg_temp.pp_as(pg_temp.pp_get('general_manager')::uuid);
    v := public.clinic_finance_doctor_payout_cash(pg_temp.pp_get('shift')::uuid);
    execute 'reset role';
    perform pg_temp.pp_ok('cash of the chosen shift', 'general_manager', 'open shift → cash / reserved / available = 0 after the fixture reserve',
      'cash before ' || pg_temp.pp_get('shift_cash_before') || ' → ' || (v - 'shift_id' - 'register_name')::text, (v->>'available')::numeric = 0 and (v->>'open')::boolean);
  exception when others then execute 'reset role'; perform pg_temp.pp_ok('cash of the chosen shift', 'general_manager', 'readable', 'error ' || left(sqlerrm, 120), false); end;
  begin
    perform pg_temp.pp_as(pg_temp.pp_get('general_manager')::uuid);
    perform public.clinic_finance_doctor_payout_partial(pg_temp.pp_get('doctor'), pg_temp.pp_get('ids')::uuid[], pg_temp.pp_get('amount')::numeric, 0, 0, 'cash', pg_temp.pp_get('shift')::uuid, 'DRY-RUN', current_date - 365, current_date, gen_random_uuid());
    execute 'reset role';
    perform pg_temp.pp_ok('cash above the drawer', 'general_manager', 'refused: more than the cash in the shift', 'ALLOWED', false);
  exception when others then execute 'reset role';
    perform pg_temp.pp_ok('cash above the drawer', 'general_manager', 'refused: more than the cash in the shift', left(sqlerrm, 120), sqlerrm like '%النقدية الموجودة%'); end;
  -- 3) above the ticked invoices
  begin
    perform pg_temp.pp_as(pg_temp.pp_get('general_manager')::uuid);
    perform public.clinic_finance_doctor_payout_partial(pg_temp.pp_get('doctor'), pg_temp.pp_get('ids')::uuid[], pg_temp.pp_get('selected')::numeric + 0.01, 0, 0, 'bank', null, 'DRY-RUN', current_date - 365, current_date, gen_random_uuid());
    execute 'reset role';
    perform pg_temp.pp_ok('above the ticked invoices', 'general_manager', 'refused', 'ALLOWED', false);
  exception when others then execute 'reset role';
    perform pg_temp.pp_ok('above the ticked invoices', 'general_manager', 'refused', left(sqlerrm, 120), sqlerrm like '%أكبر من مجموع الفواتير المحددة%'); end;
end
$p$;

-- 4) GM: the partial bank payout request
do $p$
declare v_id uuid; q record; cut numeric; left_now numeric; dues jsonb; inv jsonb;
begin
  begin
    perform pg_temp.pp_as(pg_temp.pp_get('general_manager')::uuid);
    v_id := public.clinic_finance_doctor_payout_partial(pg_temp.pp_get('doctor'), pg_temp.pp_get('ids')::uuid[], pg_temp.pp_get('amount')::numeric, 0, 0, 'bank', null, 'DRY-RUN-PARTIAL', current_date - 365, current_date, '00000000-0000-4000-8000-00000000d1a1');
    dues := public.clinic_finance_doctor_dues(pg_temp.pp_get('doctor'), current_date - 3650, current_date);
    execute 'reset role';
  exception when others then execute 'reset role'; perform pg_temp.pp_ok('partial request', 'general_manager', 'created', 'error ' || left(sqlerrm, 160), false); return; end;
  perform pg_temp.pp_put('payout', v_id::text);
  select * into q from clinic_finance.doctor_payouts where doctor_payouts.id = v_id;
  perform pg_temp.pp_ok('partial request', 'general_manager', 'pending payout, gross = amount, remaining = selected − amount',
    q.status || ' gross ' || q.gross || ' remaining ' || (q.payload->'partial'->>'remaining'),
    q.status = 'pending' and q.gross = pg_temp.pp_get('amount')::numeric and (q.payload->'partial'->>'remaining')::numeric = pg_temp.pp_get('selected')::numeric - pg_temp.pp_get('amount')::numeric);
  select fee into cut from clinic_finance.desk_payout_rx where payout_id = v_id and rx_invoice_id = pg_temp.pp_get('cut')::uuid;
  perform pg_temp.pp_ok('cut line', 'desk_payout_rx', 'only the part covered is linked', 'linked ' || cut || ' of ' || pg_temp.pp_get('cut_fee'), cut = pg_temp.pp_get('cut_part')::numeric);
  if pg_temp.pp_get('whole') is not null then
    perform pg_temp.pp_ok('whole line', 'desk_payout_rx', 'first line linked whole', coalesce((select fee::text from clinic_finance.desk_payout_rx where payout_id = v_id and rx_invoice_id = pg_temp.pp_get('whole')::uuid), 'none'),
      exists (select 1 from clinic_finance.desk_payout_rx k join clinic_finance.rx_dues(pg_temp.pp_get('doctor')) x on x.invoice_id = k.rx_invoice_id where k.payout_id = v_id and k.rx_invoice_id = pg_temp.pp_get('whole')::uuid and x.left_fee = 0));
  end if;
  select x.left_fee into left_now from clinic_finance.rx_dues(pg_temp.pp_get('doctor')) x where x.invoice_id = pg_temp.pp_get('cut')::uuid;
  select e into inv from jsonb_array_elements(dues->'invoices') e where e->>'invoice_id' = pg_temp.pp_get('cut');
  perform pg_temp.pp_ok('rest stays payable', 'rx_dues + «اصرف» data (GM)', 'cut invoice still payable with the rest',
    'left ' || left_now || ' / screen ' || coalesce(inv->>'dues_status', '?') || ' ' || coalesce(inv->>'fee', '?'),
    left_now = pg_temp.pp_get('cut_fee')::numeric - pg_temp.pp_get('cut_part')::numeric and inv->>'dues_status' = 'payable' and (inv->>'fee')::numeric = left_now);
end
$p$;

-- 5) the GM cannot approve his own; the FM approves; the rest is still payable; receipts
do $p$
declare left_now numeric; v jsonb; who text;
begin
  if pg_temp.pp_get('payout') is null then return; end if;
  begin
    perform pg_temp.pp_as(pg_temp.pp_get('general_manager')::uuid);
    perform public.clinic_finance_doctor_command('payout_review', jsonb_build_object('id', pg_temp.pp_get('payout'), 'approve', true, 'note', 'dry-run'), gen_random_uuid());
    execute 'reset role'; perform pg_temp.pp_ok('own approval', 'general_manager', 'refused (maker-checker / FM only)', 'ALLOWED', false);
  exception when others then execute 'reset role'; perform pg_temp.pp_ok('own approval', 'general_manager', 'refused (maker-checker / FM only)', left(sqlerrm, 100), sqlerrm not like '%permission denied%'); end;
  begin
    perform pg_temp.pp_as(pg_temp.pp_get('financial_manager')::uuid);
    perform public.clinic_finance_doctor_command('payout_review', jsonb_build_object('id', pg_temp.pp_get('payout'), 'approve', true, 'note', 'dry-run partial'), gen_random_uuid());
    execute 'reset role';
    perform pg_temp.pp_ok('FM approves', 'financial_manager', 'approved', (select status from clinic_finance.doctor_payouts where id = pg_temp.pp_get('payout')::uuid),
      (select status from clinic_finance.doctor_payouts where id = pg_temp.pp_get('payout')::uuid) = 'approved');
  exception when others then execute 'reset role'; perform pg_temp.pp_ok('FM approves', 'financial_manager', 'approved', 'error ' || left(sqlerrm, 160), false); end;
  select x.left_fee into left_now from clinic_finance.rx_dues(pg_temp.pp_get('doctor')) x where x.invoice_id = pg_temp.pp_get('cut')::uuid;
  perform pg_temp.pp_ok('rest after approval', 'rx_dues', 'still payable', 'left ' || left_now, left_now = pg_temp.pp_get('cut_fee')::numeric - pg_temp.pp_get('cut_part')::numeric);
  foreach who in array array['financial_manager', 'super_admin'] loop
    begin
      perform pg_temp.pp_as(pg_temp.pp_get(who)::uuid);
      v := public.clinic_finance_doctor_payout_receipt(pg_temp.pp_get('payout')::uuid);
      execute 'reset role';
      perform pg_temp.pp_ok('receipt', who, 'lines + remaining + names', 'lines ' || jsonb_array_length(v->'lines') || ', remaining ' || (v->'partial'->>'remaining') || ', status ' || (v->>'status') || ', approver set ' || ((v->>'reviewed_by_name') is not null),
        jsonb_array_length(v->'lines') = array_length(pg_temp.pp_get('ids')::uuid[], 1) and (v->>'status') = 'approved' and (v->>'gross')::numeric = pg_temp.pp_get('amount')::numeric);
    exception when others then execute 'reset role'; perform pg_temp.pp_ok('receipt', who, 'readable', 'error ' || left(sqlerrm, 120), false); end;
  end loop;
end
$p$;

-- 6) SA: above the ticked invoices refused; the cash RPC refuses a closed / unknown shift
do $p$
begin
  begin
    perform pg_temp.pp_as(pg_temp.pp_get('super_admin')::uuid);
    perform public.clinic_finance_doctor_payout_partial(pg_temp.pp_get('doctor'), array[pg_temp.pp_get('cut')::uuid], 999999, 0, 0, 'bank', null, 'DRY-RUN', current_date - 365, current_date, gen_random_uuid());
    execute 'reset role'; perform pg_temp.pp_ok('above the ticked invoices', 'super_admin', 'refused', 'ALLOWED', false);
  exception when others then execute 'reset role'; perform pg_temp.pp_ok('above the ticked invoices', 'super_admin', 'refused', left(sqlerrm, 120), sqlerrm like '%أكبر من مجموع الفواتير المحددة%'); end;
  begin
    perform pg_temp.pp_as(pg_temp.pp_get('super_admin')::uuid);
    perform public.clinic_finance_doctor_payout_cash(gen_random_uuid());
    execute 'reset role'; perform pg_temp.pp_ok('cash of an unknown shift', 'super_admin', 'refused', 'ALLOWED', false);
  exception when others then execute 'reset role'; perform pg_temp.pp_ok('cash of an unknown shift', 'super_admin', 'refused', left(sqlerrm, 80), sqlerrm like '%وردية نقدية مفتوحة%'); end;
end
$p$;

select pg_temp.pp_ok('grants', 'functions', 'helper closed; 3 RPCs for authenticated only',
  concat_ws(' / ', has_function_privilege('authenticated', 'clinic_finance.payout_cash(uuid)', 'execute'),
    has_function_privilege('authenticated', 'public.clinic_finance_doctor_payout_partial(text,uuid[],numeric,numeric,numeric,text,uuid,text,date,date,uuid)', 'execute'),
    has_function_privilege('anon', 'public.clinic_finance_doctor_payout_partial(text,uuid[],numeric,numeric,numeric,text,uuid,text,date,date,uuid)', 'execute')),
  not has_function_privilege('authenticated', 'clinic_finance.payout_cash(uuid)', 'execute')
  and has_function_privilege('authenticated', 'public.clinic_finance_doctor_payout_partial(text,uuid[],numeric,numeric,numeric,text,uuid,text,date,date,uuid)', 'execute')
  and has_function_privilege('authenticated', 'public.clinic_finance_doctor_payout_cash(uuid)', 'execute')
  and has_function_privilege('authenticated', 'public.clinic_finance_doctor_payout_receipt(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.clinic_finance_doctor_payout_partial(text,uuid[],numeric,numeric,numeric,text,uuid,text,date,date,uuid)', 'execute'));
insert into pp_res(step, who, expected, actual, ok)
select 'VERDICT', count(*) || ' checks', 'all ok', count(*) filter (where not coalesce(ok, false)) || ' failed', bool_and(coalesce(ok, false)) from pp_res;
select n, step, who, expected, actual, ok from pp_res order by coalesce(ok, false), n;
rollback;
