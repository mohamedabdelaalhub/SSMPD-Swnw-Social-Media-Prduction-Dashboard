-- «رد فلوس الوصول» — three read-only fields for the screens (Reception 2, draft PR #1626; Main 10 2026-12-19: «yes — build the small
-- read-only follow-up for the three arrival-void gaps»). Nothing is written, no rule changes, nothing removed.
--   1. public.clinic_review_inbox(): every row with source 'arrival_void' gains `file_no` (clinic_reception.patients.file_no; null if none),
--      so the FM list can show the file number. Wrapper by rename → clinic_finance.review_inbox_before_av_file.
--   2. public.clinic_reception_journey_hub_snapshot / clinic_reception_journey_snapshot / clinic_reception_snapshot: each `appointments[]`
--      and `visits[]` row that has a NOT rejected arrival void (matched by visit_id, or appointment_id) gains
--      `arrival_void: {id, status, amount, at}`, and `visit_refunded: true` when that void is 'done'. Rows with no void are unchanged
--      (the keys are absent) — the screens stop reading the close_note wording.
--   3. clinic_reception_snapshot (and the journey snapshots when they carry `payments[]`): each payment row gains `receipt_no`
--      (clinic_reception.payments.receipt_no; a value already in the row is kept).
-- Wrapping: each snapshot is wrapped where its REAL body lives — inside ro_inner when the system-supervisor wall (20261218610000) moved it
-- there (so the supervisor mask still applies on the outside), otherwise in public. Every renamed body is kept under
-- clinic_reception.av_before_<name>, recorded in clinic_reception.av_fields_saved with its grants, and put back by the rollback.
-- Ordered after 20261218474000_treasury_officer when both are pending (so her inbox rows get file_no too); works without it.
-- Rollback: supabase/rollbacks/20261219200000_arrival_void_fields.rollback.sql
-- Live dry-run (rolled back): tests/arrival-void-fields-live-rollback.sql   PGlite: tests/arrival-void-fields-sql.cjs
begin;
-- >>> body (copied verbatim into tests/arrival-void-fields-live-rollback.sql) >>>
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
commit;
