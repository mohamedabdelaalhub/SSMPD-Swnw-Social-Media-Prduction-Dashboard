-- Live dry-run for 20261210150000_finance_branch_scope_a.sql (finance branch separation, PR A — treasury / shifts / handover / custody /
-- counts / badges; owner 2026-12-10 «عايز فصل تام بين الفروع وموظفي فرع مايشوفوش تفاصيل الفرع التاني» / «عايز الفصل يبقي آمن تماما»).
-- ONE transaction ending in ROLLBACK, run as postgres BEFORE the migration is live. Nothing is kept. The migration body is copied
-- verbatim between the markers (tests/finance-branch-scope-a-sql.cjs checks it).
-- Real accounts: the first active super_admin (no «Admin Test»), the first financial_manager, a plain accountant (no super_admin /
-- general_manager / financial_manager extra role; given an admin_branches row = Sono only, inside the transaction) and a plain reception
-- account (docs/LIVE-TESTS.md). «sa_all» = the super_admin with no branch picked, «sa_sono» / «sa_zamzam» = picked, inside the transaction.
-- Every output = snapshot (this month), overview, open drawers, main custody status, main count status, main balance, count attempts of
-- every open cash case, shift movements of the last 7 days, and for reception also clinic_booking_snapshot (its treasury view).
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   A. Sono byte-identical: md5 of every output and the row count of every snapshot list are the SAME before and after the migration body
--      for accountant, FM, sa_all, sa_sono, reception and cron (no jwt claims).
--   B. Temp Zamzam rows (a Zamzam MAIN treasury + collection register, an open main shift, an open drawer waiting for handover, a submitted
--      shift, a pending request, a pending handover, a custody log, a cash case, an invoice + payment of a patient): accountant, sa_sono and reception outputs are STILL
--      byte-identical to before and contain none of the temp ids → it is SAFE to create Zamzam's main treasury after this migration.
--   C. sa_zamzam sees ONLY Zamzam: registers / shifts / drawers / handovers are the temp rows only; badges: 1 request, 1 shift to review;
--      overview needs: 1 shift, 1 handover, 1 request, 1 cash case. sa_all and FM see both branches.
--   D. Direct calls by the Sono accountant with Zamzam ids: shift movements refused, count repeat refused, count attempts empty or refused;
--      a branch-scoped reviewer (general_manager, Sono only): count attempts of a Zamzam case empty (a Sono case still answered),
--      shift movements of a Zamzam shift refused.
--   Patient-linked money (owner 2026-12-10, archive per branch): a temp Zamzam invoice + payment with a patient name never reaches the
--   accountant / sa_sono / reception (B), and sa_zamzam sees exactly them (C).
begin;
create temp table fb_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table fb_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table fb_out(phase text, label text, part text, body text) on commit drop;
create temp table fb_tmp(k text primary key, id uuid) on commit drop;
do $p$
declare rec_admin uuid; rec_uid uuid; acc_admin uuid; acc_uid uuid;
begin
  insert into fb_people select 'sa', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  insert into fb_people select 'fm', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'financial_manager' order by xa.created_at, xa.id limit 1;
  -- a branch-scoped accountant: role accountant, no extra role that sees all branches
  select xr_a.id, xr_a.user_id into acc_admin, acc_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'accountant' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if acc_admin is null then raise exception 'no plain accountant account to test with'; end if;
  insert into fb_people values ('accountant', acc_admin, acc_uid);
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  insert into fb_people values ('reception', rec_admin, rec_uid);
  -- a branch-scoped reviewer: general_manager without an all-branches extra role, Sono only (admin_branches) inside the transaction
  insert into fb_people select 'gm', xa.id, xa.user_id from public.admins xa
   where xa.active and xa.user_id is not null and xa.role = 'general_manager'
     and not exists (select 1 from public.admin_extra_roles xe where xe.admin_id = xa.id and xe.role in ('super_admin','financial_manager','owner'))
   order by xa.created_at, xa.id limit 1;
  if not exists (select 1 from fb_people where label = 'gm') then raise exception 'no plain general_manager account to test with'; end if;
  delete from public.admin_branches where admin_id = (select admin_id from fb_people where label = 'gm');
  insert into public.admin_branches(admin_id, branch_id) select admin_id, public.default_branch_id() from fb_people where label = 'gm';
    if (select count(*) from clinic_finance.registers where branch_id <> public.default_branch_id()) <> 0 then raise exception 'expected Sono-only finance data before the test'; end if;
  -- the accountant: Sono only (admin_branches), inside the transaction
  delete from public.admin_branches where admin_id = acc_admin;
  insert into public.admin_branches(admin_id, branch_id) values (acc_admin, public.default_branch_id());
