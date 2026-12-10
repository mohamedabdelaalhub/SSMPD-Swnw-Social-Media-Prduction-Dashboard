-- Live dry-run for 20261210430000_finance_branch_scope_c.sql (finance branch separation, PR C — payroll, suppliers, bank, claims,
-- month-end, expenses claims, tax / insurance months; owner 2026-12-10 «عايز فصل تام بين الفروع …» / «عايز الفصل يبقي آمن تماما»).
-- Needs PR A + PR B live. ONE transaction ending in ROLLBACK, run as postgres. The migration body is copied verbatim between the
-- markers (tests/finance-branch-scope-c-sql.cjs checks it).
-- Real accounts: first super_admin (no «Admin Test»), first financial_manager, a plain accountant (admin_branches = Sono inside the
-- transaction), the general_manager (a scoped reviewer): «gm» = Sono only, «zamzam_gm» = the same person with admin_branches = Zamzam;
-- «sa_all» / «sa_sono» / «sa_zamzam» = the super_admin with no branch / Sono / Zamzam picked; cron = no claims.
-- Outputs: tax month, insurance month, month-end statement / platforms / audits, expenses overview, entity claims, insurance claims, snapshot.
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   A. md5 of every output the SAME before and after the body for accountant, FM, sa_all, sa_sono, gm, cron.
--   B. temp Zamzam patient claim (invoice + entity invoice + insurance claim + a claim action): accountant, sa_sono, gm still
--      byte-identical, no temp id / patient name / reference / insurer (the snapshot's claim_tracking, insurance_actions and insurer aging
--      included). A failing A / B step names the differing keys in «detail».
--   C. sa_zamzam and zamzam_gm: tax / insurance month 0 with no lines; month-end an EMPTY view (lists [], numbers 0, no id — not a
--      refusal); expenses overview an empty view (sa) / still refused (gm, not an owner); snapshot payroll / suppliers / bank lists
--      empty, no financial_reports, claim lists + insurer aging only the temp Zamzam claim; claims = the temp Zamzam one only.
--      Before the body, sa_zamzam saw Sono's payroll requests (proves the change).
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
  if to_regclass('clinic_finance.branch_scope_b_saved_defs') is null then raise exception 'PR A + PR B must be live first'; end if;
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
    (p_phase, p_label, 'month_end_statement', pg_temp.fd_call('select public.clinic_finance_month_end(''statement'', ''{}''::jsonb)')),
    (p_phase, p_label, 'month_end_platforms', pg_temp.fd_call('select public.clinic_finance_month_end(''platforms'', ''{}''::jsonb)')),
    (p_phase, p_label, 'month_end_audits', pg_temp.fd_call('select public.clinic_finance_month_end(''audits'', ''{}''::jsonb)')),
    (p_phase, p_label, 'expenses_overview', pg_temp.fd_call('select public.clinic_finance_expenses_claims(''overview'', ''{}''::jsonb)')),
    -- «contracts» is ordered by created_at only and live has ties (contracts made in one transaction), so its row order is not stable
    -- between two calls; it is compared as a set (sorted by id). Not touched by the migration or the fixture; every other key as is.
    (p_phase, p_label, 'entity_claims', pg_temp.fd_call(format('select v || jsonb_build_object(''contracts'', (select coalesce(jsonb_agg(e order by e->>''id''), ''[]''::jsonb)
       from jsonb_array_elements(v->''contracts'') e)) from (select public.entity_claims_workspace(null, %L::date, %L::date, null) v) q', f, t))),
    (p_phase, p_label, 'insurance_claims', pg_temp.fd_call('select public.insurance_claims_workspace(null)')),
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
-- B. temp Zamzam patient claim (triggers / FKs off for the inserts only)
do $z$
declare zm uuid := 'b0000000-0000-4000-8000-000000000002'; sa uuid := (select fp.admin_id from fd_people fp where fp.label = 'sa');
  i uuid := gen_random_uuid(); c uuid := gen_random_uuid();
begin
  set local session_replication_role = replica;
  insert into clinic_finance.invoices(id, reference, patient_ref, description, amount, created_by, token, branch_id)
    values (i, 'TEST-ZM-INV-' || i::text, 'مريض زمزم اختبار مؤقت', 'اختبار مؤقت زمزم', 100, sa, gen_random_uuid(), zm);
  insert into clinic_finance.entity_service_invoices(invoice_id, visit_id, service_id, contract_id, entity_id, service_date, snapshot, request_payload, created_by, token)
    values (i, gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), coalesce((select e.id from public.contracting_entities e order by e.id limit 1), gen_random_uuid()),
            (now() at time zone 'Africa/Cairo')::date, jsonb_build_object('patient_name', 'مريض زمزم اختبار مؤقت', 'patient_total', 100), '{}'::jsonb, sa, gen_random_uuid());
  insert into clinic_finance.insurance_claims(id, invoice_id, reference, insurer, amount, created_by, token)
    values (c, i, 'TEST-ZM-CL-' || c::text, 'اختبار مؤقت', 100, sa, gen_random_uuid());
  insert into clinic_finance.insurance_actions(claim_id, kind, amount, reference, reason, created_by, token, payload)
    values (c, 'resubmit', 0, 'TEST-ZM-ACT-' || c::text, 'اختبار مؤقت', sa, gen_random_uuid(), '{}'::jsonb);
  set local session_replication_role = origin;
  insert into fd_tmp values ('invoice', i), ('claim', c);
