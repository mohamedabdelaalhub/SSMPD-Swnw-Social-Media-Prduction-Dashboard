-- Live rollback test for 20261129250000_day_movements_void_credit.sql (read-only RPC public.clinic_finance_day_movements, cancelled
-- services + credit trail). Run the WHOLE file as postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK — nothing is kept.
-- Prints COUNTS / TOTALS only (no names, no files). Calls the RPC as the real roles through `authenticated`:
--   Mazen (reception, sub f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb): his open shift (default) — same visit count as before the patch;
--   the financial manager (active admin passing clinic_finance.allowed('review'), preferring financial_manager), period 2026-11-28..29:
--   visit #236 now lists its cancelled service with collected 600, void reason/who, to_credit 600, and the visit credit trail.
-- Output: ONE result set only — the final table (step, expected, actual, ok), one row per step (no other selects).
do $$ begin
  if to_regclass('clinic_finance.day_movements_saved_defs') is not null then raise exception '20261129250000 already applied — this dry-run is for before the apply'; end if;
  if to_regprocedure('public.clinic_finance_day_movements(uuid,date,date,uuid)') is null then raise exception 'day movements RPC missing'; end if;
end $$;

begin;
create temp table dvc_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on dvc_live to authenticated; grant usage on sequence dvc_live_n_seq to authenticated;
create temp table dvc_before(visits int, services int);
grant insert, select on dvc_before to authenticated;

