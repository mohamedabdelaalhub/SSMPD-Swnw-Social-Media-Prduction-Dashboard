-- READ-ONLY timing for 20261210150000_finance_branch_scope_a.sql (PR A #1334). ONE transaction, ends in ROLLBACK, nothing kept.
-- Measures public.clinic_finance_snapshot(month start, today, 0) 3x as the super_admin (all branches) and as a plain accountant
-- (Sono only, given inside the txn) BEFORE and AFTER the migration body (copied verbatim from the migration file). Output: one row per
-- label/phase with the 3 timings in ms, the median, and after/before ratio. Rule: if after_median > 1.5 x before_median → optimise first.
-- Two variants, both measured: (a) the data as it is (Sono only); (b) + ONE temp Zamzam collection register (inserted with triggers off
-- via session_replication_role for that insert only, removed before the last (a) run) — the case once Zamzam has treasuries.
-- Order: before (a) → add register → before (b) → migration body → after (b) → remove register → after (a).
begin;
set local statement_timeout = '120s';
create temp table tm_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table tm_res(label text, phase text, run int, ms numeric) on commit drop;
create temp table tm_zm(id uuid) on commit drop;
do $p$
declare acc_admin uuid; acc_uid uuid;
begin
  insert into tm_people select 'sa', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  select xr_a.id, xr_a.user_id into acc_admin, acc_uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'accountant' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if acc_admin is null then raise exception 'no plain accountant'; end if;
  insert into tm_people values ('accountant', acc_admin, acc_uid);
  delete from public.admin_branches where admin_id = acc_admin;
  insert into public.admin_branches(admin_id, branch_id) values (acc_admin, public.default_branch_id());
  delete from public.admin_active_branch where admin_id = (select admin_id from tm_people where label = 'sa');
end $p$;
create function pg_temp.tm_run(p_phase text) returns void language plpgsql as $f$
declare r record; i int; t0 timestamptz; v jsonb;
  t date := (now() at time zone 'Africa/Cairo')::date; f date := date_trunc('month', (now() at time zone 'Africa/Cairo'))::date;
begin
  for r in select * from tm_people order by label loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.user_id::text, true);
    for i in 1..3 loop
      t0 := clock_timestamp();
      v := public.clinic_finance_snapshot(f, t, 0);
      insert into tm_res values (r.label, p_phase, i, round(extract(epoch from clock_timestamp() - t0) * 1000, 1));
    end loop;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $f$;
select pg_temp.tm_run('before (a)');
do $z$
declare g uuid := gen_random_uuid();
begin
  set local session_replication_role = replica;
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, branch_id)
    values (g, 'توقيت مؤقت — تحصيل زمزم', 0, (select admin_id from tm_people where label = 'sa'), 'collection', 'b0000000-0000-4000-8000-000000000002');
  set local session_replication_role = origin;
  insert into tm_zm values (g);
end $z$;
select pg_temp.tm_run('before (b)');
-- >>> migration body (verbatim) >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.branch_scope_a_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.active_branch_id()') is null or to_regprocedure('public.my_branch_ids()') is null
     or to_regprocedure('public.sees_all_branches()') is null or to_regprocedure('public.default_branch_id()') is null
     or to_regprocedure('public.my_admin_id()') is null
  then raise exception 'مكونات الفروع مش موجودة'; end if;
end $$;

create table clinic_finance.branch_scope_a_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.branch_scope_a_saved_defs enable row level security;
revoke all on clinic_finance.branch_scope_a_saved_defs from public, anon, authenticated;

create function clinic_finance.visible_branches() returns uuid[]
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.my_admin_id() is null then null
              when public.active_branch_id() is not null then array[public.active_branch_id()]
              when public.sees_all_branches() then null
              else public.my_branch_ids() end $$;

create function clinic_finance.in_branches(p_branch uuid, p_vis uuid[]) returns boolean
language sql stable as $$
  select p_vis is null or coalesce(p_branch, public.default_branch_id()) = any(p_vis) $$;

