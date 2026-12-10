-- Live dry-run for 20261210160000_finance_branch_scope_b.sql (finance branch separation, PR B — account statements, register statements
-- with patient names, cash vouchers, entry origin / people, tax report; owner 2026-12-10 «عايز فصل تام بين الفروع …» / «عايز الفصل يبقي
-- آمن تماما»; the patient archive is per branch). Needs PR A (20261210150000) live. ONE transaction ending in ROLLBACK, run as postgres.
-- The migration body is copied verbatim between the markers (tests/finance-branch-scope-b-sql.cjs checks it).
-- Real accounts: first super_admin (no «Admin Test»), first financial_manager, a plain accountant given admin_branches = Sono inside the
-- transaction; «sa_all» / «sa_sono» / «sa_zamzam» = the super_admin with no branch / Sono / Zamzam picked, inside the transaction; cron = no claims.
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   A. md5 of every output the SAME before and after the migration body for accountant, FM, sa_all, sa_sono, cron.
--   B. temp Zamzam rows (register + shift, an entry ON THE SONO MAIN'S ACCOUNT, a cash voucher, a patient invoice): accountant and sa_sono
--      outputs still byte-identical, none of the temp ids or the patient name inside.
--   C. sa_zamzam: the main-account statement shows only the temp entry, vouchers / tax report only the temp ones.
--   D. direct calls: the Sono accountant gets the Zamzam register statement refused and the Zamzam entry origin «القيد غير موجود»;
--      SA on Zamzam gets a Sono register statement refused (it worked before).
begin;
create temp table fc_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table fc_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table fc_out(phase text, label text, part text, body text) on commit drop;
create temp table fc_tmp(k text primary key, id uuid) on commit drop;
create temp table fc_fixed(k text primary key, v text) on commit drop;
do $p$
declare acc_admin uuid; acc_uid uuid;
begin
  if to_regclass('clinic_finance.branch_scope_a_saved_defs') is null then raise exception 'PR A (20261210150000) must be live first'; end if;
  insert into fc_people select 'sa', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  insert into fc_people select 'fm', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'financial_manager' order by xa.created_at, xa.id limit 1;
  select xr_a.id, xr_a.user_id into acc_admin, acc_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'accountant' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if acc_admin is null then raise exception 'no plain accountant account to test with'; end if;
  insert into fc_people values ('accountant', acc_admin, acc_uid);
  if (select count(*) from fc_people) <> 3 then raise exception 'missing a test account'; end if;
  if (select count(*) from clinic_finance.entries where branch_id <> public.default_branch_id()) <> 0 then raise exception 'expected Sono-only entries before the test'; end if;
  delete from public.admin_branches where admin_id = acc_admin;
  insert into public.admin_branches(admin_id, branch_id) values (acc_admin, public.default_branch_id());
  -- fixed inputs (the same in every phase): the latest Sono entry, the latest 200 Sono entries, the Sono registers with an account
  insert into fc_fixed values
    ('origin', (select e.id::text from clinic_finance.entries e order by e.event_no desc limit 1)),
    ('people', (select array_agg(x.id)::text from (select e.id from clinic_finance.entries e order by e.event_no desc limit 200) x)),
    ('registers', (select array_agg(g.id order by g.created_at, g.id)::text from clinic_finance.registers g where g.account_code is not null)),
    ('main_code', (select g.account_code from clinic_finance.registers g where g.treasury_kind = 'main' and g.branch_id = public.default_branch_id()));
end $p$;
create function pg_temp.fc_sign(p_label text) returns void language plpgsql as $f$
declare who text := case when p_label like 'sa\_%' then 'sa' else p_label end; u uuid; a uuid;
begin
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  if p_label = 'cron' then return; end if;
  select fp.admin_id, fp.user_id into a, u from fc_people fp where fp.label = who;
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
create function pg_temp.fc_call(p_sql text) returns text language plpgsql as $f$
declare v jsonb;
begin
  execute p_sql into v; return coalesce(v::text, 'null');
exception when others then return 'ERR ' || sqlstate || ' ' || sqlerrm;
end $f$;
create function pg_temp.fc_collect(p_phase text, p_label text) returns void language plpgsql as $f$
declare t date := (now() at time zone 'Africa/Cairo')::date; f date := date_trunc('month', (now() at time zone 'Africa/Cairo'))::date;
  g uuid; regs text := '';
begin
  perform pg_temp.fc_sign(p_label);
  foreach g in array (select v::uuid[] from fc_fixed where k = 'registers') loop
    regs := regs || g::text || '=' || pg_temp.fc_call(format('select public.clinic_finance_account_statement(null, %L::date, %L::date, true, %L::uuid, 0, 200, null)', f, t, g)) || E'\n';
  end loop;
  insert into fc_out values
    (p_phase, p_label, 'statement_main', pg_temp.fc_call(format('select public.clinic_finance_account_statement(%L, %L::date, %L::date, true, null, 0, 200, null)', (select v from fc_fixed where k = 'main_code'), f, t))),
    (p_phase, p_label, 'register_statements', regs),
    (p_phase, p_label, 'cash_vouchers', pg_temp.fc_call(format('select public.clinic_finance_cash_vouchers(%L::date, %L::date, 0)', f, t))),
    (p_phase, p_label, 'entry_origin', pg_temp.fc_call(format('select public.clinic_finance_entry_origin(%L::uuid)', (select v from fc_fixed where k = 'origin')))),
    (p_phase, p_label, 'entry_people', pg_temp.fc_call(format('select public.clinic_finance_entry_people(%L::uuid[] || %L::uuid[])', (select v from fc_fixed where k = 'people'),
        coalesce((select array_agg(t.id)::text from fc_tmp t where t.k = 'entry'), '{}')))),
    (p_phase, p_label, 'tax_report', pg_temp.fc_call(format('select public.clinic_finance_tax_report(%L::date, %L::date)', f, t)));
  perform pg_temp.fc_sign('cron');
end $f$;
select pg_temp.fc_collect('before', x) from unnest(array['accountant','fm','sa_all','sa_sono','cron']) x;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.branch_scope_b_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.visible_branches()') is null or to_regprocedure('clinic_finance.in_branches(uuid,uuid[])') is null
     or to_regprocedure('clinic_finance.branch_visible(uuid)') is null
  then raise exception 'طبّق migration 20261210150000_finance_branch_scope_a الأول'; end if;
end $$;

create table clinic_finance.branch_scope_b_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.branch_scope_b_saved_defs enable row level security;
revoke all on clinic_finance.branch_scope_b_saved_defs from public, anon, authenticated;

do $$
declare
  p record; d text; n int; done text[] := '{}';
  st text := 'clinic_finance.account_statement_before_details(text,date,date,boolean,uuid,integer,integer,bigint)';
begin
  for p in
    select * from (values
      (st, 'declare result jsonb;v_code text:=p_code;cutoff bigint;begin',
           'declare result jsonb;v_code text:=p_code;cutoff bigint;bv uuid[]:=clinic_finance.visible_branches();begin', 1),
      (st, 'select account_code into v_code from clinic_finance.registers where id=p_register;',
           'select account_code into v_code from clinic_finance.registers where id=p_register and clinic_finance.in_branches(branch_id,bv);', 1),
      (st, 'select coalesce(max(event_no),0) into cutoff from clinic_finance.entries;',
           'select coalesce(max(event_no),0) into cutoff from clinic_finance.entries where clinic_finance.in_branches(branch_id,bv);', 1),
      (st, 'and e.business_date<p_from and e.event_no<=cutoff', 'and e.business_date<p_from and e.event_no<=cutoff and clinic_finance.in_branches(e.branch_id,bv)', 1),
      (st, 'and e.business_date between p_from and p_to and e.event_no<=cutoff', 'and e.business_date between p_from and p_to and e.event_no<=cutoff and clinic_finance.in_branches(e.branch_id,bv)', 1),
      ('public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint)',
        'where fs.register_id = p_register and p.method <> ''cash''',
        'where fs.register_id = p_register and p.method <> ''cash'' and clinic_finance.branch_visible(fs.branch_id)', 1),
      ('public.clinic_finance_cash_vouchers(date,date,integer)',
        'where (clinic_finance.allowed(''review'') or v.created_by=public.my_admin_id()) and',
        'where (clinic_finance.allowed(''review'') or v.created_by=public.my_admin_id()) and clinic_finance.branch_visible(s.branch_id) and', 1),
      ('public.clinic_finance_entry_origin(uuid)',
        'where e.id=p_entry and e.source in(',
        'where e.id=p_entry and clinic_finance.branch_visible(e.branch_id) and e.source in(', 1),
      ('clinic_finance.statement_origin_base(uuid)',
        'select * into e from clinic_finance.entries where id=p_entry;',
        'select * into e from clinic_finance.entries where id=p_entry and clinic_finance.branch_visible(branch_id);', 1),
      ('public.clinic_finance_entry_people(uuid[])',
        'from clinic_finance.entries where id = any (p_entries))',
        'from clinic_finance.entries where id = any (p_entries) and clinic_finance.branch_visible(branch_id))', 1),
      ('public.clinic_finance_tax_report(date,date)',
        E'from clinic_finance.invoices f\n     where (f.created_at',
        E'from clinic_finance.invoices f\n     where clinic_finance.branch_visible(f.branch_id) and (f.created_at', 1)
    ) as t(fn, a, b, expected)
  loop
    if to_regprocedure(p.fn) is null then raise exception 'الدالة % مش موجودة', p.fn; end if;
    d := pg_get_functiondef(p.fn::regprocedure);
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> p.expected then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل %) — راجع', p.fn, n, p.expected; end if;
    if not (p.fn = any(done)) then
      insert into clinic_finance.branch_scope_b_saved_defs(name, def) values (p.fn, d);
      done := done || p.fn;
    end if;
    execute replace(d, p.a, p.b);
  end loop;
  if cardinality(done) <> 7 then raise exception 'عدد الدوال المعدلة % بدل 7', cardinality(done); end if;
