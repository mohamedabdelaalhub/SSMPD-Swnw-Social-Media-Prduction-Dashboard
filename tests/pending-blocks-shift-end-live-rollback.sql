-- LIVE dry-run of 20261218270000_pending_blocks_shift_end.sql — everything inside one transaction that ends in ROLLBACK; nothing stays.
-- Run as the database owner (ops-bridge). Result: one row per step, all ok = true.
do $$ begin
  if to_regprocedure('clinic_finance.has_pending_shift_before_vouchers(uuid)') is not null then raise exception 'already applied — nothing to dry-run'; end if;
end $$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.has_pending_shift_before_vouchers(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.month_end_settlements') is null or to_regclass('clinic_finance.cash_vouchers') is null then
    raise exception 'طبّق حسابات آخر الشهر (20261126110000) وسندات الصرف (20261020205554) الأول'; end if;
end $$;

alter function clinic_finance.has_pending_shift(uuid) rename to has_pending_shift_before_vouchers;

create function clinic_finance.has_pending_shift(p_shift uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.has_pending_shift_before_vouchers(p_shift)
      or exists (select 1 from clinic_finance.month_end_settlements where shift_id = p_shift and status = 'pending' and method = 'cash')
      or exists (select 1 from clinic_finance.cash_vouchers where shift_id = p_shift and status = 'pending') $$;

revoke all on function clinic_finance.has_pending_shift(uuid), clinic_finance.has_pending_shift_before_vouchers(uuid) from public, anon, authenticated;
-- <<< body <<<
do $$
declare s uuid; adm uuid; party text; ok_fix boolean := false; v_old boolean; v_new boolean; v_bank boolean; orphan_v int; orphan_s int;
begin
  insert into _r(step, ok, detail) values ('01 body applied (wrapper + saved body)',
    to_regprocedure('clinic_finance.has_pending_shift_before_vouchers(uuid)') is not null
    and (select prosrc like '%supplier_actions%' and prosrc like '%business_requests%' from pg_proc where oid = 'clinic_finance.has_pending_shift_before_vouchers(uuid)'::regprocedure)
    and not has_function_privilege('authenticated', 'clinic_finance.has_pending_shift(uuid)', 'execute'), 'old body kept, no client grant');
  -- fixture: a shift with nothing pending, a throwaway pending cash voucher and a cash settlement on it
  select sh.id into s from clinic_finance.shifts sh where not clinic_finance.has_pending_shift_before_vouchers(sh.id)
    order by (sh.status = 'open' and sh.ended_at is null), sh.opened_at desc limit 1;   -- a finished shift: no live trigger acts on it
  select id into adm from public.admins where active order by created_at limit 1;
  select key into party from clinic_finance.month_end_parties order by key limit 1;
  if s is not null and adm is not null then
    insert into clinic_finance.cash_vouchers(kind, account, shift_id, gross, reference, description, recipient, created_by)
      values ('pay', (select code from clinic_finance.accounts order by code limit 1), s, 1, 'DRYRUN-10A-' || gen_random_uuid(), 'dry-run', 'dry-run', adm);
    v_old := clinic_finance.has_pending_shift_before_vouchers(s); v_new := clinic_finance.has_pending_shift(s);
    insert into _r(step, ok, detail) values ('02 pending cash voucher blocks the shift end', v_new and not v_old, 'old=' || v_old || ' new=' || v_new);
    delete from clinic_finance.cash_vouchers where reference like 'DRYRUN-10A-%';
    if party is not null then
      insert into clinic_finance.month_end_settlements(party, month, amount, method, shift_id, reference, created_by, token)
        values (party, date_trunc('month', now())::date, 1, 'bank', s, 'DRYRUN-10A', adm, gen_random_uuid());
      v_bank := clinic_finance.has_pending_shift(s);
      update clinic_finance.month_end_settlements set method = 'cash' where reference = 'DRYRUN-10A' and created_by = adm;
      v_new := clinic_finance.has_pending_shift(s);
      insert into _r(step, ok, detail) values ('03 pending CASH settlement blocks, bank does not', v_new and not v_bank, 'bank=' || v_bank || ' cash=' || v_new);
      delete from clinic_finance.month_end_settlements where reference = 'DRYRUN-10A' and created_by = adm;
    else insert into _r(step, ok, detail) values ('03 pending CASH settlement blocks, bank does not', true, 'skipped: no month_end_parties'); end if;
    insert into _r(step, ok, detail) values ('04 nothing pending → unchanged', not clinic_finance.has_pending_shift(s), 'shift ' || s);
  else
    insert into _r(step, ok, detail) values ('02 fixture', false, 'no shift without pending requests or no active admin');
  end if;
  select count(*) into orphan_v from clinic_finance.cash_vouchers v join clinic_finance.shifts sh on sh.id = v.shift_id where v.status = 'pending' and (sh.status <> 'open' or sh.ended_at is not null);
  select count(*) into orphan_s from clinic_finance.month_end_settlements st join clinic_finance.shifts sh on sh.id = st.shift_id where st.status = 'pending' and st.method = 'cash' and (sh.status <> 'open' or sh.ended_at is not null);
  insert into _r(step, ok, detail) values ('05 already orphaned (info only, untouched)', true, 'vouchers=' || orphan_v || ' cash settlements=' || orphan_s);
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function clinic_finance.has_pending_shift(uuid);
alter function clinic_finance.has_pending_shift_before_vouchers(uuid) rename to has_pending_shift;
revoke all on function clinic_finance.has_pending_shift(uuid) from public, anon, authenticated;
-- <<< rollback <<<
do $$ begin
  insert into _r(step, ok, detail) values ('06 rollback restores the original',
    to_regprocedure('clinic_finance.has_pending_shift_before_vouchers(uuid)') is null
    and (select prosrc not like '%cash_vouchers%' and prosrc like '%supplier_actions%' from pg_proc where oid = 'clinic_finance.has_pending_shift(uuid)'::regprocedure), 'exact');
end $$;
select step, ok, detail from _r order by n;
rollback;
