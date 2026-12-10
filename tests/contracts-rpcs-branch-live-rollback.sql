-- Live dry-run for 20261210550000_contracts_rpcs_branch.sql (contracts per branch, step B2-2: the 9 definer RPCs behind the contracts screen).
-- ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept. The migration body is copied verbatim between the markers
-- (tests/contracts-rpcs-branch-sql.cjs checks it). Output: ONE table (step, ok, detail) — counts / md5 / error codes only, no names.
-- Real accounts: the first active super_admin («كل الفروع» and Sono picked), the first active general_manager (if any) and a plain reception
-- account (docs/LIVE-TESTS.md snippet). Read-only calls only (no delete / activate / settlement is run on a real entity).
-- Expected: every ok = true (last row «all checks»): the screen reads (overview, overview_categories, financial rows, hub rows, active contracts,
-- contracts for a patient) return the same md5 (or error code) before and after for every account; fixture (a temp Zamzam entity + contract,
-- rolled back): hidden from Sono readers, seen by the owner with «كل الفروع» / Zamzam picked; delete / activate / settlement / hub on it refused
-- for a Sono reader. Needs 20261210540000 applied.
begin;
create temp table cr_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table cr_people(label text, admin_id uuid, user_id uuid, pick uuid) on commit drop;
create temp table cr_args(k text primary key, v text) on commit drop;
create temp table cr_before(label text, call text, sig text, primary key (label, call)) on commit drop;
create function pg_temp.cr_as(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims', case when p_user is null then '' else jsonb_build_object('sub', p_user, 'role', 'authenticated')::text end, true),
         set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true) $$;
create function pg_temp.cr_pick(p_admin uuid, p_branch uuid) returns void language plpgsql as $$ begin
  delete from public.admin_active_branch where admin_id = p_admin;
  if p_branch is not null then insert into public.admin_active_branch(admin_id, branch_id) values (p_admin, p_branch); end if; end $$;
