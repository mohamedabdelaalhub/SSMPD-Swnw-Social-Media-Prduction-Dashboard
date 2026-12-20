-- Live rollback test for 20261218250000_desk_payout_fit.sql (D1: a lowered doctor payout keeps the rest payable). Run the WHOLE file as
-- postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK. Fixture (rolled back): ONE throwaway pending payout copied from an
-- existing payout of a doctor whose branch balance covers 0.03 (new id / reference, triggers off only for that insert and its links),
-- linked to one accounting invoice (fee 0.05) and two reception invoices (0.02 each, different dates). No posting runs: the approval
-- is a bare status update, which the branch guard and this guard both see.
--   01 body applied · 02 the throwaway payout (none possible → 03-04 skipped, ok) · 03 approve at 0.03 → the accounting invoice is unlinked,
--   the older reception case keeps 0.02, the newer one is cut to 0.01, links = 0.03, audit row · 04 a payout whose links add up to its
--   gross is untouched · 05 info: approved payouts on live whose links exceed their gross (stranded before this fix) · 06 rollback body.
do $g$ begin
  if to_regprocedure('clinic_finance.desk_payout_fit()') is not null then raise exception '20261218250000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;

-- ===== migration body (verbatim between the markers; tests/desk-payout-fit-sql.cjs checks it) =====
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.desk_payout_fit()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.doctor_payouts') is null or to_regclass('clinic_finance.doctor_payout_invoices') is null
     or to_regclass('clinic_finance.desk_payout_rx') is null or to_regclass('clinic_finance.audit') is null then
    raise exception 'طبّق صرف الدكتور بالفواتير (20261109100000) وحالات الاستقبال (20261119010000) الأول'; end if;
end $$;

create function clinic_finance.desk_payout_fit() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_total numeric; v_left numeric; l record; cut jsonb := '[]'::jsonb; dropped jsonb := '[]'::jsonb;
begin
  v_total := coalesce((select sum(k.fee) from clinic_finance.doctor_payout_invoices k where k.payout_id = new.id), 0)
           + coalesce((select sum(k.fee) from clinic_finance.desk_payout_rx k where k.payout_id = new.id), 0);
  if v_total = 0 or v_total <= new.gross then return new; end if;
  v_left := new.gross;
  for l in
    select x.kind, x.id, x.fee from (
      select 'fin'::text kind, k.invoice_id id, k.fee, coalesce(fi.created_at, k.created_at) at
        from clinic_finance.doctor_payout_invoices k left join clinic_finance.invoices fi on fi.id = k.invoice_id where k.payout_id = new.id
      union all
      select 'rx', k.rx_invoice_id, k.fee, coalesce(ri.created_at, k.created_at)
        from clinic_finance.desk_payout_rx k left join clinic_reception.invoices ri on ri.id = k.rx_invoice_id where k.payout_id = new.id) x
     order by (x.kind = 'rx'), x.at, x.id
  loop
    if v_left > 0 and l.fee <= v_left then
      v_left := v_left - l.fee;
    elsif v_left > 0 and l.kind = 'rx' then
      update clinic_finance.desk_payout_rx set fee = v_left where payout_id = new.id and rx_invoice_id = l.id;
      cut := cut || jsonb_build_object('id', l.id, 'from', l.fee, 'to', v_left); v_left := 0;
    else   -- nothing left, or an accounting invoice bigger than what is left: it leaves this payout and stays payable
      if l.kind = 'rx' then delete from clinic_finance.desk_payout_rx where payout_id = new.id and rx_invoice_id = l.id;
      else delete from clinic_finance.doctor_payout_invoices where payout_id = new.id and invoice_id = l.id; end if;
      dropped := dropped || jsonb_build_object('id', l.id, 'kind', l.kind, 'fee', l.fee);
    end if;
  end loop;
  if v_left > 0 then
    raise exception 'المبلغ المعدّل مينفعش يتقسم على الحالات — فواتير الحسابات بتتصرف كاملة بس. عدّل المبلغ أو ارفض الطلب'
      using hint = 'desk_payout_split'; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  values (public.my_admin_id(), 'desk_payout_fit', new.id, jsonb_build_object('gross', new.gross, 'linked', v_total, 'cut', cut, 'unlinked', dropped));
  return new;
