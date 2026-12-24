-- LIVE dry-run of 20261219200000_arrival_void_fields.sql (read-only fields for the arrival-void screens). Everything is rolled back.
-- Fixture (inside this transaction only, every write made AS the FM so audit triggers get an actor): one stand-in 'done' arrival void
-- (amount 1, nothing posted) on an existing visit of a day that has a numbered cash receipt.
-- Checks (as a real plain reception account for the snapshots, as the FM for the inbox):
--   payments[] carry receipt_no = the table's; the visit's row and its appointment row carry arrival_void {status 'done'} + visit_refunded;
--   no other row carries them; row counts unchanged; the FM inbox row of the void carries file_no = the patient's file number;
--   the rollback puts every function (md5 + grants) back and drops what was added.
-- Output: step / ok / detail rows only (ids and counts, no names, no phones, no file numbers).
do $g$ begin
  if to_regclass('clinic_reception.arrival_voids') is null then raise exception 'apply 20261218473000_arrival_void first'; end if;
  if to_regprocedure('clinic_reception.av_decorate(jsonb)') is not null then raise exception 'already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create temp table _md5(name text primary key, h text) on commit drop;
insert into _md5 select p.proname || '@' || s.nspname, md5(pg_get_functiondef(p.oid)) || ' ' || coalesce(array_to_string(array(select x::text from unnest(p.proacl) x order by 1), ' '), 'default')
     from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where (s.nspname in ('public', 'ro_inner') and p.proname in ('clinic_reception_snapshot', 'clinic_reception_journey_hub_snapshot', 'clinic_reception_journey_snapshot'))
       or (s.nspname = 'public' and p.proname = 'clinic_review_inbox');
create temp table _snap(k text primary key, v jsonb) on commit drop;

do $t$
declare ws uuid; fm_uid uuid; fm_id uuid; rc_uid uuid; rc_id uuid; pay record; d date; vis uuid; appt uuid; pat uuid; rsh uuid; av uuid;
  s0 jsonb; h0 jsonb; e0 text;
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  select ad.user_id, ad.id into fm_uid, fm_id from public.admins ad where ad.active and ad.user_id is not null
     and ad.role in ('financial_manager', 'super_admin') order by (ad.role = 'financial_manager') desc, ad.id limit 1;
  select ad.user_id, ad.id into rc_uid, rc_id from public.admins ad where ad.active and ad.role = 'reception' and ad.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = ad.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by ad.id limit 1;
  -- the newest day with a numbered receipt and a visit of that patient that has no arrival void yet
  for pay in select p.id, p.patient_id, p.created_at from clinic_reception.payments p
              where p.workspace_id = ws and p.receipt_no is not null order by p.created_at desc limit 50 loop
    d := (pay.created_at at time zone 'Africa/Cairo')::date;
    select v.id, v.appointment_id, v.patient_id into vis, appt, pat from clinic_reception.visits v
     where v.workspace_id = ws and v.patient_id = pay.patient_id and (v.opened_at at time zone 'Africa/Cairo')::date = d
       and not exists (select 1 from clinic_reception.arrival_voids a where a.visit_id = v.id and a.status <> 'rejected')
     order by v.opened_at desc limit 1;
    exit when vis is not null;
  end loop;
  select s.id into rsh from clinic_reception.shifts s where s.workspace_id = ws order by s.opened_at desc limit 1;
  insert into _r(step, ok, detail) values ('00 fixture', ws is not null and fm_id is not null and rc_id is not null and vis is not null and rsh is not null,
    'ws ' || coalesce(ws::text, '-') || ' · fm ' || coalesce(fm_id::text, '-') || ' · reception ' || coalesce(rc_id::text, '-')
    || ' · day ' || coalesce(d::text, '-') || ' · visit ' || coalesce(vis::text, '-'));
  if vis is null or rc_id is null or fm_id is null or rsh is null then return; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fm_uid::text, true);
  insert into clinic_reception.arrival_voids(workspace_id, visit_id, appointment_id, patient_id, payment_ids, amount, shift_id, cashier_id, reason_code, status, token, done_at)
  values (ws, vis, appt, pat, '{}', 1, rsh, fm_id, 'doctor_late', 'done', gen_random_uuid(), now()) returning id into av;
  insert into _snap values ('fx', jsonb_build_object('ws', ws, 'fm_uid', fm_uid, 'rc_uid', rc_uid, 'day', d, 'visit', vis, 'appt', appt, 'patient', pat, 'av', av));
  -- the snapshots BEFORE the change, as the reception account
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rc_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rc_uid::text, true);
  execute 'set local role authenticated';
  begin s0 := public.clinic_reception_snapshot(ws, d, d); exception when others then e0 := 'snapshot: ' || sqlerrm; end;
  begin h0 := public.clinic_reception_journey_hub_snapshot(ws, d); exception when others then e0 := coalesce(e0 || ' · ', '') || 'hub: ' || sqlerrm; end;
  execute 'reset role';
  insert into _snap values ('s0', s0), ('h0', h0);
  insert into _r(step, ok, detail) values ('01 snapshots readable before', e0 is null, coalesce(e0, 'ok'));