end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.fc_collect('after', x) from unnest(array['accountant','fm','sa_all','sa_sono','cron']) x;
insert into fc_res(step, ok, detail)
select 'A same output: ' || b.label || ' / ' || b.part, md5(b.body) = md5(a.body), 'md5 ' || md5(b.body) || case when md5(b.body) <> md5(a.body) then ' → ' || md5(a.body) else '' end
  from fc_out b join fc_out a on a.label = b.label and a.part = b.part and a.phase = 'after' where b.phase = 'before' order by b.label, b.part;
insert into fc_res(step, ok, detail)
select 'A saved defs 7', (select count(*) from clinic_finance.branch_scope_b_saved_defs) = 7, null;
-- B. temp Zamzam rows (triggers off, explicit branch)
do $z$
declare zm uuid := 'b0000000-0000-4000-8000-000000000002'; sa uuid := (select fp.admin_id from fc_people fp where fp.label = 'sa');
  g uuid := gen_random_uuid(); s uuid := gen_random_uuid(); e uuid := gen_random_uuid(); v uuid := gen_random_uuid(); i uuid := gen_random_uuid();
  income text := (select a.code from clinic_finance.accounts a where a.kind = 'income' order by a.code limit 1);
  main_code text := (select fx.v from fc_fixed fx where fx.k = 'main_code');
