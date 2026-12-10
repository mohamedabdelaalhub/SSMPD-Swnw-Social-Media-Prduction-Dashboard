-- Live dry-run for 20261210700000_finance_branch_scope_h2.sql (finance branch separation H2 — payroll / income tax / social insurance
-- per EMPLOYEE branch; owner 2026-12-10: one primary branch per person, Zamzam tax / insurance separate). Needs PR C + H1 live.
-- ONE transaction ending in ROLLBACK, run as postgres. The migration body is copied verbatim between the markers
-- (tests/finance-branch-scope-h2-sql.cjs checks it). Accounts as in the PR C dry-run: sa_all / sa_sono / sa_zamzam (the first super_admin
-- with no branch / Sono / Zamzam picked), fm, a plain accountant (Sono), the GM (Sono; «zamzam_gm» = Zamzam only), cron.
-- Outputs: tax month (salary_income), insurance month, snapshot (this month).
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   A. md5 of every output the SAME before and after the body for accountant, fm, sa_all, sa_sono, gm, cron (no person outside Sono);
--   B. a temp Zamzam employee (people row on Zamzam + tax entry + insurance enrollment + payroll and employment requests): accountant,
--      sa_sono, gm still byte-identical, no temp name / subject / reference anywhere;
--   C. sa_zamzam and zamzam_gm: tax / insurance month lines = the temp person only, totals = its amounts, no payments; snapshot
--      business_requests / employee_balances / employment_contracts only the temp subject; sa_all's tax month has the temp line too.
--      Before the body, sa_zamzam's tax month was PR C's empty month (proves the change);
--   T. timing: snapshot as the accountant, median of 3 after ≤ 1.5 × before.
begin;
create temp table fd_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table fd_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table fd_out(phase text, label text, part text, body text) on commit drop;
create temp table fd_tmp(k text primary key, id uuid) on commit drop;
create temp table fd_time(phase text, run int, ms numeric) on commit drop;
do $p$
declare acc_admin uuid; acc_uid uuid;
begin
  if to_regclass('clinic_finance.branch_scope_c_saved_defs') is null or to_regclass('clinic_people.people_branch_log') is null then raise exception 'PR C + H1 must be live first'; end if;
  insert into fd_people select 'sa', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  insert into fd_people select 'fm', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'financial_manager' order by xa.created_at, xa.id limit 1;
  select xr_a.id, xr_a.user_id into acc_admin, acc_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'accountant' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if acc_admin is null then raise exception 'no plain accountant account to test with'; end if;
  insert into fd_people values ('accountant', acc_admin, acc_uid);
  insert into fd_people select 'gm', xa.id, xa.user_id from public.admins xa
   where xa.active and xa.user_id is not null and xa.role = 'general_manager'
     and not exists (select 1 from public.admin_extra_roles xe where xe.admin_id = xa.id and xe.role in ('super_admin','financial_manager','owner'))
   order by xa.created_at, xa.id limit 1;
  if (select count(*) from fd_people) <> 4 then raise exception 'missing a test account'; end if;
  delete from public.admin_branches where admin_id in (select admin_id from fd_people where label in ('accountant','gm'));
  insert into public.admin_branches(admin_id, branch_id) select admin_id, public.default_branch_id() from fd_people where label in ('accountant','gm');
end $p$;
create function pg_temp.fd_sign(p_label text) returns void language plpgsql as $f$
declare who text := case when p_label like 'sa\_%' then 'sa' when p_label = 'zamzam_gm' then 'gm' else p_label end; u uuid; a uuid;
begin
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  if p_label = 'cron' then return; end if;
  select fp.admin_id, fp.user_id into a, u from fd_people fp where fp.label = who;
  if p_label like 'sa\_%' then
    delete from public.admin_active_branch where admin_id = a;
    if p_label <> 'sa_all' then
      insert into public.admin_active_branch(admin_id, branch_id)
        values (a, case p_label when 'sa_sono' then public.default_branch_id() else 'b0000000-0000-4000-8000-000000000002'::uuid end);
    end if;
  end if;
  if who = 'gm' then
    delete from public.admin_branches where admin_id = a;
    insert into public.admin_branches(admin_id, branch_id) values (a, case when p_label = 'zamzam_gm' then 'b0000000-0000-4000-8000-000000000002'::uuid else public.default_branch_id() end);
  end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
