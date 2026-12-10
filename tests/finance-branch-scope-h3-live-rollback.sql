-- Live dry-run for 20261210800000_finance_branch_scope_h3.sql (finance branch separation H3 — salary / advance / tax / insurance
-- REQUESTS and their payments belong to a branch; owner 2026-12-10 «موافق على خطة H3»; Zamzam has no bank account of its own → the
-- same bank GL, every movement tagged with its branch). Needs PR C + H1 + H2 live.
-- ONE transaction ending in ROLLBACK, run as postgres. The migration body is copied verbatim between the markers
-- (tests/finance-branch-scope-h3-sql.cjs checks it). Accounts as in the H2 dry-run: sa_all / sa_sono / sa_zamzam (the first super_admin
-- with no branch / Sono / Zamzam picked), fm, a plain accountant (Sono only), the GM (Sono only; «zamzam_gm» = the same GM with
-- Zamzam only), cron. Every business call runs in its OWN statement and is checked in the next one.
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   P. the finance period is open today (else lock_day refuses every write below);
--   A. tax month / insurance month md5 the SAME before and after the body for accountant, fm, sa_all, sa_sono, gm, cron; the snapshot the
--      SAME once the new additive business_requests[].branch_id key is removed, and that key is Sono on every row; every existing
--      request is Sono; 7 bodies saved;
--   B. a temp Zamzam employee (people row under replica, + tax entry + insurance enrollment):
--      B1 zamzam_gm requests the employment contract through the REAL public.clinic_finance_business_command → branch Zamzam;
--      B2 sa_sono (picker on Sono) approves it; B3 zamzam_gm requests the payroll (tax 400, insurance 150) → Zamzam;
--      B4 sa_sono approves → gross / tax / insurance entries, every entry AND line on Zamzam; the entry-branch setting is empty afterwards;
--      B5 a cash advance / salary payment request naming a Sono shift (plain INSERT as zamzam_gm, the stamp trigger) → refused;
--      B6 the Sono-only accountant and the Sono-only GM: request for the Zamzam employee refused; review of a pending Zamzam request
--         refused («الطلب ده تابع لفرع مش من فروعك»), the request stays pending;
--      B7 statutory payment on 2143: Zamzam liability + 50 refused although the company-wide 2143 balance covers it; the REAL
--         clinic_finance_insurance_pay for the Zamzam liability, approved by sa_sono → its entry and lines on Zamzam;
--      B8 a plain UPDATE of business_requests.branch_id refused; another UPDATE of the row still works (1 row);
--      B9 Sono viewers (accountant, sa_sono, gm): tax / insurance month byte-identical to «after», no temp request in the snapshot
--         business_requests / employment_contracts / employee_balances / disbursements / audit; Zamzam viewers (sa_zamzam, zamzam_gm):
--         the insurance month has the temp payment, every snapshot business_requests row is Zamzam and the temp ones are there;
--   T. timing: snapshot as the accountant, median of 3 after ≤ 1.5 × before.
begin;
create temp table fd_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table fd_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table fd_out(phase text, label text, part text, body text) on commit drop;
create temp table fd_tmp(k text primary key, id uuid) on commit drop;
create temp table fd_num(k text primary key, v numeric) on commit drop;
create temp table fd_r(k text primary key, r text) on commit drop;
create temp table fd_time(phase text, run int, ms numeric) on commit drop;
do $p$
declare acc_admin uuid; acc_uid uuid;
begin
  if to_regclass('clinic_finance.branch_scope_h2_saved_defs') is null or to_regclass('clinic_people.people_branch_log') is null then raise exception 'PR C + H1 + H2 must be live first'; end if;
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
-- the snapshot without the one additive key H3 brings (business_requests[].branch_id — the list is a «select *»)
create function pg_temp.fd_strip(b text) returns text language plpgsql as $f$
declare j jsonb;
begin
  begin j := b::jsonb; exception when others then return b; end;
  if jsonb_typeof(j) = 'object' and jsonb_typeof(j->'business_requests') = 'array' then
    j := jsonb_set(j, '{business_requests}', (select coalesce(jsonb_agg(e - 'branch_id' order by o), '[]'::jsonb) from jsonb_array_elements(j->'business_requests') with ordinality t(e, o)));
  end if;
  return j::text;
end $f$;
-- the ids of the request-like elements of a snapshot list
create function pg_temp.fd_ids(b text, p_key text) returns text[] language plpgsql as $f$
declare j jsonb;
begin
  begin j := b::jsonb; exception when others then return '{}'; end;
  if jsonb_typeof(j->p_key) <> 'array' then return '{}'; end if;
  return (select coalesce(array_agg(x), '{}') from jsonb_array_elements(j->p_key) e cross join lateral unnest(array[e->>'id', e->>'entity_id', e->>'request_id']) x where x is not null);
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
-- one business command as one person; the result (OK / ERR …) in fd_r, a new request id in fd_tmp
create function pg_temp.fd_cmd(p_key text, p_label text, p_action text, p_payload jsonb) returns void language plpgsql as $f$
declare v uuid;
begin
  perform pg_temp.fd_sign(p_label);
  begin
    v := public.clinic_finance_business_command(p_action, p_payload, gen_random_uuid());
    insert into fd_r values (p_key, 'OK');
    if p_action = 'request' then insert into fd_tmp values (p_key, v); end if;
  exception when others then insert into fd_r values (p_key, 'ERR ' || sqlstate || ' ' || sqlerrm);
  end;
  perform pg_temp.fd_sign('cron');
