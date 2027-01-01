-- Live dry-run for D6 (finance audit 2026-12-18): «صرف من الرصيد (من غير فواتير)» / «طلب صرف مستحقات» always failed because the
-- form (assets/js/finance/finance-treasury.js) never sent tax_pct / withholding_pct, which public.clinic_finance_doctor_command('payout')
-- requires (20261108260000). UI-only fix; no migration. This file proves, on live, as the REAL roles that see the button:
--   D1 the OLD payload (no percentages) → refused «حدد نسبة الضريبة ونسبة الاستقطاع»  (the bug, failure first)
--   D2 the NEW payload, byte for byte what the fixed form sends (5% tax, 1.5% withholding, withheld/net computed like round()) → accepted
-- for the first active general_manager / financial_manager / accountant (a role with no account on live is reported, ok = null).
-- ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept. Output: ONE table (step, expected, actual, ok).
begin;
set local lock_timeout = '5s';
create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare dk text; pay numeric; g numeric; t numeric; w numeric; uid uuid; err text; rl text; pid uuid;
begin
  -- any doctor with something payable now (the smallest gross keeps every cap satisfied)
  select x.k, clinic_finance.doctor_payable_now(x.k) into dk, pay
    from (select distinct p.doctor_key k from clinic_reception.providers p where p.doctor_key is not null) x
   where clinic_finance.doctor_payable_now(x.k) >= 1 order by clinic_finance.doctor_payable_now(x.k) desc limit 1;
  if dk is null then raise exception 'dry-run: no doctor has anything payable now'; end if;
  g := least(pay, 100.55); t := round(g * 5 / 100, 2); w := round(g * 1.5 / 100, 2);
  foreach rl in array array['general_manager', 'financial_manager', 'accountant'] loop
    uid := null;
    select x.user_id into uid from public.admins x where x.active and x.user_id is not null and x.role = rl order by x.created_at limit 1;
    if uid is null then insert into dry values ('D0 ' || rl, 'an active account', 'none on live', null); continue; end if;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', uid::text, true);
    -- D1: the old form payload
    execute 'set local role authenticated';
    begin
      pid := public.clinic_finance_doctor_command('payout', jsonb_build_object('reference', 'DRY-D6-OLD', 'note', 'dry-run', 'method', 'bank', 'shift_id', null,
             'amount', g, 'doctor_key', dk, 'from', current_date - 30, 'to', current_date, 'gross', g, 'withheld', 0), gen_random_uuid()); err := 'accepted';
    exception when others then err := sqlerrm; end;
    execute 'reset role';
    insert into dry values ('D1 ' || rl || ': old payload (no percentages)', 'refused «حدد نسبة»', err, err like '%حدد نسبة%');
    -- D2: the fixed form payload
    execute 'set local role authenticated';
    begin
      pid := public.clinic_finance_doctor_command('payout', jsonb_build_object('reference', 'DRY-D6-NEW', 'note', 'dry-run', 'method', 'bank', 'shift_id', null,
             'amount', g, 'doctor_key', dk, 'from', current_date - 30, 'to', current_date, 'gross', g, 'tax_pct', 5, 'withholding_pct', 1.5,
             'withheld', t + w, 'net', g - t - w), gen_random_uuid()); err := 'accepted';
    exception when others then err := sqlerrm; end;
    execute 'reset role';
    insert into dry values ('D2 ' || rl || ': fixed payload ' || g || ' (5% + 1.5%)', 'accepted (rolled back)', err, err = 'accepted');
  end loop;
end $t$;
select * from dry order by ok nulls first, step;
rollback;