end $z$;
select pg_temp.fd_collect('zamzam', x) from unnest(array['accountant','sa_sono','gm','sa_zamzam','zamzam_gm']) x;
insert into fd_res(step, ok, detail)
select 'B Sono unchanged with a Zamzam claim present: ' || b.label || ' / ' || b.part, md5(b.body) = md5(z.body),
       'md5 ' || md5(b.body) || case when md5(b.body) <> md5(z.body) then ' → ' || md5(z.body) || ' — ' || pg_temp.fd_diff(b.body, z.body) else '' end
  from fd_out b join fd_out z on z.label = b.label and z.part = b.part and z.phase = 'zamzam'
 where b.phase = 'before' and b.label in ('accountant','sa_sono','gm') order by b.label, b.part;
insert into fd_res(step, ok, detail)
select 'B no temp Zamzam id / patient name in: ' || z.label || ' / ' || z.part,
       not exists (select 1 from fd_tmp t where position(t.id::text in z.body) > 0) and position('مريض زمزم اختبار مؤقت' in z.body) = 0
       and position('TEST-ZM-' in z.body) = 0 and position('اختبار مؤقت' in z.body) = 0,
       (select string_agg(t.k, ', ') from fd_tmp t where position(t.id::text in z.body) > 0)
  from fd_out z where z.phase = 'zamzam' and z.label in ('accountant','sa_sono','gm') order by z.label, z.part;
-- C. non-Sono viewers
insert into fd_res(step, ok, detail)
select 'C before the body sa_zamzam saw Sono payroll requests', jsonb_array_length(coalesce(b.body::jsonb->'business_requests', '[]')) > 0, null
  from fd_out b where b.phase = 'before' and b.label = 'sa_zamzam' and b.part = 'snapshot';
insert into fd_res(step, ok, detail)
select 'C ' || z.label || ' / tax month: 0 and no lines', (z.body::jsonb->>'total_due')::numeric = 0 and z.body::jsonb->'lines' = '[]'::jsonb and z.body::jsonb->'payments' = '[]'::jsonb, left(z.body, 200)
  from fd_out z where z.phase = 'zamzam' and z.label in ('sa_zamzam','zamzam_gm') and z.part = 'tax_month' and z.body not like 'ERR %';
insert into fd_res(step, ok, detail)
select 'C ' || z.label || ' / insurance month: 0 and no lines', (z.body::jsonb->>'total_due')::numeric = 0 and z.body::jsonb->'lines' = '[]'::jsonb, left(z.body, 200)
  from fd_out z where z.phase = 'zamzam' and z.label in ('sa_zamzam','zamzam_gm') and z.part = 'insurance_month' and z.body not like 'ERR %';
insert into fd_res(step, ok, detail)
select 'C ' || z.label || ' / ' || z.part || ': an empty view (not a refusal): lists [], numbers 0, no id', pg_temp.fd_blank(z.body), left(z.body, 300)
  from fd_out z where z.phase = 'zamzam' and z.label in ('sa_zamzam','zamzam_gm') and z.part in ('month_end_statement','month_end_platforms','month_end_audits')