create function clinic_finance.branch_visible(p_branch uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.in_branches(p_branch, clinic_finance.visible_branches()) $$;

create function clinic_finance.try_uuid(p text) returns uuid
language sql immutable as $$
  select case when p ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then p::uuid end $$;

-- the ids of every branch-table row OUTSIDE the visible branches, as a jsonb set {id: true}; '{}' when there is none (everybody today).
-- Small for a Sono person (only the other branches' rows); built ONCE per call.
create function clinic_finance.branch_foreign_ids(vis uuid[]) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_object_agg(t.id::text, true), '{}'::jsonb) from (
    select id from clinic_finance.registers where not (branch_id = any(vis))
    union all select id from clinic_finance.shifts where not (branch_id = any(vis))
    union all select id from clinic_finance.requests where not (branch_id = any(vis))
    union all select id from clinic_finance.invoices where not (branch_id = any(vis))
    union all select id from clinic_finance.payments where not (branch_id = any(vis))
    union all select id from clinic_finance.entries where not (branch_id = any(vis))
    union all select id from clinic_finance.treasury_transfers where not (branch_id = any(vis))
    union all select id from clinic_finance.recurring_expenses where not (branch_id = any(vis))) t $$;

-- is this JSON element a row of an invisible branch? its own branch_id decides when it has one; else any of its id keys pointing to a
-- foreign row (register_id / shift_id / from_shift / … / id) hides it. Anything else (accounts, settings, staff, people…) is kept.
create function clinic_finance.json_hidden(e jsonb, vis uuid[], f jsonb) returns boolean
language sql immutable as $$
  select case when jsonb_typeof(e) is distinct from 'object' then false
              when clinic_finance.try_uuid(e->>'branch_id') is not null then not (clinic_finance.try_uuid(e->>'branch_id') = any(vis))
              else coalesce(f ?| array_remove(array[e->>'register_id', e->>'to_register', e->>'shift_id', e->>'from_shift', e->>'to_shift',
                     e->>'closed_shift', e->>'new_shift', e->>'finance_shift_id', e->>'invoice_id', e->>'payment_id', e->>'entry_id',
                     e->>'request_id', e->>'entity_id', e->>'source_id', e->>'id'], null), false) end $$;

-- one list without the hidden elements; the SAME value when nothing is hidden (byte-identical)
create function clinic_finance.json_list_scope(a jsonb, vis uuid[], f jsonb) returns jsonb
language sql immutable as $$
  select case when not exists (select 1 from jsonb_array_elements(a) e where clinic_finance.json_hidden(e, vis, f)) then a
              else (select coalesce(jsonb_agg(e order by o), '[]'::jsonb) from jsonb_array_elements(a) with ordinality t(e, o)
                     where not clinic_finance.json_hidden(e, vis, f)) end $$;

-- the snapshot filter: nobody to hide (no person / sees all / no row outside the visible branches) → untouched. Else every top-level
-- list, every top-level object that is a foreign row (→ null) and every list one level inside a top-level object (the embedded booking
-- snapshot «advance_data».registers / shifts, «financial_reports»…) lose the foreign rows. Set-based, no per-element query.
create function clinic_finance.branch_scope_json(v jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare vis uuid[] := clinic_finance.visible_branches(); f jsonb; k text; x jsonb; k2 text; x2 jsonb; nx jsonb;
begin
  if vis is null or jsonb_typeof(v) is distinct from 'object' then return v; end if;
  f := clinic_finance.branch_foreign_ids(vis);
  if f = '{}'::jsonb then return v; end if;
  for k, x in select key, value from jsonb_each(v) where jsonb_typeof(value) in ('array', 'object') loop
    if jsonb_typeof(x) = 'array' then
      nx := clinic_finance.json_list_scope(x, vis, f);
    elsif clinic_finance.json_hidden(x, vis, f) then
      nx := 'null'::jsonb;
    else
      nx := x;
      for k2, x2 in select key, value from jsonb_each(x) where jsonb_typeof(value) in ('array', 'object') loop
        if jsonb_typeof(x2) = 'array' then nx := jsonb_set(nx, array[k2], clinic_finance.json_list_scope(x2, vis, f));
        elsif clinic_finance.json_hidden(x2, vis, f) then nx := jsonb_set(nx, array[k2], 'null'::jsonb); end if;
      end loop;
    end if;
    if nx is distinct from x then v := jsonb_set(v, array[k], nx); end if;
  end loop;
  return v;
end $$;

revoke all on function clinic_finance.visible_branches(), clinic_finance.in_branches(uuid, uuid[]), clinic_finance.branch_visible(uuid),
  clinic_finance.try_uuid(text), clinic_finance.branch_foreign_ids(uuid[]), clinic_finance.json_hidden(jsonb, uuid[], jsonb),
  clinic_finance.json_list_scope(jsonb, uuid[], jsonb), clinic_finance.branch_scope_json(jsonb) from public, anon, authenticated;

do $$
declare
  p record; d text; n int; done text[] := '{}';
  sb text := 'clinic_finance.snapshot_base(date,date,integer)';
  ov text := 'public.clinic_finance_overview()';
begin
  for p in
    select * from (values
      ('public.clinic_finance_snapshot(date,date,integer)',
        'declare v jsonb := clinic_finance.snapshot_pre_blind_switch(p_from, p_to, p_offset);',
        'declare v jsonb := clinic_finance.branch_scope_json(clinic_finance.snapshot_pre_blind_switch(p_from, p_to, p_offset));', 1),
      (sb, 'reviewer boolean:=clinic_finance.allowed(''review'');v jsonb;',
           'reviewer boolean:=clinic_finance.allowed(''review'');v jsonb;bv uuid[]:=clinic_finance.visible_branches();', 1),
      (sb, 'from clinic_finance.registers r),', 'from clinic_finance.registers r where clinic_finance.in_branches(r.branch_id,bv)),', 1),
      (sb, 'where (reviewer or s.cashier_id=me) and', 'where (reviewer or s.cashier_id=me) and clinic_finance.in_branches(s.branch_id,bv) and', 1),
      (sb, 'where (reviewer or i.created_by=me) and', 'where (reviewer or i.created_by=me) and clinic_finance.in_branches(i.branch_id,bv) and', 1),
      (sb, 'where (reviewer or p.created_by=me) and', 'where (reviewer or p.created_by=me) and clinic_finance.in_branches(p.branch_id,bv) and', 1),
      (sb, 'where (reviewer or r.created_by=me) and', 'where (reviewer or r.created_by=me) and clinic_finance.in_branches(r.branch_id,bv) and', 1),
      (sb, 'left join clinic_finance.entries e on e.id=l.entry_id group by', 'left join clinic_finance.entries e on e.id=l.entry_id and clinic_finance.in_branches(e.branch_id,bv) group by', 1),
      (sb, 'from clinic_finance.entries e where e.business_date between p_from and p_to order by', 'from clinic_finance.entries e where e.business_date between p_from and p_to and clinic_finance.in_branches(e.branch_id,bv) order by', 1),
      (sb, 'where s.cashier_id=me and s.status=''open''),', 'where s.cashier_id=me and s.status=''open'' and clinic_finance.in_branches(s.branch_id,bv)),', 1),
      ('public.clinic_finance_open_drawers()',
        'where x.status = ''open'' and x.is_main and x.cashier_id = me',
        'where x.status = ''open'' and x.is_main and x.cashier_id = me and clinic_finance.branch_visible(r.branch_id)', 1),
      ('public.clinic_finance_open_drawers()',
        'where x.status = ''open'' and not x.is_main',
        'where x.status = ''open'' and not x.is_main and clinic_finance.branch_visible(x.branch_id)', 1),
      ('public.clinic_finance_main_custody(text,jsonb,uuid)',
        'from clinic_finance.main_custody_log l order by l.created_at desc limit 30',
        'from clinic_finance.main_custody_log l where clinic_finance.branch_visible((select g.branch_id from clinic_finance.registers g where g.id = l.register_id)) order by l.created_at desc limit 30', 1),
      ('public.clinic_finance_main_custody(text,jsonb,uuid)',
        'from clinic_finance.main_custody_log l where l.from_admin = me and l.seen_at is null',
        'from clinic_finance.main_custody_log l where l.from_admin = me and l.seen_at is null and clinic_finance.branch_visible((select g.branch_id from clinic_finance.registers g where g.id = l.register_id))', 1),
      ('public.clinic_finance_main_custody(text,jsonb,uuid)',
        'where g.treasury_kind = ''collection'' and g.assigned_to = me',
        'where g.treasury_kind = ''collection'' and g.assigned_to = me and clinic_finance.branch_visible(g.branch_id)', 1),
      ('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)',
        'where (manager or fs.cashier_id=me)',
        'where (manager or fs.cashier_id=me) and clinic_finance.branch_visible(fs.branch_id)', 1),
      ('public.clinic_finance_count_check(text,jsonb)',
        'where c.id in (select value::uuid from jsonb_array_elements_text(coalesce(p_payload->''case_ids'', ''[]''::jsonb)))',
        'where c.id in (select value::uuid from jsonb_array_elements_text(coalesce(p_payload->''case_ids'', ''[]''::jsonb))) and clinic_finance.branch_visible((select x.branch_id from clinic_finance.shifts x where x.id = c.shift_id))', 1),
      ('public.clinic_finance_count_repeat(uuid,jsonb)',
        'if s.cashier_id <> me and not clinic_finance.allowed(''review'') then',
        'if s.cashier_id <> me and (not clinic_finance.allowed(''review'') or not clinic_finance.branch_visible(s.branch_id)) then', 1),
      (ov, E'  reviewer boolean := clinic_finance.allowed(''review'');\n',
           E'  reviewer boolean := clinic_finance.allowed(''review'');\n  bv uuid[] := clinic_finance.visible_branches();\n', 1),
      (ov, 'r.account_code is not null', 'r.account_code is not null and clinic_finance.in_branches(r.branch_id, bv)', 2),
      (ov, 'where l.account in (select code from codes) and e.business_date <= today)',
           'where l.account in (select code from codes) and e.business_date <= today and clinic_finance.in_branches(e.branch_id, bv))', 1),
      (ov, 'where p.created_at >= since', 'where p.created_at >= since and clinic_finance.in_branches(fs.branch_id, bv)', 1),
      (ov, 'where fp.created_at >= since', 'where fp.created_at >= since and clinic_finance.in_branches(fp.branch_id, bv)', 1),
      (ov, 'where a.status = ''received'' and a.created_at >= since', 'where a.status = ''received'' and a.created_at >= since and clinic_finance.in_branches(fs.branch_id, bv)', 1),
      (ov, 'where r.created_at >= since', 'where r.created_at >= since and clinic_finance.in_branches(fs.branch_id, bv)', 1),
      (ov, 'and coalesce(x.reviewed_at, x.created_at) >= since', 'and coalesce(x.reviewed_at, x.created_at) >= since and clinic_finance.in_branches(null, bv)', 1),
      (ov, 'and coalesce(j.created_at, q.created_at) >= since', 'and coalesce(j.created_at, q.created_at) >= since and clinic_finance.in_branches(null, bv)', 1),
      (ov, 'from clinic_finance.requests r where r.status = ''pending''', 'from clinic_finance.requests r where r.status = ''pending'' and clinic_finance.in_branches(r.branch_id, bv)', 1),
      (ov, 'from clinic_finance.doctor_payouts p where p.status = ''pending''',
           'from clinic_finance.doctor_payouts p where p.status = ''pending'' and clinic_finance.in_branches((select x.branch_id from clinic_finance.shifts x where x.id = p.shift_id), bv)', 1),
      (ov, 'where b.kind = ''salary_payment'' and b.status = ''pending''', 'where b.kind = ''salary_payment'' and b.status = ''pending'' and clinic_finance.in_branches(null, bv)', 1),
      (ov, 'where s.kind = ''supplier_payment'' and s.status = ''pending''',
           'where s.kind = ''supplier_payment'' and s.status = ''pending'' and clinic_finance.in_branches((select x.branch_id from clinic_finance.shifts x where x.id = s.shift_id), bv)', 1),
      (ov, 'where a.kind = ''expense'' and e.business_date between', 'where a.kind = ''expense'' and clinic_finance.in_branches(e.branch_id, bv) and e.business_date between', 1),
      (ov, 'from clinic_finance.shifts where status = ''submitted'';', 'from clinic_finance.shifts where status = ''submitted'' and clinic_finance.in_branches(branch_id, bv);', 1),
      (ov, 'from clinic_finance.treasury_transfers where status = ''pending'';', 'from clinic_finance.treasury_transfers where status = ''pending'' and clinic_finance.in_branches(branch_id, bv);', 1),
      (ov, 'from clinic_finance.cash_cases where status <> ''decided'';',
           'from clinic_finance.cash_cases cc where cc.status <> ''decided'' and clinic_finance.in_branches((select x.branch_id from clinic_finance.shifts x where x.id = cc.shift_id), bv);', 1),
      (ov, 'where t.due > 0 and t.due_date < today;', 'where t.due > 0 and t.due_date < today and clinic_finance.in_branches(null, bv);', 1)
    ) as t(fn, a, b, expected)
  loop
    if to_regprocedure(p.fn) is null then raise exception 'الدالة % مش موجودة', p.fn; end if;
    d := pg_get_functiondef(p.fn::regprocedure);
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> p.expected then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل %) — راجع', p.fn, n, p.expected; end if;
    if not (p.fn = any(done)) then
      insert into clinic_finance.branch_scope_a_saved_defs(name, def) values (p.fn, d);
      done := done || p.fn;
    end if;
    execute replace(d, p.a, p.b);
  end loop;
  if cardinality(done) <> 8 then raise exception 'عدد الدوال المعدلة % بدل 8', cardinality(done); end if;
end $$;
notify pgrst, 'reload schema';

-- <<< migration body <<<
select pg_temp.tm_run('after (b)');
do $z$ begin
  set local session_replication_role = replica;
  delete from clinic_finance.registers where id in (select id from tm_zm);
  set local session_replication_role = origin;
end $z$;
select pg_temp.tm_run('after (a)');
select b.label, b.variant,
       (select string_agg(ms::text, ' / ' order by run) from tm_res x where x.label = b.label and x.phase = 'before ' || b.variant) as before_ms,
       (select string_agg(ms::text, ' / ' order by run) from tm_res x where x.label = b.label and x.phase = 'after ' || b.variant) as after_ms,
       b.med as before_median, a.med as after_median, round((a.med / nullif(b.med,0))::numeric, 2) as ratio,
       (a.med <= 1.5 * b.med) as ok_under_1_5x
  from (select label, substr(phase, 8) variant, percentile_cont(0.5) within group (order by ms) as med from tm_res where phase like 'before %' group by label, phase) b
  join (select label, substr(phase, 7) variant, percentile_cont(0.5) within group (order by ms) as med from tm_res where phase like 'after %' group by label, phase) a using (label, variant)
 order by b.variant, b.label;
rollback;
