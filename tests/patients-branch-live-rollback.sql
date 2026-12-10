-- Live dry-run for 20261210400000_patients_branch.sql (patient archive per branch — step A1; owner «كل فرع ليه أرشيف لوحده»).
-- ONE transaction ending in ROLLBACK, run as postgres BEFORE the migration is live. Nothing is kept. The migration body is copied
-- verbatim between the markers (tests/patients-branch-sql.cjs checks it). Output: ONE table (step, ok, detail) — counts / codes only,
-- no patient names or phones (the 4 test rows use fake 0199999990x numbers and are rolled back). Real accounts: the first active super_admin and a plain reception account (docs/LIVE-TESTS.md snippet).
-- Expected: every ok = true (last row «all checks»):
--   every existing patient is Sono; every other column of every patient byte-identical (md5 before = after); same count;
--   a new patient by reception → Sono with a 'P-YYYY-NNNNNN' code (today's behaviour); super_admin into Zamzam → 'ZM-P-…';
--   reception into Zamzam → refused; Sono codes stay consecutive around the Zamzam insert (Zamzam's OWN counter, ZM-P-YYYY-000001);
--   changing a patient's branch → refused.
begin;
create temp table pb_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table pb_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table pb_before(n bigint, sig text) on commit drop;
do $p$
declare rec_admin uuid; rec_uid uuid;
begin
  insert into pb_people select 'super_admin', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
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
  insert into pb_people values ('reception', rec_admin, rec_uid);
  if (select count(*) from pb_people) <> 2 then raise exception 'no super_admin to test with'; end if;
  insert into pb_before select count(*), md5(coalesce(string_agg(to_jsonb(p)::text, ',' order by p.id), '')) from public.patients p;
end $p$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'patients' and column_name = 'branch_id')
     or to_regclass('public.patients_branch_saved') is not null
    then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.default_branch_id()') is null or to_regprocedure('public.my_branch_ids()') is null
     or to_regprocedure('public.has_role(text)') is null or to_regclass('clinic_finance.branch_list') is null
    then raise exception 'مكونات الفروع مش موجودة'; end if;
  if public.default_branch_id() is distinct from '00000000-0000-4000-8000-000000000002'::uuid
    then raise exception 'الفرع الافتراضي مش سونو حدائق الأهرام — راجع'; end if;
  if to_regprocedure('public.branch_doc_no(uuid,text)') is null then raise exception 'ترقيم الفروع (branch_doc_no) مش موجود'; end if;
  if coalesce((select pg_get_expr(d.adbin, d.adrelid) from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum
                where d.adrelid = 'public.patients'::regclass and a.attname = 'patient_code'), '') not like '%patient_code_seq%'
    then raise exception 'ترقيم ملفات المرضى اتغير — راجع'; end if;
end $$;

create table public.patients_branch_saved (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table public.patients_branch_saved enable row level security;
revoke all on public.patients_branch_saved from public, anon, authenticated;
insert into public.patients_branch_saved(name, def) select 'patient_code_default', pg_get_expr(d.adbin, d.adrelid)
  from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum where d.adrelid = 'public.patients'::regclass and a.attname = 'patient_code';

alter table public.patients add column branch_id uuid not null default '00000000-0000-4000-8000-000000000002'
  references public.inventory_branches(id);
alter table public.patients alter column branch_id set default public.default_branch_id();
create index patients_branch_idx on public.patients(branch_id);

create function public.patients_branch_stamp() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_prefix text; v_default boolean;
begin
  if tg_op = 'UPDATE' then
    if new.branch_id is distinct from old.branch_id then raise exception 'فرع المريض مايتغيرش — الفرع التاني بيسجّله من أول وجديد' using errcode = '42501'; end if;
    return new;
  end if;
  if new.branch_id is null then new.branch_id := public.default_branch_id(); end if;
  if public.my_admin_id() is not null and not (public.has_role('super_admin') or new.branch_id = any(public.my_branch_ids())) then
    -- the column default (Sono) for a person who has no Sono → their own branch; any other branch they can't see → refused
    if new.branch_id = public.default_branch_id() and cardinality(public.my_branch_ids()) > 0 then new.branch_id := (public.my_branch_ids())[1];
    else raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  end if;
  select b.doc_prefix, b.is_default into v_prefix, v_default from clinic_finance.branch_list b where b.id = new.branch_id;
  if not found then raise exception 'الفرع غير موجود'; end if;
  if new.patient_code is null then
    if v_default then new.patient_code := 'P-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.patient_code_seq')::text, 6, '0');
    elsif v_prefix is not null then new.patient_code := public.branch_doc_no(new.branch_id, 'P');
    else raise exception 'الفرع ده لسه ملوش ترقيم ملفات مرضى'; end if;
  end if;
  return new;
