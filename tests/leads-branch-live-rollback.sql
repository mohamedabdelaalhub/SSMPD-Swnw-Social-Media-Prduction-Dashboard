-- Live dry-run for 20261210460000_leads_branch.sql (leads per branch — step B1; owner «كل فرع لوحده ف الليدز»). ONE transaction ending in
-- ROLLBACK, run as postgres. Nothing is kept. The migration body is copied verbatim between the markers (tests/leads-branch-sql.cjs checks it).
-- Output: ONE table (step, ok, detail) — counts / md5 only, no names or phones. Real accounts: the first active super_admin and a plain
-- reception account (docs/LIVE-TESTS.md snippet). Reads are made under RLS as each person (SET ROLE authenticated + their JWT claims).
-- Expected: every ok = true (last row «all checks»): same number of leads; every other column byte-identical (md5); all Sono; reception reads
-- the same leads (count + md5 of ids) as before; a test Zamzam lead (rolled back) hidden from reception, seen by the owner with «كل الفروع»,
-- hidden from the owner with Sono picked; reception cannot create a Zamzam lead; a lead's branch never changes.
begin;
create temp table lb_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table lb_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table lb_before(n bigint, sig text, rec_n bigint, rec_sig text) on commit drop;
grant all on lb_res, lb_people, lb_before to authenticated;
grant usage on sequence lb_res_n_seq to authenticated;
do $p$
declare rec_admin uuid; rec_uid uuid; n bigint; s text; rn bigint; rs text;
begin
  insert into lb_people select 'super_admin', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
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
  insert into lb_people values ('reception', rec_admin, rec_uid);
  if (select count(*) from lb_people) <> 2 then raise exception 'no super_admin to test with'; end if;
  select count(*), md5(coalesce(string_agg(to_jsonb(l)::text, ',' order by l.id), '')) into n, s from public.leads l;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  perform set_config('role', 'authenticated', true);
  select count(*), md5(coalesce(string_agg(l.id::text, ',' order by l.id), '')) into rn, rs from public.leads l;
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into lb_before values (n, s, rn, rs);
end $p$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'leads' and column_name = 'branch_id')
     or to_regclass('public.leads_branch_scope_tables') is not null
    then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.default_branch_id()') is null or to_regprocedure('public.my_branch_ids()') is null or to_regprocedure('public.active_branch_id()') is null
     or to_regprocedure('public.sees_all_branches()') is null
    then raise exception 'مكونات الفروع مش موجودة'; end if;
  if public.default_branch_id() is distinct from '00000000-0000-4000-8000-000000000002'::uuid
    then raise exception 'الفرع الافتراضي مش سونو حدائق الأهرام — راجع'; end if;
end $$;

create table public.leads_branch_scope_tables (table_name text primary key);
alter table public.leads_branch_scope_tables enable row level security;
revoke all on public.leads_branch_scope_tables from public, anon, authenticated;

alter table public.leads add column branch_id uuid not null default '00000000-0000-4000-8000-000000000002'
  references public.inventory_branches(id);
alter table public.leads alter column branch_id set default public.default_branch_id();
create index leads_branch_idx on public.leads(branch_id);
comment on column public.leads.branch_id is 'فرع الليد — كل فرع ليه الليدز بتوعه (المالك 2026-12-10)؛ الموجودين كلهم سونو؛ مايتغيرش';

create function public.branch_read_ids() returns uuid[] language sql stable security definer set search_path = pg_catalog, public as $$
  select case
    when public.my_admin_id() is null then null
    when public.sees_all_branches() then case when public.active_branch_id() is null then null else array[public.active_branch_id()] end
    else (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where public.active_branch_id() is null or x = public.active_branch_id())
  end $$;
create function public.lead_in_scope(p_lead uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.leads l, (select public.branch_read_ids() ids) s where l.id = p_lead and (s.ids is null or l.branch_id = any(s.ids))) $$;
revoke all on function public.branch_read_ids(), public.lead_in_scope(uuid) from public, anon;
grant execute on function public.branch_read_ids(), public.lead_in_scope(uuid) to authenticated;

create function public.leads_branch_stamp() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'UPDATE' then
    if new.branch_id is distinct from old.branch_id then raise exception 'فرع الليد مايتغيرش' using errcode = '42501'; end if;
    return new;
  end if;
  if new.branch_id is null then new.branch_id := public.default_branch_id(); end if;
  if public.my_admin_id() is not null and not (public.sees_all_branches() or new.branch_id = any(public.my_branch_ids())) then
    if new.branch_id = public.default_branch_id() and cardinality(public.my_branch_ids()) > 0 then new.branch_id := (public.my_branch_ids())[1];
    else raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  end if;
  return new;
end $$;
revoke all on function public.leads_branch_stamp() from public, anon, authenticated;
create trigger lead_aa_branch_stamp before insert or update of branch_id on public.leads for each row execute function public.leads_branch_stamp();

