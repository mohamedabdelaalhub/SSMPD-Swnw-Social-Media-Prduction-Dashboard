-- Live dry-run for 20261210540000_contracts_branch.sql (contracts per branch — step B2-1). ONE transaction ending in ROLLBACK, run as postgres.
-- Nothing is kept. The migration body is copied verbatim between the markers (tests/contracts-branch-sql.cjs checks it). Output: ONE table
-- (step, ok, detail) — counts / md5 only, no names. Real accounts: the first active super_admin («كل الفروع» and Sono picked), the first active
-- general_manager (if any) and a plain reception account (docs/LIVE-TESTS.md snippet). Reads are made under RLS as each person
-- (role authenticated + their JWT claims) on EVERY public contracting_* / contract_* table.
-- Expected: every ok = true (last row «all checks»): same entities, every other column byte-identical, all Sono; every person reads exactly the
-- same rows (count + md5) of every contracts table as before; the policy list = the tables with a real FK; a test Zamzam entity (rolled back)
-- seen only by the owner with «كل الفروع» / Zamzam picked, hidden from Sono readers; reception cannot create a Zamzam entity; the branch never changes.
begin;
create temp table cb_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table cb_people(label text, admin_id uuid, user_id uuid, pick uuid) on commit drop;
create temp table cb_before(label text, tbl text, sig text, primary key (label, tbl)) on commit drop;
create temp table cb_ent(n bigint, sig text) on commit drop;
create function pg_temp.cb_tables() returns setof text language sql as $$
  select c.relname::text from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r' and (c.relname like 'contracting\_%' or c.relname like 'contract\_%')
     and c.relname <> 'contracts_branch_scope_tables' order by 1 $$;
create function pg_temp.cb_pick(p_admin uuid, p_branch uuid) returns void language plpgsql as $$ begin
  delete from public.admin_active_branch where admin_id = p_admin;
  if p_branch is not null then insert into public.admin_active_branch(admin_id, branch_id) values (p_admin, p_branch); end if; end $$;