end $p$;
-- sign in as one of the labels (sa_all / sa_sono / sa_zamzam pick the branch of the super_admin); 'cron' = no claims
create function pg_temp.fb_sign(p_label text) returns void language plpgsql as $f$
declare who text := case when p_label like 'sa\_%' then 'sa' else p_label end; u uuid; a uuid;
begin
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  if p_label = 'cron' then return; end if;
  select fp.admin_id, fp.user_id into a, u from fb_people fp where fp.label = who;
  if p_label like 'sa\_%' then
    delete from public.admin_active_branch where admin_id = a;
    if p_label <> 'sa_all' then
      insert into public.admin_active_branch(admin_id, branch_id)
        values (a, case p_label when 'sa_sono' then public.default_branch_id() else 'b0000000-0000-4000-8000-000000000002'::uuid end);
    end if;
  end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
end $f$;
create function pg_temp.fb_call(p_sql text) returns text language plpgsql as $f$
declare v jsonb;
begin
  execute p_sql into v; return coalesce(v::text, 'null');
exception when others then return 'ERR ' || sqlstate || ' ' || sqlerrm;
end $f$;
create function pg_temp.fb_collect(p_phase text, p_label text) returns void language plpgsql as $f$
declare t date := (now() at time zone 'Africa/Cairo')::date; f date := date_trunc('month', (now() at time zone 'Africa/Cairo'))::date;
  cases text := (select coalesce(jsonb_agg(cc.id), '[]'::jsonb)::text from clinic_finance.cash_cases cc where cc.status <> 'decided');
begin
  perform pg_temp.fb_sign(p_label);
  insert into fb_out values
    (p_phase, p_label, 'snapshot', pg_temp.fb_call(format('select public.clinic_finance_snapshot(%L::date, %L::date, 0)', f, t))),
    (p_phase, p_label, 'overview', pg_temp.fb_call('select public.clinic_finance_overview() - ''generated_at''')),
    (p_phase, p_label, 'open_drawers', pg_temp.fb_call('select public.clinic_finance_open_drawers()')),
    (p_phase, p_label, 'main_custody', pg_temp.fb_call('select public.clinic_finance_main_custody(''status'', ''{}''::jsonb, null)')),
    (p_phase, p_label, 'main_count_status', pg_temp.fb_call('select public.clinic_finance_main_count_status()')),
    (p_phase, p_label, 'main_balance', pg_temp.fb_call('select public.clinic_finance_main_treasury_balance()')),
    (p_phase, p_label, 'count_attempts', pg_temp.fb_call(format('select public.clinic_finance_count_check(''attempts'', jsonb_build_object(''case_ids'', %L::jsonb))', cases))),
    (p_phase, p_label, 'shift_movements', pg_temp.fb_call(format('select public.clinic_finance_shift_movements(null, %L::date, %L::date)', t - 6, t)));
  if p_label = 'reception' then
    insert into fb_out values (p_phase, p_label, 'booking_snapshot', pg_temp.fb_call(format('select public.clinic_booking_snapshot(%L::date, %L::date)', t, t)));
  end if;
  perform pg_temp.fb_sign('cron');
end $f$;
-- the row count of every list of a snapshot body (for «0 rows lost»)
create function pg_temp.fb_counts(p_body text) returns jsonb language plpgsql as $f$
declare v jsonb;
begin
  if p_body like 'ERR %' or p_body = 'null' then return to_jsonb(p_body); end if;
  v := p_body::jsonb;
  return (select coalesce(jsonb_object_agg(key, jsonb_array_length(value)), '{}'::jsonb) from jsonb_each(v) where jsonb_typeof(value) = 'array');