end $f$;
-- any statement as one person; OK + the row count, or ERR …
create function pg_temp.fd_try(p_key text, p_label text, p_sql text) returns void language plpgsql as $f$
declare n bigint;
begin
  perform pg_temp.fd_sign(p_label);
  begin
    execute p_sql; get diagnostics n = row_count;
    insert into fd_r values (p_key, 'OK ' || n);
  exception when others then insert into fd_r values (p_key, 'ERR ' || sqlstate || ' ' || sqlerrm);
  end;
  perform pg_temp.fd_sign('cron');
end $f$;
insert into fd_res(step, ok, detail)
select 'P the finance period is open today', not exists (select 1 from clinic_finance.periods xp where xp.closed_through >= (now() at time zone 'Africa/Cairo')::date),
       (select 'closed_through ' || max(xp.closed_through) from clinic_finance.periods xp);
select pg_temp.fd_collect('before', x) from unnest(array['accountant','fm','sa_all','sa_sono','gm','cron']) x;
select pg_temp.fd_timing('before');
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.branch_scope_h3_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.branch_scope_h2_saved_defs') is null then raise exception 'طبّق 20261210700000_finance_branch_scope_h2 الأول'; end if;
  if exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'business_requests' and column_name = 'branch_id')
    then raise exception 'عمود فرع الطلبات موجود قبل كده — راجع'; end if;
  if public.default_branch_id() is distinct from '00000000-0000-4000-8000-000000000002'::uuid
    then raise exception 'الفرع الافتراضي مش سونو حدائق الأهرام — راجع'; end if;
end $$;

create table clinic_finance.branch_scope_h3_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.branch_scope_h3_saved_defs enable row level security;
revoke all on clinic_finance.branch_scope_h3_saved_defs from public, anon, authenticated;

-- 1) the column + the stamp
alter table clinic_finance.business_requests add column branch_id uuid not null default '00000000-0000-4000-8000-000000000002'
  references public.inventory_branches(id);
alter table clinic_finance.business_requests alter column branch_id set default public.default_branch_id();
create index business_requests_branch_idx on clinic_finance.business_requests(branch_id);
comment on column clinic_finance.business_requests.branch_id is 'فرع الطلب (المالك 2026-12-10، H3): مرتب/سلفة/عقد = فرع الموظف؛ إهلاك = فرع الأصل؛ سداد ضريبة = فرع الضريبة؛ الباقي = فرع اللي عمل الطلب. ثابت ولا يتغير';

create function clinic_finance.business_request_branch_stamp() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare b uuid; sb uuid;
begin
  if tg_op = 'UPDATE' then
    if new.branch_id is distinct from old.branch_id then raise exception 'فرع الطلب ثابت ولا يتغير' using errcode = '42501'; end if;
    return new;
  end if;
  if new.kind in ('employment', 'payroll', 'advance', 'salary_payment') then
    select p.branch_id into b from clinic_people.people p where p.finance_subject = new.subject or p.code = new.subject
      order by (p.finance_subject = new.subject) desc, p.id limit 1;
  elsif new.kind = 'depreciation' then
    select x.branch_id into b from clinic_finance.business_requests x where x.id = clinic_finance.try_uuid(new.payload->>'asset_id');
  elsif new.kind = 'tax_payment' then
    select x.branch_id into b from clinic_finance.business_requests x where x.id = clinic_finance.try_uuid(new.payload->>'tax_id');
  elsif public.my_admin_id() is not null then
    b := public.write_branch_id();
  end if;
  new.branch_id := coalesce(b, public.default_branch_id());
  if new.payload->>'method' = 'cash' and clinic_finance.try_uuid(new.payload->>'shift_id') is not null then
    select r.branch_id into sb from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
     where s.id = clinic_finance.try_uuid(new.payload->>'shift_id');
    if sb is not null and sb <> new.branch_id then
      raise exception 'الطلب ده تابع لفرع تاني؛ الصرف الكاش لازم يكون من خزنة نفس الفرع' using errcode = '42501'; end if;
  end if;
  if new.status = 'pending' and public.my_admin_id() is not null and not public.can_see_branch(new.branch_id) then
    raise exception 'الطلب ده تابع لفرع مش من فروعك' using errcode = '42501'; end if;
  return new;
end $$;
revoke all on function clinic_finance.business_request_branch_stamp() from public, anon, authenticated;
-- «business_requests_aa_…» sorts before offboarding_guard_business_request
create trigger business_requests_aa_branch_stamp before insert or update of branch_id on clinic_finance.business_requests
  for each row execute function clinic_finance.business_request_branch_stamp();

-- 4b) the snapshot people lists: business_requests / employment_contracts by the request's own branch (replaced whole, H2's saved)
insert into clinic_finance.branch_scope_h3_saved_defs(name, def)
  values ('clinic_finance.branch_scope_people(jsonb,uuid[])', pg_get_functiondef('clinic_finance.branch_scope_people(jsonb,uuid[])'::regprocedure));