-- Mazen BEFORE the patch
do $$ begin perform set_config('request.jwt.claims', '{"sub":"f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb","role":"authenticated"}', true);
  perform set_config('request.jwt.claim.sub', 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb', true); execute 'set local role authenticated'; end $$;
insert into dvc_before select jsonb_array_length(d->'visits'), (select count(*) from jsonb_array_elements(d->'visits') v, jsonb_array_elements(v->'services') s where s->>'status' <> 'cancelled')
  from (select public.clinic_finance_day_movements() d) x;
do $$ begin execute 'reset role'; end $$;

-- >>> MIGRATION BODY: supabase/migrations/20261129250000_day_movements_void_credit.sql (between its begin; / commit;) >>>

do $$ begin
  if to_regprocedure('public.clinic_finance_day_movements(uuid,date,date,uuid)') is null then
    raise exception 'طبّق ملف حركات اليوم (20261126220000) أولًا'; end if;
  if to_regclass('clinic_finance.day_movements_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.day_movements_saved_defs(name text primary key, def text not null);
revoke all on clinic_finance.day_movements_saved_defs from public, anon, authenticated;
insert into clinic_finance.day_movements_saved_defs
  values ('clinic_finance_day_movements', pg_get_functiondef('public.clinic_finance_day_movements(uuid,date,date,uuid)'::regprocedure));

do $patch$
declare def text := (select def from clinic_finance.day_movements_saved_defs where name = 'clinic_finance_day_movements');
  a1 text := $a$         where o.visit_id = v.id and o.status <> 'cancelled'),$a$;
  b1 text := $a$         where o.visit_id = v.id),$a$;
  a2 text := $a$          'collected_here', coalesce((select sum(a.amount) from al a where a.invoice_id = i.id), 0),$a$;
  b2 text := $a$          'void', (select jsonb_build_object('reason', q.reason, 'note', q.review_note,
                      'by', (select coalesce(nullif(trim(to_jsonb(x3)->>'name'), ''), 'موظف') from public.admins x3 where x3.id = q.created_by),
                      'approved_by', (select coalesce(nullif(trim(to_jsonb(x4)->>'name'), ''), 'موظف') from public.admins x4 where x4.id = q.reviewed_by),
                      'at', (select min(jv.created_at) from clinic_reception.journal jv where jv.workspace_id = q.workspace_id and jv.source_id = q.id
                               and jv.source in ('service_void_ar', 'service_void_credit', 'service_void_doctor')),
                      'to_credit', coalesce((select sum(jl.credit) from clinic_reception.journal jv join clinic_reception.journal_lines jl on jl.entry_id = jv.id and jl.account = '2150'
                                              where jv.workspace_id = q.workspace_id and jv.source = 'service_void_credit' and jv.source_id = q.id), 0))
                    from clinic_reception.requests q where q.workspace_id = i.workspace_id and q.kind = 'service_void' and q.subject_id = i.id and q.status = 'approved'
                   order by q.created_at desc limit 1),
          'collected_here', coalesce((select sum(a.amount) from al a where a.invoice_id = i.id), 0),$a$;
  a3 text := $a$      'fixes', ($a$;
  b3 text := $a$      'credit', (with cr as (
          select jv.created_at, jl.credit amount from clinic_reception.journal jv
            join clinic_reception.journal_lines jl on jl.entry_id = jv.id and jl.account = '2150' and jl.credit > 0
           where jv.workspace_id = v.workspace_id and jv.source in ('service_void_credit', 'credit_note_credit')
             and jv.dimensions->>'invoice_id' in (select ix.id::text from clinic_reception.invoices ix where ix.visit_id = v.id))
        select case when not exists (select 1 from cr) then null else jsonb_build_object(
          'to_credit', (select sum(cr.amount) from cr), 'at', (select min(cr.created_at) from cr),
          'uses', coalesce((select jsonb_agg(jsonb_build_object('amount', ca.amount, 'at', ca.created_at, 'visit_id', vx.id, 'visit_no', vx.visit_no,
                     'service', coalesce(ox.snapshot->>'name', 'خدمة')) order by ca.created_at)
                     from clinic_reception.allocations ca join clinic_reception.invoices ix on ix.id = ca.invoice_id
                     left join clinic_reception.orders ox on ox.id = ix.order_id left join clinic_reception.visits vx on vx.id = ix.visit_id
                    where ca.workspace_id = v.workspace_id and ca.source = 'credit' and ix.patient_id = v.patient_id
                      and ca.created_at >= (select min(cr.created_at) from cr)), '[]'),
          'balance', -clinic_reception.balance(v.workspace_id, '2150', 'patient_id', v.patient_id::text)) end),
      'fixes', ($a$;
begin
  if (length(def) - length(replace(def, a1, ''))) / length(a1) <> 1 or (length(def) - length(replace(def, a2, ''))) / length(a2) <> 1
     or (length(def) - length(replace(def, a3, ''))) / length(a3) <> 1 then
    raise exception 'شكل دالة حركات اليوم اتغيّر؛ راجع الملف قبل التطبيق'; end if;
  execute replace(replace(replace(def, a1, b1), a2, b2), a3, b3);
end $patch$;
revoke all on function public.clinic_finance_day_movements(uuid, date, date, uuid) from public, anon;
grant execute on function public.clinic_finance_day_movements(uuid, date, date, uuid) to authenticated;

-- <<< END MIGRATION BODY <<<

-- 1 Mazen AFTER: same visits, same non-cancelled services, works as reception
do $$ begin perform set_config('request.jwt.claims', '{"sub":"f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb","role":"authenticated"}', true);
  perform set_config('request.jwt.claim.sub', 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb', true); execute 'set local role authenticated'; end $$;
insert into dvc_live(step, expected, actual, ok)
  select '1 Mazen own shift', 'same visits + same active services as before', b.visits || '/' || b.services || ' → ' || jsonb_array_length(d->'visits') || '/' ||
         (select count(*) from jsonb_array_elements(d->'visits') v, jsonb_array_elements(v->'services') s where s->>'status' <> 'cancelled'),
         b.visits = jsonb_array_length(d->'visits') and b.services = (select count(*) from jsonb_array_elements(d->'visits') v, jsonb_array_elements(v->'services') s where s->>'status' <> 'cancelled')
    from dvc_before b, (select public.clinic_finance_day_movements() d) x;
do $$ begin execute 'reset role'; end $$;

-- 2..5 financial manager, period 2026-11-28..29: visit #236
do $$ declare fm uuid; sub text; d jsonb; v jsonb; s jsonb;
begin
  select a.id, a.user_id::text into fm, sub from public.admins a where a.active and a.user_id is not null
    and (a.role in ('financial_manager','super_admin','general_manager')) order by (a.role = 'financial_manager') desc, a.id limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sub, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sub, true);
  execute 'set local role authenticated';
  d := public.clinic_finance_day_movements(null, date '2026-11-28', date '2026-11-29', null);
  execute 'reset role';
  select x into v from jsonb_array_elements(d->'visits') x where (x->>'visit_no')::bigint = 236;
  insert into dvc_live(step, expected, actual, ok) values ('2 visit #236 listed (FM, 2026-11-28..29)', 'found', case when v is null then 'missing' else 'found' end, v is not null);
  select x into s from jsonb_array_elements(coalesce(v->'services','[]')) x where x->>'status' = 'cancelled' limit 1;
  insert into dvc_live(step, expected, actual, ok) values ('3 cancelled service + its receipt', 'cancelled, collected 600, ≥1 receipt',
    coalesce(s->>'status','none') || ', collected ' || coalesce(s->>'collected_total','-') || ', receipts ' || coalesce(jsonb_array_length(s->'payments')::text,'-'),
    s is not null and (s->>'collected_total')::numeric = 600 and jsonb_array_length(s->'payments') >= 1);
  insert into dvc_live(step, expected, actual, ok) values ('4 void info', 'reason + asked + approved + at, to_credit 600',
    (case when s->'void'->>'reason' is not null then 'reason' else 'no reason' end) || ' · ' || (case when s->'void'->>'by' is not null and s->'void'->>'approved_by' is not null then 'who' else 'no who' end)
    || ' · ' || (case when s->'void'->>'at' is not null then 'at' else 'no at' end) || ' · to_credit ' || coalesce(s->'void'->>'to_credit','-'),
    s->'void'->>'reason' is not null and s->'void'->>'by' is not null and s->'void'->>'approved_by' is not null and s->'void'->>'at' is not null and (s->'void'->>'to_credit')::numeric = 600);
  insert into dvc_live(step, expected, actual, ok) values ('5 visit credit trail', 'to_credit 600, a use of 360, balance ≥ 0',
    'to_credit ' || coalesce(v->'credit'->>'to_credit','-') || ', uses ' || coalesce((select string_agg(u->>'amount', '+') from jsonb_array_elements(v->'credit'->'uses') u),'none') || ', balance ' || coalesce(v->'credit'->>'balance','-'),
    (v->'credit'->>'to_credit')::numeric = 600 and exists (select 1 from jsonb_array_elements(v->'credit'->'uses') u where (u->>'amount')::numeric = 360) and (v->'credit'->>'balance')::numeric >= 0);
end $$;
insert into dvc_live(step, expected, actual, ok)
  select '6 provolatile + grants', 's · authenticated yes · anon no', p.provolatile::text || ' · ' || has_function_privilege('authenticated', p.oid, 'execute')::text || ' · ' || has_function_privilege('anon', p.oid, 'execute')::text,
         p.provolatile = 's' and has_function_privilege('authenticated', p.oid, 'execute') and not has_function_privilege('anon', p.oid, 'execute')
    from pg_proc p where p.oid = 'public.clinic_finance_day_movements(uuid,date,date,uuid)'::regprocedure;

-- >>> ROLLBACK BODY: supabase/rollbacks/20261129250000_day_movements_void_credit.rollback.sql >>>
do $$ begin
  if to_regclass('clinic_finance.day_movements_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  execute (select def from clinic_finance.day_movements_saved_defs where name = 'clinic_finance_day_movements');
end $$;
revoke all on function public.clinic_finance_day_movements(uuid, date, date, uuid) from public, anon;
grant execute on function public.clinic_finance_day_movements(uuid, date, date, uuid) to authenticated;
drop table clinic_finance.day_movements_saved_defs;
-- <<< END ROLLBACK BODY <<<
insert into dvc_live(step, expected, actual, ok)
  select '7 rollback body', 'old definition back, saved table dropped',
         case when position('''void''' in pg_get_functiondef('public.clinic_finance_day_movements(uuid,date,date,uuid)'::regprocedure)) = 0 then 'old' else 'patched' end || ' · ' || coalesce(to_regclass('clinic_finance.day_movements_saved_defs')::text, 'dropped'),
         position('''void''' in pg_get_functiondef('public.clinic_finance_day_movements(uuid,date,date,uuid)'::regprocedure)) = 0 and to_regclass('clinic_finance.day_movements_saved_defs') is null;

select step, expected, actual, ok from dvc_live order by n;
rollback;
