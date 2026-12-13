-- Live dry-run of 20261213940000_consult_window_doctor_extension — ONE transaction ending in ROLLBACK (nothing kept, nothing sent).
-- Fixture: a THROWAWAY reception patient + a past completed appointment / visit / order with a real doctor and service of the live Sono
-- workspace (catalog read only) and a follow-up on it — created inside the transaction; no real patient, booking or shift is touched.
-- Calls run as a plain reception member (own JWT) and as a follow-up manager (accountant / FM / GM / super admin) for the approval.
-- Output: one table + «999 all checks». Ids / counts only.
begin;
set local statement_timeout = '120s';
create temp table cw_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table cw_ctx(k text primary key, v uuid) on commit drop;
create function pg_temp.cw_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.cw_fu(ws uuid, a text, p jsonb) returns text language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_follow_up(ws, a, p);
  perform set_config('role', 'postgres', true); return 'ok ' || coalesce(r::text, '');
exception when others then perform set_config('role', 'postgres', true); return 'ERR ' || left(sqlerrm, 160); end $f$;
do $pre$
declare ws uuid; ru uuid; ra uuid; mu uuid; prov uuid; svc uuid; pt uuid; ap uuid; vi uuid; od uuid; fid uuid; x text; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select xr_a.id, xr_a.user_id into ra, ru from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.admin_id = xr_a.id and m.workspace_id = ws and 'view' = any(m.capabilities))
   order by xr_a.created_at limit 1;
  select a.user_id into mu from public.admins a where a.active and a.user_id is not null and a.role in ('financial_manager', 'accountant', 'general_manager') and a.id <> ra
   order by a.role, a.created_at limit 1;
  select o.provider_id, o.service_id into prov, svc from clinic_reception.orders o where o.workspace_id = ws and o.status = 'completed' order by o.created_at desc limit 1;
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
      values (ws, 'ZZ-DRY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', ra) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, prov, svc, now() - interval '400 days', now() - interval '400 days' + interval '15 minutes', 'completed', ra) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at, closed_at)
      values (ws, ap, pt, 'completed', ra, now() - interval '400 days', now() - interval '400 days') returning id into vi;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      values (ws, vi, svc, prov, 0, jsonb_build_object('code', 'DRY', 'name', 'تجربة'), 'completed', ra) returning id into od;
    insert into clinic_reception.visit_follow_ups(workspace_id, origin_visit_id, origin_order_id, patient_id, provider_id, service_id, included, expires_on)
      values (ws, vi, od, pt, prov, svc, 1, clinic_reception.today() + 14) returning id into fid;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into cw_res(chk, ok, detail) values ('00 fixture (throwaway patient / visit / follow-up)', err is null and ws is not null and ru is not null and mu is not null and fid is not null,
    coalesce(err, 'rx ' || left(coalesce(ru::text, '-'), 8) || ' mgr ' || left(coalesce(mu::text, '-'), 8)));
  if fid is null or ru is null or mu is null then return; end if;
  insert into cw_ctx values ('ws', ws), ('ru', ru), ('mu', mu), ('pt', pt), ('fid', fid);
  perform pg_temp.cw_as(ru);
  x := pg_temp.cw_fu(ws, 'extend_request', jsonb_build_object('follow_up_id', fid, 'days', 14, 'reason', 'تعليمات الدكتور (تجربة)', 'doctor_instruction', true));
  insert into cw_res(chk, ok, detail) values ('01 before: 14 days refused (max 3 today)', x like 'ERR%3 أيام%', x);
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_follow_up(uuid,text,jsonb)') is null or to_regclass('clinic_reception.follow_up_extensions') is null then
    raise exception 'طبّق «متابعة» (20261128160000) الأول'; end if;
  if to_regclass('clinic_reception.consult_window_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.consult_window_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.consult_window_saved_defs enable row level security;
revoke all on clinic_reception.consult_window_saved_defs from public, anon, authenticated;

-- 1a. the days CHECK (found by its definition) → 1..14, and more than 3 only «بتعليمات الطبيب»
alter table clinic_reception.follow_up_extensions add column doctor_instruction boolean not null default false;
do $$
declare c text;
begin
  select conname into c from pg_constraint where conrelid = 'clinic_reception.follow_up_extensions'::regclass and contype = 'c'
     and pg_get_constraintdef(oid) ~ 'days >= 1\) AND \(days <= 3\)';
  if c is null then raise exception 'follow_up_extensions days check not found'; end if;
  insert into clinic_reception.consult_window_saved_defs
    select 'constraint:' || c, pg_get_constraintdef(oid) from pg_constraint where conname = c and conrelid = 'clinic_reception.follow_up_extensions'::regclass;
  execute format('alter table clinic_reception.follow_up_extensions drop constraint %I', c);
end $$;
alter table clinic_reception.follow_up_extensions add constraint follow_up_extensions_days_check
  check (days between 1 and 14 and (days <= 3 or doctor_instruction));

-- 1b. the RPC: request + list
do $$
declare d text; p text; i int; n int;
  pairs text[][] := array[
    array[$a$if coalesce((p->>'days')::int, 0) not between 1 and 3 then raise exception 'المدّ يوم أو يومين بحد أقصى 3 أيام'; end if;$a$,
          $b$if coalesce((p->>'days')::int, 0) not between 1 and (case when coalesce((p->>'doctor_instruction')::boolean, false) then 14 else 3 end) then
      raise exception 'المدّ يوم أو يومين بحد أقصى 3 أيام — أو لحد 14 يوم (أسبوعين) بتعليمات الطبيب'; end if;$b$],
    array[$a$insert into clinic_reception.follow_up_extensions(follow_up_id, days, reason, requested_by) values (f.id, (p->>'days')::int, btrim(p->>'reason'), me) returning * into e;$a$,
          $b$insert into clinic_reception.follow_up_extensions(follow_up_id, days, reason, requested_by, doctor_instruction)
      values (f.id, (p->>'days')::int, btrim(p->>'reason'), me, coalesce((p->>'doctor_instruction')::boolean, false)) returning * into e;$b$],
    array[$a$jsonb_build_object('id', x.id, 'days', x.days, 'reason', x.reason,$a$,
          $b$jsonb_build_object('id', x.id, 'days', x.days, 'reason', x.reason, 'doctor_instruction', x.doctor_instruction,$b$]];
begin
  d := pg_get_functiondef('public.clinic_reception_follow_up(uuid,text,jsonb)'::regprocedure);
  insert into clinic_reception.consult_window_saved_defs values ('public.clinic_reception_follow_up(uuid,text,jsonb)', d);
  p := d;
  for i in 1 .. array_length(pairs, 1) loop
    n := (length(p) - length(replace(p, pairs[i][1], ''))) / length(pairs[i][1]);
    if n <> 1 then raise exception 'clinic_reception_follow_up anchor % found % times (expected 1, md5 %)', i, n, md5(d); end if;
    p := replace(p, pairs[i][1], pairs[i][2]);
  end loop;
  execute p;
end $$;

-- 2. previous services strip at booking: service + date + doctor ONLY
create function public.clinic_reception_previous_services(p_workspace uuid, p_patient uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform clinic_reception.access(p_workspace, 'view');
  return coalesce((select jsonb_agg(jsonb_build_object('service', x.service, 'date', x.d, 'doctor', x.doctor) order by x.d desc, x.at desc)
    from (select s.name service, (v.opened_at at time zone 'Africa/Cairo')::date d, pr.name doctor, o.created_at at
            from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
            join clinic_reception.services s on s.id = o.service_id join clinic_reception.providers pr on pr.id = o.provider_id
           where o.workspace_id = p_workspace and v.patient_id = p_patient and o.status = 'completed' and not coalesce((to_jsonb(s)->>'placeholder')::boolean, false)
           order by v.opened_at desc, o.created_at desc limit 12) x), '[]'::jsonb);
end $$;
revoke all on function public.clinic_reception_previous_services(uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_previous_services(uuid, uuid) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare ws uuid; ru uuid; mu uuid; pt uuid; fid uuid; x text; eid uuid; pv jsonb; exp date; ext date; err text;
begin
  select v into ws from cw_ctx where k = 'ws'; select v into ru from cw_ctx where k = 'ru'; select v into mu from cw_ctx where k = 'mu';
  select v into pt from cw_ctx where k = 'pt'; select v into fid from cw_ctx where k = 'fid';
  if fid is null then return; end if;
  perform pg_temp.cw_as(ru);
  x := pg_temp.cw_fu(ws, 'extend_request', jsonb_build_object('follow_up_id', fid, 'days', 7, 'reason', 'الدكتور طلب (تجربة)'));
  insert into cw_res(chk, ok, detail) values ('02 after: 7 days WITHOUT «بتعليمات الطبيب» refused', x like 'ERR%بتعليمات الطبيب%', x);
  x := pg_temp.cw_fu(ws, 'extend_request', jsonb_build_object('follow_up_id', fid, 'days', 15, 'reason', 'الدكتور طلب (تجربة)', 'doctor_instruction', true));
  insert into cw_res(chk, ok, detail) values ('03 after: 15 days refused even with the flag', x like 'ERR%14 يوم%', x);
  x := pg_temp.cw_fu(ws, 'extend_request', jsonb_build_object('follow_up_id', fid, 'days', 14, 'reason', 'تعليمات الدكتور: أسبوعين (تجربة)', 'doctor_instruction', true));
  select id into eid from clinic_reception.follow_up_extensions where follow_up_id = fid and status = 'pending';
  insert into cw_res(chk, ok, detail) values ('04 after: 14 days «بتعليمات الطبيب» → pending (as reception)',
    x like 'ok%' and eid is not null and (select doctor_instruction and days = 14 from clinic_reception.follow_up_extensions where id = eid), left(x, 120));
  if eid is null then return; end if;
  x := pg_temp.cw_fu(ws, 'extend_review', jsonb_build_object('id', eid, 'approve', true));
  insert into cw_res(chk, ok, detail) values ('05 the requester (reception) cannot approve', x like 'ERR%', x);
  perform pg_temp.cw_as(mu);
  x := pg_temp.cw_fu(ws, 'extensions', '{}'::jsonb);
  insert into cw_res(chk, ok, detail) values ('06 manager: the list shows doctor_instruction', x like 'ok%"doctor_instruction": true%', left(x, 80));
  x := pg_temp.cw_fu(ws, 'extend_review', jsonb_build_object('id', eid, 'approve', true));
  select expires_on, extended_until into exp, ext from clinic_reception.visit_follow_ups where id = fid;
  insert into cw_res(chk, ok, detail) values ('07 manager approves → valid 14 more days', x like 'ok%' and ext = exp + 14, x || ' ' || coalesce(ext::text, '-'));
  perform pg_temp.cw_as(ru);
  begin perform set_config('role', 'authenticated', true); pv := public.clinic_reception_previous_services(ws, pt); perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  insert into cw_res(chk, ok, detail) values ('08 previous services (as reception): 1 row, keys service/date/doctor only',
    err is null and jsonb_array_length(pv) = 1 and (select array_agg(k order by k) from jsonb_object_keys(pv->0) k) = array['date', 'doctor', 'service'], coalesce(err, pv::text));
  begin insert into clinic_reception.follow_up_extensions(follow_up_id, days, reason, requested_by) values (fid, 5, 'تجربة قيد', (select id from public.admins where user_id = ru));
    insert into cw_res(chk, ok, detail) values ('09 table refuses > 3 days without the flag', false, 'inserted?!');
  exception when check_violation then insert into cw_res(chk, ok, detail) values ('09 table refuses > 3 days without the flag', true, 'check');
            when others then insert into cw_res(chk, ok, detail) values ('09 table refuses > 3 days without the flag', false, left(sqlerrm, 120)); end;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into cw_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 11, count(*) filter (where ok) || '/' || count(*) from cw_res;
select n, chk, ok, detail from cw_res order by n;
rollback;
