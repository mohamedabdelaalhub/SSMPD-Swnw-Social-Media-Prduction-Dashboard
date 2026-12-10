-- Live dry-run for 20261210130000_branch_main_treasury.sql (Zamzam step 1 / PR 4 — one main treasury per branch; owner «كل فرع ليه
-- خزنته الرئيسية»). ONE transaction ending in ROLLBACK, run as postgres BEFORE the migration is live. Nothing is kept: the Zamzam main
-- created inside it (the same rows scripts/sql/zamzam-main-treasury-2026-12-10.sql writes) goes away with the ROLLBACK. The migration body
-- is copied verbatim between the markers (tests/branch-main-treasury-sql.cjs checks it).
-- Real accounts: the first active super_admin and financial_manager (primary role), and a plain reception account (docs/LIVE-TESTS.md).
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   after the migration, with ONE main: the main every screen shows (handover, main count, open drawers, main balance) is the SAME as
--   before for the FM, the super_admin and reception — Sono byte-identical;
--   with a Zamzam main added: the handover screen still works (before the migration it would fail «more than one row»), FM / SA on «all
--   branches» and reception still get Sono's main; the super_admin who picks Zamzam gets Zamzam's main; picking back «all» → Sono;
--   a collection register under Zamzam's main lands on Zamzam; one given branch = Sono under Zamzam's main is refused.
begin;
create temp table bm_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table bm_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table bm_before(label text, handover text, count_status text, drawers text, balance text) on commit drop;
do $p$
declare rec_admin uuid; rec_uid uuid;
begin
  insert into bm_people select 'super_admin', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  insert into bm_people select 'financial_manager', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'financial_manager' order by xa.created_at, xa.id limit 1;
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
  insert into bm_people values ('reception', rec_admin, rec_uid);
  if (select count(*) from bm_people) <> 3 then raise exception 'missing a test account'; end if;
  if (select count(*) from clinic_finance.registers where treasury_kind = 'main') <> 1 then raise exception 'expected exactly one main treasury before the test'; end if;
end $p$;
-- one person's view of «the main treasury»: handover screen, main count status, open drawers, main balance (reception: handover only)
create function pg_temp.bm_view(p_label text) returns text[] language plpgsql as $f$
declare r record; v text[];
begin
  select * into r from bm_people where label = p_label;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', r.user_id::text, true);
  v := array[clinic_finance.handover_booking_base(current_date, current_date)->'treasury_main'->>'id'];
  if p_label <> 'reception' then
    v := v || array[public.clinic_finance_main_count_status()->>'register_id', public.clinic_finance_open_drawers()->'main_register'->>'id',
                    clinic_finance.main_treasury_balance_pre_names()->>'register_id'];
  end if;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
create temp table bm_v(label text, v text[]) on commit drop;
insert into bm_v select label, pg_temp.bm_view(label) from bm_people;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.branch_main_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.write_branch_id()') is null or to_regclass('clinic_finance.shifts') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'shifts' and column_name = 'branch_id')
  then raise exception 'مكونات الفروع مش موجودة'; end if;
end $$;

create table clinic_finance.branch_main_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.branch_main_saved_defs enable row level security;
revoke all on clinic_finance.branch_main_saved_defs from public, anon, authenticated;

do $$
declare
  p record; d text; n int; done text[] := '{}';
  m_shift_r  text := 'r.treasury_kind = ''main'' and s.status = ''open'' and s.ended_at is null order by s.opened_at desc limit 1';
  m_shift_rb text := 'r.treasury_kind = ''main'' and r.branch_id = public.write_branch_id() and s.status = ''open'' and s.ended_at is null order by s.opened_at desc limit 1';
  m_oldest   text := 'where treasury_kind = ''main'' order by created_at limit 1';
  m_oldest_b text := 'where treasury_kind = ''main'' and branch_id = public.write_branch_id() order by created_at limit 1';
