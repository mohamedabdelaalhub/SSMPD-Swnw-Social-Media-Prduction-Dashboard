-- Live dry-run of 20261219300000_doctor_dues_opener_shift — ONE transaction ending in ROLLBACK (nothing kept).
-- Computes clinic_finance.workday_case for EVERY reception invoice (and every finance invoice on a payout line) before and after the
-- verbatim migration body, then checks on real data:
--   RX-424 → the visit opener's shift (expected prefix d5d5edb6), work_day 2026-12-13 unchanged; RX-425 unchanged (12b8e986);
--   no case changes work_day / after_midnight; nothing but the shift label (+ arrived_day) changes; no payout line (desk_payout_rx,
--   doctor_payout_invoices) changes work_day; payout fee totals by work day identical; prints how many cases change their shift label;
--   then the verbatim rollback restores the old answers exactly.
-- Read-only on real tables (only temp tables are written). Output: one table + «999 all checks». No names; ids cut to 8 characters.
begin;
set local statement_timeout = '120s';
create temp table op_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table op_before(id uuid primary key, kind text, j jsonb) on commit drop;
create temp table op_after(id uuid primary key, j jsonb) on commit drop;
create temp table op_back(id uuid primary key, j jsonb) on commit drop;
create temp table op_exp(k text primary key, v text) on commit drop;
insert into op_exp values ('424_shift', 'd5d5edb6'), ('425_shift', '12b8e986'), ('424_day', '2026-12-13');

insert into op_before(id, kind, j) select i.id, 'rx', clinic_finance.workday_case(i.id) from clinic_reception.invoices i;
insert into op_before(id, kind, j) select distinct x.invoice_id, 'fin', clinic_finance.workday_case(x.invoice_id)
  from clinic_finance.doctor_payout_invoices x on conflict (id) do nothing;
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
end $$;

alter function clinic_finance.workday_case(uuid) rename to workday_case_before_opener;
revoke all on function clinic_finance.workday_case_before_opener(uuid) from public, anon, authenticated;

