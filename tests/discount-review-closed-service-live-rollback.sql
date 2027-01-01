-- Live dry-run of 20261218100000_discount_review_closed_service — ONE transaction ending in ROLLBACK (nothing kept).
-- Throwaway fixtures in the live workspace (an appointment, a visit, two orders, two discount requests by one admin), reviewed by ANOTHER
-- admin straight through clinic_reception.service_operation (10%, so no finance_review gate): before = «رفض» on a cancelled line refused;
-- after = «رفض» closes it (order untouched), «اعتماد» explains, an open line still approves, a cancelled line closes its pending discount. Output: one table + «999 all checks»;
-- a failure prints its sub-condition first (≤ 150 chars).
begin;
set local statement_timeout = '120s';
create temp table dr_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table dr_ctx(k text primary key, v text) on commit drop;
create function pg_temp.dr_try(ws uuid, a text, p jsonb, me uuid) returns text language plpgsql as $f$
begin perform clinic_reception.service_operation(ws, a, p, me); return 'ok';
exception when others then return 'ERR ' || left(sqlerrm, 140); end $f$;
do $pre$
declare ws uuid; pt uuid; pr uuid; sv uuid; u1 uuid; u2 uuid; ap uuid; vi uuid; o1 uuid; o2 uuid; r1 uuid; r2 uuid; t text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into pt from clinic_reception.patients where workspace_id = ws order by created_at limit 1;
  select s.id, p.id into sv, pr from clinic_reception.services s join clinic_reception.providers p on p.workspace_id = s.workspace_id and p.department = s.department and p.active
   where s.workspace_id = ws and s.active order by s.code limit 1;
  select id into u1 from public.admins where active order by created_at limit 1;
  select id into u2 from public.admins where active and id <> u1 order by created_at limit 1;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
   values (ws, pt, pr, sv, now(), now() + interval '10 min', 'arrived', u1) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (ws, ap, pt, 'open', u1) returning id into vi;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by)
   values (ws, vi, sv, pr, 50, '{"name":"dry-run"}', u1) returning id into o1;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by)
   values (ws, vi, sv, pr, 50, '{"name":"dry-run"}', u1) returning id into o2;
  insert into clinic_reception.discount_requests(workspace_id, order_id, percent, reason, created_by, status) values (ws, o1, 10, 'dry-run', u1, 'pending') returning id into r1;
  insert into clinic_reception.discount_requests(workspace_id, order_id, percent, reason, created_by, status) values (ws, o2, 10, 'dry-run', u1, 'pending') returning id into r2;
  update clinic_reception.orders set status = 'cancelled' where id = o1;
  insert into dr_ctx values ('ws', ws), ('u2', u2), ('o1', o1), ('o2', o2), ('r1', r1), ('r2', r2),
    ('def_md5', md5(pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure)));
  t := pg_temp.dr_try(ws, 'discount_review', jsonb_build_object('id', r1, 'approve', false), u2);
  insert into dr_res(chk, ok, detail) values ('00 fixture + before: «رفض» on a cancelled line refused (the bug)', u2 is not null and t like 'ERR %لم تعد قابلة للخصم%', t);
end $pre$;

-- >>> body >>>

do $$ declare d text := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  a text := $a$if not exists(select 1 from clinic_reception.orders where id=dr.order_id and status='ordered') then raise exception 'الخدمة لم تعد قابلة للخصم';end if;$a$;
begin
  if to_regclass('clinic_reception.discount_review_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'discount_requests' and column_name = 'review_note') then
    raise exception 'discount_requests.review_note موجود من قبل'; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'سطر مراجعة الخصم في service_operation اتغيّر (md5 %)', md5(d); end if;
end $$;

create table clinic_reception.discount_review_saved_defs(name text primary key, def text not null);
alter table clinic_reception.discount_review_saved_defs enable row level security;
revoke all on clinic_reception.discount_review_saved_defs from public, anon, authenticated;
insert into clinic_reception.discount_review_saved_defs values
  ('service_operation', pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure));