begin
  for p in
    select * from (values
      ('clinic_finance.handover_booking_base(date,date)',
        'from clinic_finance.registers where treasury_kind=''main''),''treasury_transfers''',
        'from clinic_finance.registers where treasury_kind=''main'' and branch_id=public.write_branch_id()),''treasury_transfers''', 1),
      ('clinic_finance.handover_snapshot_base(date,date,integer)',
        'from clinic_finance.registers where treasury_kind=''main''),''treasury_transfers''',
        'from clinic_finance.registers where treasury_kind=''main'' and branch_id=public.write_branch_id()),''treasury_transfers''', 1),
      ('clinic_finance.treasury_command_before_platform(text,jsonb,uuid)',
        'select id into target from clinic_finance.registers where treasury_kind=''main'' and id<>s.register_id;',
        'select id into target from clinic_finance.registers where treasury_kind=''main'' and id<>s.register_id and branch_id=s.branch_id;', 1),
      ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', m_shift_r, m_shift_rb, 2),
      ('public.clinic_finance_month_end(text,jsonb)', m_shift_r, m_shift_rb, 1),
      ('public.clinic_finance_partner(text,jsonb)', m_shift_r, m_shift_rb, 1),
      ('public.clinic_finance_drawer_float(text,jsonb,uuid)', m_shift_r, m_shift_rb, 1),
      ('public.clinic_finance_expenses_claims(text,jsonb)',
        'rg.treasury_kind = ''main'' and s.status = ''open'' and s.ended_at is null order by s.opened_at desc limit 1',
        'rg.treasury_kind = ''main'' and rg.branch_id = public.write_branch_id() and s.status = ''open'' and s.ended_at is null order by s.opened_at desc limit 1', 1),
      ('public.clinic_finance_main_count(jsonb,text,uuid)', m_oldest, m_oldest_b, 1),
      ('public.clinic_finance_main_count_status()', m_oldest, m_oldest_b, 1),
      ('public.clinic_finance_main_custody(text,jsonb,uuid)', m_oldest, m_oldest_b, 1),
      ('clinic_finance.main_treasury_balance_pre_names()', m_oldest, m_oldest_b, 1),
      ('public.clinic_finance_open_drawers()',
        'where r.treasury_kind = ''main'' order by r.created_at limit 1',
        'where r.treasury_kind = ''main'' and r.branch_id = public.write_branch_id() order by r.created_at limit 1', 1),
      ('clinic_finance.register_guard()',
        'and treasury_kind=''main'' and id<>new.id) then raise exception ''اختر الخزينة الرئيسية التي تستلم التحصيل'';end if;',
        'and treasury_kind=''main'' and id<>new.id) then raise exception ''اختر الخزينة الرئيسية التي تستلم التحصيل'';end if;'
          || E'\n if new.branch_id is not null and exists(select 1 from clinic_finance.registers where id=new.parent_register_id and branch_id<>new.branch_id) then raise exception ''الخزنة الفرعية لازم تتبع الخزينة الرئيسية بتاعة نفس الفرع'';end if;', 1),
      ('clinic_finance.stamp_branch()',
        E'where id = (to_jsonb(new)->>''parent_register_id'')::uuid; end if;\n      new.branch_id := coalesce(b, new.branch_id, public.write_branch_id());',
        E'where id = (to_jsonb(new)->>''parent_register_id'')::uuid; end if;\n      if b is not null and new.branch_id is not null and new.branch_id <> b then raise exception ''الخزنة الفرعية لازم تتبع الخزينة الرئيسية بتاعة نفس الفرع''; end if;\n      new.branch_id := coalesce(b, new.branch_id, public.write_branch_id());', 1)
    ) as t(fn, a, b, expected)
  loop
    if to_regprocedure(p.fn) is null then raise exception 'الدالة % مش موجودة', p.fn; end if;
    d := pg_get_functiondef(p.fn::regprocedure);
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> p.expected then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل %) — راجع', p.fn, n, p.expected; end if;
    if not (p.fn = any(done)) then
      insert into clinic_finance.branch_main_saved_defs(name, def) values (p.fn, d);
      done := done || p.fn;
    end if;
    execute replace(d, p.a, p.b);
  end loop;
  if cardinality(done) <> 15 then raise exception 'عدد الدوال المعدلة % بدل 15', cardinality(done); end if;
