-- Finance branch separation / H2 — payroll, income tax and social insurance per EMPLOYEE branch (owner 2026-12-10: «سونو وزمزم كيانين
-- منفصلين تماما» / «عايز الفصل يبقي آمن تماما»; answers relayed by main chat 8: one primary branch per person, «مرتبه كله عليه»;
-- «ضرايب وتأمينات زمزم بتتدفع لوحدها باسم زمزم ككيان منفصل»). READ paths only. Needs PR C (20261210430000) and H1
-- (20261210520000, clinic_people.people.branch_id).
-- PR C showed every payroll / tax / insurance read EMPTY to a viewer who does not see Sono (no employee → branch link then). With H1
-- every person has a primary branch, so now:
--   * a row of a person belongs to that person's branch; a row with no person (no subject match) stays the default branch's (Sono);
--   * EVERY scoped viewer (Sono people included) sees only the visible branches' people: a Zamzam employee's tax line, insurance line,
--     payroll request, balance or contract never reaches a Sono screen, and the Zamzam view shows Zamzam's own people;
--   * statutory payments (tax_payments / insurance_payments) carry no branch until H3 → they stay Sono's (a non-Sono viewer: none, 0);
--   * the liability balance (2142… / 2143) is summed over the visible branches' entries only (entries.branch_id).
--   For anybody who sees everything (cron, «كل الفروع») nothing changes; for a Sono viewer with no other-branch person (today) the
--   outputs are byte-identical (the filters keep every row; the new snapshot helper returns its input unchanged).
-- Patched (exact anchors, counts checked, previous bodies saved for the rollback):
--   clinic_finance.tax_month: PR C's «0 for a non-Sono viewer» block removed; due / lines by the person's branch; payroll_withheld by the
--     payroll subject's person branch; payments and paid_* only for a viewer who sees Sono; liability_balance from visible entries;
--   clinic_finance.insurance_month: the same (employee / center totals and lines by the person's branch);
--   clinic_finance.branch_scope_company (PR C's snapshot helper, replaced whole — saved for the rollback): business_requests,
--     employee_balances and employment_contracts are no longer emptied for a non-Sono viewer; clinic_finance.branch_scope_people filters
--     them by person branch for every scoped viewer, and drops the hidden people's payroll / advance rows from «audit» and
--     «disbursements»; a non-Sono viewer's audit / disbursements also keep its own people's requests.
-- New: clinic_finance.person_visible(uuid, uuid[]), clinic_finance.subject_visible(text, uuid[]), clinic_finance.branch_scope_people(jsonb, uuid[]).
-- Not here: payroll / statutory payments stamped and paid per branch (H3); HR's own payroll screens (HR chat).
-- Rollback: supabase/rollbacks/20261210700000_finance_branch_scope_h2.rollback.sql — live dry-run: tests/finance-branch-scope-h2-live-rollback.sql
begin;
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
commit;