end $f$;
select pg_temp.fb_collect('before', x) from unnest(array['accountant','fm','sa_all','sa_sono','reception','cron']) x;
-- >>> body >>>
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
-- <<< body <<<
select pg_temp.fb_collect('after', x) from unnest(array['accountant','fm','sa_all','sa_sono','reception','cron']) x;
-- A. Sono byte-identical + no list lost a row
insert into fb_res(step, ok, detail)
select 'A same output: ' || b.label || ' / ' || b.part, md5(b.body) = md5(a.body), 'md5 ' || md5(b.body) || case when md5(b.body) <> md5(a.body) then ' → ' || md5(a.body) else '' end
  from fb_out b join fb_out a on a.label = b.label and a.part = b.part and a.phase = 'after' where b.phase = 'before' order by b.label, b.part;
insert into fb_res(step, ok, detail)
select 'A same row counts per list: ' || b.label, pg_temp.fb_counts(b.body) = pg_temp.fb_counts(a.body), pg_temp.fb_counts(b.body)::text
  from fb_out b join fb_out a on a.label = b.label and a.part = b.part and a.phase = 'after' where b.phase = 'before' and b.part = 'snapshot' order by b.label;
insert into fb_res(step, ok, detail)
select 'A helpers exist, saved defs 8', (select count(*) from clinic_finance.branch_scope_a_saved_defs) = 8 and to_regprocedure('clinic_finance.branch_visible(uuid)') is not null, null;
-- B. temp Zamzam rows, written with triggers off (session_replication_role) and an explicit branch; ids kept in fb_tmp
do $z$
declare zm uuid := 'b0000000-0000-4000-8000-000000000002'; x uuid; sa uuid := (select fp.admin_id from fb_people fp where fp.label = 'sa');
  m uuid := gen_random_uuid(); c uuid := gen_random_uuid(); ms uuid := gen_random_uuid(); cs uuid := gen_random_uuid(); ss uuid := gen_random_uuid();
  rq uuid := gen_random_uuid(); tr uuid := gen_random_uuid(); cc uuid := gen_random_uuid(); cl uuid := gen_random_uuid();
  inv uuid := gen_random_uuid(); pay uuid := gen_random_uuid();
begin
  -- a cashier for the temp shifts: an active account outside the test people with no shift at all
  select xa.id into x from public.admins xa
   where xa.active and xa.id not in (select fp.admin_id from fb_people fp)
     and not exists (select 1 from clinic_finance.shifts xs where xs.cashier_id = xa.id)
   order by xa.created_at, xa.id limit 1;
  if x is null then raise exception 'no free account for the temp Zamzam shifts'; end if;
  set local session_replication_role = replica;
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, branch_id)
    values (m, 'اختبار مؤقت — الخزينة الرئيسية زمزم', 0, sa, 'main', zm), (c, 'اختبار مؤقت — تحصيل زمزم', 0, sa, 'collection', zm);
  update clinic_finance.registers set parent_register_id = m where id = c;
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book, status, is_main, branch_id, ended_at, closed_at, counted)
    values (ms, m, x, gen_random_uuid(), 0, 'open', true, zm, null, null, null),
           (cs, c, x, gen_random_uuid(), 0, 'open', false, zm, now(), null, null),
           (ss, c, x, gen_random_uuid(), 0, 'submitted', false, zm, now() - interval '1 hour', now() - interval '1 hour', 0);
  insert into clinic_finance.requests(id, kind, amount, reason, evidence, payload, created_by, token, shift_id, status, branch_id)
    values (rq, 'expense', 10, 'اختبار مؤقت زمزم', 'TEST-ZM', '{}'::jsonb, x, gen_random_uuid(), ms, 'pending', zm);
  insert into clinic_finance.treasury_transfers(id, from_shift, to_register, amount, reference, reason, status, created_by, branch_id)
    values (tr, cs, m, 10, 'TEST-ZM-' || tr::text, 'اختبار مؤقت', 'pending', x, zm);
  -- live check main_custody_log_check: from_admin <> to_admin
  insert into clinic_finance.main_custody_log(id, register_id, from_admin, to_admin, closed_shift, new_shift, counted, expected, reason)
    values (cl, m, x, sa, ss, ms, 0, 0, 'other');
  insert into clinic_finance.cash_cases(id, shift_id, difference) values (cc, ss, -5);
  -- patient-linked money (owner 2026-12-10: the patient archive is per branch): a Zamzam invoice + its payment, with a patient name
  insert into clinic_finance.invoices(id, reference, patient_ref, description, amount, created_by, token, branch_id)
    values (inv, 'TEST-ZM-INV-' || inv::text, 'مريض زمزم اختبار مؤقت', 'اختبار مؤقت زمزم', 100, x, gen_random_uuid(), zm);
  insert into clinic_finance.payments(id, invoice_id, method, amount, reference, created_by, token, shift_id, branch_id)
    values (pay, inv, 'cash', 100, 'TEST-ZM-PAY-' || pay::text, x, gen_random_uuid(), cs, zm);
  set local session_replication_role = origin;
  insert into fb_tmp values ('main', m), ('collection', c), ('main_shift', ms), ('drawer_shift', cs), ('submitted_shift', ss), ('request', rq),
    ('transfer', tr), ('custody_log', cl), ('cash_case', cc), ('invoice', inv), ('payment', pay);