end $f$;
create function pg_temp.fd_call(p_sql text) returns text language plpgsql as $f$
declare v jsonb;
begin
  execute p_sql into v; return coalesce(v::text, 'null');
exception when others then return 'ERR ' || sqlstate || ' ' || sqlerrm;
end $f$;
-- where two outputs differ: the top-level keys whose values differ, then the first one's two values (diagnosis only)
create function pg_temp.fd_diff(a text, b text) returns text language plpgsql as $f$
declare ja jsonb; jb jsonb; ks text; k1 text;
begin
  if a is not distinct from b then return null; end if;
  begin ja := a::jsonb; jb := b::jsonb; exception when others then return 'A: ' || left(a, 300) || ' | B: ' || left(b, 300); end;
  if jsonb_typeof(ja) <> 'object' or jsonb_typeof(jb) <> 'object' then return 'A: ' || left(a, 300) || ' | B: ' || left(b, 300); end if;
  select string_agg(k, ', ' order by k), min(k) into ks, k1 from (select key k from jsonb_each(ja) union select key from jsonb_each(jb)) x
   where ja->k is distinct from jb->k;
  return 'keys: ' || ks || ' | ' || k1 || ' A: ' || left(coalesce((ja->k1)::text, '∅'), 400) || ' | B: ' || left(coalesce((jb->k1)::text, '∅'), 400);
end $f$;
-- an empty view: valid JSON, every list empty, every number 0, no id
create function pg_temp.fd_blank(b text) returns boolean language plpgsql as $f$
declare j jsonb;
begin
  begin j := b::jsonb; exception when others then return false; end;
  return not jsonb_path_exists(j, 'strict $.** ? (@.type() == "array" && @.size() > 0)')
     and not jsonb_path_exists(j, 'strict $.** ? (@.type() == "number" && @ != 0)')
     and not jsonb_path_exists(j, 'strict $.** ? (@.type() == "string" && @ like_regex "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-")');
end $f$;
create function pg_temp.fd_collect(p_phase text, p_label text) returns void language plpgsql as $f$
declare t date := (now() at time zone 'Africa/Cairo')::date; f date := date_trunc('month', (now() at time zone 'Africa/Cairo'))::date;
begin
  perform pg_temp.fd_sign(p_label);
  insert into fd_out values
    (p_phase, p_label, 'tax_month', pg_temp.fd_call(format('select public.clinic_finance_tax_month(%L::date)', f))),
    (p_phase, p_label, 'insurance_month', pg_temp.fd_call(format('select public.clinic_finance_insurance_month(%L::date)', f))),
    (p_phase, p_label, 'snapshot', pg_temp.fd_call(format('select public.clinic_finance_snapshot(%L::date, %L::date, 0)', f, t)));
  perform pg_temp.fd_sign('cron');
end $f$;
create function pg_temp.fd_timing(p_phase text) returns void language plpgsql as $f$
declare i int; t0 timestamptz; v jsonb; t date := (now() at time zone 'Africa/Cairo')::date; f date := date_trunc('month', (now() at time zone 'Africa/Cairo'))::date;
begin
  perform pg_temp.fd_sign('accountant');
  for i in 1..3 loop
    t0 := clock_timestamp(); v := public.clinic_finance_snapshot(f, t, 0);
    insert into fd_time values (p_phase, i, round(extract(epoch from clock_timestamp() - t0) * 1000, 1));
  end loop;
  perform pg_temp.fd_sign('cron');