do $p$
declare r record; t text; s text; rec record; cnt bigint; es text;
begin
  insert into cb_people select '1 owner all branches', xa.id, xa.user_id, null from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  if not found then raise exception 'no super_admin to test with'; end if;
  insert into cb_people select '2 owner Sono picked', admin_id, user_id, public.default_branch_id() from cb_people;
  insert into cb_people select '3 general_manager', xa.id, xa.user_id, null from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'general_manager' order by xa.created_at, xa.id limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec.id is null then raise exception 'no plain reception account to test with'; end if;
  insert into cb_people values ('4 reception', rec.id, rec.user_id, null);
  select count(*), md5(coalesce(string_agg(to_jsonb(e)::text, ',' order by e.id), '')) into cnt, es from public.contracting_entities e;
  insert into cb_ent values (cnt, es);
  for r in select * from cb_people order by label loop
    if r.label like '%owner%' then perform pg_temp.cb_pick(r.admin_id, r.pick); end if;
    for t in select * from pg_temp.cb_tables() loop
      begin
        perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
        perform set_config('request.jwt.claim.sub', (r.user_id)::text, true); perform set_config('role', 'authenticated', true);
        execute format('select count(*) || '':'' || md5(coalesce(string_agg((to_jsonb(t) - ''branch_id'')::text, '','' order by (to_jsonb(t) - ''branch_id'')::text), '''')) from public.%I t', t) into s;
        perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
      exception when others then s := 'ERR ' || sqlstate; end;
      insert into cb_before values (r.label, t, s);
    end loop;
  end loop;
end $p$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'contracting_entities' and column_name = 'branch_id')
     or to_regclass('public.contracts_branch_scope_tables') is not null
    then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.branch_read_ids()') is null or to_regprocedure('public.write_branch_id()') is null
     or to_regclass('public.contracting_entities') is null or to_regclass('public.contracting_agreements') is null
     or to_regclass('public.contracting_entity_contracts') is null
    then raise exception 'محتاج 20261210460000_leads_branch وجداول التعاقدات الأول'; end if;
  if public.default_branch_id() is distinct from '00000000-0000-4000-8000-000000000002'::uuid
    then raise exception 'الفرع الافتراضي مش سونو حدائق الأهرام — راجع'; end if;
end $$;

create table public.contracts_branch_scope_tables (table_name text not null, column_name text not null, via text not null, primary key (table_name, column_name));
alter table public.contracts_branch_scope_tables enable row level security;
revoke all on public.contracts_branch_scope_tables from public, anon, authenticated;

alter table public.contracting_entities add column branch_id uuid not null default '00000000-0000-4000-8000-000000000002'
  references public.inventory_branches(id);
alter table public.contracting_entities alter column branch_id set default public.write_branch_id();
create index contracting_entities_branch_idx on public.contracting_entities(branch_id);
comment on column public.contracting_entities.branch_id is 'فرع جهة التعاقد — كل فرع ليه جهاته (المالك 2026-12-10)؛ الموجودين كلهم سونو؛ مايتغيرش';

create function public.contracting_entity_in_scope(p_entity uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.contracting_entities e, (select public.branch_read_ids() ids) s
                  where e.id = p_entity and (s.ids is null or e.branch_id = any(s.ids))) $$;
create function public.contracting_agreement_in_scope(p_agreement uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.contracting_agreements a where a.id = p_agreement and (a.entity_id is null or public.contracting_entity_in_scope(a.entity_id))) $$;
create function public.contracting_contract_in_scope(p_contract uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.contracting_entity_contracts c where c.id = p_contract and (c.entity_id is null or public.contracting_entity_in_scope(c.entity_id))) $$;
revoke all on function public.contracting_entity_in_scope(uuid), public.contracting_agreement_in_scope(uuid), public.contracting_contract_in_scope(uuid) from public, anon;
grant execute on function public.contracting_entity_in_scope(uuid), public.contracting_agreement_in_scope(uuid), public.contracting_contract_in_scope(uuid) to authenticated;

create function public.contracting_branch_stamp() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'UPDATE' then
    if new.branch_id is distinct from old.branch_id then raise exception 'فرع جهة التعاقد مايتغيرش' using errcode = '42501'; end if;
    return new;
  end if;
  if new.branch_id is null then new.branch_id := public.write_branch_id(); end if;
  if public.my_admin_id() is not null and not (public.sees_all_branches() or new.branch_id = any(public.my_branch_ids())) then
    raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function public.contracting_branch_stamp() from public, anon, authenticated;
create trigger contracting_aa_branch_stamp before insert or update of branch_id on public.contracting_entities for each row execute function public.contracting_branch_stamp();

create policy contracts_branch_scope on public.contracting_entities as restrictive for all to authenticated
  using ((select public.branch_read_ids()) is null or branch_id = any((select public.branch_read_ids())::uuid[]))
  with check ((select public.branch_read_ids()) is null or branch_id = any((select public.branch_read_ids())::uuid[]));
insert into public.contracts_branch_scope_tables values ('contracting_entities', 'branch_id', 'own');

-- every public contracting_* / contract_* table with RLS whose column has a real FK to an entity / agreement / contract — one column per table,
-- the entity link first (direct), then the agreement, then the contract
do $$ declare r record; fnn text; begin
  for r in
    select distinct on (c.relname) c.relname tbl, a.attname col,
           case f.confrelid when 'public.contracting_entities'::regclass then 'contracting_entities' when 'public.contracting_agreements'::regclass
                            then 'contracting_agreements' else 'contracting_entity_contracts' end target
      from pg_constraint f join pg_class c on c.oid = f.conrelid join pg_namespace n on n.oid = c.relnamespace
      join pg_attribute a on a.attrelid = c.oid and a.attnum = f.conkey[1]
     where f.contype = 'f' and cardinality(f.conkey) = 1 and n.nspname = 'public' and c.relkind = 'r' and c.relrowsecurity
       and (c.relname like 'contracting\_%' or c.relname like 'contract\_%') and c.relname <> 'contracting_entities'
       and f.confrelid in ('public.contracting_entities'::regclass, 'public.contracting_agreements'::regclass, 'public.contracting_entity_contracts'::regclass)
     order by c.relname, case f.confrelid when 'public.contracting_entities'::regclass then 1 when 'public.contracting_agreements'::regclass then 2 else 3 end, a.attname
  loop
    fnn := case r.target when 'contracting_entities' then 'contracting_entity_in_scope' when 'contracting_agreements' then 'contracting_agreement_in_scope'
                         else 'contracting_contract_in_scope' end;
    execute format('create policy contracts_branch_scope on public.%I as restrictive for all to authenticated
      using ((select public.branch_read_ids()) is null or %2$I is null or public.%3$I(%2$I))
      with check ((select public.branch_read_ids()) is null or %2$I is null or public.%3$I(%2$I))', r.tbl, r.col, fnn);
    insert into public.contracts_branch_scope_tables values (r.tbl, r.col, r.target);
  end loop;
end $$;
-- <<< body <<<
do $t$
declare r record; c record; s text; cnt bigint; es text; zm constant uuid := 'b0000000-0000-4000-8000-000000000002';
begin
  select count(*), md5(coalesce(string_agg((to_jsonb(e) - 'branch_id')::text, ',' order by e.id), '')) into cnt, es from public.contracting_entities e;
  insert into cb_res(step, ok, detail) select 'entities: same rows, every other column byte-identical (md5)', cnt = b.n and es = b.sig, cnt || ' / ' || b.n from cb_ent b;
  insert into cb_res(step, ok, detail) values ('entities: all Sono', not exists (select 1 from public.contracting_entities where branch_id <> public.default_branch_id()), '');
  insert into cb_res(step, ok, detail) values ('scoped tables (FK found at apply time)', (select count(*) from public.contracts_branch_scope_tables) >= 1,
    (select string_agg(table_name || '.' || column_name, ', ' order by table_name) from public.contracts_branch_scope_tables));
  for r in select * from cb_people order by label loop
    if r.label like '%owner%' then perform pg_temp.cb_pick(r.admin_id, r.pick); end if;
    for c in select * from cb_before b where b.label = r.label order by b.tbl loop
      begin
        perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
        perform set_config('request.jwt.claim.sub', (r.user_id)::text, true); perform set_config('role', 'authenticated', true);
        execute format('select count(*) || '':'' || md5(coalesce(string_agg((to_jsonb(t) - ''branch_id'')::text, '','' order by (to_jsonb(t) - ''branch_id'')::text), '''')) from public.%I t', c.tbl) into s;
        perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
      exception when others then s := 'ERR ' || sqlstate; end;
      insert into cb_res(step, ok, detail) values (r.label || ': ' || c.tbl || ' same rows', s = c.sig, split_part(s, ':', 1) || ' rows');
    end loop;
  end loop;