end $z$;
select pg_temp.fb_collect('zamzam', x) from unnest(array['accountant','sa_sono','reception','cron','sa_zamzam','sa_all','fm']) x;
insert into fb_res(step, ok, detail)
select 'B Sono unchanged with a Zamzam main present: ' || b.label || ' / ' || b.part, md5(b.body) = md5(z.body),
       'md5 ' || md5(b.body) || case when md5(b.body) <> md5(z.body) then ' → ' || md5(z.body) else '' end
  from fb_out b join fb_out z on z.label = b.label and z.part = b.part and z.phase = 'zamzam'
 where b.phase = 'before' and b.label in ('accountant','sa_sono','reception','cron') order by b.label, b.part;
insert into fb_res(step, ok, detail)
select 'B no temp Zamzam id in: ' || z.label || ' / ' || z.part, not exists (select 1 from fb_tmp t where position(t.id::text in z.body) > 0),
       (select string_agg(t.k, ',') from fb_tmp t where position(t.id::text in z.body) > 0)
  from fb_out z where z.phase = 'zamzam' and z.label in ('accountant','sa_sono','reception') order by z.label, z.part;
insert into fb_res(step, ok, detail)
select 'B no Zamzam patient name in: ' || z.label || ' / ' || z.part, position('مريض زمزم اختبار مؤقت' in z.body) = 0, null
  from fb_out z where z.phase = 'zamzam' and z.label in ('accountant','sa_sono','reception') order by z.label, z.part;
-- C. SA on Zamzam: only Zamzam; SA «all» / FM: both
do $c$
declare s jsonb := (select body::jsonb from fb_out where phase = 'zamzam' and label = 'sa_zamzam' and part = 'snapshot');
  o jsonb := (select body::jsonb from fb_out where phase = 'zamzam' and label = 'sa_zamzam' and part = 'overview');
  d jsonb := (select body::jsonb from fb_out where phase = 'zamzam' and label = 'sa_zamzam' and part = 'open_drawers');
  ids text[] := (select array_agg(t.id::text) from fb_tmp t);
begin
  insert into fb_res(step, ok, detail) values
    ('C sa_zamzam registers = the 2 temp ones', (select coalesce(array_agg(e->>'id' order by e->>'id'), '{}') from jsonb_array_elements(s->'registers') e)
        = (select array_agg(t.id::text order by t.id::text) from fb_tmp t where t.k in ('main','collection')), (s->'registers')::text),
    ('C sa_zamzam shifts = temp ones only', not exists (select 1 from jsonb_array_elements(s->'shifts') e where not (e->>'id' = any(ids))), jsonb_array_length(s->'shifts')::text),
    ('C sa_zamzam invoices / payments = the temp Zamzam ones (patient-linked)',
       (select coalesce(array_agg(e->>'id'), '{}') from jsonb_array_elements(s->'invoices') e) = array[(select t.id::text from fb_tmp t where t.k = 'invoice')]
       and (select coalesce(array_agg(e->>'id'), '{}') from jsonb_array_elements(s->'payments') e) = array[(select t.id::text from fb_tmp t where t.k = 'payment')], null),
    ('C sa_zamzam badge «طلبات» = 1', (select count(*) from jsonb_array_elements(s->'requests') e where e->>'status' = 'pending') = 1, null),
    ('C sa_zamzam badge «ورديات» = 1', (select count(*) from jsonb_array_elements(s->'shifts') e where e->>'status' = 'submitted') = 1, null),
    ('C sa_zamzam handovers = the temp one', (select coalesce(array_agg(e->>'id'), '{}') from jsonb_array_elements(coalesce(s->'treasury_transfers', '[]')) e) = array[(select t.id::text from fb_tmp t where t.k = 'transfer')], null),
    ('C sa_zamzam open drawers = the temp one', (select coalesce(array_agg(e->>'shift_id'), '{}') from jsonb_array_elements(d->'drawers') e) = array[(select t.id::text from fb_tmp t where t.k = 'drawer_shift')], d::text),
    ('C sa_zamzam overview needs = shift 1, handover 1, requests 1, cash case 1',
       (select jsonb_object_agg(e->>'kind', (e->>'count')::int) from jsonb_array_elements(o->'needs') e) @> '{"shift_review":1,"handover":1,"requests":1,"cash_cases":1}'::jsonb, (o->'needs')::text);
