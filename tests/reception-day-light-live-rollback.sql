-- LIVE dry-run of 20270103460000_reception_day_light (ends in ROLLBACK). No lock on the workspace row: inside this transaction only, the read-time sync is an empty function.
-- Two roles: the full snapshot before and after the change (same rows), then the light day and the money of patients against the full one.
-- Key names, counts, bytes and times only. 10 calls (4 full snapshots); each statement stops at 45 s.
begin;
set transaction isolation level repeatable read;
-- throwaway staff (@invalid.test): every check signs in as one of them, never as a real person
do $pre$ declare r text; u uuid; w uuid; begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  foreach r in array array['reception:موظف تجربة أول', 'nursing:موظف تجربة تاني'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'light-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(id, user_id, email, name, role, active) values (u, u, 'light-' || left(u::text, 8) || '@invalid.test', split_part(r, ':', 2), split_part(r, ':', 1), true);
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (w, u, array['view', 'book', 'execute']);
  end loop;
end $pre$;
set local lock_timeout = '3s';
set local statement_timeout = '45s';
create or replace function clinic_reception.sync_catalog_for_read(p_workspace uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $x$ begin return; end $x$;
create temp table dl_ctx on commit drop as select w.id ws, clinic_reception.today() d from clinic_reception.workspaces w where w.mode = 'live';
create temp table dl_who on commit drop as (select 'reception' who, a.id, a.user_id from public.admins a join dl_ctx c on true join clinic_reception.members m on m.admin_id = a.id and m.workspace_id = c.ws where a.active and a.email like 'light-%@invalid.test' and a.role = 'reception' and not exists (select 1 from public.admin_extra_roles xr where xr.admin_id = a.id and xr.role in ('super_admin', 'general_manager', 'financial_manager', 'accountant', 'reception_manager')) order by a.id limit 1)
  union all (select 'no money: ' || a.role, a.id, a.user_id from public.admins a join dl_ctx c on true join clinic_reception.members m on m.admin_id = a.id and m.workspace_id = c.ws where a.active and a.email like 'light-%@invalid.test' and a.role in ('customer_service', 'nursing', 'head_nursing', 'media_buyer') and not exists (select 1 from public.admin_extra_roles xr where xr.admin_id = a.id and xr.role in ('super_admin', 'general_manager', 'financial_manager', 'accountant', 'reception', 'reception_manager')) order by a.role, a.id limit 1);
create temp table dl_out(step text, who text, j jsonb, ms numeric) on commit drop;
-- a list as a set: the order of the rows is not compared. Inside `campaigns`, service_ids is a set too (desk_campaigns_for builds it without an order, and the
-- screen only asks «is this service in it»): the plan of the sixth call in one session may read the services in another order. One id more or less still fails.
create function pg_temp.norm(p_key text, j jsonb) returns jsonb language sql immutable as $f$ select case when jsonb_typeof(j) = 'array' then (select jsonb_agg(x.e order by x.e::text) from (
    select case when p_key = 'campaigns' and jsonb_typeof(e->'service_ids') = 'array' then e || jsonb_build_object('service_ids', (select coalesce(jsonb_agg(i order by i::text), '[]') from jsonb_array_elements(e->'service_ids') i)) else e end e
      from jsonb_array_elements(j) e) x) else j end $f$;
-- what differs, in counts and field names only: no value, name or amount is printed
create function pg_temp.why(p_key text, a jsonb, b jsonb) returns text language sql immutable as $f$
  select p_key || ' [' || case when a is null then 'only in the light day' when b is null then 'missing from the light day' when jsonb_typeof(a) <> jsonb_typeof(b) then 'another type'
    when jsonb_typeof(a) = 'array' then jsonb_array_length(a) || ' / ' || jsonb_array_length(b) || ' rows, only full ' || (select count(*) from (select e from jsonb_array_elements(a) e except all select e from jsonb_array_elements(b) e) q)
      || ', only light ' || (select count(*) from (select e from jsonb_array_elements(b) e except all select e from jsonb_array_elements(a) e) q)
      || coalesce((select '; fields: ' || string_agg(distinct f.k || case when jsonb_typeof(x.e->f.k) = 'array' and jsonb_typeof(y.e->f.k) = 'array' then ' (' || jsonb_array_length(x.e->f.k) || ' / ' || jsonb_array_length(y.e->f.k) || ', only full '
              || (select count(*) from (select i from jsonb_array_elements(x.e->f.k) i except all select i from jsonb_array_elements(y.e->f.k) i) q) || ', only light ' || (select count(*) from (select i from jsonb_array_elements(y.e->f.k) i except all select i from jsonb_array_elements(x.e->f.k) i) q) || ')' else '' end, ', ')
           from jsonb_array_elements(a) with ordinality x(e, n) join jsonb_array_elements(b) with ordinality y(e, n) using (n), lateral (select jsonb_object_keys(x.e || y.e) k where jsonb_typeof(x.e) = 'object' and jsonb_typeof(y.e) = 'object') f where x.e->f.k is distinct from y.e->f.k), '')
    when jsonb_typeof(a) = 'object' then 'fields: ' || coalesce((select string_agg(k, ', ' order by k) from jsonb_object_keys(a || b) k where a->k is distinct from b->k), 'none') else 'another value' end || ']' $f$;
create function pg_temp.dl_run(p_step text, p_sql text) returns void language plpgsql as $f$ declare w record; j jsonb; t0 timestamptz; begin
  for w in select * from dl_who loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', w.user_id, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', w.user_id::text, true), set_config('test.admin', w.id::text, true);
    t0 := clock_timestamp(); execute p_sql into j using (select ws from dl_ctx), (select d from dl_ctx); insert into dl_out values (p_step, w.who, j, extract(epoch from clock_timestamp() - t0) * 1000);
  end loop; end $f$;
select pg_temp.dl_run('before', 'select public.clinic_reception_snapshot($1,$2,$2)');
-- >>> body >>>
create table clinic_reception.day_light_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.day_light_saved_defs enable row level security;
revoke all on clinic_reception.day_light_saved_defs from public, anon, authenticated;

-- the light mode of this transaction: null = off (every caller of today); else the ids to send for that list (nothing asked = nothing sent)
create function clinic_reception.light_ids(p_key text) returns uuid[] language sql stable set search_path = pg_catalog as $$
  select case when nullif(current_setting('rx.light', true), '') is not null then
    array(select x::uuid from jsonb_array_elements_text(coalesce(current_setting('rx.light', true)::jsonb->p_key, '[]'::jsonb)) x) end
$$;
-- no message goes with the light day: only the tab «المتابعة» lists them, and it loads the full data; «تشغيل اليوم» has its own call for its counts
revoke all on function clinic_reception.light_ids(text) from public, anon, authenticated;

do $do$
declare r record; d text; n int; i int;
begin
  for r in select * from (values
    ('clinic_reception.workspace_snapshot(uuid,date,date)', array[
$a$from clinic_reception.services x where workspace_id=p_workspace and active)$a$, $b$from clinic_reception.services x where workspace_id=p_workspace and active and ((select clinic_reception.light_ids('services')) is null or x.id=any((select clinic_reception.light_ids('services'))::uuid[])))$b$]),
    ('clinic_reception.packages_snapshot(uuid,date,date)', array[
$a$from clinic_reception.patients x where workspace_id=p_workspace)$a$, $b$from clinic_reception.patients x where workspace_id=p_workspace and ((select clinic_reception.light_ids('patients')) is null or x.id=any((select clinic_reception.light_ids('patients'))::uuid[])))$b$,
$a$from clinic_reception.package_templates x where workspace_id=p_workspace and active)$a$, $b$from clinic_reception.package_templates x where workspace_id=p_workspace and active and ((select clinic_reception.light_ids('templates')) is null or x.id=any((select clinic_reception.light_ids('templates'))::uuid[])))$b$,
$a$from clinic_reception.packages x where workspace_id=p_workspace)$a$, $b$from clinic_reception.packages x where workspace_id=p_workspace and ((select clinic_reception.light_ids('patients')) is null or x.patient_id=any((select clinic_reception.light_ids('patients'))::uuid[])))$b$,
$a$from clinic_reception.invoices x where workspace_id=p_workspace)$a$, $b$from clinic_reception.invoices x where workspace_id=p_workspace and ((select clinic_reception.light_ids('patients')) is null or x.patient_id=any((select clinic_reception.light_ids('patients'))::uuid[])))$b$]),
    ('clinic_reception.controls_snapshot(uuid,date,date)', array[
$a$and clinic_reception.outbox_in_snapshot(p_workspace,x.status,x.created_at,x.appointment_id,p_from,p_to)),'outbox_older'$a$, $b$and clinic_reception.outbox_in_snapshot(p_workspace,x.status,x.created_at,x.appointment_id,p_from,p_to) and (select clinic_reception.light_ids('patients')) is null),'outbox_older'$b$]),
    ('clinic_reception.snapshot_before_closures(uuid,date,date)', array[
$a$ if result#>>'{workspace,mode}'<>'live' then return result; end if;$a$, $b$ if result#>>'{workspace,mode}'<>'live' or clinic_reception.light_ids('patients') is not null then return result; end if;$b$]),
    ('clinic_reception.snapshot_before_money_scope(uuid,date,date)', array[
$a$  result := clinic_reception.snapshot_before_er_nursing(p_workspace, p_from, p_to);$a$, $b$  if current_setting('rx.light_money', true) = 'on' then   -- only the patients' money: the layers above still apply their own rules to it
    return (select jsonb_object_agg(e.key, e.value) from jsonb_each(clinic_reception.clinic_reception_snapshot_before_catalog(p_workspace, p_from, p_to)) e where e.key in ('workspace', 'patients', 'invoices', 'packages', 'templates'));
  end if;
  result := clinic_reception.snapshot_before_er_nursing(p_workspace, p_from, p_to);$b$])) x(fn, pairs)
  loop
    if to_regprocedure(r.fn) is null then raise exception 'مش موجودة: %', r.fn; end if;
    d := pg_get_functiondef(r.fn::regprocedure);
    insert into clinic_reception.day_light_saved_defs(name, def) values (r.fn, d);
    for i in 1 .. array_length(r.pairs, 1) / 2 loop
      n := (length(d) - length(replace(d, r.pairs[2 * i - 1], ''))) / length(r.pairs[2 * i - 1]);
      if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, r.fn, n; end if;
      d := replace(d, r.pairs[2 * i - 1], r.pairs[2 * i]);
    end loop;
    execute d;
    update clinic_reception.day_light_saved_defs set new_md5 = (select md5(prosrc) from pg_proc where oid = r.fn::regprocedure) where name = r.fn;
  end loop;
end $do$;

-- the opening: the same snapshot for the same period. For every patient it mentions, ALL his invoices and packages; no patient is half loaded
create function public.clinic_reception_day(p_workspace uuid, p_from date, p_to date) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare pats uuid[]; svcs uuid[]; r jsonb;
begin
  perform clinic_reception.access(p_workspace, 'view');
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 92 then raise exception 'اختر فترة حتى 93 يوم'; end if;
  select coalesce(array_agg(distinct q.id), '{}') into pats from (
    select a.patient_id id from clinic_reception.appointments a where a.workspace_id = p_workspace and (a.starts_at at time zone 'Africa/Cairo')::date between p_from and p_to
    union all select v.patient_id from clinic_reception.visits v where v.workspace_id = p_workspace and (v.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to
    union all select y.patient_id from clinic_reception.payments y where y.workspace_id = p_workspace and (y.created_at at time zone 'Africa/Cairo')::date between p_from and p_to
    -- a request still waiting names its patient through his invoice, receipt or package
    union all select coalesce(i.patient_id, y.patient_id, k.patient_id) from clinic_reception.requests q left join clinic_reception.invoices i on i.id = q.subject_id left join clinic_reception.payments y on y.id = q.subject_id
      left join clinic_reception.packages k on k.id = q.subject_id where q.workspace_id = p_workspace and q.status = 'pending') q where q.id is not null;
  select coalesce(array_agg(distinct q.id), '{}') into svcs from (
    select a.service_id id from clinic_reception.appointments a where a.workspace_id = p_workspace and (a.starts_at at time zone 'Africa/Cairo')::date between p_from and p_to
    union all select o.service_id from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id where v.workspace_id = p_workspace and (v.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to
    union all select s.id from clinic_reception.services s where s.workspace_id = p_workspace and s.active and s.placeholder) q where q.id is not null;
  perform set_config('rx.light', jsonb_build_object('patients', to_jsonb(pats), 'services', to_jsonb(svcs))::text, true);
  r := public.clinic_reception_snapshot(p_workspace, p_from, p_to);
  perform set_config('rx.light', '', true);
  -- the doctors' lists are not here: who does what is asked for one doctor (clinic_reception_need)
  return r - 'provider_service_scopes' || jsonb_build_object('light', true);
end $$;

-- the money of asked patients, or of a tab: 'balances' = everyone who owes, has credit or has an unpaid invoice · 'packages' = everyone with a package
create function public.clinic_reception_patients_money(p_workspace uuid, p_payload jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare pats uuid[]; r jsonb; s text := p_payload->>'set'; svc uuid := nullif(p_payload->>'service_id', '')::uuid; tpl uuid[] := '{}';
begin
  perform clinic_reception.access(p_workspace, 'view');
  if s = 'balances' then
    select coalesce(array_agg(x.id), '{}') into pats from clinic_reception.patients x where x.workspace_id = p_workspace and (clinic_reception.balance(p_workspace, '1122', 'patient_id', x.id::text) <> 0
      or clinic_reception.balance(p_workspace, '2150', 'patient_id', x.id::text) <> 0 or exists (select 1 from clinic_reception.invoices i where i.patient_id = x.id and clinic_reception.due(i.id) > 0));
  elsif s = 'packages' then select coalesce(array_agg(distinct k.patient_id), '{}') into pats from clinic_reception.packages k where k.workspace_id = p_workspace;
  elsif s is null and jsonb_typeof(p_payload->'ids') = 'array' and jsonb_array_length(p_payload->'ids') between 1 and 200 then select array_agg(x::uuid) into pats from jsonb_array_elements_text(p_payload->'ids') x;
  elsif s is null and svc is not null and not (p_payload ? 'ids') then pats := '{}';
  else raise exception 'اختار المريض'; end if;
  -- the packages for sale that hold this service (same code), for the hint in the booking window
  if svc is not null then
    select coalesce(array_agg(distinct t.id), '{}') into tpl from clinic_reception.services c join clinic_reception.package_templates t on t.workspace_id = c.workspace_id and t.active
      join clinic_reception.template_lines l on l.template_id = t.id where c.id = svc and c.workspace_id = p_workspace and l.service_snapshot->>'code' = c.code;
  end if;
  perform set_config('rx.light', jsonb_build_object('patients', to_jsonb(pats), 'templates', to_jsonb(tpl))::text, true), set_config('rx.light_money', 'on', true);
  r := clinic_reception.snapshot_before_new_year(p_workspace, date '2000-01-01', date '2000-01-01');
  perform set_config('rx.light', '', true), set_config('rx.light_money', '', true);
  return jsonb_build_object('patients', r->'patients', 'invoices', r->'invoices', 'packages', r->'packages') || case when svc is not null then jsonb_build_object('templates', r->'templates') else '{}' end;
end $$;
revoke all on function public.clinic_reception_day(uuid, date, date) from public, anon;
grant execute on function public.clinic_reception_day(uuid, date, date) to authenticated;
revoke all on function public.clinic_reception_patients_money(uuid, jsonb) from public, anon;
grant execute on function public.clinic_reception_patients_money(uuid, jsonb) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.dl_run('after', 'select public.clinic_reception_snapshot($1,$2,$2)');
select pg_temp.dl_run('day', 'select public.clinic_reception_day($1,$2,$2)');
select pg_temp.dl_run('balances', $q$select case when $2 is not null then public.clinic_reception_patients_money($1, '{"set":"balances"}') end$q$);
select pg_temp.dl_run('packages', $q$select case when $2 is not null then public.clinic_reception_patients_money($1, '{"set":"packages"}') end$q$);
select pg_temp.dl_run('sale', $q$select case when $2 is not null then public.clinic_reception_patients_money($1, jsonb_build_object('service_id', (select s.id from clinic_reception.services s join clinic_reception.template_lines l on l.service_snapshot->>'code' = s.code join clinic_reception.package_templates t on t.id = l.template_id and t.active and t.workspace_id = $1 where s.workspace_id = $1 and s.active order by s.code limit 1))) end$q$);
create temp table dl_keys on commit drop as select o.step, o.who, e.key, octet_length(e.value::text) bytes, md5(pg_temp.norm(e.key, e.value)::text) h, pg_temp.norm(e.key, e.value) v from dl_out o, lateral jsonb_each(o.j) e;
create temp table dl_rows on commit drop as select o.step, o.who, k.key, e->>'id' id, e->>'patient_id' pid, md5(e::text) h, coalesce((e->>'due')::numeric, 0) due, coalesce((e->>'credit')::numeric, 0) credit,
    coalesce((e->>'has_due')::boolean, false) or coalesce((e->>'has_credit')::boolean, false) or coalesce((e->>'unpaid')::boolean, false) flag
  from dl_out o cross join (values ('patients'), ('services'), ('invoices'), ('packages'), ('outbox'), ('appointments'), ('visits'), ('payments')) k(key), lateral jsonb_array_elements(coalesce(o.j->k.key, '[]')) e where o.step <> 'before';
create index on dl_rows(who, step, key, id); analyze dl_rows;
create temp table dl_res(n int, chk text, ok boolean, detail text) on commit drop;
insert into dl_res select 1, 'the full snapshot is unchanged: same rows in every key — ' || who, bool_and(a.h is not distinct from b.h), count(*) || ' keys, different: ' || coalesce(string_agg(pg_temp.why(key, a.v, b.v), ' · ') filter (where a.h is distinct from b.h), 'none')
  from (select * from dl_keys where step = 'before') a full join (select * from dl_keys where step = 'after') b using (who, key) group by who;
insert into dl_res select 2, 'the light day: every other key is the same — ' || who, bool_and(a.h is not distinct from b.h), count(*) || ' keys, different: ' || coalesce(string_agg(pg_temp.why(key, a.v, b.v), ' · ') filter (where a.h is distinct from b.h), 'none')
  from (select * from dl_keys where step = 'after') a full join (select * from dl_keys where step = 'day') b using (who, key) where key not in ('patients', 'services', 'invoices', 'packages', 'templates', 'outbox', 'provider_service_scopes', 'light') group by who;
insert into dl_res select 3, 'every light row is the full row: ' || k.key || ' — ' || w.who, not exists (select 1 from dl_rows l where l.step = 'day' and l.who = w.who and l.key = k.key and not exists (select 1 from dl_rows f where f.step = 'after' and f.who = l.who and f.key = l.key and f.id = l.id and f.h = l.h)),
    (select count(*) from dl_rows where step = 'day' and who = w.who and key = k.key) || ' of ' || (select count(*) from dl_rows where step = 'after' and who = w.who and key = k.key) || ' rows, ' || (select bytes from dl_keys where step = 'day' and who = w.who and key = k.key) || ' of ' || (select bytes from dl_keys where step = 'after' and who = w.who and key = k.key) || ' bytes'
  from dl_who w cross join (values ('patients'), ('services'), ('invoices'), ('packages'), ('outbox')) k(key);
insert into dl_res select 4, 'nobody of the day is missing or half loaded — ' || w.who,
    not exists (select 1 from dl_rows f where f.step = 'after' and f.who = w.who and f.key in ('appointments', 'visits', 'payments') and not exists (select 1 from dl_rows l where l.step = 'day' and l.who = f.who and l.key = 'patients' and l.id = f.pid))
    and not exists (select 1 from dl_rows f where f.step = 'after' and f.who = w.who and f.key in ('invoices', 'packages') and exists (select 1 from dl_rows l where l.step = 'day' and l.who = f.who and l.key = 'patients' and l.id = f.pid)
          and not exists (select 1 from dl_rows l where l.step = 'day' and l.who = f.who and l.key = f.key and l.id = f.id)), null from dl_who w;
insert into dl_res select 5, 'tab ' || t.step || ': the full rows, and nobody forgotten — ' || w.who,
    not exists (select 1 from dl_rows l where l.step = t.step and l.who = w.who and not exists (select 1 from dl_rows f where f.step = 'after' and f.who = l.who and f.key = l.key and f.id = l.id and f.h = l.h))
    and not exists (select 1 from dl_rows f where f.step = 'after' and f.who = w.who and case t.step when 'packages' then f.key = 'packages' else (f.key = 'patients' and (f.due <> 0 or f.credit <> 0 or f.flag)) or (f.key = 'invoices' and (f.due > 0 or f.flag)) end
          and not exists (select 1 from dl_rows l where l.step = t.step and l.who = f.who and l.key = f.key and l.id = f.id)),
    (select string_agg(key || ' ' || c, ', ' order by key) from (select key, count(*) c from dl_rows where step = t.step and who = w.who group by key) q) from dl_who w cross join (values ('balances'), ('packages')) t(step);
insert into dl_res select 5, 'the packages for sale of one service = the full rows — ' || s.who, jsonb_array_length(s.j->'templates') > 0 and jsonb_array_length(s.j->'patients') = 0 and not exists (select 1 from jsonb_array_elements(s.j->'templates') e where not exists (select 1 from jsonb_array_elements(f.j->'templates') x where x = e)),
    jsonb_array_length(s.j->'templates') || ' of ' || jsonb_array_length(f.j->'templates') from dl_out s join dl_out f on f.who = s.who and f.step = 'after' where s.step = 'sale';
insert into dl_res select 6, 'INFO ' || step || ' — ' || who, true, round(ms) || ' ms, ' || octet_length(j::text) || ' bytes' from dl_out;
insert into dl_res select 7, 'INFO the biggest keys of the light day — ' || who, true, (select string_agg(q.key || ' ' || q.b, ' · ' order by q.b desc) from (select e.key, octet_length(e.value::text) b from jsonb_each(j) e order by 2 desc limit 12) q) from dl_out where step = 'day';
insert into dl_res values (8, 'INFO whole run', true, round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s');
select n, case when ok then 'PASS' else 'FAIL' end result, chk, ok, detail from dl_res order by n, chk;
rollback;