end $t$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.av_decorate(jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.arrival_voids') is null or to_regprocedure('public.clinic_review_inbox()') is null
     or not exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
                     where s.nspname in ('public', 'ro_inner') and p.proname = 'clinic_reception_snapshot')
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'payments' and column_name = 'receipt_no')
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'patients' and column_name = 'file_no') then
    raise exception 'طبّق «رد فلوس الوصول» (20261218473000) وأرقام الإيصالات الأول'; end if;
end $$;

create table clinic_reception.av_fields_saved(name text primary key, schema_name text not null, ident_args text not null, grantees text[] not null);
revoke all on clinic_reception.av_fields_saved from public, anon, authenticated;

create function clinic_reception.av_uuid(p text) returns uuid language sql immutable as $$
  select case when p ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then p::uuid end $$;
revoke all on function clinic_reception.av_uuid(text) from public, anon, authenticated;

-- the decoration (read only)
create function clinic_reception.av_decorate(r jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare k text;
begin
  if r is null or jsonb_typeof(r) <> 'object' then return r; end if;
  if jsonb_typeof(r->'payments') = 'array' and jsonb_array_length(r->'payments') > 0 then
    r := jsonb_set(r, '{payments}', (select jsonb_agg(case when y.id is null or p->>'receipt_no' is not null then p
                                                           else p || jsonb_build_object('receipt_no', y.receipt_no) end order by n)
      from jsonb_array_elements(r->'payments') with ordinality e(p, n)
      left join clinic_reception.payments y on y.id = clinic_reception.av_uuid(p->>'id')));
  end if;
  if not exists (select 1 from clinic_reception.arrival_voids where status <> 'rejected') then return r; end if;
  foreach k in array array['appointments', 'visits'] loop
    if jsonb_typeof(r->k) = 'array' and jsonb_array_length(r->k) > 0 then
      r := jsonb_set(r, array[k], (select jsonb_agg(x || coalesce(o.v, '{}'::jsonb) order by n)
        from jsonb_array_elements(r->k) with ordinality e(x, n)
        left join lateral (
          select jsonb_build_object('arrival_void', jsonb_build_object('id', a.id, 'status', a.status, 'amount', a.amount,
                                                                       'at', coalesce(a.done_at, a.created_at)))
                 || case when a.status = 'done' then '{"visit_refunded": true}'::jsonb else '{}'::jsonb end v
            from clinic_reception.arrival_voids a
           where a.status <> 'rejected'
             and (a.visit_id = clinic_reception.av_uuid(case when k = 'visits' then x->>'id' else x->>'visit_id' end)
                  or (k = 'appointments' and a.appointment_id = clinic_reception.av_uuid(x->>'id')))
           order by a.created_at desc limit 1) o on true));
    end if;
  end loop;
  return r;
end $$;
revoke all on function clinic_reception.av_decorate(jsonb) from public, anon, authenticated;

-- wrap each snapshot where its real body lives (ro_inner when the supervisor wall moved it, else public)
do $$
declare f text; sch text; r record; g text[]; args text; vol text;
begin
  foreach f in array array['clinic_reception_snapshot', 'clinic_reception_journey_hub_snapshot', 'clinic_reception_journey_snapshot'] loop
    sch := case when exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'ro_inner' and p.proname = f)
                then 'ro_inner' else 'public' end;
    r := null;
    select p.oid, p.pronargs, p.provolatile, pg_get_function_identity_arguments(p.oid) ia, pg_get_function_arguments(p.oid) fa into r
      from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where s.nspname = sch and p.proname = f and p.prokind = 'f' and not p.proretset and p.prorettype = 'jsonb'::regtype;
    if r.oid is null then
      if f = 'clinic_reception_journey_snapshot' then continue; end if;
      raise exception '% غير موجودة', f;
    end if;
    if (select count(*) from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = sch and p.proname = f) <> 1 then
      raise exception '% لها أكثر من توقيع — راجع قبل التطبيق', f; end if;
    g := array(select x from unnest(array['authenticated', 'service_role', 'anon']) x where has_function_privilege(x, r.oid, 'execute'));
    execute format('alter function %I.%I(%s) rename to %I', sch, f, r.ia, 'av_before_' || f);
    if sch <> 'clinic_reception' then
      execute format('alter function %I.%I(%s) set schema clinic_reception', sch, 'av_before_' || f, r.ia); end if;
    execute format('revoke all on function clinic_reception.%I(%s) from public, anon, authenticated', 'av_before_' || f, r.ia);
    args := coalesce((select string_agg('$' || i, ', ' order by i) from generate_series(1, r.pronargs) i), '');
    vol := case r.provolatile when 'v' then 'volatile' else 'stable' end;
    execute format('create function %I.%I(%s) returns jsonb language plpgsql %s security definer set search_path = pg_catalog, public as %L',
                   sch, f, r.fa, vol,
                   format('begin return clinic_reception.av_decorate(clinic_reception.%I(%s)); end', 'av_before_' || f, args));
    execute format('revoke all on function %I.%I(%s) from public, anon, authenticated', sch, f, r.ia);
    if cardinality(g) > 0 then execute format('grant execute on function %I.%I(%s) to %s', sch, f, r.ia, array_to_string(g, ', ')); end if;
    insert into clinic_reception.av_fields_saved values (f, sch, r.ia, g);
  end loop;