end $t$;
-- Fixture: a temp Zamzam copy of one entity (unique columns re-drawn), inserted as postgres (service).
do $f$
declare zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; ze uuid := gen_random_uuid(); j jsonb; cols text; u record; ow record; rec record;
  s text; n_all bigint; seen text; err text;
begin
  select * into ow from cb_people where label = '1 owner all branches';
  select * into rec from cb_people where label = '4 reception';
  perform pg_temp.cb_pick(ow.admin_id, null);
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', ow.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', (ow.user_id)::text, true); perform set_config('role', 'authenticated', true);
    execute format('select count(*) || '':'' || md5(coalesce(string_agg((to_jsonb(t) - ''branch_id'')::text, '','' order by (to_jsonb(t) - ''branch_id'')::text), '''')) from public.%I t', 'contracting_entities') into s;
    perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  exception when others then s := 'ERR ' || sqlstate; end;
  n_all := split_part(s, ':', 1)::bigint;
  select to_jsonb(e) || jsonb_build_object('id', ze, 'branch_id', zm) into j from public.contracting_entities e order by e.id limit 1;
  if j is null then
    insert into cb_res(step, ok, detail) values ('fixture: no entity to copy — skipped', true, '');
  else
    -- every column in a UNIQUE index — plain or expression (e.g. lower(name)) — gets a fresh value; the name always does
    for u in select a.attname, format_type(a.atttypid, a.atttypmod) typ from pg_attribute a
              where a.attrelid = 'public.contracting_entities'::regclass and a.attnum > 0 and not a.attisdropped and a.attname <> 'id'
                and (a.attname = 'name' or exists (select 1 from pg_index i where i.indrelid = a.attrelid and i.indisunique
                       and (a.attnum = any(i.indkey) or pg_get_indexdef(i.indexrelid) ~ ('\m' || a.attname || '\M')))) loop
      j := j || jsonb_build_object(u.attname, case when u.typ = 'uuid' then to_jsonb(gen_random_uuid())
                                                   when u.typ in ('text', 'character varying') then to_jsonb('zz-branch-test-' || gen_random_uuid())
                                                   else 'null'::jsonb end);
    end loop;
    select string_agg(quote_ident(a.attname), ', ' order by a.attnum) into cols from pg_attribute a
     where a.attrelid = 'public.contracting_entities'::regclass and a.attnum > 0 and not a.attisdropped and a.attgenerated = '' and a.attidentity = '';
    execute format('insert into public.contracting_entities(%s) select %s from jsonb_populate_record(null::public.contracting_entities, $1)', cols, cols) using j;
    begin
      perform set_config('request.jwt.claims', jsonb_build_object('sub', ow.user_id, 'role', 'authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', (ow.user_id)::text, true); perform set_config('role', 'authenticated', true);
      execute format('select count(*) || '':'' || md5(coalesce(string_agg((to_jsonb(t) - ''branch_id'')::text, '','' order by (to_jsonb(t) - ''branch_id'')::text), '''')) from public.%I t', 'contracting_entities') into s;
      perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    exception when others then s := 'ERR ' || sqlstate; end;
    insert into cb_res(step, ok, detail) values ('fixture: owner «كل الفروع» sees all + the Zamzam entity', split_part(s, ':', 1) = (n_all + 1)::text, n_all || ' → ' || split_part(s, ':', 1));
    perform pg_temp.cb_pick(ow.admin_id, zm);
    begin
      perform set_config('request.jwt.claims', jsonb_build_object('sub', ow.user_id, 'role', 'authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', (ow.user_id)::text, true); perform set_config('role', 'authenticated', true);
      execute format('select count(*) || '':'' || md5(coalesce(string_agg((to_jsonb(t) - ''branch_id'')::text, '','' order by (to_jsonb(t) - ''branch_id'')::text), '''')) from public.%I t', 'contracting_entities') into s;
      perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    exception when others then s := 'ERR ' || sqlstate; end;
    begin
      perform set_config('request.jwt.claims', jsonb_build_object('sub', ow.user_id, 'role', 'authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', ow.user_id::text, true); perform set_config('role', 'authenticated', true);
      seen := (select count(*)::text from public.contracting_entities where id = ze);
      perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    exception when others then seen := 'ERR ' || sqlstate; end;
    insert into cb_res(step, ok, detail) values ('fixture: owner with Zamzam picked sees only the Zamzam entity', seen = '1' and split_part(s, ':', 1) = '1', split_part(s, ':', 1));
    perform pg_temp.cb_pick(ow.admin_id, public.default_branch_id());
    begin
      perform set_config('request.jwt.claims', jsonb_build_object('sub', ow.user_id, 'role', 'authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', ow.user_id::text, true); perform set_config('role', 'authenticated', true);
      seen := (select count(*)::text from public.contracting_entities where id = ze);
      perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    exception when others then seen := 'ERR ' || sqlstate; end;
    insert into cb_res(step, ok, detail) values ('fixture: owner with Sono picked does not see it', seen = '0', seen);
    perform pg_temp.cb_pick(ow.admin_id, null);
    begin
      perform set_config('request.jwt.claims', jsonb_build_object('sub', rec.user_id, 'role', 'authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', rec.user_id::text, true); perform set_config('role', 'authenticated', true);
      seen := (select count(*)::text from public.contracting_entities where id = ze);
      perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    exception when others then seen := 'ERR ' || sqlstate; end;
    insert into cb_res(step, ok, detail) values ('fixture: reception (Sono) does not see it', seen = '0', seen);
    begin
      update public.contracting_entities set branch_id = public.default_branch_id() where id = ze; err := 'changed';
    exception when others then err := sqlstate; end;
    insert into cb_res(step, ok, detail) values ('an entity''s branch never changes', err = '42501', err);
  end if;
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', rec.user_id::text, true); perform set_config('role', 'authenticated', true);
    if j is null then
      execute format('insert into public.contracting_entities(id, branch_id) values (%L, %L)', gen_random_uuid(), zm);
    else
      execute format('insert into public.contracting_entities(%s) select %s from jsonb_populate_record(null::public.contracting_entities, $1)', cols, cols)
        using j || jsonb_build_object('id', gen_random_uuid(), 'name', 'zz-branch-test-' || gen_random_uuid(), 'partner_code', 'zz-' || gen_random_uuid(), 'partner_slug', 'zz-' || gen_random_uuid());
    end if;
    err := 'inserted';
    perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  exception when others then err := sqlstate; end;
  insert into cb_res(step, ok, detail) values ('reception cannot create a Zamzam entity (42501 = branch rule / RLS)', err = '42501', err);
end $f$;
select n, step, ok, left(detail, 200) detail from cb_res
union all select 999, 'all checks', bool_and(ok), count(*) || ' checks' from cb_res
order by 1;
rollback;