begin
  set local session_replication_role = replica;
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, branch_id) values (g, 'اختبار مؤقت — تحصيل زمزم', 0, sa, 'collection', zm);
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book, status, branch_id) values (s, g, sa, gen_random_uuid(), 0, 'submitted', zm);
  insert into clinic_finance.cash_vouchers(id, voucher_no, kind, account, shift_id, gross, reference, description, recipient, created_by)
    overriding system value
    values (v, (select coalesce(max(cv.voucher_no), 0) + 1 from clinic_finance.cash_vouchers cv), 'receive', income, s, 5, 'TEST-ZM-V-' || v::text, 'اختبار مؤقت زمزم', 'مريض زمزم اختبار مؤقت', sa);
  insert into clinic_finance.entries(id, source, source_id, description, created_by, event_no, branch_id, shift_id) overriding system value
    values (e, 'cash_voucher', v, 'قيد اختبار مؤقت زمزم', sa, (select coalesce(max(x.event_no), 0) + 1 from clinic_finance.entries x), zm, s);
  insert into clinic_finance.lines(entry_id, account, debit, credit, branch_id) values (e, main_code, 5, 0, zm), (e, income, 0, 5, zm);
  insert into clinic_finance.invoices(id, reference, patient_ref, description, amount, created_by, token, branch_id)
    values (i, 'TEST-ZM-INV-' || i::text, 'مريض زمزم اختبار مؤقت', 'اختبار مؤقت زمزم', 100, sa, gen_random_uuid(), zm);
  set local session_replication_role = origin;
  insert into fc_tmp values ('register', g), ('shift', s), ('voucher', v), ('entry', e), ('invoice', i);