do $$ begin
  if left(md5((select def from clinic_finance.branch_scope_h3_saved_defs where name = 'clinic_finance.branch_scope_people(jsonb,uuid[])')), 8) <> '93812e0d'
    then raise exception 'نسخة clinic_finance.branch_scope_people على السيرفر اتغيرت — راجع'; end if;
end $$;
create or replace function clinic_finance.branch_scope_people(v jsonb, vis uuid[]) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare fs jsonb; vs jsonb; sd boolean; hb jsonb; k text;
begin
  if vis is null or jsonb_typeof(v) is distinct from 'object' then return v; end if;
  sd := clinic_finance.in_branches(null, vis);
  select coalesce(jsonb_object_agg(q.s, true) filter (where not q.ok), '{}'::jsonb), coalesce(jsonb_object_agg(q.s, true) filter (where q.ok), '{}'::jsonb) into fs, vs
    from (select distinct x.s, clinic_finance.in_branches(p.branch_id, vis) ok from clinic_people.people p
            cross join lateral (values (p.code), (p.finance_subject)) x(s) where nullif(x.s, '') is not null) q;
  -- the requests of an invisible branch (H3: a request carries its own branch)
  select coalesce(jsonb_object_agg(b.id::text, true), '{}'::jsonb) into hb from clinic_finance.business_requests b where not clinic_finance.in_branches(b.branch_id, vis);
  if sd and fs = '{}'::jsonb and hb = '{}'::jsonb then return v; end if;
  foreach k in array array['business_requests', 'employee_balances', 'employment_contracts'] loop
    if jsonb_typeof(v->k) = 'array' and exists (select 1 from jsonb_array_elements(v->k) e where clinic_finance.request_row_hidden(k, e, fs, vs, sd, hb)) then
      v := jsonb_set(v, array[k], (select coalesce(jsonb_agg(e order by o), '[]'::jsonb) from jsonb_array_elements(v->k) with ordinality t(e, o)
        where not clinic_finance.request_row_hidden(k, e, fs, vs, sd, hb)));
    end if;
  end loop;
  if sd and hb <> '{}'::jsonb then
    foreach k in array array['audit', 'disbursements'] loop
      if jsonb_typeof(v->k) = 'array' and exists (select 1 from jsonb_array_elements(v->k) e where hb ?| array_remove(array[e->>'id', e->>'entity_id', e->>'request_id'], null)) then
        v := jsonb_set(v, array[k], (select coalesce(jsonb_agg(e order by o), '[]'::jsonb) from jsonb_array_elements(v->k) with ordinality t(e, o)
          where not (hb ?| array_remove(array[e->>'id', e->>'entity_id', e->>'request_id'], null))));
      end if;
    end loop;
  end if;
  return v;
end $$;
-- a business_requests / employment_contracts row that names a request → that request's branch; anything else (employee_balances, a row
-- without a request id) → its subject's person, exactly as H2
create function clinic_finance.request_row_hidden(k text, e jsonb, fs jsonb, vs jsonb, sd boolean, hb jsonb) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when k <> 'employee_balances' and exists (select 1 from clinic_finance.business_requests b where b.id = clinic_finance.try_uuid(e->>'id'))
              then hb ? (e->>'id')
              else clinic_finance.subject_hidden(e->>'subject', fs, vs, sd) end $$;
revoke all on function clinic_finance.branch_scope_people(jsonb, uuid[]), clinic_finance.request_row_hidden(text, jsonb, jsonb, jsonb, boolean, jsonb)
  from public, anon, authenticated;

-- 2) 3) 4) exact anchors on the live bodies
do $$
declare
  p record; d text; n int; done text[] := '{}'; g record;
  wr text := 'public.clinic_finance_business_command(text,jsonb,uuid)'; fb text := 'clinic_people.finance_business_v1(text,jsonb,uuid)';
  st text := 'clinic_finance.stamp_branch()'; tx text := 'clinic_finance.tax_month(date,text)'; im text := 'clinic_finance.insurance_month(date)';
  co text := 'clinic_finance.branch_scope_company(jsonb)';