end $$;

-- file_no on the inbox's arrival-void rows (read only)
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_av_file;
revoke all on function clinic_finance.review_inbox_before_av_file() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- arrival_void_fields wrapper
declare r jsonb := clinic_finance.review_inbox_before_av_file();
begin
  if jsonb_typeof(r->'requests') <> 'array'
     or not exists (select 1 from jsonb_array_elements(r->'requests') e where e->>'source' = 'arrival_void') then return r; end if;
  return jsonb_set(r, '{requests}', (select jsonb_agg(case when e->>'source' = 'arrival_void'
      then e || jsonb_build_object('file_no', (select pt.file_no from clinic_reception.arrival_voids a
                                                 join clinic_reception.patients pt on pt.id = a.patient_id
                                                where a.id = clinic_reception.av_uuid(e->>'id')))
      else e end order by n) from jsonb_array_elements(r->'requests') with ordinality x(e, n)));
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

-- system-supervisor write wall (#1605): the new table gets the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

do $t$
declare fx jsonb := (select v from _snap where k = 'fx'); s0 jsonb := (select v from _snap where k = 's0'); h0 jsonb := (select v from _snap where k = 'h0');
  s1 jsonb; h1 jsonb; ib jsonb; e1 text; e2 text; n_pay int; n_ok int; n_rc int; vrow jsonb; arow jsonb; harow jsonb; n_extra int; fno text; row_ jsonb;
begin
  if fx is null then return; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fx->>'rc_uid', 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fx->>'rc_uid', true);
  execute 'set local role authenticated';
  begin s1 := public.clinic_reception_snapshot((fx->>'ws')::uuid, (fx->>'day')::date, (fx->>'day')::date); exception when others then e1 := 'snapshot: ' || sqlerrm; end;
  begin h1 := public.clinic_reception_journey_hub_snapshot((fx->>'ws')::uuid, (fx->>'day')::date); exception when others then e1 := coalesce(e1 || ' · ', '') || 'hub: ' || sqlerrm; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fx->>'fm_uid', 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fx->>'fm_uid', true);
  execute 'set local role authenticated';
  begin ib := public.clinic_review_inbox(); exception when others then e2 := sqlerrm; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('02 snapshots readable after', e1 is null, coalesce(e1, 'ok'));
  -- payments: receipt_no = the table's
  select count(*), count(*) filter (where (p->>'receipt_no') is not distinct from y.receipt_no), count(*) filter (where p->>'receipt_no' is not null)
    into n_pay, n_ok, n_rc
    from jsonb_array_elements(coalesce(s1->'payments', '[]'::jsonb)) p left join clinic_reception.payments y on y.id = clinic_reception.av_uuid(p->>'id');
  insert into _r(step, ok, detail) values ('03 payments carry receipt_no', jsonb_typeof(s1->'payments') is distinct from 'array' or (n_pay = n_ok and n_rc >= 1),
    coalesce(jsonb_typeof(s1->'payments'), 'no payments key') || ' rows=' || n_pay || ' matching=' || n_ok || ' numbered=' || n_rc);
  insert into _r(step, ok, detail) values ('04 row counts unchanged',
    jsonb_array_length(coalesce(s1->'payments', '[]')) = jsonb_array_length(coalesce(s0->'payments', '[]'))
    and jsonb_array_length(coalesce(s1->'visits', '[]')) = jsonb_array_length(coalesce(s0->'visits', '[]'))
    and jsonb_array_length(coalesce(s1->'appointments', '[]')) = jsonb_array_length(coalesce(s0->'appointments', '[]'))
    and jsonb_array_length(coalesce(h1->'appointments', '[]')) = jsonb_array_length(coalesce(h0->'appointments', '[]')),
    'payments ' || jsonb_array_length(coalesce(s1->'payments', '[]')) || ' visits ' || jsonb_array_length(coalesce(s1->'visits', '[]'))
    || ' appointments ' || jsonb_array_length(coalesce(s1->'appointments', '[]')) || ' hub ' || jsonb_array_length(coalesce(h1->'appointments', '[]')));
  select e into vrow from jsonb_array_elements(coalesce(s1->'visits', '[]')) e where e->>'id' = fx->>'visit';
  select e into arow from jsonb_array_elements(coalesce(s1->'appointments', '[]')) e where e->>'visit_id' = fx->>'visit' or e->>'id' = fx->>'appt' limit 1;
  select e into harow from jsonb_array_elements(coalesce(h1->'appointments', '[]')) e where e->>'visit_id' = fx->>'visit' or e->>'id' = fx->>'appt' limit 1;
  insert into _r(step, ok, detail) values ('05 snapshot visit row: arrival_void done + visit_refunded',
    vrow is null or (vrow#>>'{arrival_void,status}' = 'done' and vrow#>>'{arrival_void,id}' = fx->>'av' and (vrow->>'visit_refunded')::boolean),
    case when vrow is null then 'SKIPPED: the visit is not in this snapshot' else coalesce(vrow->>'arrival_void', '-') || ' refunded=' || coalesce(vrow->>'visit_refunded', '-') end);
  insert into _r(step, ok, detail) values ('06 hub appointment row: arrival_void done + visit_refunded',
    harow is not null and harow#>>'{arrival_void,status}' = 'done' and (harow->>'visit_refunded')::boolean,
    case when harow is null then 'the appointment is not in the hub snapshot' else coalesce(harow#>>'{arrival_void,status}', '-') || ' refunded=' || coalesce(harow->>'visit_refunded', '-') end);
  insert into _r(step, ok, detail) values ('07 snapshot appointment row (when listed)',
    arow is null or (arow#>>'{arrival_void,status}' = 'done' and (arow->>'visit_refunded')::boolean), case when arow is null then 'not listed' else 'ok' end);
  select count(*) into n_extra from (
    select e from jsonb_array_elements(coalesce(s1->'visits', '[]')) e where e ? 'arrival_void'
      and not exists (select 1 from clinic_reception.arrival_voids a where a.status <> 'rejected' and a.visit_id = clinic_reception.av_uuid(e->>'id'))
    union all
    select e from jsonb_array_elements(coalesce(h1->'appointments', '[]')) e where e ? 'arrival_void'
      and not exists (select 1 from clinic_reception.arrival_voids a where a.status <> 'rejected'
                       and (a.visit_id = clinic_reception.av_uuid(e->>'visit_id') or a.appointment_id = clinic_reception.av_uuid(e->>'id')))) q;
  insert into _r(step, ok, detail) values ('08 no other row decorated', n_extra = 0, 'stray=' || n_extra);
  select e into row_ from jsonb_array_elements(coalesce(ib->'requests', '[]')) e where e->>'source' = 'arrival_void' and e->>'id' = fx->>'av';
  select file_no into fno from clinic_reception.patients where id = (fx->>'patient')::uuid;
  insert into _r(step, ok, detail) values ('09 FM inbox: the return row carries file_no', e2 is null and row_ is not null and row_ ? 'file_no'
    and (row_->>'file_no') is not distinct from fno, coalesce(e2, case when row_ is null then 'row missing' else 'file_no ' || case when (row_->>'file_no') is not distinct from fno then 'matches' else 'DIFFERS' end end));
end $t$;

-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.av_decorate(jsonb)') is null or to_regclass('clinic_reception.av_fields_saved') is null
     or to_regprocedure('clinic_finance.review_inbox_before_av_file()') is null then
    raise exception 'ملف «حقول رد فلوس الوصول» (20261219200000) مش متطبّق'; end if;
end $$;

drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_av_file() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

do $$
declare s record;
begin
  for s in select * from clinic_reception.av_fields_saved order by name loop
    execute format('drop function %I.%I(%s)', s.schema_name, s.name, s.ident_args);
    if s.schema_name <> 'clinic_reception' then
      execute format('alter function clinic_reception.%I(%s) set schema %I', 'av_before_' || s.name, s.ident_args, s.schema_name); end if;
    execute format('alter function %I.%I(%s) rename to %I', s.schema_name, 'av_before_' || s.name, s.ident_args, s.name);
    execute format('revoke all on function %I.%I(%s) from public, anon, authenticated', s.schema_name, s.name, s.ident_args);
    if cardinality(s.grantees) > 0 then
      execute format('grant execute on function %I.%I(%s) to %s', s.schema_name, s.name, s.ident_args, array_to_string(s.grantees, ', ')); end if;
  end loop;
end $$;

drop function clinic_reception.av_decorate(jsonb);
drop function clinic_reception.av_uuid(text);
drop table clinic_reception.av_fields_saved;
-- <<< rollback <<<

do $c$
declare m record; now_h text;
begin
  for m in select * from _md5 order by name loop
    select x.h into now_h from (select p.proname || '@' || s.nspname, md5(pg_get_functiondef(p.oid)) || ' ' || coalesce(array_to_string(array(select x::text from unnest(p.proacl) x order by 1), ' '), 'default')
       from pg_proc p join pg_namespace s on s.oid = p.pronamespace
      where (s.nspname in ('public', 'ro_inner') and p.proname in ('clinic_reception_snapshot', 'clinic_reception_journey_hub_snapshot', 'clinic_reception_journey_snapshot'))
         or (s.nspname = 'public' and p.proname = 'clinic_review_inbox')) x(name, h) where x.name = m.name;
    insert into _r(step, ok, detail) values ('10 rollback: ' || m.name || ' back', now_h is not distinct from m.h,
      case when now_h is not distinct from m.h then 'same' else coalesce(now_h, 'missing') end);
  end loop;
  insert into _r(step, ok, detail) values ('11 rollback: nothing extra left',
    (select count(*) from (select p.proname || '@' || s.nspname, md5(pg_get_functiondef(p.oid)) || ' ' || coalesce(array_to_string(array(select x::text from unnest(p.proacl) x order by 1), ' '), 'default')
       from pg_proc p join pg_namespace s on s.oid = p.pronamespace
      where (s.nspname in ('public', 'ro_inner') and p.proname in ('clinic_reception_snapshot', 'clinic_reception_journey_hub_snapshot', 'clinic_reception_journey_snapshot'))
         or (s.nspname = 'public' and p.proname = 'clinic_review_inbox')) x) = (select count(*) from _md5)
    and to_regprocedure('clinic_reception.av_decorate(jsonb)') is null and to_regclass('clinic_reception.av_fields_saved') is null
    and to_regprocedure('clinic_finance.review_inbox_before_av_file()') is null, 'checked');
end $c$;

select step, ok, detail from _r order by n;
rollback;