end $z$;
select pg_temp.fc_collect('zamzam', x) from unnest(array['accountant','sa_sono','cron','sa_zamzam','sa_all']) x;
insert into fc_res(step, ok, detail)
select 'B Sono unchanged with Zamzam rows present: ' || b.label || ' / ' || b.part, md5(b.body) = md5(z.body),
       'md5 ' || md5(b.body) || case when md5(b.body) <> md5(z.body) then ' → ' || md5(z.body) else '' end
  from fc_out b join fc_out z on z.label = b.label and z.part = b.part and z.phase = 'zamzam'
 where b.phase = 'before' and b.label in ('accountant','sa_sono','cron') order by b.label, b.part;
insert into fc_res(step, ok, detail)
select 'B no temp Zamzam id / patient name in: ' || z.label || ' / ' || z.part,
       not exists (select 1 from fc_tmp t where position(t.id::text in z.body) > 0) and position('مريض زمزم اختبار مؤقت' in z.body) = 0,
       (select string_agg(t.k, ',') from fc_tmp t where position(t.id::text in z.body) > 0)
  from fc_out z where z.phase = 'zamzam' and z.label in ('accountant','sa_sono') order by z.label, z.part;
-- C. SA on Zamzam
insert into fc_res(step, ok, detail)
select 'C sa_zamzam main-account statement = the temp entry only',
       (select coalesce(array_agg(distinct r->>'entry_id'), '{}') from jsonb_array_elements(z.body::jsonb->'rows') r) = array[(select t.id::text from fc_tmp t where t.k = 'entry')], left(z.body, 300)
  from fc_out z where z.phase = 'zamzam' and z.label = 'sa_zamzam' and z.part = 'statement_main';
insert into fc_res(step, ok, detail)
select 'C sa_zamzam vouchers = the temp one', (select coalesce(array_agg(r->>'id'), '{}') from jsonb_array_elements(z.body::jsonb) r) = array[(select t.id::text from fc_tmp t where t.k = 'voucher')], left(z.body, 300)
  from fc_out z where z.phase = 'zamzam' and z.label = 'sa_zamzam' and z.part = 'cash_vouchers';
insert into fc_res(step, ok, detail)
select 'C sa_zamzam tax report: the temp patient invoice, no Sono finance invoice',
       position('مريض زمزم اختبار مؤقت' in z.body) > 0
       and not exists (select 1 from jsonb_array_elements(z.body::jsonb->'rows') r where r->>'doc_kind' = 'finance_invoice' and r->>'doc_id' <> (select t.id::text from fc_tmp t where t.k = 'invoice')), null
  from fc_out z where z.phase = 'zamzam' and z.label = 'sa_zamzam' and z.part = 'tax_report';
insert into fc_res(step, ok, detail)
select 'C sa_all sees the temp entry', position((select t.id::text from fc_tmp t where t.k = 'entry') in z.body) > 0, null
  from fc_out z where z.phase = 'zamzam' and z.label = 'sa_all' and z.part = 'statement_main';
-- D. direct calls by the Sono accountant with Zamzam ids
select pg_temp.fc_sign('accountant');
insert into fc_res(step, ok, detail)
select 'D accountant: Zamzam register statement refused', v like 'ERR %' and position('مريض زمزم' in v) = 0, v
  from pg_temp.fc_call(format('select public.clinic_finance_account_statement(null, current_date - 30, current_date, true, %L::uuid, 0, 200, null)', (select t.id from fc_tmp t where t.k = 'register'))) v;
insert into fc_res(step, ok, detail)
select 'D accountant: Zamzam entry origin = not found', v like 'ERR %القيد غير موجود%', v
  from pg_temp.fc_call(format('select public.clinic_finance_entry_origin(%L::uuid)', (select t.id from fc_tmp t where t.k = 'entry'))) v;
select pg_temp.fc_sign('sa_zamzam');
insert into fc_res(step, ok, detail)
select 'D sa_zamzam: a Sono register statement refused (it worked before the migration)', v like 'ERR %', left(v, 200)
  from pg_temp.fc_call(format('select public.clinic_finance_account_statement(null, current_date - 30, current_date, true, %L::uuid, 0, 200, null)',
       (select (v::uuid[])[1] from fc_fixed where k = 'registers'))) v;
insert into fc_res(step, ok, detail)
select 'D before the migration the same call worked for sa_sono', split_part((select body from fc_out where phase = 'before' and label = 'sa_sono' and part = 'register_statements'), E'\n', 1) not like '%=ERR %', null;
select pg_temp.fc_sign('cron');
select n, step, ok, detail from fc_res order by n;
select bool_and(ok) as all_ok, count(*) as steps, count(*) filter (where not ok) as failed from fc_res;
rollback;
