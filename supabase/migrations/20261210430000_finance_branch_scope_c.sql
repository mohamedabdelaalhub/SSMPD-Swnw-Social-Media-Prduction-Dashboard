-- Finance branch separation / PR C — payroll, suppliers, bank, claims, month-end, expenses claims, tax / insurance months (owner
-- 2026-12-10: «عايز فصل تام بين الفروع وموظفي فرع مايشوفوش تفاصيل الفرع التاني» … «عايز الفصل يبقي آمن تماما»; the patient archive is
-- per branch). READ paths only. Needs PR A (20261210150000) and PR B (20261210160000).
-- These reads carry money or people with NO branch of their own (payroll requests, employees, suppliers and their balances, bank
-- statements, claim tracking, month-end parties, the partner's expenses file, tax / social insurance months). Today all of it is the
-- default branch's (Sono), and by the rule of PR A a row with no branch counts as Sono. So:
--   * a person who sees Sono (Sono staff, super_admin / financial_manager on «كل الفروع» or on Sono, cron): NOTHING changes
--     (byte-identical, the patched code returns before touching anything);
--   * a person who does not see Sono (a Zamzam-only person, or the owner / FM with «زمزم» picked) gets those reads EMPTY: empty lists,
--     and whole screens that are Sono's come back as an empty view (same keys, lists [], numbers 0, ids null), never Sono's details.
-- Where the rows DO have a branch (insurance / entity claims → their finance invoice), they are filtered by it for EVERY scoped viewer,
-- Sono people included (a Zamzam claim never reaches a Sono screen, also not inside the snapshot's claim lists / insurer aging sums).
-- Patched (exact anchors, counts checked, previous bodies saved for the rollback):
--   public.clinic_finance_snapshot: the PR A body + clinic_finance.branch_scope_company → for a non-Sono viewer: payroll
--     (business_requests, employee_balances, employment_contracts), suppliers (suppliers, supplier_actions, supplier_invoices,
--     stock_receipts, purchase_orders), bank (bank_statements, bank_unmatched, pos_settlements), journals (manual_batches,
--     journal_corrections, journal_drafts), assets (fixed_assets, legacy_assets), channels (channel_allocations, channel_payables),
--     doctor_allocations → [], financial_reports removed (as for a person without the books); «audit» and «disbursements» keep only rows
--     that point to a visible branch row; and for EVERY scoped viewer (clinic_finance.branch_scope_claims) the claim lists
--     (insurance_claims, claim_tracking, insurance_actions) lose the claims of an invisible branch's invoice and «insurance_aging» is summed
--     again without them;
--   clinic_finance.tax_month / clinic_finance.insurance_month (via the public wrappers): a non-Sono viewer gets the month with 0 and no
--     lines / payments;
--   public.clinic_finance_month_end (statement / lines / platforms / audits / audit_preview) and public.clinic_finance_expenses_claims
--     (overview / claim_audit): a non-Sono viewer gets the empty view (clinic_finance.branch_blank of the same answer; the permission
--     checks inside still refuse who was refused before); every write action and my_items untouched;
--   public.entity_claims_workspace (totals / invoices / batches) and public.insurance_claims_workspace (claims): only the claims whose
--     finance invoice is on a visible branch (patient names included).
-- Not here: payroll / tax / insurance per branch for Zamzam's own staff (needs an employee → branch link; HR), doctor balances
-- (claude/doctor-balance-per-branch), reception visits (Reception chat), insurance_workspace (contracts / price lists: company master
-- data, no patient or money row).
-- Rollback: supabase/rollbacks/20261210430000_finance_branch_scope_c.rollback.sql — live dry-run: tests/finance-branch-scope-c-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.branch_scope_c_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.branch_scope_a_saved_defs') is null or to_regclass('clinic_finance.branch_scope_b_saved_defs') is null
  then raise exception 'طبّق 20261210150000_finance_branch_scope_a و 20261210160000_finance_branch_scope_b الأول'; end if;
end $$;

create table clinic_finance.branch_scope_c_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.branch_scope_c_saved_defs enable row level security;
revoke all on clinic_finance.branch_scope_c_saved_defs from public, anon, authenticated;

-- does the signed-in person see the default branch (Sono)? true for no person (cron), for «كل الفروع», for Sono staff
create function clinic_finance.sees_default_branch() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.in_branches(null, clinic_finance.visible_branches()) $$;

-- the insurance-claim lists of the snapshot carry the claim id (claim_tracking / insurance_claims) or claim_id (insurance_actions) but not
-- always the invoice, and «insurance_aging» is a sum per insurer: for ANY scoped viewer (vis not null) the claims of an invisible
-- branch's invoice are dropped and the aging groups they touched are summed again without them (same rule as the snapshot: due > 0,
-- lateness from the last follow-up). Nothing foreign → the SAME value (byte-identical).
create function clinic_finance.branch_scope_claims(v jsonb, vis uuid[]) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare fc jsonb; k text; ik text; ag jsonb;
begin
  if vis is null or jsonb_typeof(v) is distinct from 'object' then return v; end if;
  select coalesce(jsonb_object_agg(c.id::text, true), '{}'::jsonb) into fc
    from clinic_finance.insurance_claims c join clinic_finance.invoices i on i.id = c.invoice_id
   where not (coalesce(i.branch_id, public.default_branch_id()) = any(vis));
  if fc = '{}'::jsonb then return v; end if;
  foreach k in array array['insurance_claims', 'claim_tracking', 'insurance_actions'] loop
    ik := case when k = 'insurance_actions' then 'claim_id' else 'id' end;
    if jsonb_typeof(v->k) = 'array' and exists (select 1 from jsonb_array_elements(v->k) e where fc ? coalesce(e->>ik, '')) then
      v := jsonb_set(v, array[k], (select coalesce(jsonb_agg(e order by o), '[]'::jsonb) from jsonb_array_elements(v->k) with ordinality t(e, o)
        where not (fc ? coalesce(e->>ik, ''))));
    end if;
  end loop;
  if jsonb_typeof(v->'insurance_aging') = 'array' and v->'insurance_aging' <> '[]'::jsonb then
    with z as (
      select c.id, c.insurer, clinic_finance.claim_due(c.id) due,
             greatest(0, current_date - coalesce((select f.due_date from clinic_finance.claim_followups f where f.claim_id = c.id order by f.created_at desc, f.id desc limit 1),
                                                 (c.created_at at time zone 'Africa/Cairo')::date)) days_late
        from clinic_finance.insurance_claims c
       where exists (select 1 from clinic_finance.insurance_claims c2 where fc ? c2.id::text and c2.insurer is not distinct from c.insurer)),
    b as (select z.id, z.insurer, z.due, case when z.days_late = 0 then 'غير متأخر' when z.days_late <= 30 then '1–30' when z.days_late <= 60 then '31–60'
                 when z.days_late <= 90 then '61–90' else 'أكثر من 90' end bucket from z where z.due > 0),
    hit as (select distinct b.insurer, b.bucket from b where fc ? b.id::text),
    kept as (select b.insurer, b.bucket, sum(b.due) amount, count(*) claims from b where not (fc ? b.id::text) group by b.insurer, b.bucket)
    select coalesce(jsonb_agg(case when h.hit then t.e || jsonb_build_object('amount', kp.amount, 'claims', kp.claims) else t.e end order by t.o)
                      filter (where not h.hit or kp.claims is not null), '[]'::jsonb) into ag
      from jsonb_array_elements(v->'insurance_aging') with ordinality t(e, o)
      cross join lateral (select exists (select 1 from hit where hit.insurer is not distinct from t.e->>'insurer' and hit.bucket = t.e->>'bucket') hit) h
      left join kept kp on h.hit and kp.insurer is not distinct from t.e->>'insurer' and kp.bucket = t.e->>'bucket';
    if ag is distinct from v->'insurance_aging' then v := jsonb_set(v, '{insurance_aging}', ag); end if;
  end if;
  return v;
end $$;

-- a screen that is Sono's, for a person who does not see Sono: the same keys, every list empty, every number 0, every id null
-- (flags, dates and words stay) — an empty view, not a refusal
create function clinic_finance.branch_blank(v jsonb) returns jsonb
language sql immutable as $$
  select case jsonb_typeof(v)
    when 'array' then '[]'::jsonb
    when 'number' then '0'::jsonb
    when 'string' then case when clinic_finance.try_uuid(v #>> '{}') is not null then 'null'::jsonb else v end
    when 'object' then (select coalesce(jsonb_object_agg(e.key, clinic_finance.branch_blank(e.value)), '{}'::jsonb) from jsonb_each(v) e)
    else v end $$;

-- the snapshot for a person who does not see Sono: the lists of rows without a branch of their own (all Sono's today) are emptied,
-- «audit» / «disbursements» keep only rows pointing to a visible branch row. A person who sees Sono: untouched.
create function clinic_finance.branch_scope_company(v jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare vis uuid[]; vids jsonb; k text;
begin
  if jsonb_typeof(v) is distinct from 'object' then return v; end if;
  vis := clinic_finance.visible_branches();
  v := clinic_finance.branch_scope_claims(v, vis);
  if clinic_finance.sees_default_branch() then return v; end if;
  foreach k in array array['business_requests','employee_balances','employment_contracts','suppliers','supplier_actions','supplier_invoices',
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
    union all select id from clinic_finance.doctor_payouts where branch_id = any(vis)) t;
  foreach k in array array['audit','disbursements'] loop
    if jsonb_typeof(v->k) = 'array' then
      v := jsonb_set(v, array[k], (select coalesce(jsonb_agg(e order by o), '[]'::jsonb) from jsonb_array_elements(v->k) with ordinality t(e, o)
        where coalesce(clinic_finance.try_uuid(e->>'branch_id') = any(vis), false)
           or coalesce(vids ?| array_remove(array[e->>'id', e->>'entity_id', e->>'shift_id', e->>'request_id'], null), false)));
    end if;
  end loop;
  return v;
end $$;

revoke all on function clinic_finance.sees_default_branch(), clinic_finance.branch_scope_claims(jsonb, uuid[]), clinic_finance.branch_blank(jsonb),
  clinic_finance.branch_scope_company(jsonb) from public, anon, authenticated;

do $$
declare
  p record; d text; n int; done text[] := '{}';
  ec text := 'public.entity_claims_workspace(uuid,date,date,text)';
  -- a read of a Sono screen by a person who does not see Sono: the function answers itself once (a transaction-local flag stops the
  -- second turn; an error rolls the flag back with its subtransaction) and the answer goes out blank (clinic_finance.branch_blank)
  bl text := E'  if p_action in (''statement'', ''lines'', ''platforms'', ''audits'', ''audit_preview'') and not clinic_finance.sees_default_branch()\n'
    || E'     and coalesce(current_setting(''clinic_finance.branch_blank'', true), '''') <> ''on'' then\n'
    || E'    perform set_config(''clinic_finance.branch_blank'', ''on'', true);\n'
    || E'    @R@ := clinic_finance.branch_blank(public.clinic_finance_month_end(p_action, p));\n'
    || E'    perform set_config(''clinic_finance.branch_blank'', '''', true);\n'
    || E'    return @R@;\n  end if;\n';
begin
  for p in
    select * from (values
      ('public.clinic_finance_snapshot(date,date,integer)',
        'declare v jsonb := clinic_finance.branch_scope_json(clinic_finance.snapshot_pre_blind_switch(p_from, p_to, p_offset));',
        'declare v jsonb := clinic_finance.branch_scope_company(clinic_finance.branch_scope_json(clinic_finance.snapshot_pre_blind_switch(p_from, p_to, p_offset)));', 1),
      ('clinic_finance.tax_month(date,text)',
        'select * into tt from clinic_finance.tax_types where code = p_type and active; if not found then raise exception ''نوع الضريبة غير متاح''; end if;',
        'select * into tt from clinic_finance.tax_types where code = p_type and active; if not found then raise exception ''نوع الضريبة غير متاح''; end if;'
          || E'\n  if not clinic_finance.sees_default_branch() then return jsonb_build_object(''month'', m, ''tax_type'', p_type, ''tax_name'', tt.name, ''liability_account'', tt.liability_account, ''total_due'', 0, ''payroll_withheld'', 0, ''paid_approved'', 0, ''paid_pending'', 0,\n    ''remaining'', 0, ''liability_balance'', 0, ''lines'', ''[]''::jsonb, ''payments'', ''[]''::jsonb); end if;', 1),
      ('clinic_finance.insurance_month(date)',
        'then raise exception ''ليس لديك صلاحية لهذه العملية المالية'' using errcode = ''42501''; end if;',
        'then raise exception ''ليس لديك صلاحية لهذه العملية المالية'' using errcode = ''42501''; end if;'
          || E'\n  if not clinic_finance.sees_default_branch() then return jsonb_build_object(''month'', m, ''employee_total'', 0, ''center_total'', 0, ''total_due'', 0, ''payroll_withheld'', 0,\n    ''paid_approved'', 0, ''paid_pending'', 0, ''remaining'', 0, ''liability_balance'', 0, ''lines'', ''[]''::jsonb, ''payments'', ''[]''::jsonb); end if;', 1),
      ('public.clinic_finance_month_end(text,jsonb)',
        E'  p := coalesce(p, ''{}''::jsonb);\n',
        E'  p := coalesce(p, ''{}''::jsonb);\n' || replace(bl, '@R@', 'r'), 1),
      ('public.clinic_finance_expenses_claims(text,jsonb)',
        E'\n  if p_action = ''overview'' then\n',
        E'\n' || replace(replace(replace(bl, '@R@', 'res'), 'clinic_finance_month_end', 'clinic_finance_expenses_claims'),
          '(''statement'', ''lines'', ''platforms'', ''audits'', ''audit_preview'')', '(''overview'', ''claim_audit'')') || E'  if p_action = ''overview'' then\n', 1),
      (ec, 'totals jsonb;begin', 'totals jsonb;bv uuid[]:=clinic_finance.visible_branches();begin', 1),
      (ec, 'where (clinic_finance.allowed(''review'') or x.created_by=me) and (p_entity is null or x.entity_id=p_entity) and',
           'where (clinic_finance.allowed(''review'') or x.created_by=me) and clinic_finance.in_branches(i.branch_id,bv) and (p_entity is null or x.entity_id=p_entity) and', 2),
      (ec, 'where (clinic_finance.allowed(''review'') or b.created_by=me) and (p_entity is null or b.entity_id=p_entity) and',
           'where (clinic_finance.allowed(''review'') or b.created_by=me) and clinic_finance.in_branches((select i2.branch_id from clinic_finance.entity_claim_batch_lines bl join clinic_finance.insurance_claims c2 on c2.id=bl.claim_id join clinic_finance.invoices i2 on i2.id=c2.invoice_id where bl.batch_id=b.id limit 1),bv) and (p_entity is null or b.entity_id=p_entity) and', 1),
      ('public.insurance_claims_workspace(uuid)',
        'where c.status<>''cancelled'' and (p_contract is null or c.contract_id=p_contract)',
        'where c.status<>''cancelled'' and clinic_finance.branch_visible((select i.branch_id from clinic_finance.invoices i where i.id=c.invoice_id)) and (p_contract is null or c.contract_id=p_contract)', 1)
    ) as t(fn, a, b, expected)
  loop
    if to_regprocedure(p.fn) is null then raise exception 'الدالة % مش موجودة', p.fn; end if;
    d := pg_get_functiondef(p.fn::regprocedure);
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> p.expected then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل %) — راجع', p.fn, n, p.expected; end if;
    if not (p.fn = any(done)) then
      insert into clinic_finance.branch_scope_c_saved_defs(name, def) values (p.fn, d);
      done := done || p.fn;
    end if;
    execute replace(d, p.a, p.b);
  end loop;
  if cardinality(done) <> 7 then raise exception 'عدد الدوال المعدلة % بدل 7', cardinality(done); end if;
end $$;
notify pgrst, 'reload schema';

commit;
