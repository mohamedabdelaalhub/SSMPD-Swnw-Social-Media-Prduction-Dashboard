-- Live dry-run of 20261219300000_doctor_dues_opener_shift — ONE transaction ending in ROLLBACK (nothing kept).
-- Computes clinic_finance.workday_case for EVERY reception invoice (and every finance invoice on a payout line) before and after the
-- verbatim migration body, then checks on real data:
--   RX-424 → work_day 2026-12-10 (arrival day, the ledger rule) and the shift open then (the visit opener's, or the documented fallback);
--   RX-425 unchanged; every case on a pending / approved payout unchanged (only arrived_day / done_day added); finance invoices unchanged;
--   every RX case's work_day now equals clinic_finance.work_day(visit opened_at, invoice created_at) unless it is on a payout;
--   no row of doctor_payouts / desk_payout_rx / doctor_payout_invoices / entries changes (count + content hash);
--   prints the cases whose displayed day changes, split not requested / requested / paid, with summed orders.doctor_fee;
--   then the verbatim rollback restores every old answer exactly.
-- Read-only on real tables (only temp tables are written). Output: one table + «999 all checks». No names; ids cut to 8 characters.
begin;
set local statement_timeout = '180s';
create temp table op_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table op_before(id uuid primary key, kind text, j jsonb, bucket text, fee numeric) on commit drop;
create temp table op_after(id uuid primary key, j jsonb) on commit drop;
create temp table op_back(id uuid primary key, j jsonb) on commit drop;
create temp table op_tab(t text primary key, b text, a text) on commit drop;
create temp table op_exp(k text primary key, v text) on commit drop;
insert into op_exp values ('424_day', '2026-12-10'), ('425_shift', '12b8e986'), ('425_day', '2026-12-13');

insert into op_before(id, kind, j, bucket, fee)
select i.id, 'rx', clinic_finance.workday_case(i.id),
       coalesce((select case when bool_or(q.status = 'approved') then 'paid' when bool_or(q.status = 'pending') then 'requested' end
                   from clinic_finance.desk_payout_rx x join clinic_finance.doctor_payouts q on q.id = x.payout_id where x.rx_invoice_id = i.id), 'not requested'),
       (select o.doctor_fee from clinic_reception.orders o where o.id = i.order_id)
  from clinic_reception.invoices i;
insert into op_before(id, kind, j) select distinct x.invoice_id, 'fin', clinic_finance.workday_case(x.invoice_id)
  from clinic_finance.doctor_payout_invoices x on conflict (id) do nothing;
insert into op_tab(t, b) values
  ('doctor_payouts', (select count(*) || ':' || coalesce(sum(hashtext(t::text)::bigint), 0) from clinic_finance.doctor_payouts t)),
  ('desk_payout_rx', (select count(*) || ':' || coalesce(sum(hashtext(t::text)::bigint), 0) from clinic_finance.desk_payout_rx t)),
  ('doctor_payout_invoices', (select count(*) || ':' || coalesce(sum(hashtext(t::text)::bigint), 0) from clinic_finance.doctor_payout_invoices t)),
  ('entries', (select count(*) || ':' || coalesce(sum(hashtext(t::text)::bigint), 0) from clinic_finance.entries t));
insert into op_res(chk, ok, detail) select '00 cases read before', count(*) > 0,
  count(*) filter (where kind = 'rx') || ' rx, ' || count(*) filter (where kind = 'fin') || ' finance' from op_before;

-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.workday_case_before_opener(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.workday_case(uuid)') is null or to_regprocedure('clinic_finance.workday_rx_shift(uuid,timestamptz,uuid)') is null
     or to_regprocedure('clinic_finance.workday_info(timestamptz,uuid,uuid)') is null then
    raise exception 'طبّق حساب الطبيب بيوم الشغل (20261207740000) الأول';
  end if;
  if to_regprocedure('clinic_finance.work_day(timestamptz,timestamptz)') is null or to_regclass('clinic_finance.desk_payout_rx') is null then
    raise exception 'طبّق يوم الشغل في الحسابات (20261214240000) الأول';
  end if;
end $$;

-- the reception shift of the workspace open at p_at: executor first, then the visit opener, then the main shift, then the latest opened
create function clinic_finance.workday_rx_shift(p_ws uuid, p_at timestamptz, p_cashier uuid, p_opener uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select s.id from clinic_reception.shifts s
   where s.workspace_id = p_ws and s.opened_at <= p_at and coalesce(s.closed_at, s.opened_at + interval '20 hours') >= p_at
   order by (s.cashier_id = p_cashier) desc nulls last, (s.cashier_id = p_opener) desc nulls last, s.is_main desc, s.opened_at desc, s.id
   limit 1
$$;
revoke all on function clinic_finance.workday_rx_shift(uuid, timestamptz, uuid, uuid) from public, anon, authenticated;

alter function clinic_finance.workday_case(uuid) rename to workday_case_before_opener;
revoke all on function clinic_finance.workday_case_before_opener(uuid) from public, anon, authenticated;

create function clinic_finance.workday_case(p_invoice uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare base jsonb; ws uuid; v_at timestamptz; who uuid; opener uuid; arrived timestamptz; ad date; dd date; wd date; at_ timestamptz;
  rs uuid; info jsonb;
begin
  base := clinic_finance.workday_case_before_opener(p_invoice);
  select i.workspace_id, i.created_at, o.executed_by, v.opened_by, v.opened_at into ws, v_at, who, opener, arrived
    from clinic_reception.invoices i
    left join clinic_reception.orders o on o.id = i.order_id
    left join clinic_reception.visits v on v.id = i.visit_id
   where i.id = p_invoice;
  if not found then return base; end if;   -- a finance invoice: unchanged
  if arrived is null or v_at is null then return base; end if;   -- no visit: unchanged
  ad := clinic_reception.business_day(arrived); dd := clinic_reception.business_day(v_at);
  base := base || jsonb_build_object('arrived_day', ad, 'done_day', dd);
  -- already requested or paid: shown exactly as before
  if exists (select 1 from clinic_finance.desk_payout_rx x join clinic_finance.doctor_payouts q on q.id = x.payout_id
              where x.rx_invoice_id = p_invoice and q.status in ('pending', 'approved')) then
    return base;
  end if;
  wd := clinic_finance.work_day(arrived, v_at);
  at_ := case when wd = ad and ad <> dd then arrived else v_at end;
  rs := clinic_finance.workday_rx_shift(ws, at_, who, opener);
  if rs is null then
    select p.shift_id into rs from clinic_reception.allocations l join clinic_reception.payments p on p.id = l.payment_id
     where l.invoice_id = p_invoice and p.shift_id is not null order by p.created_at, p.id limit 1;
  end if;
  info := clinic_finance.workday_info(at_, rs, null);
  return base || info || jsonb_build_object('work_day', wd,
    'after_midnight', ad = dd and (v_at at time zone 'Africa/Cairo')::date <> wd);
end $$;
revoke all on function clinic_finance.workday_case(uuid) from public, anon, authenticated;
notify pgrst, 'reload schema';
-- <<< body <<<

insert into op_after(id, j) select id, clinic_finance.workday_case(id) from op_before;
update op_tab set a = case t
  when 'doctor_payouts' then (select count(*) || ':' || coalesce(sum(hashtext(x::text)::bigint), 0) from clinic_finance.doctor_payouts x)
  when 'desk_payout_rx' then (select count(*) || ':' || coalesce(sum(hashtext(x::text)::bigint), 0) from clinic_finance.desk_payout_rx x)
  when 'doctor_payout_invoices' then (select count(*) || ':' || coalesce(sum(hashtext(x::text)::bigint), 0) from clinic_finance.doctor_payout_invoices x)
  when 'entries' then (select count(*) || ':' || coalesce(sum(hashtext(x::text)::bigint), 0) from clinic_finance.entries x) end;

do $chk$
declare r424 uuid; r425 uuid; n int; b jsonb; a jsonb; own boolean;
begin
  select count(*) into n from clinic_reception.invoices where invoice_no::text in ('424', '425');
  select id into r424 from clinic_reception.invoices where invoice_no::text = '424' limit 1;
  select id into r425 from clinic_reception.invoices where invoice_no::text = '425' limit 1;
  insert into op_res(chk, ok, detail) values ('01 RX-424 / RX-425 found once each', n = 2 and r424 is not null and r425 is not null, n || ' rows');
  select j into b from op_before where id = r424; select j into a from op_after where id = r424;
  select exists (select 1 from clinic_reception.shifts s join clinic_reception.invoices i on i.id = r424 join clinic_reception.visits v on v.id = i.visit_id
                  where s.id::text = a->>'shift_id' and s.cashier_id = v.opened_by) into own;
  insert into op_res(chk, ok, detail) values ('02 RX-424 → arrival day 2026-12-10 + the shift open then',
    coalesce(a->>'work_day' = (select v from op_exp where k = '424_day') and a->>'arrived_day' = '2026-12-10' and a->>'done_day' = '2026-12-13', false)
      or (select bucket from op_before where id = r424) <> 'not requested',
    'bucket ' || coalesce((select bucket from op_before where id = r424), '-') || ' · before ' || coalesce(left(b->>'shift_id', 8), '-') || ' ' || coalesce(b->>'work_day', '-')
      || ' → after ' || coalesce(left(a->>'shift_id', 8), '-') || ' ' || coalesce(a->>'work_day', '-')
      || case when own then ' (the visit opener''s shift)' else ' (fallback: executor / main / latest / first payment)' end
      || ' · arrived ' || coalesce(a->>'arrived_day', '-') || ' done ' || coalesce(a->>'done_day', '-'));
  select j into b from op_before where id = r425; select j into a from op_after where id = r425;
  insert into op_res(chk, ok, detail) values ('03 RX-425 unchanged (+ arrived_day / done_day)',
    coalesce(left(a->>'shift_id', 8) = (select v from op_exp where k = '425_shift') and a->>'work_day' = (select v from op_exp where k = '425_day')
      and (a - 'arrived_day' - 'done_day') = b, false),
    coalesce(left(a->>'shift_id', 8), '-') || ' ' || coalesce(a->>'work_day', '-') || ' · arrived ' || coalesce(a->>'arrived_day', '-') || ' done ' || coalesce(a->>'done_day', '-'));
end $chk$;

insert into op_res(chk, ok, detail) select '04 cases on a requested / paid payout unchanged', count(*) filter (where (a.j - 'arrived_day' - 'done_day') is distinct from b.j) = 0,
  count(*) filter (where (a.j - 'arrived_day' - 'done_day') is distinct from b.j) || ' changed of ' || count(*)
  from op_before b join op_after a using (id) where b.bucket in ('requested', 'paid');
insert into op_res(chk, ok, detail) select '05 finance invoices unchanged', count(*) = 0, count(*) || ' changed'
  from op_before b join op_after a using (id) where b.kind = 'fin' and a.j is distinct from b.j;
insert into op_res(chk, ok, detail) select '06 RX not on a payout: work_day = the ledger day', count(*) = 0, count(*) || ' differ'
  from op_before b join op_after a using (id) join clinic_reception.invoices i on i.id = b.id join clinic_reception.visits v on v.id = i.visit_id
 where b.kind = 'rx' and b.bucket = 'not requested' and (a.j->>'work_day')::date is distinct from clinic_finance.work_day(v.opened_at, i.created_at);
insert into op_res(chk, ok, detail) select '07 no table row changed: ' || t, a = b, b || ' → ' || a from op_tab;
insert into op_res(chk, ok, detail)
select '08 displayed day changes: ' || bk, case when bk = 'not requested' then true else count(b.id) = 0 end,
       count(b.id) || ' cases · doctor_fee ' || coalesce(sum(b.fee), 0)
  from (values ('not requested'), ('requested'), ('paid')) k(bk)
  left join op_before b on b.bucket = k.bk and b.kind = 'rx'
       and (select a.j->>'work_day' from op_after a where a.id = b.id) is distinct from (b.j->>'work_day')
 group by bk;
insert into op_res(chk, ok, detail) select '09 shift label changes (info)', true, count(*) || ' cases'
  from op_before b join op_after a using (id) where (a.j->>'shift_id') is distinct from (b.j->>'shift_id');
insert into op_res(chk, ok, detail) select '10 «وصل يوم / اتنفذت يوم» line shown on (info)', true, count(*) || ' cases'
  from op_after a where a.j->>'arrived_day' is distinct from a.j->>'done_day' and a.j ? 'arrived_day';

-- the verbatim rollback restores the previous answers exactly
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.workday_case_before_opener(uuid)') is null then raise exception 'الملف 20261219300000 مش متطبّق'; end if;
end $$;
drop function clinic_finance.workday_case(uuid);
alter function clinic_finance.workday_case_before_opener(uuid) rename to workday_case;
revoke all on function clinic_finance.workday_case(uuid) from public, anon, authenticated;
drop function clinic_finance.workday_rx_shift(uuid, timestamptz, uuid, uuid);
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into op_back(id, j) select id, clinic_finance.workday_case(id) from op_before;
insert into op_res(chk, ok, detail) select '11 rollback restores every answer', count(*) = 0, count(*) || ' differ'
  from op_before b join op_back k using (id) where k.j is distinct from b.j;
insert into op_res(chk, ok, detail) select '12 rollback leaves nothing behind',
  to_regprocedure('clinic_finance.workday_case_before_opener(uuid)') is null and to_regprocedure('clinic_finance.workday_rx_shift(uuid,timestamptz,uuid,uuid)') is null, '';

insert into op_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from op_res;
select chk, ok, detail from op_res order by n;
rollback;