union all
select 'C sa_zamzam / expenses overview: an empty view (not a refusal)', pg_temp.fd_blank(z.body), left(z.body, 300)
  from fd_out z where z.phase = 'zamzam' and z.label = 'sa_zamzam' and z.part = 'expenses_overview'
union all
select 'C zamzam_gm / expenses overview: still refused to a non-owner (as before)', z.body like 'ERR 42501%', left(z.body, 200)
  from fd_out z where z.phase = 'zamzam' and z.label = 'zamzam_gm' and z.part = 'expenses_overview'
union all
select 'C before the body sa_zamzam saw Sono month-end platforms (proves the change)', not pg_temp.fd_blank(b.body), left(b.body, 120)
  from fd_out b where b.phase = 'before' and b.label = 'sa_zamzam' and b.part = 'month_end_platforms';
insert into fd_res(step, ok, detail)
select 'C ' || z.label || ' / snapshot: payroll, suppliers, bank lists empty, no financial_reports',
       coalesce(z.body::jsonb->'business_requests', '[]') = '[]' and coalesce(z.body::jsonb->'employee_balances', '[]') = '[]'
       and coalesce(z.body::jsonb->'employment_contracts', '[]') = '[]' and coalesce(z.body::jsonb->'suppliers', '[]') = '[]'
       and coalesce(z.body::jsonb->'bank_unmatched', '[]') = '[]' and not (z.body::jsonb ? 'financial_reports'), null
  from fd_out z where z.phase = 'zamzam' and z.label in ('sa_zamzam','zamzam_gm') and z.part = 'snapshot' and z.body not like 'ERR %';
insert into fd_res(step, ok, detail)
select 'C ' || z.label || ' / snapshot claim lists: only the temp Zamzam claim, aging only its sum',
       not exists (select 1 from jsonb_array_elements(coalesce(z.body::jsonb->'claim_tracking', '[]')) e where e->>'id' is distinct from (select t.id::text from fd_tmp t where t.k = 'claim'))
       and not exists (select 1 from jsonb_array_elements(coalesce(z.body::jsonb->'insurance_claims', '[]')) e where e->>'id' is distinct from (select t.id::text from fd_tmp t where t.k = 'claim'))
       and not exists (select 1 from jsonb_array_elements(coalesce(z.body::jsonb->'insurance_actions', '[]')) e where e->>'claim_id' is distinct from (select t.id::text from fd_tmp t where t.k = 'claim'))
       and not exists (select 1 from jsonb_array_elements(coalesce(z.body::jsonb->'insurance_aging', '[]')) e where e->>'insurer' is distinct from 'اختبار مؤقت'),
       left(coalesce(z.body::jsonb->>'insurance_aging', ''), 200)
  from fd_out z where z.phase = 'zamzam' and z.label in ('sa_zamzam','zamzam_gm') and z.part = 'snapshot' and z.body not like 'ERR %';
insert into fd_res(step, ok, detail)
select 'C ' || z.label || ' / insurance claims = the temp Zamzam claim only',
       (select coalesce(array_agg(e->>'id'), '{}') from jsonb_array_elements(z.body::jsonb->'claims') e) = array[(select t.id::text from fd_tmp t where t.k = 'claim')], left(z.body, 200)
  from fd_out z where z.phase = 'zamzam' and z.label in ('sa_zamzam','zamzam_gm') and z.part = 'insurance_claims' and z.body not like 'ERR %';
insert into fd_res(step, ok, detail)
select 'C ' || z.label || ' / entity claims = the temp Zamzam invoice only',
       (select coalesce(array_agg(e->>'invoice_id'), '{}') from jsonb_array_elements(z.body::jsonb->'invoices') e) = array[(select t.id::text from fd_tmp t where t.k = 'invoice')], left(z.body, 200)
  from fd_out z where z.phase = 'zamzam' and z.label in ('sa_zamzam','zamzam_gm') and z.part = 'entity_claims' and z.body not like 'ERR %';
select pg_temp.fd_sign('cron');
select n, step, ok, detail from fd_res order by n;
select bool_and(ok) as all_ok, count(*) as steps, count(*) filter (where not ok) as failed from fd_res;
rollback;