end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
do $t$
declare r record; v text[]; sono_main uuid; zm uuid := 'b0000000-0000-4000-8000-000000000002'; zmain uuid; v_code text; fm uuid; sa_uid uuid; reg uuid; msg text;
begin
  select id into sono_main from clinic_finance.registers where treasury_kind = 'main';
  for r in select * from bm_people order by label loop
    v := pg_temp.bm_view(r.label);
    insert into bm_res(step, ok, detail) values (r.label || ': one main — same main as before (Sono byte-identical)',
      v = (select b.v from bm_v b where b.label = r.label) and v[1] = sono_main::text, array_to_string(v, ' '));
  end loop;
  -- add Zamzam's main exactly like the data script (own GL account under the treasuries' parent, explicit branch)
  select admin_id into fm from bm_people where label = 'financial_manager';
  select x.code into v_code from (select '01020102' || lpad(n::text, 2, '0') as code from generate_series(1, 99) n) x
   where not exists (select 1 from clinic_finance.accounts a where a.code = x.code) order by x.code limit 1;
  insert into clinic_finance.accounts(code, name, kind) values (v_code, 'الخزينة الرئيسية — زمزم', 'asset');
  insert into clinic_finance.account_config(code, parent_code, is_system) values (v_code, '01020102', false);
  insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, branch_id)
    values ('الخزينة الرئيسية — زمزم', 10000, fm, 'main', v_code, zm) returning id into zmain;
  insert into bm_res(step, ok, detail) values ('Zamzam main created on Zamzam (explicit branch)', (select branch_id = zm and responsible_role = 'financial_manager' from clinic_finance.registers where id = zmain), v_code);
  for r in select * from bm_people order by label loop
    begin
      v := pg_temp.bm_view(r.label);
      insert into bm_res(step, ok, detail) values (r.label || ': two mains — still Sono''s main, handover screen works', v = (select b.v from bm_v b where b.label = r.label), array_to_string(v, ' '));
    exception when others then
      insert into bm_res(step, ok, detail) values (r.label || ': two mains — still Sono''s main, handover screen works', false, sqlerrm);
    end;
  end loop;
  select user_id into sa_uid from bm_people where label = 'super_admin';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa_uid::text, true);
  perform public.set_active_branch(zm);
  v := pg_temp.bm_view('super_admin');
  insert into bm_res(step, ok, detail) values ('super_admin picks Zamzam → Zamzam''s main everywhere', v = array[zmain::text, zmain::text, zmain::text, zmain::text], array_to_string(v, ' '));
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa_uid::text, true);
  perform public.set_active_branch(null);
  v := pg_temp.bm_view('super_admin');
  insert into bm_res(step, ok, detail) values ('super_admin back on «all branches» → Sono''s main', v = (select b.v from bm_v b where b.label = 'super_admin'), array_to_string(v, ' '));
  -- registers under Zamzam's main
  insert into clinic_finance.accounts(code, name, kind) select '01020102' || lpad(n::text, 2, '0'), 'تحصيل تجربة', 'asset' from generate_series(1, 99) n
   where not exists (select 1 from clinic_finance.accounts a where a.code = '01020102' || lpad(n::text, 2, '0')) order by n limit 1 returning accounts.code into v_code;
  insert into clinic_finance.account_config(code, parent_code, is_system) values (v_code, '01020102', false);
  insert into clinic_finance.registers(name, created_by, treasury_kind, account_code, assigned_to, parent_register_id)
    values ('تحصيل زمزم تجربة', fm, 'collection', v_code, (select admin_id from bm_people where label = 'reception'), zmain) returning id into reg;
  insert into bm_res(step, ok, detail) values ('collection register under Zamzam''s main → Zamzam', (select branch_id = zm from clinic_finance.registers where id = reg), reg::text);
  msg := null;
  begin
    update clinic_finance.registers set parent_register_id = sono_main where id = reg;
  exception when others then msg := sqlerrm; end;
  insert into bm_res(step, ok, detail) values ('moving it under Sono''s main refused', msg like '%الخزنة الفرعية لازم تتبع الخزينة الرئيسية بتاعة نفس الفرع%', coalesce(msg, 'not refused'));
  msg := null;
  begin
    insert into clinic_finance.registers(name, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
      values ('غلط تجربة', fm, 'collection', v_code, (select admin_id from bm_people where label = 'reception'), zmain, (select default_branch_id from (select public.default_branch_id()) d(default_branch_id)));
  exception when others then msg := sqlerrm; end;
  insert into bm_res(step, ok, detail) values ('explicit Sono branch under Zamzam''s main refused', msg like '%الخزنة الفرعية لازم تتبع الخزينة الرئيسية بتاعة نفس الفرع%', coalesce(msg, 'not refused'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $t$;
select n, step, ok, left(detail, 300) detail from bm_res order by n;
select bool_and(ok) as all_ok, count(*) as checks from bm_res;
rollback;