end $f$;
select pg_temp.fd_collect('before', x) from unnest(array['accountant','fm','sa_all','sa_sono','gm','cron','sa_zamzam']) x;
select pg_temp.fd_timing('before');
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.branch_scope_h2_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.branch_scope_c_saved_defs') is null then raise exception 'طبّق 20261210430000_finance_branch_scope_c الأول'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_people' and table_name = 'people' and column_name = 'branch_id')
    then raise exception 'طبّق 20261210520000_hr_employee_branch الأول'; end if;
end $$;

create table clinic_finance.branch_scope_h2_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.branch_scope_h2_saved_defs enable row level security;
revoke all on clinic_finance.branch_scope_h2_saved_defs from public, anon, authenticated;

-- a person's row is visible when the person's primary branch is (no person → the default branch, as every row without a branch)
create function clinic_finance.person_visible(p_person uuid, p_vis uuid[]) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select p_vis is null or clinic_finance.in_branches((select p.branch_id from clinic_people.people p where p.id = p_person), p_vis) $$;

-- a finance subject (payroll / advance / employment request) → its person (finance_subject first, then the HR code)
create function clinic_finance.subject_visible(p_subject text, p_vis uuid[]) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select p_vis is null or clinic_finance.in_branches((select p.branch_id from clinic_people.people p
    where p.finance_subject = p_subject or p.code = p_subject order by (p.finance_subject = p_subject) desc, p.id limit 1), p_vis) $$;

-- the snapshot's people lists for a scoped viewer: business_requests / employee_balances / employment_contracts lose the rows whose
-- subject is a person of an invisible branch (and, for a viewer who does not see Sono, every row whose subject is not one of its own
-- people); for a viewer who sees Sono, «audit» / «disbursements» lose the hidden people's requests. Nothing hidden → the SAME value.
create function clinic_finance.branch_scope_people(v jsonb, vis uuid[]) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare fs jsonb; vs jsonb; sd boolean; fr jsonb; k text;
begin
  if vis is null or jsonb_typeof(v) is distinct from 'object' then return v; end if;
  sd := clinic_finance.in_branches(null, vis);
  select coalesce(jsonb_object_agg(q.s, true) filter (where not q.ok), '{}'::jsonb), coalesce(jsonb_object_agg(q.s, true) filter (where q.ok), '{}'::jsonb) into fs, vs
    from (select distinct x.s, clinic_finance.in_branches(p.branch_id, vis) ok from clinic_people.people p
            cross join lateral (values (p.code), (p.finance_subject)) x(s) where nullif(x.s, '') is not null) q;
  if sd and fs = '{}'::jsonb then return v; end if;
  foreach k in array array['business_requests', 'employee_balances', 'employment_contracts'] loop
    if jsonb_typeof(v->k) = 'array' and exists (select 1 from jsonb_array_elements(v->k) e where clinic_finance.subject_hidden(e->>'subject', fs, vs, sd)) then
      v := jsonb_set(v, array[k], (select coalesce(jsonb_agg(e order by o), '[]'::jsonb) from jsonb_array_elements(v->k) with ordinality t(e, o)
        where not clinic_finance.subject_hidden(e->>'subject', fs, vs, sd)));
    end if;
  end loop;
  if sd then
    select coalesce(jsonb_object_agg(b.id::text, true), '{}'::jsonb) into fr from clinic_finance.business_requests b where fs ? coalesce(b.subject, '');
    if fr <> '{}'::jsonb then
      foreach k in array array['audit', 'disbursements'] loop
        if jsonb_typeof(v->k) = 'array' and exists (select 1 from jsonb_array_elements(v->k) e where fr ?| array_remove(array[e->>'id', e->>'entity_id', e->>'request_id'], null)) then
          v := jsonb_set(v, array[k], (select coalesce(jsonb_agg(e order by o), '[]'::jsonb) from jsonb_array_elements(v->k) with ordinality t(e, o)
            where not (fr ?| array_remove(array[e->>'id', e->>'entity_id', e->>'request_id'], null))));
        end if;
      end loop;
    end if;
  end if;
  return v;
