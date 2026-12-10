-- READ-ONLY timing for 20261210150000_finance_branch_scope_a.sql (PR A #1334). ONE transaction, ends in ROLLBACK, nothing kept.
-- Measures public.clinic_finance_snapshot(month start, today, 0) 3x as the super_admin (all branches) and as a plain accountant
-- (Sono only, given inside the txn) BEFORE and AFTER the migration body (copied verbatim from the migration file). Output: one row per
-- label/phase with the 3 timings in ms, the median, and after/before ratio. Rule: if after_median > 1.5 x before_median → optimise first.
begin;
set local statement_timeout = '120s';
create temp table tm_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table tm_res(label text, phase text, run int, ms numeric) on commit drop;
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
select pg_temp.tm_run('before');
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

-- id → branch of every branch-table row whose id appears anywhere in a JSON value: ONE pass over the text, ONE query per table
create function clinic_finance.branch_map(v jsonb) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with ids as (select distinct m[1]::uuid id from regexp_matches(v::text, '([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})', 'g') m)
  select coalesce(jsonb_object_agg(t.id::text, t.branch_id), '{}'::jsonb) from (
    select r.id, r.branch_id from clinic_finance.registers r join ids using (id)
    union all select x.id, x.branch_id from clinic_finance.shifts x join ids using (id)
    union all select x.id, x.branch_id from clinic_finance.requests x join ids using (id)
    union all select x.id, x.branch_id from clinic_finance.invoices x join ids using (id)
    union all select x.id, x.branch_id from clinic_finance.payments x join ids using (id)
    union all select x.id, x.branch_id from clinic_finance.entries x join ids using (id)
    union all select x.id, x.branch_id from clinic_finance.treasury_transfers x join ids using (id)
    union all select x.id, x.branch_id from clinic_finance.recurring_expenses x join ids using (id)) t
  where t.branch_id is not null $$;

-- the branch of a JSON element: its own branch_id, else the branch (from the map) of the first branch-table row one of its id keys
-- points to; null = not a branch-table row (kept everywhere)
create function clinic_finance.json_row_branch(x jsonb, m jsonb) returns uuid
language plpgsql immutable as $$
declare k text; u text; b uuid;
begin
  if jsonb_typeof(x) is distinct from 'object' then return null; end if;
  b := clinic_finance.try_uuid(x->>'branch_id');
  if b is not null then return b; end if;
  foreach k in array array['register_id','to_register','shift_id','from_shift','to_shift','closed_shift','new_shift','finance_shift_id',
                           'invoice_id','payment_id','entry_id','request_id','entity_id','source_id','id'] loop
    u := x->>k;
    if u is not null and m ? u then return (m->>u)::uuid; end if;
  end loop;
  return null;
end $$;

-- walks a finance JSON value: in every list (at any depth up to 4) an element that is a row of an invisible branch is removed, and a
-- nested object that is such a row becomes null; everything else is kept and walked. Nothing changed → the same value (byte-identical).
create function clinic_finance.branch_scope_walk(v jsonb, vis uuid[], m jsonb, depth int) returns jsonb
language plpgsql immutable as $$
declare k text; x jsonb; nx jsonb; b uuid; e jsonb; o bigint; acc jsonb; changed boolean := false;
begin
  if depth > 4 then return v; end if;
  if jsonb_typeof(v) = 'object' then
    for k, x in select key, value from jsonb_each(v) where jsonb_typeof(value) in ('object', 'array') loop
      if jsonb_typeof(x) = 'object' then
        b := clinic_finance.json_row_branch(x, m);
        nx := case when b is not null and not (b = any(vis)) then 'null'::jsonb else clinic_finance.branch_scope_walk(x, vis, m, depth + 1) end;
      else
        nx := clinic_finance.branch_scope_walk(x, vis, m, depth + 1);
      end if;
      if nx is distinct from x then v := jsonb_set(v, array[k], nx); end if;
    end loop;
    return v;
  elsif jsonb_typeof(v) = 'array' then
    acc := '[]'::jsonb;
    for e, o in select t.e, t.o from jsonb_array_elements(v) with ordinality t(e, o) loop
      if jsonb_typeof(e) = 'object' then
        b := clinic_finance.json_row_branch(e, m);
        if b is not null and not (b = any(vis)) then changed := true; continue; end if;
      end if;
      nx := case when jsonb_typeof(e) in ('object', 'array') then clinic_finance.branch_scope_walk(e, vis, m, depth + 1) else e end;
      if nx is distinct from e then changed := true; end if;
      acc := acc || jsonb_build_array(nx);
    end loop;
    return case when changed then acc else v end;
  end if;
  return v;
end $$;

-- true when some row of a branch table belongs to a branch outside vis (only then can the walk remove anything)
create function clinic_finance.branch_rows_outside(vis uuid[]) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.registers where not (branch_id = any(vis)))
      or exists (select 1 from clinic_finance.shifts where not (branch_id = any(vis)))
      or exists (select 1 from clinic_finance.requests where not (branch_id = any(vis)))
      or exists (select 1 from clinic_finance.invoices where not (branch_id = any(vis)))
      or exists (select 1 from clinic_finance.payments where not (branch_id = any(vis)))
      or exists (select 1 from clinic_finance.entries where not (branch_id = any(vis)))
      or exists (select 1 from clinic_finance.treasury_transfers where not (branch_id = any(vis)))
      or exists (select 1 from clinic_finance.recurring_expenses where not (branch_id = any(vis))) $$;

-- the snapshot filter: nobody to hide (no person / sees all / no row outside the visible branches) → untouched (the walk would remove
-- nothing either — every removal needs a row outside vis); else ONE id → branch map and the walk
create function clinic_finance.branch_scope_json(v jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare vis uuid[] := clinic_finance.visible_branches();
begin
  if vis is null or jsonb_typeof(v) is distinct from 'object' or not clinic_finance.branch_rows_outside(vis) then return v; end if;
  return clinic_finance.branch_scope_walk(v, vis, clinic_finance.branch_map(v), 0);
end $$;

revoke all on function clinic_finance.visible_branches(), clinic_finance.in_branches(uuid, uuid[]), clinic_finance.branch_visible(uuid),
  clinic_finance.try_uuid(text), clinic_finance.branch_map(jsonb), clinic_finance.json_row_branch(jsonb, jsonb), clinic_finance.branch_scope_walk(jsonb, uuid[], jsonb, int),
  clinic_finance.branch_rows_outside(uuid[]), clinic_finance.branch_scope_json(jsonb) from public, anon, authenticated;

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
select pg_temp.tm_run('after');
select b.label,
       (select string_agg(ms::text, ' / ' order by run) from tm_res x where x.label = b.label and x.phase = 'before') as before_ms,
       (select string_agg(ms::text, ' / ' order by run) from tm_res x where x.label = b.label and x.phase = 'after') as after_ms,
       b.med as before_median, a.med as after_median, round((a.med / nullif(b.med,0))::numeric, 2) as ratio,
       (a.med <= 1.5 * b.med) as ok_under_1_5x
  from (select label, percentile_cont(0.5) within group (order by ms) as med from tm_res where phase = 'before' group by label) b
  join (select label, percentile_cont(0.5) within group (order by ms) as med from tm_res where phase = 'after' group by label) a using (label)
 order by b.label;
rollback;
