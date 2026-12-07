-- Live dry-run of 20261207750000_doctor_held_cases.sql. ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept.
-- Output: ONE table (step, expected, actual, ok). No patient names.
--   H1 every doctor with a held amount: the held cases add up to clinic_finance.desk_held (= «محجوز» on the screen), count
--   H2 a PLAIN reception account (xr_a / xr_e pick) opens 'detail' of a doctor with held cases → held_cases[] sum = held, keys kept
--      (incl. the work-day keys of 20261207740000 when it is applied: this wrapper sits on top of it)
--   H3 another action (board) as the same account still answers (no error)
--   D1 every doctor with reception or accounting fees: the desk payable (clinic_finance.desk_payable, what «حساب الطبيب» pays) vs
--      the payable lines of the accounting dues (rx_dues paid left_fee + accounting invoices): ok when equal, or when the gap is exactly
--      the money paid on cases voided afterwards (overpaid_total) — Dr. Dina: gap 500 = RX-189
--   D2 the same doctor: the not-today list adds up to the gap (what the cap leaves out), and limit.cap = balance − held
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
-- «حساب الطبيب» explains every number (owner 2026-12-07 via main chat 7; Dr. Dina: the desk said 1,540, the accounting dues 2,000 / 2,040,
-- and «محجوز 500» could not be opened). Live reads (main chat 7): balance 2,040 = fees 9,015 − payouts 6,975; RX-189 (fee 500) was paid on
-- 1 Dec and voided on 2 Dec (service_void_doctor −500) → 500 paid on a case that no longer exists. The desk cap (balance − held) is RIGHT
-- and is NOT changed; the screens now say why. READ-ONLY everywhere, no posting / request / approval / limit changes:
--   * public.clinic_reception_doctor_payout 'detail' ADDS
--       held_cases[]     — the cases behind «held» (the same lines clinic_finance.desk_held sums; reception: RX, date, fee, patient owes,
--                          insurer, reason «المريض لسه ما دفعش» / «مستني شركة التأمين» / both; accounting invoices not fully paid);
--       overpaid_cases[] + overpaid_total — reception cases paid to the doctor in an approved payout and voided after it: RX, case, paid,
--                          paid_at (the payout), fee now, overpaid, voided_at, reason (the void request's reason, null if none);
--       not_today[]      — payable cases the cap leaves out today (all or part): RX, date, case, left_out, reason;
--       limit            — balance, held, finance fees, cap (= what the desk pays now).
--   * clinic_finance.doctor_dues (→ public.clinic_finance_doctor_dues, the accounting screen) ADDS overpaid_cases[] / overpaid_total, and
--     dues.available_now uses the same held as the desk (reception held included): least(previous, balance − desk_held − pending payouts).
--     dues.available_now_before keeps the previous figure. Lines / statuses / selectable are unchanged.
-- Rename-wraps; previous bodies kept as clinic_finance.doctor_payout_before_held_cases / clinic_finance.doctor_dues_before_overpaid
-- (revoked from public / anon / authenticated). Nothing removed.
-- Rollback: supabase/rollbacks/20261207750000_doctor_held_cases.rollback.sql
-- Live dry-run (rolled back): tests/doctor-held-cases-live-rollback.sql
do $$ begin
  if to_regprocedure('public.clinic_reception_doctor_payout(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.rx_dues(text)') is null
     or to_regprocedure('clinic_finance.desk_held(text)') is null or to_regprocedure('clinic_finance.desk_payable(text)') is null
     or to_regprocedure('clinic_finance.doctor_dues(text,date,date)') is null or to_regprocedure('clinic_finance.doctor_balance(text)') is null then
    raise exception 'مكونات حساب الطبيب غير موجودة'; end if;
  if to_regprocedure('clinic_finance.doctor_payout_before_held_cases(text,jsonb,uuid)') is not null
     or to_regprocedure('clinic_finance.doctor_dues_before_overpaid(text,date,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the cases behind clinic_finance.desk_held(p_doctor), one row per invoice
create function clinic_finance.desk_held_cases(p_doctor text) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(x order by x->>'created_at'), '[]'::jsonb) from (
    select jsonb_build_object('invoice_id', i.id, 'source', 'finance', 'reference', i.reference, 'created_at', i.created_at, 'fee', f.fee,
             'case', i.description, 'service', i.description, 'patient_open', null, 'insurer_open', null, 'insurer', null,
             'reason', 'الفاتورة لسه ما اتدفعتش بالكامل') x
      from (select a.invoice_id, sum(a.delta) fee from clinic_finance.doctor_accruals a where a.doctor_key = p_doctor group by a.invoice_id having sum(a.delta) > 0) f
      join clinic_finance.invoices i on i.id = f.invoice_id and not i.voided
     where not clinic_finance.invoice_fully_paid(i.id)
    union all
    select jsonb_build_object('invoice_id', q.invoice_id, 'source', 'reception', 'reference', q.reference, 'created_at', q.created_at, 'fee', q.fee,
             'case', q.patient_ref, 'service', q.service, 'patient_open', q.patient_open, 'insurer_open', q.insurer_open, 'insurer', q.insurer,
             'reason', case when q.patient_open > 0 and q.insurer_open > 0 then 'المريض لسه ما دفعش ومستني شركة التأمين'
                            when q.insurer_open > 0 then 'مستني شركة التأمين' else 'المريض لسه ما دفعش' end)
      from clinic_finance.rx_dues(p_doctor) q where not q.paid) t
$$;
revoke all on function clinic_finance.desk_held_cases(text) from public, anon, authenticated;

-- reception cases paid to the doctor in an approved payout, then voided (fee now < what was paid)
create function clinic_finance.desk_overpaid_cases(p_doctor text) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('invoice_id', x.inv, 'reference', 'RX-' || i.invoice_no, 'created_at', i.created_at,
           'case', (select pt.name || coalesce(' — ' || pt.file_no, '') from clinic_reception.patients pt where pt.id = i.patient_id),
           'service', coalesce((select o.snapshot->>'name' from clinic_reception.orders o where o.id = i.order_id), i.description),
           'paid', x.paid, 'fee_now', greatest(x.fee_now, 0), 'overpaid', x.paid - greatest(x.fee_now, 0), 'voided_at', v.at,
           'paid_at', x.paid_at, 'reason', v.reason) order by v.at nulls last, i.created_at), '[]'::jsonb)
  from (select k.rx_invoice_id inv, sum(k.fee) paid, max(q.created_at) paid_at,
               coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                           join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
                           join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id and p.doctor_key = p_doctor
                          where j.dimensions->>'invoice_id' = k.rx_invoice_id::text), 0) fee_now
          from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts q on q.id = k.payout_id and q.status = 'approved'
         where k.doctor_key = p_doctor group by k.rx_invoice_id) x
  join clinic_reception.invoices i on i.id = x.inv
  left join lateral (select j.created_at at, (select r.reason from clinic_reception.requests r where r.id::text = j.dimensions->>'request_id') reason
                       from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120' and l.debit > 0
                      where j.dimensions->>'invoice_id' = x.inv::text order by j.created_at desc limit 1) v on true
  where x.paid - greatest(x.fee_now, 0) > 0
