-- Live dry-run of 20261215520000_masa_money_on_card — ONE transaction ending in ROLLBACK (display only; nothing kept).
-- After the body: as a plain RECEPTION account (docs/LIVE-TESTS.md pick) and as a plain account with NO money scope, the RPC runs for
-- 2026-12-14 on the live workspace (the Masa file 12648 case: receipt 4144 without invoice, skipped day-only booking) and for the last
-- 7 days; timings, item counts, and that the no-money account sees no amounts. Output: table + «999».
begin;
set local statement_timeout = '60s';
create temp table mm(n serial, chk text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.masa_invoices') is null or to_regclass('clinic_finance.masa_receipts') is null
     or to_regclass('clinic_finance.masa_receipt_lines') is null or to_regclass('clinic_reception.external_bookings') is null
     or to_regprocedure('public.money_scope()') is null then raise exception 'مكونات ماسا أو الحسابات ناقصة'; end if;
  if to_regprocedure('public.clinic_reception_masa_money(uuid,date,date)') is not null or to_regprocedure('clinic_reception.masa_money_same_day(uuid,text,text,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_reception.masa_money_same_day(p_workspace uuid, p_booking text, p_file text, p_day date) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  -- the same patient's dashboard appointments that day, for a Masa payment whose own booking has no appointment here: the patient comes
  -- from the payment's own external row (reception / archive patient) or from the other Masa bookings of the same Masa file
  with ext as (
    select e.* from clinic_reception.external_bookings e
     where e.source = 'masa' and (e.official_booking_id = p_booking
        or (p_file is not null and e.official_booking_id in (select i.official_booking_id from clinic_finance.masa_invoices i where i.masa_patient_id = p_file
                                                             union select r.official_booking_id from clinic_finance.masa_receipts r where r.masa_patient_id = p_file)))),
  pats as (
    select ext.reception_patient_id pid from ext where ext.reception_patient_id is not null
    union select a.patient_id from ext join clinic_reception.appointments a on a.id = ext.appointment_id
    union select p.id from ext join clinic_reception.patients p on p.workspace_id = p_workspace and p.patient_id in (ext.public_patient_id, ext.candidate_patient_id))
  select coalesce(jsonb_agg(jsonb_build_object('appointment_id', a.id, 'starts_at', a.starts_at, 'status', a.status,
           'doctor', (select pr.name from clinic_reception.providers pr where pr.id = a.provider_id)) order by a.starts_at), '[]'::jsonb)
    from clinic_reception.appointments a
   where a.workspace_id = p_workspace and a.patient_id in (select pid from pats) and a.status not in ('cancelled')
     and (a.starts_at at time zone 'Africa/Cairo')::date = p_day
$$;
revoke all on function clinic_reception.masa_money_same_day(uuid, text, text, date) from public, anon, authenticated;

create function public.clinic_reception_masa_money(p_workspace uuid, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid; money boolean; items jsonb;
begin
  me := clinic_reception.access(p_workspace, 'view');
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 62 then raise exception 'اختار فترة صحيحة (شهرين بالكتير)'; end if;
  if not exists (select 1 from clinic_reception.workspaces where id = p_workspace and mode = 'live') then
    return jsonb_build_object('items', '[]'::jsonb, 'money_hidden', false);
  end if;
  money := public.money_scope() <> 'none';
  with inv as (
    select i.* from clinic_finance.masa_invoices i where not i.is_deleted and i.day between p_from and p_to),
  rec as (
    select r.*, coalesce((select sum(l.amount) from clinic_finance.masa_receipt_lines l where l.masa_receipt_id = r.masa_receipt_id), r.total_paid) amount,
           (select jsonb_agg(jsonb_build_object('method', coalesce(pt.method, 'other'), 'label', coalesce(pt.name, 'غير معروف'), 'amount', l.amount) order by l.id)
              from clinic_finance.masa_receipt_lines l left join clinic_finance.masa_payment_types pt on pt.id = l.payment_type_id
             where l.masa_receipt_id = r.masa_receipt_id) lines
      from clinic_finance.masa_receipts r
     where not r.is_deleted and (r.day between p_from and p_to
           or r.masa_invoice_id in (select masa_invoice_id from inv) or r.official_booking_id in (select official_booking_id from inv where official_booking_id is not null))),
  keys as (
    select coalesce(official_booking_id, 'inv:' || masa_invoice_id) k from inv
    union select coalesce(official_booking_id, (select 'inv:' || masa_invoice_id from inv where inv.masa_invoice_id = rec.masa_invoice_id), 'rec:' || masa_receipt_id) from rec),
  it as (
    select k.k,
      (select row_to_json(i)::jsonb from inv i where coalesce(i.official_booking_id, 'inv:' || i.masa_invoice_id) = k.k order by i.invoice_at desc nulls last limit 1) i,
      (select jsonb_agg(jsonb_build_object('receipt_no', r.receipt_no, 'paid_at', r.paid_at, 'day', r.day, 'amount', r.amount, 'lines', coalesce(r.lines, '[]'::jsonb),
                                           'masa_patient_id', r.masa_patient_id, 'patient_name', r.patient_name) order by r.paid_at)
         from rec r where coalesce(r.official_booking_id, (select 'inv:' || i2.masa_invoice_id from inv i2 where i2.masa_invoice_id = r.masa_invoice_id), 'rec:' || r.masa_receipt_id) = k.k) rs
      from keys k),
  full_ as (
    select it.k, it.i, it.rs,
      (select e.appointment_id from clinic_reception.external_bookings e where e.source = 'masa' and e.official_booking_id = it.k and e.appointment_id is not null limit 1) appointment_id,
      (select jsonb_build_object('state', e.state, 'reason', e.reason, 'day', e.day, 'day_only', e.day_only) from clinic_reception.external_bookings e
        where e.source = 'masa' and e.official_booking_id = it.k order by e.updated_at desc limit 1) ext,
      coalesce((it.i->>'masa_doctor_id')::int, (select m.masa_doctor_id from clinic_reception.masa_bookings m where m.official_booking_id = it.k)) masa_doctor_id
      from it)
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'official_booking_id', case when f.k ~ '^(inv|rec):' then null else f.k end,
      'appointment_id', f.appointment_id,
      'same_day', case when f.appointment_id is null and coalesce(f.i->>'day', f.rs->0->>'day') is not null then
        nullif(clinic_reception.masa_money_same_day(p_workspace, case when f.k ~ '^(inv|rec):' then null else f.k end,
          coalesce(f.i->>'masa_patient_id', f.rs->0->>'masa_patient_id'), coalesce(f.i->>'day', f.rs->0->>'day')::date), '[]'::jsonb) end,
      'booking', f.ext,
      'day', coalesce(f.i->>'day', f.rs->0->>'day'),
      'doctor', (select coalesce(p.name, l.masa_name) from clinic_reception.masa_doctor_links l left join clinic_reception.providers p on p.id = l.provider_id where l.masa_doctor_id = f.masa_doctor_id),
      'masa_patient_id', coalesce(f.i->>'masa_patient_id', f.rs->0->>'masa_patient_id'),
      'patient_name', coalesce(f.i->>'patient_name', f.rs->0->>'patient_name'),
      'invoice', case when f.i is null then null else jsonb_build_object('invoice_no', f.i->>'invoice_no',
          'price', case when money then (f.i->>'required_amount')::numeric end, 'discount', case when money then (f.i->>'discount')::numeric end,
          'net', case when money then (f.i->>'net_amount')::numeric end, 'paid', case when money then (f.i->>'paid_amount')::numeric end,
          'remaining', case when money then (f.i->>'remaining_amount')::numeric end,
          'insured', (f.i->>'is_insured')::boolean, 'insurance_name', f.i->>'insurance_name') end,
      'receipts', (select jsonb_agg(case when money then r else (r - 'amount') || jsonb_build_object('lines',
                     (select coalesce(jsonb_agg(x - 'amount'), '[]'::jsonb) from jsonb_array_elements(r->'lines') x)) end)
                     from jsonb_array_elements(coalesce(f.rs, '[]'::jsonb)) r),
      'paid_total', case when money then (select sum((r->>'amount')::numeric) from jsonb_array_elements(coalesce(f.rs, '[]'::jsonb)) r) end
    )) order by coalesce(f.i->>'day', f.rs->0->>'day'), f.k), '[]'::jsonb) into items
    from full_ f;
  return jsonb_build_object('items', items, 'money_hidden', not money, 'from', p_from, 'to', p_to);