end $$;
revoke all on function public.patients_branch_stamp() from public, anon, authenticated;
-- «patient_aa_…» sorts before the other BEFORE triggers (patient_basics_clean / _guard), so they see the final branch and code
create trigger patient_aa_branch_stamp before insert or update of branch_id on public.patients for each row execute function public.patients_branch_stamp();
alter table public.patients alter column patient_code drop default;

comment on column public.patients.branch_id is 'فرع المريض — كل فرع ليه أرشيفه (المالك 2026-12-10)؛ الموجودين كلهم سونو؛ مايتغيرش';
-- <<< body <<<
do $t$
declare b pb_before%rowtype; n bigint; s text; r record; v_id uuid; v_code text; v_code_sono text; v_branch uuid;
  sono constant uuid := '00000000-0000-4000-8000-000000000002'; zm constant uuid := 'b0000000-0000-4000-8000-000000000002';
begin
  select * into b from pb_before;
  select count(*), md5(coalesce(string_agg((to_jsonb(p) - 'branch_id')::text, ',' order by p.id), '')) into n, s from public.patients p;
  insert into pb_res(step, ok, detail) values ('same number of patients', n = b.n, n || ' / ' || b.n);
  insert into pb_res(step, ok, detail) values ('every other column byte-identical (md5)', s = b.sig, left(s, 8) || ' / ' || left(b.sig, 8));
  select count(*) into n from public.patients where branch_id = sono;
  insert into pb_res(step, ok, detail) values ('every existing patient = Sono', n = b.n, n || ' / ' || b.n);
  -- reception: a new patient → Sono, 'P-' code
  select * into r from pb_people where label = 'reception';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', r.user_id::text, true);
  begin
    insert into public.patients(full_name, phone, age, created_by) values ('اختبار فرع سونو', '01999999901', 30, r.admin_id) returning id, patient_code, branch_id into v_id, v_code, v_branch;
    insert into pb_res(step, ok, detail) values ('reception: new patient → Sono, P- code', v_branch = sono and v_code ~ '^P-\d{4}-\d{6}$', v_code);
    v_code_sono := v_code;
  exception when others then insert into pb_res(step, ok, detail) values ('reception: new patient → Sono, P- code', false, sqlerrm); end;
  begin
    insert into public.patients(full_name, phone, age, branch_id, created_by) values ('اختبار فرع زمزم', '01999999902', 30, zm, r.admin_id);
    insert into pb_res(step, ok, detail) values ('reception: into Zamzam refused', false, 'was accepted');
  exception when others then insert into pb_res(step, ok, detail) values ('reception: into Zamzam refused', sqlerrm like '%ليس لديك صلاحية على هذا الفرع%', sqlerrm); end;
  -- super_admin: into Zamzam → ZM- code; changing the branch → refused
  select * into r from pb_people where label = 'super_admin';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', r.user_id::text, true);
  begin
    insert into public.patients(full_name, phone, age, branch_id, created_by) values ('اختبار فرع زمزم', '01999999903', 30, zm, r.admin_id) returning patient_code, branch_id into v_code, v_branch;
    insert into pb_res(step, ok, detail) values ('super_admin: into Zamzam → its own counter ZM-P-YYYY-000001', v_branch = zm and v_code ~ '^ZM-P-\d{4}-000001$', v_code);
  exception when others then insert into pb_res(step, ok, detail) values ('super_admin: into Zamzam → its own counter ZM-P-YYYY-000001', false, sqlerrm); end;
  -- Sono's sequence is not consumed by a Zamzam patient: the next Sono code follows the first test code directly
  select * into r from pb_people where label = 'reception';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', r.user_id::text, true);
  begin
    declare c2 text; begin
      insert into public.patients(full_name, phone, age, created_by) values ('اختبار فرع سونو تاني', '01999999905', 30, r.admin_id) returning patient_code into c2;
      insert into pb_res(step, ok, detail) values ('Sono codes stay consecutive (Zamzam has its own counter)', right(c2, 6)::int = right(v_code_sono, 6)::int + 1, v_code_sono || ' → ' || c2);
    end;
  exception when others then insert into pb_res(step, ok, detail) values ('Sono codes stay consecutive (Zamzam has its own counter)', false, sqlerrm); end;
  select * into r from pb_people where label = 'super_admin';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', r.user_id::text, true);
  begin
    update public.patients set branch_id = zm where id = (select id from public.patients where branch_id = sono order by created_at limit 1);
    insert into pb_res(step, ok, detail) values ('a patient''s branch never changes', false, 'was changed');
  exception when others then insert into pb_res(step, ok, detail) values ('a patient''s branch never changes', sqlerrm like '%فرع المريض مايتغيرش%', sqlerrm); end;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $t$;
select n, step, ok, left(detail, 200) detail from pb_res
union all select 999, 'all checks', bool_and(ok), count(*) || ' checks' from pb_res
order by 1;
rollback;
