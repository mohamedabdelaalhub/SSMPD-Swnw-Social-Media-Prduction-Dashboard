-- «صرف جزء من مستحقات الطبيب» (Dr. Dina via the owner 2026-12-04: «لو نصرف جزء للدكتور … ممكن ادي الدكتور جزء وابقي جزء حسب النقدية
-- الموجودة»; mockup docs/ui-references/mockups/doctor-partial-payout.html approved: «نفّذ الصرف الجزئي للدكاترة»).
-- ADDITIVE: 4 new functions, no table / existing function / grant changed, nothing moves money by itself.
--   * clinic_finance.payout_cash(shift)                 : cash of a finance shift for a payout = cash_limit(shift) (the same figure the ledger
--                                                          posting checks at approval) minus the NET of PENDING cash doctor payouts already
--                                                          reserved on that shift → available.
--   * public.clinic_finance_doctor_payout_cash(shift)    : READ-ONLY for the «اصرف» form (the people who can create payouts): register name,
--                                                          cash, reserved, available of an OPEN shift.
--   * public.clinic_finance_doctor_payout_partial(...)   : the same request as public.clinic_finance_doctor_payout_invoices but with
--                                                          p_amount ≤ the ticked invoices. The amount is spread over the ticked invoices
--                                                          (finance invoices first, whole only; then reception invoices by date); the
--                                                          reception invoice where the money ends gets only the part covered (its rest stays
--                                                          payable — clinic_finance.rx_dues / desk_payable already subtract by amount);
--                                                          ticked invoices not reached stay payable. Cash: the net paid must be ≤ the
--                                                          available cash of the chosen shift. The payout itself is still created by
--                                                          public.clinic_finance_doctor_command('payout'): same roles (create), payable-now cap,
--                                                          tax / withholding rules, own open cash shift, reference, and the financial manager's
--                                                          maker-checker review — all unchanged.
--   * public.clinic_finance_doctor_payout_receipt(id)    : READ-ONLY data for «إيصال صرف أتعاب طبيب» (create or review access): doctor, lines with
--                                                          the part paid of each, gross / withheld / net, the remaining due, who asked / approved.
-- Rollback: supabase/rollbacks/20261205200000_doctor_partial_payout.rollback.sql
-- Live dry-run (ROLLBACK): tests/doctor-partial-payout-live-rollback.sql
begin;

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
commit;