end $c$;
insert into fb_res(step, ok, detail)
select 'C ' || z.label || ' sees both branches (temp Zamzam shift + a Sono register)',
       position((select t.id::text from fb_tmp t where t.k = 'submitted_shift') in z.body) > 0
       and exists (select 1 from clinic_finance.registers g where g.branch_id = public.default_branch_id() and position(g.id::text in z.body) > 0), null
  from fb_out z where z.phase = 'zamzam' and z.part = 'snapshot' and z.label in ('sa_all','fm');
-- D. direct calls by the Sono accountant with Zamzam ids
select pg_temp.fb_sign('accountant');
insert into fb_res(step, ok, detail)
select 'D accountant: shift movements of a Zamzam shift refused', v like 'ERR 42501%', v
  from pg_temp.fb_call(format('select public.clinic_finance_shift_movements(%L::uuid)', (select t.id from fb_tmp t where t.k = 'drawer_shift'))) v;
insert into fb_res(step, ok, detail)
select 'D accountant: count repeat on a Zamzam shift refused', v like 'ERR 42501%', v
  from pg_temp.fb_call(format('select public.clinic_finance_count_repeat(%L::uuid, ''{"100":1}''::jsonb)', (select t.id from fb_tmp t where t.k = 'submitted_shift'))) v;
insert into fb_res(step, ok, detail)
select 'D accountant: count attempts of a Zamzam case = [] or refused (reviewers only)', v = '[]' or v like 'ERR 42501%', v
  from pg_temp.fb_call(format('select public.clinic_finance_count_check(''attempts'', jsonb_build_object(''case_ids'', jsonb_build_array(%L)))', (select t.id from fb_tmp t where t.k = 'cash_case'))) v;
-- the same with a branch-scoped REVIEWER (general_manager is scoped since 20261210120000; given admin_branches = Sono here)
select pg_temp.fb_sign('gm');
insert into fb_res(step, ok, detail)
select 'D general_manager (reviewer, Sono only): count attempts of a Zamzam case = []', v = '[]', v
  from pg_temp.fb_call(format('select public.clinic_finance_count_check(''attempts'', jsonb_build_object(''case_ids'', jsonb_build_array(%L)))', (select t.id from fb_tmp t where t.k = 'cash_case'))) v;
insert into fb_res(step, ok, detail)
select 'D general_manager: count attempts of a Sono case still answered (not refused)', v not like 'ERR %', left(v, 200)
  from pg_temp.fb_call(format('select public.clinic_finance_count_check(''attempts'', jsonb_build_object(''case_ids'', coalesce((select jsonb_agg(cc.id) from clinic_finance.cash_cases cc where cc.shift_id not in (select t.id from fb_tmp t)), ''[]''::jsonb)))')) v;
insert into fb_res(step, ok, detail)
select 'D general_manager: shift movements of a Zamzam shift refused', v like 'ERR 42501%', v
  from pg_temp.fb_call(format('select public.clinic_finance_shift_movements(%L::uuid)', (select t.id from fb_tmp t where t.k = 'drawer_shift'))) v;
select pg_temp.fb_sign('cron');
select n, step, ok, detail from fb_res order by n;
select bool_and(ok) as all_ok, count(*) as steps, count(*) filter (where not ok) as failed from fb_res;
rollback;