begin
  -- the live bodies these anchors were written on (md5 of pg_get_functiondef, first 8 hex)
  for g in select * from (values (wr, 'be7c1d3f'), (fb, '5ad2caa5'), (st, '90259491'), (tx, '2358019f'), (im, '21561563'), (co, 'fe9550fa')) t(fn, h) loop
    if to_regprocedure(g.fn) is null then raise exception 'الدالة % مش موجودة', g.fn; end if;
    if left(md5(pg_get_functiondef(g.fn::regprocedure)), 8) <> g.h then raise exception 'نسخة % على السيرفر اتغيرت — راجع', g.fn; end if;
  end loop;
  for p in
    select * from (values
      (wr, '  v := clinic_finance.business_command_before_employee_debt(p_action, p_payload, p_token);',
           E'  if p_action = ''review'' and r.id is not null then\n' ||
           E'    if public.my_admin_id() is not null and not public.can_see_branch(r.branch_id) then raise exception ''الطلب ده تابع لفرع مش من فروعك'' using errcode = ''42501''; end if;\n' ||
           E'    perform set_config(''clinic_finance.entry_branch'', r.branch_id::text, true);\n' ||
           E'  end if;\n' ||
           E'  v := clinic_finance.business_command_before_employee_debt(p_action, p_payload, p_token);\n' ||
           E'  perform set_config(''clinic_finance.entry_branch'', '''', true);', 1),
      (fb, 'select coalesce(sum(l.credit-l.debit),0) into used from clinic_finance.lines l where l.account=r.payload->>''account'';',
           'select coalesce(sum(l.credit-l.debit),0) into used from clinic_finance.lines l where l.account=r.payload->>''account'' and coalesce(l.branch_id,public.default_branch_id())=r.branch_id;', 1),
      (st, E'      new.branch_id := coalesce(b, new.branch_id, public.write_branch_id());\n    when ''lines'' then',
           E'      new.branch_id := coalesce(b, new.branch_id, clinic_finance.try_uuid(current_setting(''clinic_finance.entry_branch'', true)), public.write_branch_id());\n    when ''lines'' then', 1),
      (tx, 'join clinic_finance.business_requests b on b.id = p.request_id where p.month = m and p.tax_type = p_type and sd',
           'join clinic_finance.business_requests b on b.id = p.request_id where p.month = m and p.tax_type = p_type and clinic_finance.in_branches(b.branch_id, pb)', 2),
      (im, 'join clinic_finance.business_requests b on b.id = p.request_id where p.month = m and sd',
           'join clinic_finance.business_requests b on b.id = p.request_id where p.month = m and clinic_finance.in_branches(b.branch_id, pb)', 2),
      (co, E'    union all select b.id from clinic_finance.business_requests b where exists (select 1 from clinic_people.people p\n      where (p.finance_subject = b.subject or p.code = b.subject) and p.branch_id = any(vis))) t;',
           E'    union all select b.id from clinic_finance.business_requests b where b.branch_id = any(vis)) t;', 1)
    ) as t(fn, a, b, expected)
  loop
    d := pg_get_functiondef(p.fn::regprocedure);
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> p.expected then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل %) — راجع', p.fn, n, p.expected; end if;
    if not (p.fn = any(done)) then
      insert into clinic_finance.branch_scope_h3_saved_defs(name, def) values (p.fn, d);
      done := done || p.fn;
    end if;
    execute replace(d, p.a, p.b);
  end loop;
  if cardinality(done) <> 6 then raise exception 'عدد الدوال المعدلة % بدل 6', cardinality(done); end if;
end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.fd_collect('after', x) from unnest(array['accountant','fm','sa_all','sa_sono','gm','cron']) x;
select pg_temp.fd_timing('after');
insert into fd_res(step, ok, detail)
select 'A same output: ' || b.label || ' / ' || b.part || case when b.part = 'snapshot' then ' (without business_requests[].branch_id)' else '' end,
       md5(case when b.part = 'snapshot' then pg_temp.fd_strip(b.body) else b.body end) = md5(case when b.part = 'snapshot' then pg_temp.fd_strip(a.body) else a.body end),
       'md5 ' || md5(b.body) || case when md5(case when b.part = 'snapshot' then pg_temp.fd_strip(b.body) else b.body end) <> md5(case when b.part = 'snapshot' then pg_temp.fd_strip(a.body) else a.body end)
         then ' → ' || md5(a.body) || ' — ' || pg_temp.fd_diff(pg_temp.fd_strip(b.body), pg_temp.fd_strip(a.body)) else '' end
  from fd_out b join fd_out a on a.label = b.label and a.part = b.part and a.phase = 'after' where b.phase = 'before' order by b.label, b.part;
insert into fd_res(step, ok, detail)
select 'A the additive key: every snapshot business_requests row of ' || a.label || ' has branch_id = Sono',
       a.body like 'ERR %' or not exists (select 1 from jsonb_array_elements(coalesce(a.body::jsonb->'business_requests', '[]')) e where e->>'branch_id' is distinct from public.default_branch_id()::text),
       left(a.body, 120)
  from fd_out a where a.phase = 'after' and a.part = 'snapshot' order by a.label;
insert into fd_res(step, ok, detail)
select 'A every existing request is Sono; 7 bodies saved', (select count(*) from clinic_finance.business_requests xb where xb.branch_id <> public.default_branch_id()) = 0
       and (select count(*) from clinic_finance.branch_scope_h3_saved_defs) = 7, (select count(*) || ' requests' from clinic_finance.business_requests);
insert into fd_res(step, ok, detail)
select 'T timing: accountant snapshot median after ≤ 1.5 × before', a.med <= 1.5 * b.med, 'before ' || b.med || ' ms, after ' || a.med || ' ms'
  from (select percentile_cont(0.5) within group (order by ms) med from fd_time where phase = 'before') b,
       (select percentile_cont(0.5) within group (order by ms) med from fd_time where phase = 'after') a;
-- B. a temp Zamzam employee (only the people / tax / insurance rows under replica; every request through the real code)
do $z$
declare zm uuid := 'b0000000-0000-4000-8000-000000000002'; sa uuid := (select fp.admin_id from fd_people fp where fp.label = 'sa');
  pid uuid := gen_random_uuid(); m date := date_trunc('month', (now() at time zone 'Africa/Cairo'))::date;
begin
  set local session_replication_role = replica;
  insert into clinic_people.people(id, code, full_name, finance_subject, branch_id, created_by)
    values (pid, 'TEST-H3-EMP', 'موظف زمزم اختبار H3 مؤقت', 'TEST-H3-SUBJ', zm, sa);
  insert into clinic_people.tax_entries(person_id, month, tax_type, amount, taxable_base, reference, created_by) values (pid, m, 'salary_income', 400, 4000, 'TEST-H3-TAX', sa);
  insert into clinic_people.insurance_enrollments(person_id, insurance_type, insurance_number, employee_deduction, center_share, started_on, created_by)
    values (pid, 'social', 'TEST-H3-INS', 150, 250, m - 30, sa);
  set local session_replication_role = origin;
  insert into fd_tmp values ('person', pid);
  insert into fd_tmp select 'sono_shift', xs.id from clinic_finance.shifts xs join clinic_finance.registers xg on xg.id = xs.register_id
   where xg.branch_id = public.default_branch_id() order by xs.opened_at desc nulls last, xs.id limit 1;
end $z$;
-- B1 / B2 the employment contract
select pg_temp.fd_cmd('contract', 'zamzam_gm', 'request', jsonb_build_object('kind', 'employment', 'subject', 'TEST-H3-SUBJ', 'reference', 'TEST-H3-CNT', 'note', 'عقد اختبار مؤقت',
  'base', 5000, 'from', (date_trunc('month', now()) - interval '2 months')::date::text, 'to', (date_trunc('month', now()) + interval '12 months')::date::text, 'employee_name', 'موظف زمزم اختبار H3 مؤقت'));
insert into fd_res(step, ok, detail)
select 'B1 zamzam_gm requests the employment contract → branch Zamzam', (select r from fd_r where k = 'contract') = 'OK'
       and (select xb.branch_id from clinic_finance.business_requests xb where xb.id = (select id from fd_tmp where k = 'contract')) = 'b0000000-0000-4000-8000-000000000002'::uuid,
       (select r from fd_r where k = 'contract');
select pg_temp.fd_cmd('contract_ok', 'sa_sono', 'review', jsonb_build_object('id', (select id from fd_tmp where k = 'contract'), 'approve', true, 'note', 'موافقة اختبار'));
insert into fd_res(step, ok, detail)
select 'B2 sa_sono approves the contract', (select r from fd_r where k = 'contract_ok') = 'OK'
       and (select xb.status from clinic_finance.business_requests xb where xb.id = (select id from fd_tmp where k = 'contract')) = 'approved', (select r from fd_r where k = 'contract_ok');
-- B3 / B4 the payroll
select pg_temp.fd_cmd('payroll', 'zamzam_gm', 'request', jsonb_build_object('kind', 'payroll', 'subject', 'TEST-H3-SUBJ', 'reference', 'TEST-H3-PAY', 'note', 'مرتب اختبار مؤقت',
  'contract_id', (select id from fd_tmp where k = 'contract'), 'month', date_trunc('month', now())::date::text, 'tax', 400, 'insurance', 150));
insert into fd_res(step, ok, detail)
select 'B3 zamzam_gm requests the payroll → branch Zamzam', (select r from fd_r where k = 'payroll') = 'OK'
       and (select xb.branch_id from clinic_finance.business_requests xb where xb.id = (select id from fd_tmp where k = 'payroll')) = 'b0000000-0000-4000-8000-000000000002'::uuid,
       (select r from fd_r where k = 'payroll');
select pg_temp.fd_cmd('payroll_ok', 'sa_sono', 'review', jsonb_build_object('id', (select id from fd_tmp where k = 'payroll'), 'approve', true, 'note', 'موافقة اختبار'));
insert into fd_res(step, ok, detail)
select 'B4 sa_sono (picker Sono) approves the payroll → gross + tax + insurance entries, every entry and line on Zamzam',
       (select r from fd_r where k = 'payroll_ok') = 'OK'
       and (select count(*) from clinic_finance.entries xe where xe.source_id = (select id from fd_tmp where k = 'payroll')) >= 3
       and not exists (select 1 from clinic_finance.entries xe where xe.source_id = (select id from fd_tmp where k = 'payroll') and xe.branch_id <> 'b0000000-0000-4000-8000-000000000002'::uuid)
       and (select count(*) from clinic_finance.lines xl join clinic_finance.entries xe on xe.id = xl.entry_id where xe.source_id = (select id from fd_tmp where k = 'payroll'))
           = 2 * (select count(*) from clinic_finance.entries xe where xe.source_id = (select id from fd_tmp where k = 'payroll'))
       and not exists (select 1 from clinic_finance.lines xl join clinic_finance.entries xe on xe.id = xl.entry_id
                        where xe.source_id = (select id from fd_tmp where k = 'payroll') and xl.branch_id <> 'b0000000-0000-4000-8000-000000000002'::uuid),
       (select r from fd_r where k = 'payroll_ok') || ' / branches ' || (select string_agg(distinct xe.branch_id::text, ',') from clinic_finance.entries xe where xe.source_id = (select id from fd_tmp where k = 'payroll'));
insert into fd_res(step, ok, detail)
select 'B4 the entry-branch setting is empty after the review', coalesce(current_setting('clinic_finance.entry_branch', true), '') = '', current_setting('clinic_finance.entry_branch', true);
-- B5 cash only from a shift of the same branch (the stamp trigger; a plain insert as zamzam_gm)
select pg_temp.fd_try('cash_adv', 'zamzam_gm', format($s$insert into clinic_finance.business_requests(kind, subject, reference, amount, payload, created_by, token)
  values ('advance', 'TEST-H3-SUBJ', 'TEST-H3-ADV', 100, jsonb_build_object('method', 'cash', 'shift_id', %L, 'note', 'سلفة كاش اختبار'), public.my_admin_id(), gen_random_uuid())$s$, (select id from fd_tmp where k = 'sono_shift')));
select pg_temp.fd_try('cash_sal', 'zamzam_gm', format($s$insert into clinic_finance.business_requests(kind, subject, reference, amount, payload, created_by, token)
  values ('salary_payment', 'TEST-H3-SUBJ', 'TEST-H3-SAL', 100, jsonb_build_object('method', 'cash', 'shift_id', %L, 'note', 'صرف كاش اختبار'), public.my_admin_id(), gen_random_uuid())$s$, (select id from fd_tmp where k = 'sono_shift')));
insert into fd_res(step, ok, detail)
select 'B5 ' || x || ' for the Zamzam employee from a Sono shift → refused', (select id from fd_tmp where k = 'sono_shift') is not null
       and (select r from fd_r where k = x) like '%الصرف الكاش لازم يكون من خزنة نفس الفرع%', coalesce((select r from fd_r where k = x), 'no Sono shift live')
  from unnest(array['cash_adv','cash_sal']) x;
-- B6 Sono-only people: no request for, no review of a Zamzam request
select pg_temp.fd_cmd('pending_sp', 'zamzam_gm', 'request', jsonb_build_object('kind', 'salary_payment', 'subject', 'TEST-H3-SUBJ', 'reference', 'TEST-H3-SP', 'note', 'صرف مرتب اختبار', 'amount', 100, 'method', 'bank'));
select pg_temp.fd_cmd('acc_request', 'accountant', 'request', jsonb_build_object('kind', 'advance', 'subject', 'TEST-H3-SUBJ', 'reference', 'TEST-H3-ADV-S', 'note', 'سلفة من سونو', 'amount', 50, 'method', 'bank'));
select pg_temp.fd_cmd('gm_request', 'gm', 'request', jsonb_build_object('kind', 'advance', 'subject', 'TEST-H3-SUBJ', 'reference', 'TEST-H3-ADV-G', 'note', 'سلفة من سونو', 'amount', 50, 'method', 'bank'));
select pg_temp.fd_cmd('acc_review', 'accountant', 'review', jsonb_build_object('id', (select id from fd_tmp where k = 'pending_sp'), 'approve', true, 'note', 'موافقة اختبار'));
select pg_temp.fd_cmd('gm_review', 'gm', 'review', jsonb_build_object('id', (select id from fd_tmp where k = 'pending_sp'), 'approve', true, 'note', 'موافقة اختبار'));
select pg_temp.fd_cmd('gm_reject', 'gm', 'review', jsonb_build_object('id', (select id from fd_tmp where k = 'pending_sp'), 'approve', false, 'note', 'رفض اختبار'));
insert into fd_res(step, ok, detail)
select 'B6 the pending Zamzam salary payment (bank) was created on Zamzam', (select r from fd_r where k = 'pending_sp') = 'OK'
       and (select xb.branch_id from clinic_finance.business_requests xb where xb.id = (select id from fd_tmp where k = 'pending_sp')) = 'b0000000-0000-4000-8000-000000000002'::uuid,
       (select r from fd_r where k = 'pending_sp');
insert into fd_res(step, ok, detail)
select 'B6 accountant (Sono only) request for the Zamzam employee → refused', (select r from fd_r where k = 'acc_request') like 'ERR %'
       and ((select r from fd_r where k = 'acc_request') like '%الطلب ده تابع لفرع مش من فروعك%' or (select r from fd_r where k = 'acc_request') like '%ليس لديك صلاحية%'),
       (select r from fd_r where k = 'acc_request');
insert into fd_res(step, ok, detail)
select 'B6 ' || x || ' → refused: not one of your branches', (select r from fd_r where k = x) like '%الطلب ده تابع لفرع مش من فروعك%', (select r from fd_r where k = x)
  from unnest(array['gm_request','acc_review','gm_review','gm_reject']) x;
insert into fd_res(step, ok, detail)
select 'B6 the Zamzam request is still pending', (select xb.status from clinic_finance.business_requests xb where xb.id = (select id from fd_tmp where k = 'pending_sp')) = 'pending', null;
-- B7 statutory payment capped by the branch's own 2143 liability. Live Sono 2143 may be 0, so a TEMP balanced Sono entry (2143 credit 100 /
-- 3199 debit 100) is seeded under replica (the columns post() writes), and DELETED again right after B7
-- (before B9), so the Sono views are untouched.
do $s$
declare eid uuid := gen_random_uuid();
begin
  -- the same columns clinic_finance.post() writes (every other column has its default); branch set explicitly (no stamp under replica)
  set local session_replication_role = replica;
  insert into clinic_finance.entries(id, source, source_id, description, shift_id, created_by, branch_id)
    values (eid, 'payroll_insurance', null, 'TEST-H3-SEED', null, (select fp.admin_id from fd_people fp where fp.label = 'sa'), public.default_branch_id());
  insert into clinic_finance.lines(entry_id, account, debit, credit, branch_id)
    values (eid, '2143', 0, 100, public.default_branch_id()), (eid, '3199', 100, 0, public.default_branch_id());
  set local session_replication_role = origin;
  insert into fd_tmp values ('seed_entry', eid);
end $s$;
insert into fd_num select 'zl', coalesce(sum(xl.credit - xl.debit), 0) from clinic_finance.lines xl where xl.account = '2143' and xl.branch_id = 'b0000000-0000-4000-8000-000000000002'::uuid;
insert into fd_num select 'sl', coalesce(sum(xl.credit - xl.debit), 0) from clinic_finance.lines xl where xl.account = '2143' and xl.branch_id <> 'b0000000-0000-4000-8000-000000000002'::uuid;
select pg_temp.fd_cmd('stat_over', 'zamzam_gm', 'request', jsonb_build_object('kind', 'statutory_payment', 'subject', 'تأمينات اختبار', 'reference', 'TEST-H3-ST1', 'note', 'سداد تأمينات اختبار',
  'amount', (select v from fd_num where k = 'zl') + 50, 'method', 'bank', 'account', '2143'));
select pg_temp.fd_cmd('stat_over_ok', 'sa_sono', 'review', jsonb_build_object('id', (select id from fd_tmp where k = 'stat_over'), 'approve', true, 'note', 'موافقة اختبار'));
insert into fd_res(step, ok, detail)
select 'B7 Zamzam statutory 2143 payment of its liability + 50 → refused (the company-wide balance would cover it)',
       (select r from fd_r where k = 'stat_over') = 'OK' and (select r from fd_r where k = 'stat_over_ok') like '%السداد يتجاوز الالتزام المثبت%'
       and (select v from fd_num where k = 'sl') >= 50,
       'Zamzam 2143 ' || (select v from fd_num where k = 'zl') || ', others ' || (select v from fd_num where k = 'sl') || ' — ' || (select r from fd_r where k = 'stat_over_ok');
-- remove the B7 seed again (the Sono views in B9 must be untouched)
do $s$ begin
  set local session_replication_role = replica;
  delete from clinic_finance.lines where entry_id = (select id from fd_tmp where k = 'seed_entry');
  delete from clinic_finance.entries where id = (select id from fd_tmp where k = 'seed_entry');
  set local session_replication_role = origin;
end $s$;
insert into fd_res(step, ok, detail)
select 'B7 seed removed', not exists (select 1 from clinic_finance.entries where id = (select id from fd_tmp where k = 'seed_entry'))
   and not exists (select 1 from clinic_finance.lines where entry_id = (select id from fd_tmp where k = 'seed_entry')), null;
do $i$
declare rid uuid; amt numeric := least((select xn.v from fd_num xn where xn.k = 'zl'), 400);
begin
  perform pg_temp.fd_sign('zamzam_gm');
  begin
    rid := public.clinic_finance_insurance_pay(date_trunc('month', (now() at time zone 'Africa/Cairo'))::date, amt, 'bank', null, 'TEST-H3-INSPAY', 'سداد تأمينات اختبار', gen_random_uuid());
    insert into fd_r values ('ins_pay', 'OK'); insert into fd_tmp values ('ins_pay', rid);
  exception when others then insert into fd_r values ('ins_pay', 'ERR ' || sqlstate || ' ' || sqlerrm);
  end;
  perform pg_temp.fd_sign('cron');
end $i$;
select pg_temp.fd_cmd('ins_pay_ok', 'sa_sono', 'review', jsonb_build_object('id', (select id from fd_tmp where k = 'ins_pay'), 'approve', true, 'note', 'موافقة اختبار'));
insert into fd_res(step, ok, detail)
select 'B7 the real insurance payment of the Zamzam liability, approved by sa_sono → Zamzam request, entry and lines',
       (select r from fd_r where k = 'ins_pay') = 'OK' and (select r from fd_r where k = 'ins_pay_ok') = 'OK'
       and (select xb.branch_id from clinic_finance.business_requests xb where xb.id = (select id from fd_tmp where k = 'ins_pay')) = 'b0000000-0000-4000-8000-000000000002'::uuid
       and exists (select 1 from clinic_finance.entries xe where xe.source_id = (select id from fd_tmp where k = 'ins_pay'))
       and not exists (select 1 from clinic_finance.lines xl join clinic_finance.entries xe on xe.id = xl.entry_id
                        where xe.source_id = (select id from fd_tmp where k = 'ins_pay') and (xl.branch_id <> 'b0000000-0000-4000-8000-000000000002'::uuid or xe.branch_id <> xl.branch_id)),
       (select r from fd_r where k = 'ins_pay') || ' / ' || (select r from fd_r where k = 'ins_pay_ok');
-- B8 the request branch never moves
select pg_temp.fd_try('move', 'sa_sono', format('update clinic_finance.business_requests set branch_id = public.default_branch_id() where id = %L', (select id from fd_tmp where k = 'payroll')));
select pg_temp.fd_try('touch', 'cron', format('update clinic_finance.business_requests set review_note = review_note where id = %L', (select id from fd_tmp where k = 'payroll')));
insert into fd_res(step, ok, detail)
select 'B8 a plain UPDATE of branch_id → refused', (select r from fd_r where k = 'move') like '%فرع الطلب ثابت ولا يتغير%', (select r from fd_r where k = 'move');
insert into fd_res(step, ok, detail)
select 'B8 another UPDATE of the row still works', (select r from fd_r where k = 'touch') = 'OK 1', (select r from fd_r where k = 'touch');
-- B9 the views
select pg_temp.fd_collect('zamzam', x) from unnest(array['accountant','sa_sono','gm','sa_zamzam','zamzam_gm']) x;
insert into fd_res(step, ok, detail)
select 'B9 Sono unchanged with the Zamzam activity: ' || b.label || ' / ' || b.part, md5(b.body) = md5(z.body),
       'md5 ' || md5(b.body) || case when md5(b.body) <> md5(z.body) then ' → ' || md5(z.body) || ' — ' || pg_temp.fd_diff(b.body, z.body) else '' end
  from fd_out b join fd_out z on z.label = b.label and z.part = b.part and z.phase = 'zamzam'
 where b.phase = 'after' and b.label in ('accountant','sa_sono','gm') and b.part in ('tax_month','insurance_month') order by b.label, b.part;
insert into fd_res(step, ok, detail)
select 'B9 no temp request in the Sono snapshot lists: ' || z.label,
       not ((pg_temp.fd_ids(z.body, 'business_requests') || pg_temp.fd_ids(z.body, 'employment_contracts') || pg_temp.fd_ids(z.body, 'disbursements') || pg_temp.fd_ids(z.body, 'audit'))
            && (select array_agg(t.id::text) from fd_tmp t where t.k not in ('person','sono_shift')))
       and position('TEST-H3-SUBJ' in coalesce(z.body::jsonb->>'business_requests', '') || coalesce(z.body::jsonb->>'employee_balances', '') || coalesce(z.body::jsonb->>'employment_contracts', '')) = 0,
       left(z.body, 120)
  from fd_out z where z.phase = 'zamzam' and z.label in ('accountant','sa_sono','gm') and z.part = 'snapshot' and z.body not like 'ERR %';
insert into fd_res(step, ok, detail)
select 'B9 ' || z.label || ' / insurance month has the temp Zamzam payment', exists (select 1 from jsonb_array_elements(z.body::jsonb->'payments') e where e->>'reference' = 'TEST-H3-INSPAY'),
       left(z.body::jsonb->>'payments', 300)
  from fd_out z where z.phase = 'zamzam' and z.label in ('sa_zamzam','zamzam_gm') and z.part = 'insurance_month' and z.body not like 'ERR %';
insert into fd_res(step, ok, detail)
select 'B9 ' || z.label || ' / insurance month: no temp payment for a Sono viewer', position('TEST-H3-INSPAY' in z.body) = 0, null
  from fd_out z where z.phase = 'zamzam' and z.label in ('accountant','sa_sono','gm') and z.part = 'insurance_month';
insert into fd_res(step, ok, detail)
select 'B9 ' || z.label || ' / snapshot business_requests: every row Zamzam, the temp requests there',
       not exists (select 1 from jsonb_array_elements(coalesce(z.body::jsonb->'business_requests', '[]')) e where e->>'branch_id' is distinct from 'b0000000-0000-4000-8000-000000000002')
       and exists (select 1 from jsonb_array_elements(coalesce(z.body::jsonb->'business_requests', '[]')) e where e->>'reference' = 'TEST-H3-PAY'),
       left(coalesce(z.body::jsonb->>'business_requests', ''), 200)
  from fd_out z where z.phase = 'zamzam' and z.label in ('sa_zamzam','zamzam_gm') and z.part = 'snapshot' and z.body not like 'ERR %';
insert into fd_res(step, ok, detail)
select 'B9 ' || z.label || ' / snapshot disbursements / audit: no request of another branch',
       not ((pg_temp.fd_ids(z.body, 'disbursements') || pg_temp.fd_ids(z.body, 'audit'))
            && (select coalesce(array_agg(xb.id::text), '{}') from clinic_finance.business_requests xb where xb.branch_id <> 'b0000000-0000-4000-8000-000000000002'::uuid)), null
  from fd_out z where z.phase = 'zamzam' and z.label in ('sa_zamzam','zamzam_gm') and z.part = 'snapshot' and z.body not like 'ERR %';
select pg_temp.fd_sign('cron');
select n, step, ok, detail from fd_res order by n;
select bool_and(ok) as all_ok, count(*) as steps, count(*) filter (where not ok) as failed from fd_res;
rollback;