end $$;

create function clinic_finance.subject_hidden(p_subject text, fs jsonb, vs jsonb, sd boolean) returns boolean
language sql immutable as $$
  select case when fs ? coalesce(p_subject, '') then true when vs ? coalesce(p_subject, '') then false else not sd end $$;

revoke all on function clinic_finance.person_visible(uuid, uuid[]), clinic_finance.subject_visible(text, uuid[]),
  clinic_finance.branch_scope_people(jsonb, uuid[]), clinic_finance.subject_hidden(text, jsonb, jsonb, boolean) from public, anon, authenticated;

-- PR C's snapshot helper, replaced whole (the previous definition saved first for the exact rollback)
insert into clinic_finance.branch_scope_h2_saved_defs(name, def)
  values ('clinic_finance.branch_scope_company(jsonb)', pg_get_functiondef('clinic_finance.branch_scope_company(jsonb)'::regprocedure));
create or replace function clinic_finance.branch_scope_company(v jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare vis uuid[]; vids jsonb; k text;
begin
  if jsonb_typeof(v) is distinct from 'object' then return v; end if;
  vis := clinic_finance.visible_branches();
  v := clinic_finance.branch_scope_claims(v, vis);
  v := clinic_finance.branch_scope_people(v, vis);
  if clinic_finance.sees_default_branch() then return v; end if;
  foreach k in array array['suppliers','supplier_actions','supplier_invoices',
      'stock_receipts','purchase_orders','bank_statements','bank_unmatched','pos_settlements','manual_batches','journal_corrections','journal_drafts','fixed_assets','legacy_assets','channel_allocations',
      'channel_payables','doctor_allocations'] loop
    if jsonb_typeof(v->k) = 'array' and v->k <> '[]'::jsonb then v := jsonb_set(v, array[k], '[]'::jsonb); end if;
  end loop;
  v := v - 'financial_reports';
  select coalesce(jsonb_object_agg(t.id::text, true), '{}'::jsonb) into vids from (
    select id from clinic_finance.registers where branch_id = any(vis) union all select id from clinic_finance.shifts where branch_id = any(vis)
    union all select id from clinic_finance.requests where branch_id = any(vis) union all select id from clinic_finance.invoices where branch_id = any(vis)
    union all select id from clinic_finance.payments where branch_id = any(vis) union all select id from clinic_finance.entries where branch_id = any(vis)
    union all select id from clinic_finance.treasury_transfers where branch_id = any(vis)
    union all select id from clinic_finance.recurring_expenses where branch_id = any(vis)
    union all select id from clinic_finance.doctor_payouts where branch_id = any(vis)
    union all select b.id from clinic_finance.business_requests b where exists (select 1 from clinic_people.people p
      where (p.finance_subject = b.subject or p.code = b.subject) and p.branch_id = any(vis))) t;
  foreach k in array array['audit','disbursements'] loop
    if jsonb_typeof(v->k) = 'array' then
      v := jsonb_set(v, array[k], (select coalesce(jsonb_agg(e order by o), '[]'::jsonb) from jsonb_array_elements(v->k) with ordinality t(e, o)
        where coalesce(clinic_finance.try_uuid(e->>'branch_id') = any(vis), false)
           or coalesce(vids ?| array_remove(array[e->>'id', e->>'entity_id', e->>'shift_id', e->>'request_id'], null), false)));
    end if;
  end loop;
  return v;
end $$;
revoke all on function clinic_finance.branch_scope_company(jsonb) from public, anon, authenticated;

do $$
declare
  p record; d text; n int; done text[] := '{}';
  tx text := 'clinic_finance.tax_month(date,text)'; im text := 'clinic_finance.insurance_month(date)';
  dv text := 'liab numeric; withheld numeric;' || E'\nbegin';
  dv2 text := 'liab numeric; withheld numeric; pb uuid[] := clinic_finance.visible_branches(); sd boolean := clinic_finance.sees_default_branch();' || E'\nbegin';
  wp text := 'where kind = ''payroll'' and status = ''approved'' and payload->>''month'' = m::text';
begin
  for p in
    select * from (values
      (tx, E'\n  if not clinic_finance.sees_default_branch() then return jsonb_build_object(''month'', m, ''tax_type'', p_type, ''tax_name'', tt.name, ''liability_account'', tt.liability_account, ''total_due'', 0, ''payroll_withheld'', 0, ''paid_approved'', 0, ''paid_pending'', 0,\n    ''remaining'', 0, ''liability_balance'', 0, ''lines'', ''[]''::jsonb, ''payments'', ''[]''::jsonb); end if;', '', 1),
      (tx, dv, dv2, 1),
      (tx, 'from clinic_people.tax_entries where month = m and tax_type = p_type;', 'from clinic_people.tax_entries where month = m and tax_type = p_type and clinic_finance.person_visible(person_id, pb);', 1),
      (tx, 'join clinic_finance.business_requests b on b.id = p.request_id where p.month = m and p.tax_type = p_type', 'join clinic_finance.business_requests b on b.id = p.request_id where p.month = m and p.tax_type = p_type and sd', 2),
      (tx, 'where l.account = tt.liability_account;', 'where l.account = tt.liability_account and (pb is null or exists (select 1 from clinic_finance.entries e where e.id = l.entry_id and clinic_finance.in_branches(e.branch_id, pb)));', 1),
      (tx, wp, wp || ' and clinic_finance.subject_visible(subject, pb)', 1),
      (tx, 'where t.month = m and t.tax_type = p_type)', 'where t.month = m and t.tax_type = p_type and clinic_finance.in_branches(p.branch_id, pb))', 1),
      (im, E'\n  if not clinic_finance.sees_default_branch() then return jsonb_build_object(''month'', m, ''employee_total'', 0, ''center_total'', 0, ''total_due'', 0, ''payroll_withheld'', 0,\n    ''paid_approved'', 0, ''paid_pending'', 0, ''remaining'', 0, ''liability_balance'', 0, ''lines'', ''[]''::jsonb, ''payments'', ''[]''::jsonb); end if;', '', 1),
      (im, dv, dv2, 1),
      (im, 'from clinic_people.insurance_enrollments where started_on <= me_end and (stopped_on is null or stopped_on >= m);',
           'from clinic_people.insurance_enrollments where started_on <= me_end and (stopped_on is null or stopped_on >= m) and clinic_finance.person_visible(person_id, pb);', 1),
      (im, 'join clinic_finance.business_requests b on b.id = p.request_id where p.month = m', 'join clinic_finance.business_requests b on b.id = p.request_id where p.month = m and sd', 2),
      (im, 'where l.account = ''2143'';', 'where l.account = ''2143'' and (pb is null or exists (select 1 from clinic_finance.entries e where e.id = l.entry_id and clinic_finance.in_branches(e.branch_id, pb)));', 1),
      (im, wp, wp || ' and clinic_finance.subject_visible(subject, pb)', 1),
      (im, 'where i.started_on <= me_end and (i.stopped_on is null or i.stopped_on >= m))', 'where i.started_on <= me_end and (i.stopped_on is null or i.stopped_on >= m) and clinic_finance.in_branches(p.branch_id, pb))', 1)
    ) as t(fn, a, b, expected)
  loop
    if to_regprocedure(p.fn) is null then raise exception 'الدالة % مش موجودة', p.fn; end if;
    d := pg_get_functiondef(p.fn::regprocedure);
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> p.expected then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل %) — راجع', p.fn, n, p.expected; end if;
    if not (p.fn = any(done)) then
      insert into clinic_finance.branch_scope_h2_saved_defs(name, def) values (p.fn, d);
      done := done || p.fn;
    end if;
    execute replace(d, p.a, p.b);
  end loop;
  if cardinality(done) <> 2 then raise exception 'عدد الدوال المعدلة % بدل 2', cardinality(done); end if;