create policy leads_branch_scope on public.leads as restrictive for all to authenticated
  using ((select public.branch_read_ids()) is null or branch_id = any((select public.branch_read_ids())::uuid[]))
  with check ((select public.branch_read_ids()) is null or branch_id = any((select public.branch_read_ids())::uuid[]));
insert into public.leads_branch_scope_tables values ('leads');

do $$ declare t text; begin
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relkind = 'r' and c.relname like 'lead\_%' and c.relrowsecurity
              and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'lead_id' and a.atttypid = 'uuid'::regtype and not a.attisdropped)
            order by 1 loop
    execute format('create policy leads_branch_scope on public.%I as restrictive for all to authenticated
      using ((select public.branch_read_ids()) is null or lead_id is null or public.lead_in_scope(lead_id))
      with check ((select public.branch_read_ids()) is null or lead_id is null or public.lead_in_scope(lead_id))', t);
    insert into public.leads_branch_scope_tables values (t);
  end loop;
end $$;
-- <<< body <<<
do $t$
declare b lb_before%rowtype; r record; n bigint; s text; zid uuid;
  sono constant uuid := '00000000-0000-4000-8000-000000000002'; zm constant uuid := 'b0000000-0000-4000-8000-000000000002';
begin
  select * into b from lb_before;
  select count(*), md5(coalesce(string_agg((to_jsonb(l) - 'branch_id')::text, ',' order by l.id), '')) into n, s from public.leads l;
  insert into lb_res(step, ok, detail) values ('same number of leads', n = b.n, n || ' / ' || b.n);
  insert into lb_res(step, ok, detail) values ('every other column byte-identical (md5)', s = b.sig, left(s, 8) || ' / ' || left(b.sig, 8));
  select count(*) into n from public.leads where branch_id = sono;
  insert into lb_res(step, ok, detail) values ('every existing lead = Sono', n = b.n, n || ' / ' || b.n);
  -- one Zamzam test lead (service context), rolled back with everything else
  insert into public.leads(customer_name, source, branch_id) values ('اختبار فرع زمزم', 'whatsapp', zm) returning id into zid;
  select * into r from lb_people where label = 'reception';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', r.user_id::text, true);
  perform set_config('role', 'authenticated', true);
  select count(*), md5(coalesce(string_agg(l.id::text, ',' order by l.id), '')) into n, s from public.leads l;
  perform set_config('role', 'postgres', true);
  insert into lb_res(step, ok, detail) values ('reception: same Sono leads (count + md5 of ids), Zamzam lead hidden', n = b.rec_n and s = b.rec_sig, n || ' / ' || b.rec_n);
  begin
    perform set_config('role', 'authenticated', true);
    insert into public.leads(customer_name, source, branch_id) values ('اختبار فرع زمزم', 'whatsapp', zm);
    perform set_config('role', 'postgres', true);
    insert into lb_res(step, ok, detail) values ('reception: cannot create a Zamzam lead', false, 'was accepted');
  exception when others then perform set_config('role', 'postgres', true);
    insert into lb_res(step, ok, detail) values ('reception: cannot create a Zamzam lead', sqlerrm like '%ليس لديك صلاحية%' or sqlerrm like '%row-level security%', sqlerrm); end;
  select * into r from lb_people where label = 'super_admin';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', r.user_id::text, true);
  delete from public.admin_active_branch where admin_id = r.admin_id;
  perform set_config('role', 'authenticated', true);
  select count(*) into n from public.leads where id = zid;
  perform set_config('role', 'postgres', true);
  insert into lb_res(step, ok, detail) values ('owner «كل الفروع»: sees the Zamzam lead', n = 1, n::text);
  insert into public.admin_active_branch(admin_id, branch_id) values (r.admin_id, sono);
  perform set_config('role', 'authenticated', true);
  select count(*) into n from public.leads where id = zid;
  perform set_config('role', 'postgres', true);
  insert into lb_res(step, ok, detail) values ('owner with Sono picked: Zamzam lead hidden', n = 0, n::text);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  begin
    update public.leads set branch_id = zm where id = (select id from public.leads where branch_id = sono order by created_at limit 1);
    insert into lb_res(step, ok, detail) values ('a lead''s branch never changes', false, 'was changed');
  exception when others then insert into lb_res(step, ok, detail) values ('a lead''s branch never changes', sqlerrm like '%فرع الليد مايتغيرش%', sqlerrm); end;
  select count(*) into n from public.leads_branch_scope_tables;
  insert into lb_res(step, ok, detail) values ('restrictive policy on leads + lead_* tables', n >= 2, n || ' tables');
end $t$;
select n, step, ok, left(detail, 200) detail from lb_res
union all select 999, 'all checks', bool_and(ok), count(*) || ' checks' from lb_res
order by 1;
rollback;