$$;
revoke all on function clinic_finance.desk_overpaid_cases(text) from public, anon, authenticated;

-- payable reception cases the desk cap leaves out today (all or part)
create function clinic_finance.desk_not_today(p_doctor text) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('invoice_id', q.invoice_id, 'reference', q.reference, 'created_at', q.created_at, 'case', q.patient_ref,
           'service', q.service, 'fee', q.left_fee, 'in_today', coalesce(d.fee, 0), 'left_out', q.left_fee - coalesce(d.fee, 0),
           'reason', 'الرصيد مش مكفّي — هتتصرف لما الرصيد يسمح') order by q.created_at), '[]'::jsonb)
  from clinic_finance.rx_dues(p_doctor) q
  left join (select x.invoice_id, sum(x.fee) fee from clinic_finance.desk_payable(p_doctor) x where x.src = 'reception' group by 1) d on d.invoice_id = q.invoice_id
  where q.paid and q.left_fee > 0 and q.left_fee - coalesce(d.fee, 0) > 0
$$;
revoke all on function clinic_finance.desk_not_today(text) from public, anon, authenticated;

alter function public.clinic_reception_doctor_payout(text, jsonb, uuid) rename to doctor_payout_before_held_cases;
alter function public.doctor_payout_before_held_cases(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.doctor_payout_before_held_cases(text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare out jsonb; k text;
begin
  out := clinic_finance.doctor_payout_before_held_cases(p_action, p_payload, p_token);   -- every check and answer as before
  if p_action = 'detail' and jsonb_typeof(out) = 'object' then
    begin
      select pr.doctor_key into k from clinic_reception.providers pr where pr.id = nullif(p_payload->>'provider_id', '')::uuid;
    exception when others then k := null; end;
    if k is null then
      out := out || jsonb_build_object('held_cases', '[]'::jsonb, 'overpaid_cases', '[]'::jsonb, 'overpaid_total', 0, 'not_today', '[]'::jsonb);
    else
      out := out || jsonb_build_object('held_cases', clinic_finance.desk_held_cases(k), 'overpaid_cases', clinic_finance.desk_overpaid_cases(k),
               'not_today', clinic_finance.desk_not_today(k),
               'limit', jsonb_build_object('balance', clinic_finance.doctor_balance(k), 'held', clinic_finance.desk_held(k),
                 'finance', coalesce((select sum(x.fee) from clinic_finance.desk_payable(k) x where x.src = 'finance'), 0),
                 'cap', greatest(0, clinic_finance.doctor_balance(k) - clinic_finance.desk_held(k))));
      out := out || jsonb_build_object('overpaid_total', coalesce((select sum((e->>'overpaid')::numeric) from jsonb_array_elements(out->'overpaid_cases') e), 0));
    end if;
  end if;
  return out;
end $$;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;

-- the accounting dues: the same overpaid cases, and «يتصرف له دلوقتي» with the same held as the desk (reception held included)
alter function clinic_finance.doctor_dues(text, date, date) rename to doctor_dues_before_overpaid;
revoke all on function clinic_finance.doctor_dues_before_overpaid(text, date, date) from public, anon, authenticated;
create function clinic_finance.doctor_dues(p_doctor text, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d jsonb; ov jsonb; du jsonb; cap numeric;
begin
  d := clinic_finance.doctor_dues_before_overpaid(p_doctor, p_from, p_to);   -- access check + every line as before
  if jsonb_typeof(d) <> 'object' then return d; end if;
  ov := clinic_finance.desk_overpaid_cases(p_doctor);
  d := d || jsonb_build_object('overpaid_cases', ov, 'overpaid_total', coalesce((select sum((e->>'overpaid')::numeric) from jsonb_array_elements(ov) e), 0));
  du := coalesce(d->'dues', '{}'::jsonb);
  if du ? 'available_now' then
    cap := greatest(0, clinic_finance.doctor_balance(p_doctor) - clinic_finance.desk_held(p_doctor) - coalesce((du->>'pending_payouts')::numeric, 0));
    d := d || jsonb_build_object('dues', du || jsonb_build_object('available_now_before', du->'available_now',
           'available_now', least((du->>'available_now')::numeric, cap), 'held_all', clinic_finance.desk_held(p_doctor)));
  end if;
  return d;
end $$;
revoke all on function clinic_finance.doctor_dues(text, date, date) from public, anon, authenticated;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare rec_uid uuid; ws uuid; pr record; r jsonb; n int := 0; bad int := 0; s numeric; doc record; err text;
begin
  -- H1 all doctors
  for doc in select distinct p.doctor_key k from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
              where p.doctor_key is not null loop
    if clinic_finance.desk_held(doc.k) > 0 then
      n := n + 1;
      select coalesce(sum((x->>'fee')::numeric), 0) into s from jsonb_array_elements(clinic_finance.desk_held_cases(doc.k)) x;
      if s <> clinic_finance.desk_held(doc.k) then bad := bad + 1; end if;
    end if;
  end loop;
  insert into dry values ('H1 held cases add up to «held» (every doctor)', 'doctors with held / mismatches 0', n || ' / ' || bad, bad = 0);
  -- H2 as a plain reception account
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.user_id into rec_uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  select p.id, p.doctor_key into pr from clinic_reception.providers p where p.workspace_id = ws and p.active and p.doctor_key is not null
     and clinic_finance.desk_held(p.doctor_key) > 0 order by clinic_finance.desk_held(p.doctor_key) desc limit 1;
  if pr.id is null or rec_uid is null then
    insert into dry values ('H2 plain reception opens detail', 'a doctor with held + a plain reception', 'none — skipped', null);
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', rec_uid::text, true);
    set local role authenticated;
    begin
      r := public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', pr.id), null); err := null;
    exception when others then r := null; err := sqlerrm; end;
    reset role;
    if r is null then insert into dry values ('H2 plain reception opens detail', 'held_cases sum = held', err, false);
    else
      select coalesce(sum((x->>'fee')::numeric), 0) into s from jsonb_array_elements(r->'held_cases') x;
      insert into dry values ('H2 plain reception opens detail', 'held_cases sum = held, payable/state/invoices kept',
        concat_ws(' / ', jsonb_array_length(r->'held_cases'), s, r->>'held', r ? 'payable', r ? 'state', r ? 'invoices', 'work_today ' || (r ? 'work_today'), 'not_today ' || (r ? 'not_today')),
        s = (r->>'held')::numeric and r ? 'payable' and r ? 'state' and r ? 'invoices' and r ? 'not_today' and r ? 'overpaid_cases'
          and (to_regprocedure('clinic_finance.doctor_payout_before_workday(text,jsonb,uuid)') is null or r ? 'work_today'));
      set local role authenticated;
      begin perform public.clinic_reception_doctor_payout('board', jsonb_build_object('workspace_id', ws), null); err := 'ok';
      exception when others then err := sqlerrm; end;
      reset role;
      insert into dry values ('H3 board still answers', 'ok', err, err = 'ok');
    end if;
  end if;
  -- D1 desk vs accounting dues, every doctor with reception or accounting fees
  for doc in select distinct p.doctor_key k from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
              where p.doctor_key is not null order by 1 loop
    declare desk numeric; dues numeric; begin
      select coalesce(sum(fee), 0) into desk from clinic_finance.desk_payable(doc.k);
      select coalesce((select sum(q.left_fee) from clinic_finance.rx_dues(doc.k) q where q.paid and q.left_fee > 0), 0)
           + coalesce((select sum(x.fee) from clinic_finance.desk_payable(doc.k) x where x.src = 'finance'), 0) into dues;
      if desk <> 0 or dues <> 0 then
        select coalesce(sum((e->>'overpaid')::numeric), 0) into s from jsonb_array_elements(clinic_finance.desk_overpaid_cases(doc.k)) e;
        insert into dry values ('D1 ' || doc.k || ' desk vs dues', 'equal, or gap = overpaid', concat_ws(' / ', 'desk ' || desk, 'dues ' || dues, 'gap ' || (dues - desk),
          'overpaid ' || s, 'balance ' || clinic_finance.doctor_balance(doc.k), 'held ' || clinic_finance.desk_held(doc.k)), desk = dues or dues - desk = s);
        if dues <> desk then
          declare nt numeric; begin
            select coalesce(sum((e->>'left_out')::numeric), 0) into nt from jsonb_array_elements(clinic_finance.desk_not_today(doc.k)) e;
            insert into dry values ('D2 ' || doc.k || ' not-today list', 'left out = gap', 'left out ' || nt || ' / gap ' || (dues - desk), nt = dues - desk);
          end;
        end if;
      end if;
    end;
  end loop;
end $t$;
select * from dry;
rollback;