end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.fd_collect('after', x) from unnest(array['accountant','fm','sa_all','sa_sono','gm','cron']) x;
select pg_temp.fd_timing('after');
insert into fd_res(step, ok, detail)
select 'A same output: ' || b.label || ' / ' || b.part, md5(b.body) = md5(a.body), 'md5 ' || md5(b.body) || case when md5(b.body) <> md5(a.body) then ' → ' || md5(a.body) || ' — ' || pg_temp.fd_diff(b.body, a.body) else '' end
  from fd_out b join fd_out a on a.label = b.label and a.part = b.part and a.phase = 'after' where b.phase = 'before' order by b.label, b.part;
insert into fd_res(step, ok, detail)
select 'T timing: accountant snapshot median after ≤ 1.5 × before', a.med <= 1.5 * b.med, 'before ' || b.med || ' ms, after ' || a.med || ' ms'
  from (select percentile_cont(0.5) within group (order by ms) med from fd_time where phase = 'before') b,
       (select percentile_cont(0.5) within group (order by ms) med from fd_time where phase = 'after') a;
-- B. a temp Zamzam employee (triggers / FKs off for the inserts only)
do $z$
declare zm uuid := 'b0000000-0000-4000-8000-000000000002'; sa uuid := (select fp.admin_id from fd_people fp where fp.label = 'sa');
  pid uuid := gen_random_uuid(); m date := date_trunc('month', (now() at time zone 'Africa/Cairo'))::date;
