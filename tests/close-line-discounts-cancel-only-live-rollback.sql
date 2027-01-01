-- Live dry-run of 20261218130000_close_line_discounts_cancel_only — ONE transaction ending in ROLLBACK (nothing kept).
-- Throwaway fixtures in the live workspace (an appointment, a visit, three waiting lines, three pending discount requests): before =
-- completing a line closes its pending discount (finance-audit R6); after = a completed line keeps it pending, a cancelled line and a
-- service swap while waiting still close it. Output: one table + «999 all checks»; a failure prints its sub-condition first.
begin;
set local statement_timeout = '120s';
create temp table cl_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table cl_ctx(k text primary key, v text) on commit drop;
do $pre$
declare ws uuid; pt uuid; pr uuid; sv uuid; sv2 uuid; u1 uuid; ap uuid; vi uuid; o uuid; r uuid; i int;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into pt from clinic_reception.patients where workspace_id = ws order by created_at limit 1;
  select s.id, p.id into sv, pr from clinic_reception.services s join clinic_reception.providers p on p.workspace_id = s.workspace_id and p.department = s.department and p.active
   where s.workspace_id = ws and s.active order by s.code limit 1;
  select id into sv2 from clinic_reception.services where workspace_id = ws and active and id <> sv order by code limit 1;
  select id into u1 from public.admins where active order by created_at limit 1;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
   values (ws, pt, pr, sv, now(), now() + interval '10 min', 'arrived', u1) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (ws, ap, pt, 'open', u1) returning id into vi;
  for i in 1..4 loop
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by)
     values (ws, vi, sv, pr, 50, '{"name":"dry-run"}', u1) returning id into o;
    insert into clinic_reception.discount_requests(workspace_id, order_id, percent, reason, created_by, status) values (ws, o, 10, 'dry-run', u1, 'pending') returning id into r;
    insert into cl_ctx values ('o' || i, o), ('r' || i, r);
  end loop;
  insert into cl_ctx values ('sv2', sv2), ('def_md5', md5(pg_get_functiondef('clinic_reception.close_line_discounts()'::regprocedure)));
  update clinic_reception.orders set status = 'completed' where id = (select v::uuid from cl_ctx where k = 'o1');
  insert into cl_res(chk, ok, detail) values ('00 fixture + before: completing a line closes its pending discount (R6)',
    sv2 is not null and (select status from clinic_reception.discount_requests where id = (select v::uuid from cl_ctx where k = 'r1')) = 'rejected',
    (select status from clinic_reception.discount_requests where id = (select v::uuid from cl_ctx where k = 'r1')));
end $pre$;

-- >>> body >>>
do $$ begin
  if to_regprocedure('clinic_reception.close_line_discounts()') is null then raise exception 'طبّق 20261218100000 أولًا'; end if;
  if to_regclass('clinic_reception.close_line_discounts_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.close_line_discounts_saved_defs(name text primary key, def text not null);
alter table clinic_reception.close_line_discounts_saved_defs enable row level security;
revoke all on clinic_reception.close_line_discounts_saved_defs from public, anon, authenticated;
insert into clinic_reception.close_line_discounts_saved_defs values ('close_line_discounts', pg_get_functiondef('clinic_reception.close_line_discounts()'::regprocedure));

create or replace function clinic_reception.close_line_discounts() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  -- only a CANCELLED line, or a waiting line whose service was swapped; a completed line keeps its pending discount for review
  if old.status = 'ordered' and (new.status = 'cancelled' or (new.status = 'ordered' and new.service_id is distinct from old.service_id)) then
    update clinic_reception.discount_requests
       set status = 'rejected',
           review_note = case when new.status = 'ordered' then 'اتقفل — الخدمة اتغيّرت' else 'اتقفل — الخدمة اتلغت' end
     where order_id = new.id and status = 'pending';
  end if;
  return new;
end $$;
revoke all on function clinic_reception.close_line_discounts() from public, anon, authenticated;

-- <<< body <<<

do $chk$
declare st text;
begin
  insert into cl_res(chk, ok, detail) values ('01 trigger body replaced, previous body saved',
    (select md5(def) from clinic_reception.close_line_discounts_saved_defs where name = 'close_line_discounts') = (select v from cl_ctx where k = 'def_md5')
    and position('cancelled' in pg_get_functiondef('clinic_reception.close_line_discounts()'::regprocedure)) > 0, '');
  update clinic_reception.orders set status = 'completed' where id = (select v::uuid from cl_ctx where k = 'o2');
  select status into st from clinic_reception.discount_requests where id = (select v::uuid from cl_ctx where k = 'r2');
  insert into cl_res(chk, ok, detail) values ('02 a completed line keeps its pending discount', st = 'pending', st);
  update clinic_reception.orders set status = 'cancelled' where id = (select v::uuid from cl_ctx where k = 'o3');
  select status into st from clinic_reception.discount_requests where id = (select v::uuid from cl_ctx where k = 'r3');
  insert into cl_res(chk, ok, detail) values ('03 a cancelled line still closes it', st = 'rejected', st);
  update clinic_reception.orders set service_id = (select v::uuid from cl_ctx where k = 'sv2') where id = (select v::uuid from cl_ctx where k = 'o4');
  select status into st from clinic_reception.discount_requests where id = (select v::uuid from cl_ctx where k = 'r4');
  insert into cl_res(chk, ok, detail) values ('04 a service swap while waiting still closes it', st = 'rejected', st);
end $chk$;

insert into cl_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where ok) || '/' || count(*) from cl_res;
select n, ok, chk, detail from cl_res order by n;
rollback;
