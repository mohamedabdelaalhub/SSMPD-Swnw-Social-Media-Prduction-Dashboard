-- Live dry-run of 20261207760000_payout_cap_reception_held.sql. ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept
-- (the payout rows a creator inserts here are rolled back with everything else). Output: ONE table (step, expected, actual, ok).
--   C1 every doctor: payable now after ≤ before (tighten only), and how many went down
--   C2 Dr. Dina (EMP-000046): payable now before → after (expected 2,040 → 1,540)
--   C3 a REAL creator account (the first active account clinic_finance.allowed('create') accepts) asks the accounting payout
--      (public.clinic_finance_doctor_command 'payout', method bank, 0% tax) for 2,000 → refused «يتجاوز المستحق»
--   C4 the same account asks for the new payable now (1,540) → accepted (a payout id), or the server's other reason (ok = null)
begin;
set local lock_timeout = '5s';
create temp table cap_before as
  select distinct p.doctor_key k, clinic_finance.doctor_payable_now(p.doctor_key) v from clinic_reception.providers p where p.doctor_key is not null;
-- >>> BEGIN migration body <<<
-- Payout cap counts the reception's held fees too (owner 2026-12-07 via main chat 7, «اعملها PR لوحده كحماية تقفل الثغرة بس»).
-- Dr. Dina on live: balance 2,040, the reception case RX-256 still waits for the patient (fee 500 held), so «حساب الطبيب» pays 1,540 —
-- but the accounting payout (public.clinic_finance_doctor_command 'payout', also behind clinic_finance_doctor_payout_invoices / _partial)
-- capped at balance − clinic_finance.doctor_held_fees, and doctor_held_fees counted accounting invoices only → 2,040 was accepted.
-- TIGHTEN ONLY: clinic_finance.doctor_held_fees(doctor) = what it was + the doctor's reception fees on invoices not fully paid yet
-- (clinic_finance.desk_rx_fees … where not paid — the same lines «محجوز» shows on the desk). Every cap that reads it gets lower or stays:
--   * the create check in public.clinic_finance_doctor_command('payout') (balance − held − pending),
--   * clinic_finance.doctor_payable_now (the approval re-check and the reception desk request / approval checks),
--   * the doctors list «held» figure.
-- Nothing else changes; no amount can go up. Rename-wrap: the previous body is kept as clinic_finance.doctor_held_fees_before_rx.
-- Rollback: supabase/rollbacks/20261207760000_payout_cap_reception_held.rollback.sql
-- Live dry-run (rolled back): tests/payout-cap-reception-held-live-rollback.sql
do $$ begin
  if to_regprocedure('clinic_finance.doctor_held_fees(text)') is null or to_regprocedure('clinic_finance.desk_rx_fees(text)') is null then
    raise exception 'مكونات صرف الأطباء غير موجودة'; end if;
  if to_regprocedure('clinic_finance.doctor_held_fees_before_rx(text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter function clinic_finance.doctor_held_fees(text) rename to doctor_held_fees_before_rx;
revoke all on function clinic_finance.doctor_held_fees_before_rx(text) from public, anon, authenticated;

create function clinic_finance.doctor_held_fees(p_key text) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.doctor_held_fees_before_rx(p_key)
       + coalesce((select sum(r.fee) from clinic_finance.desk_rx_fees(p_key) r where not r.paid), 0)
$$;
revoke all on function clinic_finance.doctor_held_fees(text) from public, anon, authenticated;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare n int; down int; up int; b numeric; a numeric; uid uuid; aid uuid; pid uuid; err text; cand record; dina constant text := 'EMP-000046';
begin
  select count(*), count(*) filter (where clinic_finance.doctor_payable_now(c.k) < c.v), count(*) filter (where clinic_finance.doctor_payable_now(c.k) > c.v)
    into n, down, up from cap_before c;
  insert into dry values ('C1 every doctor: tighten only', 'none higher', n || ' doctors / ' || down || ' lower / ' || up || ' higher', up = 0);
  select c.v into b from cap_before c where c.k = dina; a := clinic_finance.doctor_payable_now(dina);
  insert into dry values ('C2 Dr. Dina payable now', 'before 2040 → after 1540', coalesce(b::text, 'none') || ' → ' || coalesce(a::text, 'none'), b is not null and a < b);
  -- a real creator
  for cand in select x.id, x.user_id from public.admins x where x.active and x.user_id is not null order by x.created_at, x.id loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', cand.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', cand.user_id::text, true);
    set local role authenticated;
    begin if clinic_finance.allowed('create') then uid := cand.user_id; aid := cand.id; end if; exception when others then null; end;
    reset role;
    exit when uid is not null;
  end loop;
  if uid is null or a is null then insert into dry values ('C3 / C4 payout as a creator', 'a creator account', 'none — skipped', null); return; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
  set local role authenticated;
  begin
    pid := public.clinic_finance_doctor_command('payout', jsonb_build_object('doctor_key', dina, 'gross', 2000, 'tax_pct', 0, 'withholding_pct', 0, 'withheld', 0, 'net', 2000,
           'method', 'bank', 'reference', 'DRY-RUN-CAP-2000'), gen_random_uuid()); err := 'accepted';
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('C3 2,000 for Dr. Dina', 'refused «يتجاوز المستحق»', err, err like '%يتجاوز المستحق%');
  set local role authenticated;
  begin
    pid := public.clinic_finance_doctor_command('payout', jsonb_build_object('doctor_key', dina, 'gross', a, 'tax_pct', 0, 'withholding_pct', 0, 'withheld', 0, 'net', a,
           'method', 'bank', 'reference', 'DRY-RUN-CAP-OK'), gen_random_uuid()); err := 'accepted';
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('C4 the new payable now (' || a || ') for Dr. Dina', 'accepted (rolled back)', err, case when err = 'accepted' then true when err like '%يتجاوز%' then false end);
end $t$;
select * from dry;
rollback;