begin
  set local session_replication_role = replica;
  insert into clinic_people.people(id, code, full_name, finance_subject, branch_id, created_by)
    values (pid, 'TEST-ZM-EMP', 'موظف زمزم اختبار مؤقت', 'TEST-ZM-SUBJ', zm, sa);
  insert into clinic_people.tax_entries(person_id, month, tax_type, amount, taxable_base, reference, created_by) values (pid, m, 'salary_income', 400, 4000, 'TEST-ZM-TAX', sa);
  insert into clinic_people.insurance_enrollments(person_id, insurance_type, insurance_number, employee_deduction, center_share, started_on, created_by)
    values (pid, 'اجتماعي', 'TEST-ZM-INS', 150, 250, m - 30, sa);
  insert into clinic_finance.business_requests(id, kind, subject, reference, amount, payload, created_by, token, status)
    values (gen_random_uuid(), 'payroll', 'TEST-ZM-SUBJ', 'TEST-ZM-PAY', 5000, jsonb_build_object('month', m::text, 'tax', 400, 'insurance', 150), sa, gen_random_uuid(), 'approved'),
           (gen_random_uuid(), 'employment', 'TEST-ZM-SUBJ', 'TEST-ZM-EMPL', 5000, '{}'::jsonb, sa, gen_random_uuid(), 'approved');
  set local session_replication_role = origin;
  insert into fd_tmp values ('person', pid);
end $z$;
select pg_temp.fd_collect('zamzam', x) from unnest(array['accountant','sa_sono','gm','sa_all','sa_zamzam','zamzam_gm']) x;
insert into fd_res(step, ok, detail)
select 'B Sono unchanged with a Zamzam employee present: ' || b.label || ' / ' || b.part, md5(b.body) = md5(z.body),
       'md5 ' || md5(b.body) || case when md5(b.body) <> md5(z.body) then ' → ' || md5(z.body) || ' — ' || pg_temp.fd_diff(b.body, z.body) else '' end
  from fd_out b join fd_out z on z.label = b.label and z.part = b.part and z.phase = 'zamzam'
 where b.phase = 'after' and b.label in ('accountant','sa_sono','gm') order by b.label, b.part;