create function pg_temp.cr_sig(p_call text) returns text language plpgsql as $$ declare s text; begin
  execute 'select md5(coalesce((select string_agg(x::text, ''|'' order by x::text) from (' || p_call || ') x), ''''))' into s; return s;
exception when others then return 'ERR ' || sqlstate; end $$;
create function pg_temp.cr_calls() returns table(call text) language sql as $$
  select * from (values
    ('select * from public.contracting_entities_overview()'),
    ('select * from public.contracting_entities_overview_categories()'),
    ('select * from public.contract_entity_financial_rows(null)'),
    ('select * from public.list_active_contracts_for_registration()'),
    (format('select * from public.list_contracts_for_patient_visit(%L::uuid)', (select v from cr_args where k = 'patient'))),
    (format('select public.contracting_hub_rows(''transactions'', %L::uuid)', (select v from cr_args where k = 'entity'))),
    (format('select public.contracting_hub_rows(''settlements'', %L::uuid)', (select v from cr_args where k = 'entity')))) c(call) $$;
do $p$
declare r record; c record; rec record;
begin
  insert into cr_people select '1 owner all branches', xa.id, xa.user_id, null from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  if not found then raise exception 'no super_admin to test with'; end if;
  insert into cr_people select '2 owner Sono picked', admin_id, user_id, public.default_branch_id() from cr_people;
  insert into cr_people select '3 general_manager', xa.id, xa.user_id, null from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'general_manager' order by xa.created_at, xa.id limit 1;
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
  insert into cr_people values ('4 reception', rec.id, rec.user_id, null);
  insert into cr_args select 'entity', coalesce((select t.entity_id::text from public.contracting_partner_transactions t order by t.created_at desc limit 1),
                                                (select e.id::text from public.contracting_entities e order by e.id limit 1));
  insert into cr_args select 'patient', coalesce((select l.patient_id::text from public.contract_patient_links l where l.linked_until is null order by l.linked_from desc limit 1),
                                                 gen_random_uuid()::text);
  for r in select * from cr_people order by label loop
    if r.label like '%owner%' then perform pg_temp.cr_pick(r.admin_id, r.pick); end if;
    perform pg_temp.cr_as(r.user_id);
    for c in select * from pg_temp.cr_calls() loop insert into cr_before values (r.label, c.call, pg_temp.cr_sig(c.call)); end loop;
    perform pg_temp.cr_as(null);
  end loop;
end $p$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.contracts_rpcs_branch_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.contracting_entity_in_scope(uuid)') is null then raise exception 'محتاج 20261210540000_contracts_branch الأول'; end if;
end $$;

create table public.contracts_rpcs_branch_saved_defs (fn regprocedure primary key, def text not null, saved_at timestamptz not null default now());
alter table public.contracts_rpcs_branch_saved_defs enable row level security;
revoke all on public.contracts_rpcs_branch_saved_defs from public, anon, authenticated;

do $$
declare r record; f regprocedure; d text; n int;
begin
  create temp table crb_patch(seq serial, fn text, a text, b text) on commit drop;
  insert into crb_patch(fn, a, b) values
  ($q$public.contracting_entities_overview_before_money_scope()$q$, $q$  where public.can_manage_contracting_entities()
  order by case lc.status$q$, $q$  where public.can_manage_contracting_entities() and public.contracting_entity_in_scope(e.id)
  order by case lc.status$q$),
  ($q$public.contract_entity_financial_rows_before_money_scope(uuid)$q$, $q$and (p_entity_id is null or c.entity_id=p_entity_id)),$q$, $q$and (p_entity_id is null or c.entity_id=p_entity_id) and public.contracting_entity_in_scope(c.entity_id)),$q$),
  ($q$clinic_reception.contract_entity_financial_rows_before_reception(uuid)$q$, $q$    and (p_entity_id is null or c.entity_id = p_entity_id)
$q$, $q$    and (p_entity_id is null or c.entity_id = p_entity_id)
    and public.contracting_entity_in_scope(c.entity_id)
$q$),
  ($q$public.contracting_hub_rows(text,uuid)$q$, $q$  end if;
  if p_source = 'transactions' then$q$, $q$  end if;
  if exists (select 1 from public.contracting_entities x where x.id = p_entity) and not public.contracting_entity_in_scope(p_entity) then
    raise exception 'جهة التعاقد دي مش متاحة لحسابك' using errcode = '42501';
  end if;
  if p_source = 'transactions' then$q$),
  ($q$public.delete_contracting_entity(uuid)$q$, $q$select id into deleted_id from public.contracting_entities where id=p_entity_id for update;$q$, $q$select id into deleted_id from public.contracting_entities where id=p_entity_id and public.contracting_entity_in_scope(id) for update;$q$),
  ($q$public.contracting_contract_activate(uuid)$q$, $q$if not found then raise exception 'العقد غير موجود';end if;$q$, $q$if not found then raise exception 'العقد غير موجود';end if;
 if not public.contracting_entity_in_scope(c.entity_id) then raise exception 'العقد ده مش متاح لحسابك' using errcode='42501';end if;$q$),
  ($q$public.contracting_create_settlement_before_money_scope(uuid,date)$q$, $q$if p_entity is null or not exists (select 1 from public.contracting_entities where id = p_entity) then$q$, $q$if p_entity is null or not exists (select 1 from public.contracting_entities where id = p_entity and public.contracting_entity_in_scope(id)) then$q$),
  ($q$public.list_active_contracts_for_registration()$q$, $q$    where c.status = 'active' and (c.start_date is null or c.start_date <= d)$q$, $q$    where c.status = 'active' and (c.start_date is null or c.start_date <= d) and public.contracting_entity_in_scope(e.id)$q$),
  ($q$public.list_contracts_for_patient_visit(uuid)$q$, $q$    where c.status = 'active'
      and c.start_date <= current_date$q$, $q$    where c.status = 'active' and public.contracting_entity_in_scope(e.id)
      and c.start_date <= current_date$q$);
  for f in select distinct p.fn::regprocedure from crb_patch p loop
    insert into public.contracts_rpcs_branch_saved_defs(fn, def) values (f, pg_get_functiondef(f));
  end loop;
  for f in select fn from public.contracts_rpcs_branch_saved_defs loop
    d := pg_get_functiondef(f);
    for r in select * from crb_patch p where p.fn::regprocedure = f order by p.seq loop
      n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
      if n <> 1 then raise exception 'نقطة التعديل رقم % في % اتغيرت (لقيتها % مرة) — راجع', r.seq, f, n; end if;
      d := replace(d, r.a, r.b);
    end loop;
    execute d;
  end loop;
  if (select count(*) from public.contracts_rpcs_branch_saved_defs) <> 9 then raise exception 'عدد الدوال مش 9'; end if;
end $$;
-- <<< body <<<
do $t$
declare r record; c record; s text;
begin
  for r in select * from cr_people order by label loop
    if r.label like '%owner%' then perform pg_temp.cr_pick(r.admin_id, r.pick); end if;
    perform pg_temp.cr_as(r.user_id);
    for c in select b.call, b.sig from cr_before b where b.label = r.label order by b.call loop
      s := pg_temp.cr_sig(c.call);
      insert into cr_res(step, ok, detail) values (r.label || ': ' || substring(c.call from 'public\.([a-z_]+)') || coalesce(' ' || substring(c.call from '''([a-z]+)'''), '') || ' unchanged',
        s = c.sig, case when s like 'ERR%' then s else 'md5 ' || left(s, 8) end);
    end loop;
    perform pg_temp.cr_as(null);
  end loop;
  insert into cr_res(step, ok, detail) values ('9 bodies patched + saved', (select count(*) from public.contracts_rpcs_branch_saved_defs) = 9
    and (select bool_and(pg_get_functiondef(fn) like '%contracting_entity_in_scope%') from public.contracts_rpcs_branch_saved_defs), '');
end $t$;
-- Fixture: a temp Zamzam entity (copy of one entity, every UNIQUE-indexed column re-drawn) + an active contract for it.
do $f$
declare zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; ze uuid := gen_random_uuid(); zc uuid; j jsonb; cols text; u record; ow record; rec record;
  s text; err text; cnt int;
begin
  select * into ow from cr_people where label = '1 owner all branches';
  select * into rec from cr_people where label = '4 reception';
  select to_jsonb(e) || jsonb_build_object('id', ze, 'branch_id', zm) into j from public.contracting_entities e order by e.id limit 1;
  if j is null then insert into cr_res(step, ok, detail) values ('fixture: no entity to copy — skipped', true, ''); return; end if;
  for u in select a.attname, format_type(a.atttypid, a.atttypmod) typ from pg_attribute a
            where a.attrelid = 'public.contracting_entities'::regclass and a.attnum > 0 and not a.attisdropped and a.attname <> 'id'
              and (a.attname = 'name' or exists (select 1 from pg_index i where i.indrelid = a.attrelid and i.indisunique
                     and (a.attnum = any(i.indkey) or pg_get_indexdef(i.indexrelid) ~ ('\m' || a.attname || '\M')))) loop
    j := j || jsonb_build_object(u.attname, case when u.typ = 'uuid' then to_jsonb(gen_random_uuid())
                                                 when u.typ in ('text', 'character varying') then to_jsonb('zz-branch-test-' || gen_random_uuid()) else 'null'::jsonb end);
  end loop;
  select string_agg(quote_ident(a.attname), ', ' order by a.attnum) into cols from pg_attribute a
   where a.attrelid = 'public.contracting_entities'::regclass and a.attnum > 0 and not a.attisdropped and a.attgenerated = '' and a.attidentity = '';
  execute format('insert into public.contracting_entities(%s) select %s from jsonb_populate_record(null::public.contracting_entities, $1)', cols, cols) using j;
  select to_jsonb(c) || jsonb_build_object('id', gen_random_uuid(), 'entity_id', ze, 'status', 'active', 'start_date', current_date - 1, 'end_date', null, 'price_list_id', null)
    into j from public.contracting_entity_contracts c order by c.id limit 1;
  if j is not null then
    for u in select a.attname, format_type(a.atttypid, a.atttypmod) typ from pg_attribute a
              where a.attrelid = 'public.contracting_entity_contracts'::regclass and a.attnum > 0 and not a.attisdropped and a.attname not in ('id', 'entity_id')
                and exists (select 1 from pg_index i where i.indrelid = a.attrelid and i.indisunique
                     and (a.attnum = any(i.indkey) or pg_get_indexdef(i.indexrelid) ~ ('\m' || a.attname || '\M'))) loop
      j := j || jsonb_build_object(u.attname, case when u.typ = 'uuid' then to_jsonb(gen_random_uuid())
                                                   when u.typ in ('text', 'character varying') then to_jsonb('zz-branch-test-' || gen_random_uuid()) else 'null'::jsonb end);
    end loop;
    select string_agg(quote_ident(a.attname), ', ' order by a.attnum) into cols from pg_attribute a
     where a.attrelid = 'public.contracting_entity_contracts'::regclass and a.attnum > 0 and not a.attisdropped and a.attgenerated = '' and a.attidentity = '';
    execute format('insert into public.contracting_entity_contracts(%s) select %s from jsonb_populate_record(null::public.contracting_entity_contracts, $1) returning id', cols, cols) into zc using j;
  end if;
  -- reads
  perform pg_temp.cr_pick(ow.admin_id, null); perform pg_temp.cr_as(ow.user_id);
  insert into cr_res(step, ok, detail) values ('fixture: owner «كل الفروع» — overview shows the Zamzam entity', exists (select 1 from public.contracting_entities_overview() o where o.entity_id = ze), '');
  perform pg_temp.cr_as(null); perform pg_temp.cr_pick(ow.admin_id, zm); perform pg_temp.cr_as(ow.user_id);
  select count(*) into cnt from public.contracting_entities_overview();
  insert into cr_res(step, ok, detail) values ('fixture: owner with Zamzam picked — overview = the Zamzam entity only', cnt = 1 and exists (select 1 from public.contracting_entities_overview() o where o.entity_id = ze), cnt::text);
  if zc is not null then
    insert into cr_res(step, ok, detail) values ('fixture: owner with Zamzam picked — registration list = its contract only',
      (select count(*) from public.list_active_contracts_for_registration()) = 1 and exists (select 1 from public.list_active_contracts_for_registration() x where x.contract_id = zc),
      (select count(*) from public.list_active_contracts_for_registration())::text);
  end if;
  perform pg_temp.cr_as(null); perform pg_temp.cr_pick(ow.admin_id, public.default_branch_id()); perform pg_temp.cr_as(ow.user_id);
  insert into cr_res(step, ok, detail) values ('fixture: owner with Sono picked — not in overview / registration list',
    not exists (select 1 from public.contracting_entities_overview() o where o.entity_id = ze) and not exists (select 1 from public.list_active_contracts_for_registration() x where x.contract_id = zc), '');
  -- one-entity calls from a Sono reader (owner on Sono): all refused, nothing changed
  begin perform public.contracting_hub_rows('transactions', ze); err := 'ran'; exception when others then err := sqlstate; end;
  insert into cr_res(step, ok, detail) values ('fixture: Sono reader — hub rows of the Zamzam entity refused (42501)', err = '42501', err);
  begin perform public.delete_contracting_entity(ze); err := 'ran'; exception when others then err := sqlstate; end;
  insert into cr_res(step, ok, detail) values ('fixture: Sono reader — delete of the Zamzam entity refused', err <> 'ran' and exists (select 1 from public.contracting_entities where id = ze), err);
  begin perform public.contracting_create_settlement(ze, null); err := 'ran'; exception when others then err := sqlstate; end;
  insert into cr_res(step, ok, detail) values ('fixture: Sono reader — settlement for the Zamzam entity refused', err <> 'ran' and not exists (select 1 from public.contracting_settlements where entity_id = ze), err);
  if zc is not null then
    begin perform public.contracting_contract_activate(zc); err := 'ran'; exception when others then err := sqlstate; end;
    insert into cr_res(step, ok, detail) values ('fixture: Sono reader — activate of the Zamzam contract refused (42501)', err = '42501', err);
  end if;
  perform pg_temp.cr_as(null); perform pg_temp.cr_pick(ow.admin_id, null);
  -- a plain reception account may have no archive access: the function's own (unchanged) guard then refuses it before any branch filter
  -- (42501 «not allowed»); either way it must never get the Zamzam contract
  perform pg_temp.cr_as(rec.user_id);
  begin
    err := case when exists (select 1 from public.list_active_contracts_for_registration() x where x.contract_id = zc) then 'listed' else 'not listed' end;
  exception when others then err := sqlstate; end;
  perform pg_temp.cr_as(null);
  insert into cr_res(step, ok, detail) values ('fixture: reception (Sono) — Zamzam contract not in the registration list (or no access: 42501)',
    err in ('not listed', '42501'), err);
end $f$;
select n, step, ok, left(detail, 200) detail from cr_res
union all select 999, 'all checks', bool_and(ok), count(*) || ' checks' from cr_res
order by 1;
rollback;