create function clinic_finance.workday_case(p_invoice uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare base jsonb; ws uuid; v_at timestamptz; who uuid; opener uuid; arrived timestamptz; cand uuid; info jsonb;
begin
  base := clinic_finance.workday_case_before_opener(p_invoice);
  select i.workspace_id, i.created_at, o.executed_by, v.opened_by, v.opened_at into ws, v_at, who, opener, arrived
    from clinic_reception.invoices i
    left join clinic_reception.orders o on o.id = i.order_id
    left join clinic_reception.visits v on v.id = i.visit_id
   where i.id = p_invoice;
  if not found then return base; end if;   -- a finance invoice: unchanged
  if arrived is not null then base := base || jsonb_build_object('arrived_day', clinic_reception.business_day(arrived)); end if;
  if opener is null or ws is null or v_at is null or opener is not distinct from who then return base; end if;
  -- the executor had a shift open then: unchanged
  if who is not null and exists (select 1 from clinic_reception.shifts s
       where s.workspace_id = ws and s.cashier_id = who and s.opened_at <= v_at and coalesce(s.closed_at, s.opened_at + interval '20 hours') >= v_at) then
    return base;
  end if;
  select s.id into cand from clinic_reception.shifts s
   where s.workspace_id = ws and s.cashier_id = opener and s.opened_at <= v_at and coalesce(s.closed_at, s.opened_at + interval '20 hours') >= v_at
   order by s.is_main desc, s.opened_at desc, s.id limit 1;
  if cand is null or cand::text is not distinct from base->>'shift_id' then return base; end if;
  info := clinic_finance.workday_info(v_at, cand, null);
  if info->>'work_day' is distinct from base->>'work_day' then return base; end if;   -- never move a case to another work day
  return base || info;
end $$;
revoke all on function clinic_finance.workday_case(uuid) from public, anon, authenticated;
notify pgrst, 'reload schema';
-- <<< body <<<

insert into op_after(id, j) select id, clinic_finance.workday_case(id) from op_before;

do $chk$
declare r424 uuid; r425 uuid; n int; b jsonb; a jsonb;
begin
  select count(*) into n from clinic_reception.invoices where invoice_no::text in ('424', '425');
  select id into r424 from clinic_reception.invoices where invoice_no::text = '424' limit 1;
  select id into r425 from clinic_reception.invoices where invoice_no::text = '425' limit 1;
  insert into op_res(chk, ok, detail) values ('01 RX-424 / RX-425 found once each', n = 2 and r424 is not null and r425 is not null, n || ' rows');
  select j into b from op_before where id = r424; select j into a from op_after where id = r424;
  insert into op_res(chk, ok, detail) values ('02 RX-424 → opener shift, same work day',
    coalesce(left(a->>'shift_id', 8) = (select v from op_exp where k = '424_shift') and a->>'work_day' = (select v from op_exp where k = '424_day')
      and a->>'work_day' = b->>'work_day' and a->'after_midnight' = b->'after_midnight', false),
    'before ' || coalesce(left(b->>'shift_id', 8), '-') || ' ' || coalesce(b->>'work_day', '-') || ' → after ' || coalesce(left(a->>'shift_id', 8), '-')
      || ' ' || coalesce(a->>'work_day', '-') || ' · arrived ' || coalesce(a->>'arrived_day', '-'));
  select j into b from op_before where id = r425; select j into a from op_after where id = r425;
  insert into op_res(chk, ok, detail) values ('03 RX-425 unchanged (+ arrived_day)',
    coalesce(left(a->>'shift_id', 8) = (select v from op_exp where k = '425_shift') and (a - 'arrived_day') = b, false),
    coalesce(left(a->>'shift_id', 8), '-') || ' ' || coalesce(a->>'work_day', '-') || ' · arrived ' || coalesce(a->>'arrived_day', '-'));
end $chk$;

insert into op_res(chk, ok, detail) select '04 no case changes work_day / after_midnight', count(*) = 0, count(*) || ' changed'
  from op_before b join op_after a using (id)
 where (a.j->>'work_day') is distinct from (b.j->>'work_day') or (a.j->'after_midnight') is distinct from (b.j->'after_midnight');
insert into op_res(chk, ok, detail) select '05 finance invoices unchanged', count(*) = 0, count(*) || ' changed'
  from op_before b join op_after a using (id) where b.kind = 'fin' and a.j is distinct from b.j;
insert into op_res(chk, ok, detail) select '06 nothing but the shift label (+ arrived_day) changes', count(*) = 0, count(*) || ' cases with other keys changed'
  from op_before b join op_after a using (id)
 where (a.j - 'arrived_day' - 'shift_id' - 'shift_name' - 'shift_owner') is distinct from (b.j - 'shift_id' - 'shift_name' - 'shift_owner');
insert into op_res(chk, ok, detail) select '07 cases whose shift label changes (info)', true,
  count(*) || ' cases, ' || count(*) filter (where exists (select 1 from clinic_finance.desk_payout_rx x where x.rx_invoice_id = a.id)) || ' of them already on a payout'
  from op_before b join op_after a using (id) where (a.j->>'shift_id') is distinct from (b.j->>'shift_id');
insert into op_res(chk, ok, detail) select '08 payout lines: work_day unchanged', count(*) = 0, count(*) || ' lines changed'
  from (select x.rx_invoice_id as id from clinic_finance.desk_payout_rx x union all select x.invoice_id from clinic_finance.doctor_payout_invoices x) l
  join op_before b on b.id = l.id join op_after a on a.id = l.id
 where (a.j->>'work_day') is distinct from (b.j->>'work_day');
with l as (select x.rx_invoice_id as id, x.fee from clinic_finance.desk_payout_rx x union all select x.invoice_id, x.fee from clinic_finance.doctor_payout_invoices x),
     tb as (select b.j->>'work_day' as d, sum(l.fee) as s from l join op_before b on b.id = l.id group by 1),
     ta as (select a.j->>'work_day' as d, sum(l.fee) as s from l join op_after a on a.id = l.id group by 1)
insert into op_res(chk, ok, detail)
select '09 payout fee totals by work day identical',
       not exists (select 1 from tb full join ta using (d) where tb.s is distinct from ta.s),
       (select count(*) from tb) || ' work days · total ' || coalesce((select sum(s) from tb), 0) || ' = ' || coalesce((select sum(s) from ta), 0);

-- the verbatim rollback restores the previous answers exactly
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.workday_case_before_opener(uuid)') is null then raise exception 'الملف 20261219300000 مش متطبّق'; end if;
end $$;
drop function clinic_finance.workday_case(uuid);
alter function clinic_finance.workday_case_before_opener(uuid) rename to workday_case;
revoke all on function clinic_finance.workday_case(uuid) from public, anon, authenticated;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into op_back(id, j) select id, clinic_finance.workday_case(id) from op_before;
insert into op_res(chk, ok, detail) select '10 rollback restores every answer', count(*) = 0, count(*) || ' differ'
  from op_before b join op_back k using (id) where k.j is distinct from b.j;
insert into op_res(chk, ok, detail) select '11 rollback leaves no saved body', to_regprocedure('clinic_finance.workday_case_before_opener(uuid)') is null, '';

insert into op_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from op_res;
select chk, ok, detail from op_res order by n;
rollback;
