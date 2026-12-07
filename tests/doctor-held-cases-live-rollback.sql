-- Live dry-run of 20261207750000_doctor_held_cases.sql. ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept.
-- Output: ONE table (step, expected, actual, ok). No patient names.
--   H1 every doctor with a held amount: the held cases add up to clinic_finance.desk_held (= «محجوز» on the screen), count
--   H2 a PLAIN reception account (xr_a / xr_e pick) opens 'detail' of a doctor with held cases → held_cases[] sum = held, keys kept
--   H3 another action (board) as the same account still answers (no error)
--   D1 (information for the payout mismatch, owner 2026-12-07 Dr. Dina): per doctor with reception dues, the desk payable
--      (clinic_finance.desk_payable, what «حساب الطبيب» pays) vs the accounting dues payable (clinic_finance.rx_dues paid lines,
--      left_fee + the accounting invoices) and the gap; ok = equal
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
-- «محجوز لحد ما المرضى يدفعوا» opens the held cases (owner 2026-12-07 via main chat 7; Dr. Dina's account showed «محجوز 500» with no
-- way to see which case: RX-256 of 3 Dec, the patient still owes 1,000). READ-ONLY: public.clinic_reception_doctor_payout keeps its
-- name, arguments, grants and every answer it gave; 'detail' only ADDS held_cases[] — the cases behind «held» (the same lines
-- clinic_finance.desk_held sums, so the list adds up to the figure on the screen):
--   * reception cases (clinic_finance.rx_dues of the doctor, not paid yet): invoice_id, source 'reception', reference RX-…, created_at,
--     fee (the doctor's fee held), patient_open (what the patient still owes), insurer_open + insurer, case (patient — file no),
--     service, reason: «المريض لسه ما دفعش» / «مستني شركة التأمين» / «المريض لسه ما دفعش ومستني شركة التأمين»;
--   * accounting invoices with a fee not fully paid: invoice_id, source 'finance', reference, created_at, fee, reason
--     «الفاتورة لسه ما اتدفعتش بالكامل».
-- Same access as 'detail' (the previous body runs first and does every check). NOT changed: payable / held / state / request /
-- approve / handover / receipt / limits / posting. The previous body is kept as clinic_finance.doctor_payout_before_held_cases
-- (revoked from public / anon / authenticated). Nothing removed.
-- Rollback: supabase/rollbacks/20261207750000_doctor_held_cases.rollback.sql
-- Live dry-run (rolled back): tests/doctor-held-cases-live-rollback.sql
do $$ begin
  if to_regprocedure('public.clinic_reception_doctor_payout(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.rx_dues(text)') is null
     or to_regprocedure('clinic_finance.desk_held(text)') is null then
    raise exception 'مكونات حساب الطبيب غير موجودة'; end if;
  if to_regprocedure('clinic_finance.doctor_payout_before_held_cases(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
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
    out := out || jsonb_build_object('held_cases', case when k is null then '[]'::jsonb else clinic_finance.desk_held_cases(k) end);
  end if;
  return out;
end $$;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;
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
        concat_ws(' / ', jsonb_array_length(r->'held_cases'), s, r->>'held', r ? 'payable', r ? 'state', r ? 'invoices'),
        s = (r->>'held')::numeric and r ? 'payable' and r ? 'state' and r ? 'invoices');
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
        insert into dry values ('D1 ' || doc.k || ' desk vs dues', 'equal', concat_ws(' / ', 'desk ' || desk, 'dues ' || dues, 'gap ' || (dues - desk),
          'balance ' || clinic_finance.doctor_balance(doc.k), 'held ' || clinic_finance.desk_held(doc.k)), desk = dues);
      end if;
    end;
  end loop;
end $t$;
select * from dry;
rollback;