insert into fd_res(step, ok, detail)
select 'B no temp Zamzam employee in: ' || z.label || ' / ' || z.part,
       position('TEST-ZM-' in z.body) = 0 and position('موظف زمزم اختبار مؤقت' in z.body) = 0 and position((select t.id::text from fd_tmp t where t.k = 'person') in z.body) = 0, null
  from fd_out z where z.phase = 'zamzam' and z.label in ('accountant','sa_sono','gm') order by z.label, z.part;
-- C
insert into fd_res(step, ok, detail)
select 'C before the body sa_zamzam had PR C''s empty tax month', (b.body::jsonb->>'total_due')::numeric = 0 and b.body::jsonb->'lines' = '[]'::jsonb, left(b.body, 200)
  from fd_out b where b.phase = 'before' and b.label = 'sa_zamzam' and b.part = 'tax_month' and b.body not like 'ERR %';
insert into fd_res(step, ok, detail)
select 'C ' || z.label || ' / tax month = the temp person only, no payments',
       (select coalesce(array_agg(e->>'code'), '{}') from jsonb_array_elements(z.body::jsonb->'lines') e) = array['TEST-ZM-EMP']
       and (z.body::jsonb->>'total_due')::numeric = 400 and (z.body::jsonb->>'payroll_withheld')::numeric = 400
       and z.body::jsonb->'payments' = '[]'::jsonb and (z.body::jsonb->>'paid_approved')::numeric = 0, left(z.body, 300)
  from fd_out z where z.phase = 'zamzam' and z.label in ('sa_zamzam','zamzam_gm') and z.part = 'tax_month';
insert into fd_res(step, ok, detail)
select 'C ' || z.label || ' / insurance month = the temp person only, no payments',
       (select coalesce(array_agg(e->>'insurance_number'), '{}') from jsonb_array_elements(z.body::jsonb->'lines') e) = array['TEST-ZM-INS']
       and (z.body::jsonb->>'employee_total')::numeric = 150 and (z.body::jsonb->>'center_total')::numeric = 250 and (z.body::jsonb->>'payroll_withheld')::numeric = 150
       and z.body::jsonb->'payments' = '[]'::jsonb, left(z.body, 300)
  from fd_out z where z.phase = 'zamzam' and z.label in ('sa_zamzam','zamzam_gm') and z.part = 'insurance_month';
insert into fd_res(step, ok, detail)
select 'C ' || z.label || ' / snapshot people lists only the temp subject',
       not exists (select 1 from jsonb_array_elements(coalesce(z.body::jsonb->'business_requests', '[]') || coalesce(z.body::jsonb->'employee_balances', '[]')
                     || coalesce(z.body::jsonb->'employment_contracts', '[]')) e where e->>'subject' is distinct from 'TEST-ZM-SUBJ')
       and exists (select 1 from jsonb_array_elements(coalesce(z.body::jsonb->'business_requests', '[]')) e where e->>'subject' = 'TEST-ZM-SUBJ'),
       left(coalesce(z.body::jsonb->>'employee_balances', ''), 200)
  from fd_out z where z.phase = 'zamzam' and z.label = 'sa_zamzam' and z.part = 'snapshot' and z.body not like 'ERR %';
insert into fd_res(step, ok, detail)
select 'C sa_all tax month has the temp line as well as the others', exists (select 1 from jsonb_array_elements(z.body::jsonb->'lines') e where e->>'code' = 'TEST-ZM-EMP')
       and (z.body::jsonb->>'total_due')::numeric = (select (a.body::jsonb->>'total_due')::numeric + 400 from fd_out a where a.phase = 'after' and a.label = 'sa_all' and a.part = 'tax_month'), left(z.body, 200)
  from fd_out z where z.phase = 'zamzam' and z.label = 'sa_all' and z.part = 'tax_month';
select pg_temp.fd_sign('cron');
select n, step, ok, detail from fd_res order by n;
select bool_and(ok) as all_ok, count(*) as steps, count(*) filter (where not ok) as failed from fd_res;
rollback;