end $$;
revoke all on function clinic_finance.desk_payout_fit() from public, anon, authenticated;

create trigger ab_desk_payout_fit before update of status on clinic_finance.doctor_payouts
  for each row when (new.status = 'approved' and old.status is distinct from 'approved') execute function clinic_finance.desk_payout_fit();
-- <<< body <<<

-- ===== the checks (owner session; everything below is rolled back) =====
do $t$
declare src clinic_finance.doctor_payouts%rowtype; pid uuid := gen_random_uuid(); pid2 uuid := gen_random_uuid(); fin uuid; rx1 uuid; rx2 uuid;
  err text; hint text; linked numeric; n int; ok3 boolean := false; adm uuid; gate boolean; real_p jsonb;
begin
  insert into _r(step, ok, detail) select '01 body applied', exists (select 1 from pg_trigger where tgname = 'ab_desk_payout_fit'), null;
  -- self-contained (Main 10, 2026-12-18): a throwaway payout row for a throwaway doctor key — no live doctor balance needed.
  -- The branch balance gate (aa_payout_branch: gross ≤ doctor_balance) is switched off for THIS transaction only, so the approval reaches
  -- ab_desk_payout_fit; everything (rows, trigger state) is rolled back at the end.
  select id into adm from public.admins where active order by created_at limit 1;
  -- built ON a real payout row when one exists (every live NOT NULL column filled), never with a NULL branch_id: live
  -- doctor_payouts.branch_id is NOT NULL with no default (jsonb_populate_record sets every missing column to NULL)
  select to_jsonb(d) into real_p from clinic_finance.doctor_payouts d order by d.created_at desc limit 1;
  src := jsonb_populate_record(null::clinic_finance.doctor_payouts, coalesce(real_p, '{}'::jsonb) || jsonb_build_object('id', pid,
    'branch_id', coalesce(real_p->>'branch_id', public.default_branch_id()::text), 'shift_id', null, 'reviewed_by', null, 'reviewed_at', null, 'review_note', null, 'doctor_key', 'DRYRUN-DOC-' || left(pid::text, 8),
    'gross', 0.09, 'withheld', 0, 'method', 'bank', 'reference', 'DRYRUN-' || left(pid::text, 8), 'period_from', current_date, 'period_to', current_date,
    'payload', '{}'::jsonb, 'created_by', adm, 'token', gen_random_uuid(), 'created_at', now(), 'status', 'pending'));
  select i.id into fin from clinic_finance.invoices i order by i.created_at desc limit 1;
  select i.id into rx1 from clinic_reception.invoices i order by i.created_at desc, i.id limit 1;
  select i.id into rx2 from clinic_reception.invoices i where i.id <> rx1 and i.created_at < (select created_at from clinic_reception.invoices where id = rx1)
   order by i.created_at desc, i.id limit 1;
  -- the accounting-invoice link is optional (live may hold none): without it links are 0.04, and lowering to 0.03 gives the same case cut
  if adm is null or rx1 is null or rx2 is null or src.branch_id is null then
    insert into _r(step, ok, detail) values ('02 throwaway payout', false, 'missing: ' || concat_ws(', ', case when adm is null then 'active admin' end,
      case when rx1 is null or rx2 is null then 'two reception invoices with different times' end,
      case when src.branch_id is null then 'a branch for the payout' end)); return; end if;
  begin
    execute 'set local session_replication_role = replica';
    insert into clinic_finance.doctor_payouts select (src).*;
    insert into clinic_finance.doctor_payouts
      select (jsonb_populate_record(null::clinic_finance.doctor_payouts, to_jsonb(src) || jsonb_build_object('id', pid2, 'token', gen_random_uuid(), 'status', 'pending', 'gross', 0.02,
              'reference', 'DRYRUN-' || left(pid2::text, 8), 'reviewed_by', null, 'reviewed_at', null, 'review_note', null, 'created_at', now()))).*;
    if fin is not null then
      insert into clinic_finance.doctor_payout_invoices(payout_id, invoice_id, doctor_key, fee) values (pid, fin, src.doctor_key, 0.05); end if;
    insert into clinic_finance.desk_payout_rx(payout_id, rx_invoice_id, doctor_key, fee) values (pid, rx1, src.doctor_key, 0.02), (pid, rx2, src.doctor_key, 0.02),
      (pid2, rx1, src.doctor_key, 0.02);
    -- the approver lowered it to 0.03
    update clinic_finance.doctor_payouts set gross = 0.03 where id = pid;
    execute 'set local session_replication_role = origin';
    gate := exists (select 1 from pg_trigger where tgname = 'aa_payout_branch' and tgrelid = 'clinic_finance.doctor_payouts'::regclass);
    if gate then execute 'set local lock_timeout = ''3s'''; execute 'alter table clinic_finance.doctor_payouts disable trigger aa_payout_branch'; end if;
  exception when others then
    execute 'set local session_replication_role = origin';
    insert into _r(step, ok, detail) values ('02 throwaway payout', false, left(sqlerrm, 300)); return;
  end;
  insert into _r(step, ok, detail) values ('02 throwaway payout (links ' || case when fin is null then '0.04, no accounting invoice' else '0.09' end || ', lowered to 0.03)', true, 'doctor ' || src.doctor_key);

  begin update clinic_finance.doctor_payouts set status = 'approved' where id = pid; err := null;
  exception when others then get stacked diagnostics err = message_text, hint = pg_exception_hint; end;
  linked := coalesce((select sum(fee) from clinic_finance.doctor_payout_invoices where payout_id = pid), 0)
          + coalesce((select sum(fee) from clinic_finance.desk_payout_rx where payout_id = pid), 0);
  ok3 := err is null and linked = 0.03
     and not exists (select 1 from clinic_finance.doctor_payout_invoices where payout_id = pid)
     and (select fee from clinic_finance.desk_payout_rx where payout_id = pid and rx_invoice_id = rx2) = 0.02
     and (select fee from clinic_finance.desk_payout_rx where payout_id = pid and rx_invoice_id = rx1) = 0.01
     and exists (select 1 from clinic_finance.audit where action = 'desk_payout_fit' and entity_id = pid);
  insert into _r(step, ok, detail) values ('03 approved at 0.03 → accounting invoice unlinked, older case 0.02, newer cut to 0.01, audit', ok3,
    coalesce(err, 'linked ' || linked));
  if not ok3 then if gate then execute 'alter table clinic_finance.doctor_payouts enable trigger aa_payout_branch'; end if; return; end if;

  begin update clinic_finance.doctor_payouts set status = 'approved' where id = pid2; err := null;
  exception when others then get stacked diagnostics err = message_text; end;
  insert into _r(step, ok, detail) values ('04 links = gross → untouched, no audit', err is null
    and (select fee from clinic_finance.desk_payout_rx where payout_id = pid2) = 0.02
    and not exists (select 1 from clinic_finance.audit where action = 'desk_payout_fit' and entity_id = pid2), coalesce(err, 'ok'));

  select count(*) into n from clinic_finance.doctor_payouts q
   where q.status = 'approved' and q.id not in (pid, pid2)
     and coalesce((select sum(fee) from clinic_finance.doctor_payout_invoices k where k.payout_id = q.id), 0)
       + coalesce((select sum(fee) from clinic_finance.desk_payout_rx k where k.payout_id = q.id), 0) > q.gross + 0.009;
  if gate then execute 'alter table clinic_finance.doctor_payouts enable trigger aa_payout_branch'; end if;
  insert into _r(step, ok, detail) values ('05 info: approved payouts whose links exceed their gross (stranded before this fix, manual fix)', true, n::text);
end $t$;

-- ===== rollback body (verbatim between the markers; tests/desk-payout-fit-sql.cjs checks it) =====
-- >>> rollback >>>
set local lock_timeout = '5s';
drop trigger ab_desk_payout_fit on clinic_finance.doctor_payouts;
drop function clinic_finance.desk_payout_fit();
-- <<< rollback <<<
insert into _r(step, ok, detail) select '06 rollback body drops everything',
  to_regprocedure('clinic_finance.desk_payout_fit()') is null and not exists (select 1 from pg_trigger where tgname = 'ab_desk_payout_fit'), null;
select step, ok, detail from _r order by n;
rollback;
