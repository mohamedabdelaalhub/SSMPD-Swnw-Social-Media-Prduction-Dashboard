-- Finance branch separation / H3 — salary / advance / tax / insurance REQUESTS and their PAYMENTS belong to a branch (owner 2026-12-10:
-- «موافق على خطة H3»; «ضرايب وتأمينات زمزم بتتدفع لوحدها باسم زمزم ككيان منفصل»; Zamzam has NO separate bank account → the same bank
-- GL 1112, every movement tagged with its branch).
--   1) clinic_finance.business_requests.branch_id (→ public.inventory_branches), NOT NULL, default the default branch: the existing rows
--      are all Sono (no UPDATE backfill). A BEFORE INSERT trigger fixes it once:
--        employment / payroll / advance / salary_payment → the branch of the subject's person (no person → Sono, as in H2);
--        depreciation → its asset request's branch; tax_payment → its tax request's branch; asset / tax / statutory_payment → the
--        maker's write_branch_id(). A plain UPDATE of branch_id is refused. A NEW request (status pending) for a branch the maker is
--        not a member of is refused (deny on direct calls); a cash request must name a shift of a register of THE SAME branch.
--   2) The entries a request posts carry the request's branch. post() inserts an entry without a branch and stamp_branch took the
--      branch from the shift's register or else from the REVIEWER's write_branch_id() — a Sono-picked reviewer approving a Zamzam
--      payroll put it in Sono. Now: one exact anchor in stamp_branch's «entries» arm reads a transaction-local setting
--      clinic_finance.entry_branch (unset → exactly as before), and the public wrapper clinic_finance_business_command sets it to the
--      request's branch around a review (and refuses a reviewer who is not a member of that branch), then clears it.
--   3) statutory_payment: the cap «not above the recorded liability» sums the 2141 / 2142 / 2143 lines of THE REQUEST'S BRANCH only.
--   4) Reads: tax_month / insurance_month take the paid amounts / payments of the visible branches' requests (replaces H2's «payments
--      only for a viewer who sees Sono»); the snapshot's business_requests / employment_contracts / audit / disbursements follow the
--      request's own branch (employee_balances stay per person, as in H2).
-- Sono: every existing request is Sono, no person is outside Sono today → every output for every Sono / «all» viewer is byte-identical,
-- except ONE additive key: the snapshot's business_requests list is a `select *`, so each row now also carries "branch_id" (Sono on
-- every row today; the screens ignore unknown keys). Tax / insurance months are byte-identical. Also new: a drawer payout of an
-- advance (approved insert, cash, the cashier's shift) for an employee of another branch is refused by the same-branch cash rule.
-- Cron: nothing on a schedule creates or reviews these requests — unchanged. HR payroll calculation (payload only) — unchanged.
-- Exact-once anchors with md5 guards on the live bodies built on; previous bodies saved for the exact rollback.
-- Rollback: supabase/rollbacks/20261210800000_finance_branch_scope_h3.rollback.sql — live dry-run: tests/finance-branch-scope-h3-live-rollback.sql
begin;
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
commit;