do $$ declare d text := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  a text := $a$if not exists(select 1 from clinic_reception.orders where id=dr.order_id and status='ordered') then raise exception 'الخدمة لم تعد قابلة للخصم';end if;$a$;
  b text := $b$if review and not exists(select 1 from clinic_reception.orders where id=dr.order_id and status='ordered') then raise exception 'الخدمة دي اتلغت أو اتنفذت — الخصم ما ينفعش يتعتمد عليها. ارفض الطلب وخلي الاستقبال يطلب الخصم تاني على الخدمة اللي لسه مفتوحة';end if;$b$;
begin
  execute replace(d, a, b);
end $$;

alter table clinic_reception.discount_requests add column review_note text;

create function clinic_reception.close_line_discounts() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if old.status = 'ordered' and (new.status is distinct from 'ordered' or new.service_id is distinct from old.service_id) then
    update clinic_reception.discount_requests
       set status = 'rejected',
           review_note = case when new.status = 'ordered' then 'اتقفل — الخدمة اتغيّرت' else 'اتقفل — الخدمة اتلغت' end
     where order_id = new.id and status = 'pending';
  end if;
  return new;
end $$;
revoke all on function clinic_reception.close_line_discounts() from public, anon, authenticated;
create trigger trg_close_line_discounts after update of status, service_id on clinic_reception.orders
  for each row execute function clinic_reception.close_line_discounts();

-- <<< body <<<

do $chk$
declare ws uuid := (select v from dr_ctx where k = 'ws'); u2 uuid := (select v from dr_ctx where k = 'u2');
  r1 uuid := (select v from dr_ctx where k = 'r1'); r2 uuid := (select v from dr_ctx where k = 'r2');
  o1 uuid := (select v from dr_ctx where k = 'o1'); o2 uuid := (select v from dr_ctx where k = 'o2'); t text; d text;
begin
  d := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  insert into dr_res(chk, ok, detail) values ('01 one line patched, previous body saved', position('لم تعد قابلة للخصم' in d) = 0
    and (select md5(def) from clinic_reception.discount_review_saved_defs where name = 'service_operation') = (select v from dr_ctx where k = 'def_md5'), md5(d));
  t := pg_temp.dr_try(ws, 'discount_review', jsonb_build_object('id', r1, 'approve', true), u2);
  insert into dr_res(chk, ok, detail) values ('02 «اعتماد» on the cancelled line explains what to do', t like 'ERR %ارفض الطلب%', t);
  t := pg_temp.dr_try(ws, 'discount_review', jsonb_build_object('id', r1, 'approve', false), u2);
  insert into dr_res(chk, ok, detail) values ('03 «رفض» closes it; the order untouched', t = 'ok' and (select status from clinic_reception.discount_requests where id = r1) = 'rejected'
    and (select status = 'cancelled' and coalesce(discount, 0) = 0 from clinic_reception.orders where id = o1), t);
  t := pg_temp.dr_try(ws, 'discount_review', jsonb_build_object('id', r2, 'approve', true), u2);
  insert into dr_res(chk, ok, detail) values ('04 an open line still approves', t = 'ok' and (select discount from clinic_reception.orders where id = o2) = 10, t);
  declare o3 uuid; r3 uuid; begin
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by)
      select workspace_id, visit_id, service_id, provider_id, 50, '{"name":"dry-run"}', created_by from clinic_reception.orders where id = o2 returning id into o3;
    insert into clinic_reception.discount_requests(workspace_id, order_id, percent, reason, created_by, status)
      select workspace_id, o3, 10, 'dry-run', created_by, 'pending' from clinic_reception.discount_requests where id = r2 returning id into r3;
    update clinic_reception.orders set status = 'cancelled' where id = o3;
    insert into dr_res(chk, ok, detail) values ('05 a cancelled line closes its pending discount by itself',
      (select status = 'rejected' and review_note = 'اتقفل — الخدمة اتلغت' from clinic_reception.discount_requests where id = r3),
      (select status || ' / ' || coalesce(review_note, '-') from clinic_reception.discount_requests where id = r3));
  end;
end $chk$;

insert into dr_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where ok) || '/' || count(*) from dr_res;
select n, ok, chk, detail from dr_res order by n;
rollback;