end $$;
revoke all on function public.clinic_reception_masa_money(uuid, date, date) from public, anon;
grant execute on function public.clinic_reception_masa_money(uuid, date, date) to authenticated;
notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare rec_uid uuid; oth_uid uuid; live uuid; r jsonb; e text; t0 timestamptz; it jsonb;
begin
  select id into live from clinic_reception.workspaces where mode = 'live' and branch_id is not distinct from public.default_branch_id() order by created_at limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.user_id into rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_uid is null then raise exception 'no plain reception account to test with'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  t0 := clock_timestamp(); begin r := public.clinic_reception_masa_money(live, date '2026-12-14', date '2026-12-14'); e := null; exception when others then e := left(sqlstate || ' ' || sqlerrm, 160); r := null; end;
  insert into mm(chk, ok, detail) values ('01 reception: 2026-12-14 runs', e is null, round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms, ' || coalesce(jsonb_array_length(r->'items'), 0) || ' items ' || coalesce(e, ''));
  select x into it from jsonb_array_elements(coalesce(r->'items', '[]'::jsonb)) x where exists (select 1 from jsonb_array_elements(coalesce(x->'receipts', '[]'::jsonb)) y where y->>'receipt_no' = '4144') limit 1;
  insert into mm(chk, ok, detail) values ('02 the file-12648 case shows (receipt 4144, paid, no appointment needed)', it is not null and (it->>'paid_total')::numeric > 0,
    coalesce(jsonb_build_object('appointment', it->'appointment_id', 'booking', it->'booking', 'invoice', it->'invoice' is not null, 'paid', it->'paid_total', 'same_day', jsonb_array_length(coalesce(it->'same_day', '[]'::jsonb)))::text, 'not found'));
  insert into mm(chk, ok, detail) values ('03 reception sees amounts (money scope reception)', (r->>'money_hidden')::boolean is false, r->>'money_hidden');
  t0 := clock_timestamp(); begin r := public.clinic_reception_masa_money(live, (now() at time zone 'Africa/Cairo')::date - 6, (now() at time zone 'Africa/Cairo')::date); e := null; exception when others then e := left(sqlstate || ' ' || sqlerrm, 160); r := null; end;
  insert into mm(chk, ok, detail) values ('04 reception: last 7 days runs under 3 s', e is null and clock_timestamp() - t0 < interval '3 seconds',
    round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms, ' || coalesce(jsonb_array_length(r->'items'), 0) || ' items, ' ||
    coalesce((select count(*) from jsonb_array_elements(r->'items') x where x->'appointment_id' is null), 0) || ' without appointment ' || coalesce(e, ''));
  -- a plain account with no money scope (not reception / finance / managers) that can view the reception workspace
  select xr_a.user_id into oth_uid from public.admins xr_a
   where xr_a.active and xr_a.user_id is not null and xr_a.role in ('nursing', 'sono_doctor', 'customer_service')
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception'))
   order by xr_a.created_at, xr_a.id limit 1;
  if oth_uid is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', oth_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', oth_uid::text, true);
    begin r := public.clinic_reception_masa_money(live, date '2026-12-14', date '2026-12-14'); e := null; exception when others then e := left(sqlstate || ' ' || sqlerrm, 160); r := null; end;
    insert into mm(chk, ok, detail) values ('05 no money scope: no amounts (or no access)', e is not null or ((r->>'money_hidden')::boolean and r::text !~ '"(price|discount|net|paid|remaining|paid_total|amount)":'),
      coalesce(e, 'hidden=' || (r->>'money_hidden')));
  else
    insert into mm(chk, ok, detail) values ('05 no money scope: no amounts (or no access)', true, 'no such account — skipped');
  end if;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;
insert into mm(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 5, count(*) filter (where ok) || '/' || count(*) from mm;
select n, chk, ok, detail from mm order by n;
rollback;
