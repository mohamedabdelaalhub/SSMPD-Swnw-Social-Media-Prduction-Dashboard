-- LIVE dry-run of 20270103530000_supervisor_one_entity and its rollback. ONE transaction ending in ROLLBACK: nothing is kept. Invented people only.
-- Real rows are only read and compared by id; no name and no amount is printed. Expected: 14 rows, all PASS.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '110s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.defs() returns table(sig text, d text) language sql as $f$
  select n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')', md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), '') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where p.prokind = 'f' and n.nspname in ('public', 'clinic_reception', 'clinic_finance', 'ro_inner', 'modreq') and not exists (select 1 from pg_depend x where x.objid = p.oid and x.deptype = 'e') $f$;
create temp table _defs on commit drop as select * from pg_temp.defs();
create temp table _v(k text primary key, v uuid) on commit drop;
create function pg_temp.v(p text) returns uuid language sql as $f$ select v from _v where k = p $f$;
-- one call as an invented person: his answer, or the error
create function pg_temp.as_(p_who text, p_sql text) returns jsonb language plpgsql as $f$
declare v jsonb; m text; s text; home text := current_user; u text := pg_temp.v('u.' || p_who)::text; begin
  perform set_config('ssmpd.ro', '', true), set_config('ssmpd.ro_ws', '', true), set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v; exception when others then get stacked diagnostics m = message_text, s = returned_sqlstate; v := jsonb_build_object('_error', s || ' ' || left(m, 160)); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  return v; end $f$;
-- how many people hold the role (a count only)
create function pg_temp.sup_count() returns int language sql as $f$ select count(*)::int from public.admins where role = 'system_supervisor' $f$;
-- a call of a read with every needed value: the workspace, the last week, else empty
create function pg_temp.sql_(p_name text, p_ws uuid default null) returns text language sql as $f$
  select format('select to_jsonb(public.%I(%s))', p.proname, (select string_agg(case when n like '%workspace%' then format('%L::uuid', p_ws) when n in ('p_from', 'p_day', 'p_date') then '(current_date - 6)' when n = 'p_to' then 'current_date' else 'null::' || format_type(t, null) end, ', ' order by o)
    from unnest(p.proargnames[1:p.pronargs], p.proargtypes::oid[]) with ordinality z(n, t, o) where o <= greatest(p.pronargs - p.pronargdefaults, 0)))
    from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = p_name order by p.pronargs limit 1 $f$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ declare f text; begin
  if to_regprocedure('public.system_supervisor_set(uuid,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach f in array array['public.is_supervisor()', 'public.ro_is_sup_user()', 'public.sup_money()', 'public.sup_patients()', 'public.ro_supervisor_role_guard()', 'clinic_reception.access(uuid,text)',
      'clinic_reception.access_before_supervisor(uuid,text)', 'clinic_finance.allowed(text)', 'clinic_finance.allowed_before_supervisor(text)', 'public.clinic_reception_workspaces()', 'public.can_see_branch(uuid)', 'public.default_branch_id()'] loop
    if to_regprocedure(f) is null then raise exception 'ناقص: % — طبّق 20261218610000 وملفات الفروع أولًا', f; end if;
  end loop;
  if exists (select 1 from public.admins where role = 'system_supervisor') then raise exception 'يوجد حساب بدور «مشرف النظام». راجع كيانه قبل التطبيق'; end if;
end $$;

create table ro_inner.one_entity_saved_defs (sig text primary key, def text not null, after_md5 text);
alter table ro_inner.one_entity_saved_defs enable row level security;
revoke all on ro_inner.one_entity_saved_defs from public, anon, authenticated;
insert into ro_inner.one_entity_saved_defs(sig, def) select s, pg_get_functiondef(s::regprocedure)
  from unnest(array['public.is_supervisor()', 'public.sup_money()', 'public.sup_patients()', 'public.ro_supervisor_role_guard()', 'clinic_reception.access(uuid,text)', 'clinic_finance.allowed(text)']) s;

-- ───────────────────────── 1. one branch ─────────────────────────
create function public.ro_sup_branch(p_admin uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select case when count(*) = 1 then (array_agg(ab.branch_id))[1] end from public.admin_branches ab where ab.admin_id = p_admin $$;
revoke all on function public.ro_sup_branch(uuid) from public, anon, authenticated;

create or replace function public.is_supervisor() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select auth.uid() is not null and exists (select 1 from public.admins a where a.user_id = auth.uid() and a.active and a.role = 'system_supervisor' and public.ro_sup_branch(a.id) is not null)
$$;
create or replace function public.sup_money() returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin return exists (select 1 from public.admins a where a.user_id = auth.uid() and a.active and a.role = 'system_supervisor' and a.sup_money and public.ro_sup_branch(a.id) is not null); end $$;
create or replace function public.sup_patients() returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin return exists (select 1 from public.admins a where a.user_id = auth.uid() and a.active and a.role = 'system_supervisor' and a.sup_patients and public.ro_sup_branch(a.id) is not null); end $$;

do $$ declare d text := pg_get_functiondef('public.ro_supervisor_role_guard()'::regprocedure); a text := $a$  if new.role = 'system_supervisor' and exists (select 1 from public.admin_extra_roles e where e.admin_id = new.id) then$a$; begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نص ro_supervisor_role_guard مختلف عن المتوقع'; end if;
  execute replace(d, a, $b$  if new.role = 'system_supervisor' and (tg_op = 'INSERT' or old.role is distinct from 'system_supervisor') and public.ro_sup_branch(new.id) is null then
    raise exception 'حدد كيان «مشرف النظام» أولًا: كيان واحد فقط لكل مشرف' using errcode = '42501'; end if;
  if new.role = 'system_supervisor' and exists (select 1 from jsonb_each(to_jsonb(new)) k where k.key ~ '^(has|can)_' and k.value = 'true') then   -- the single rights (HR, archive, prices, …)
    raise exception 'أوقف الصلاحيات الخاصة لهذا الحساب أولًا: «مشرف النظام» للاطّلاع فقط' using errcode = '42501'; end if;
$b$ || a);
end $$;

create function public.ro_supervisor_branch_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare who uuid := coalesce(new.admin_id, old.admin_id);
begin
  if exists (select 1 from public.admins a where a.id = who and a.role = 'system_supervisor') and public.ro_sup_branch(who) is null then
    raise exception '«مشرف النظام» يعمل على كيان واحد فقط' using errcode = '42501'; end if;
  return null;
end $$;
revoke all on function public.ro_supervisor_branch_guard() from public, anon, authenticated;
-- checked at the end of the transaction, so moving him (remove + add) passes
create constraint trigger ro_supervisor_branch_guard after insert or update or delete on public.admin_branches deferrable initially deferred
  for each row execute function public.ro_supervisor_branch_guard();

-- ───────────────────────── 2. reception: the workspace of his branch ─────────────────────────
do $$ declare d text := pg_get_functiondef('clinic_reception.access(uuid,text)'::regprocedure); a text := $a$    if m = 'live' and public.is_supervisor()
$a$; begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نص clinic_reception.access مختلف عن المتوقع'; end if;
  execute replace(d, a, $b$    if m = 'live' and not coalesce((select public.can_see_branch(coalesce(w.branch_id, public.default_branch_id())) from clinic_reception.workspaces w where w.id = p_workspace), false) then
      raise exception 'هذا الفرع غير متاح لحسابك' using errcode = '42501'; end if;       -- one entity for each supervisor (20270103530000)
$b$ || a);
end $$;

do $$ declare d text := pg_get_functiondef('public.clinic_reception_workspaces()'::regprocedure); begin   -- its text moves behind the wrapper, as it is; the rights of the public one stay
  insert into ro_inner.one_entity_saved_defs(sig, def) values ('public.clinic_reception_workspaces()', d);
  if position('FUNCTION public.clinic_reception_workspaces()' in d) = 0 then raise exception 'نص clinic_reception_workspaces مختلف عن المتوقع'; end if;
  execute replace(d, 'FUNCTION public.clinic_reception_workspaces()', 'FUNCTION ro_inner.clinic_reception_workspaces()');
end $$;
revoke all on function ro_inner.clinic_reception_workspaces() from public, anon, authenticated;
create or replace function public.clinic_reception_workspaces() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := ro_inner.clinic_reception_workspaces();
begin
  if not public.ro_is_sup_user() or jsonb_typeof(r) is distinct from 'array' then return r; end if;
  return (select coalesce(jsonb_agg(x order by n), '[]') from jsonb_array_elements(r) with ordinality t(x, n)
           where exists (select 1 from clinic_reception.workspaces w where w.id::text = coalesce(x->>'id', x#>>'{}') and (w.mode <> 'live' or public.can_see_branch(coalesce(w.branch_id, public.default_branch_id())))));
end $$;

-- ───────────────────────── 3. money: only inside the reads that are limited by branch ─────────────────────────
create or replace function clinic_finance.allowed(p_action text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.ro_is_sup_user() then public.sup_money() and coalesce(current_setting('ssmpd.sup_fin', true), '') = 'on' else clinic_finance.allowed_before_supervisor(p_action) end
$$;
do $$
declare r record; call_ text; d text; src text; opened text[] := array['clinic_finance_snapshot', 'clinic_finance_overview', 'clinic_finance_my_collections', 'clinic_finance_shift_movements',
  'clinic_finance_account_statement', 'clinic_finance_entry_people', 'clinic_finance_entry_origin', 'clinic_finance_cash_vouchers'];
begin
  select string_agg(p.proname, '، ') into d from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = any(opened || array['clinic_finance_reports', 'clinic_finance_day_movements', 'clinic_finance_account_breakdown',
    'clinic_finance_approval_cases', 'clinic_rcm_day_summary']) and not exists (select 1 from ro_inner.wrapped w where w.mode = 'finance' and w.fname = p.proname and w.ia = pg_get_function_identity_arguments(p.oid));
  if d is not null then raise exception 'قراءات مالية غير مغلفة: %', d; end if;
  for r in select w.sig, w.fname, p.oid, p.prosrc from ro_inner.wrapped w join pg_proc p on p.pronamespace = 'public'::regnamespace and p.proname = w.fname and pg_get_function_identity_arguments(p.oid) = w.ia where w.mode = 'finance' order by w.sig loop
    call_ := substring(r.prosrc from '^begin return (public\.ro_shape\(''finance'', ro_inner\.[a-z_]+\(.*\)\)); end$');
    if call_ is null then raise exception 'نص % مختلف عن المتوقع', r.sig; end if;
    d := pg_get_functiondef(r.oid); insert into ro_inner.one_entity_saved_defs(sig, def) values (r.oid::regprocedure::text, d);
    if r.fname = any(opened) then
      src := format('declare r jsonb; o text; begin if not public.ro_is_sup_user() then return %1$s; end if;
  o := current_setting(''ssmpd.sup_fin'', true); perform set_config(''ssmpd.sup_fin'', ''on'', true); r := %1$s; perform set_config(''ssmpd.sup_fin'', coalesce(o, ''''), true); return r%2$s; end', call_,
        case r.fname when 'clinic_finance_snapshot' then ' || case when r ? ''bank_unmatched'' then ''{"bank_unmatched": []}''::jsonb else ''{}''::jsonb end' else '' end);   -- its lines do not say their branch
    else
      src := format('begin if public.ro_is_sup_user() then if coalesce(current_setting(''ssmpd.sup_fin'', true), '''') = ''on'' then return null; end if; raise exception ''هذا التقرير غير متاح لحساب «مشرف النظام»'' using errcode = ''42501''; end if; return %s; end', call_);
    end if;
    execute replace(d, r.prosrc, src);
  end loop;
end $$;
update ro_inner.one_entity_saved_defs s set after_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(s.sig));

-- ───────────────────────── 4. giving the role ─────────────────────────
create function public.system_supervisor_set(p_admin uuid, p_branch uuid default null) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare a public.admins%rowtype;
begin
  if not public.has_role('super_admin') then raise exception 'هذا الإجراء للسوبر أدمن فقط' using errcode = '42501'; end if;
  select * into a from public.admins where id = p_admin; if not found then raise exception 'الحساب غير موجود'; end if;
  if p_branch is not null then
    if a.id = public.my_admin_id() then raise exception 'لا يمكن تغيير دور حسابك أنت' using errcode = '42501'; end if;
    if not coalesce(a.active, false) then raise exception 'الحساب غير مفعّل'; end if;
    if not exists (select 1 from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id and s.kind = 'branch' where b.id = p_branch and b.active) then raise exception 'اختر كيانًا من القائمة'; end if;
    if exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id) then raise exception 'احذف الأدوار الإضافية أولًا: «مشرف النظام» لا يُجمع مع أي دور آخر'; end if;
    delete from public.admin_branches where admin_id = a.id and branch_id <> p_branch;
    insert into public.admin_branches(admin_id, branch_id) values (a.id, p_branch) on conflict do nothing;
    delete from public.admin_active_branch where admin_id = a.id;
    if a.role <> 'system_supervisor' then update public.admins set role = 'system_supervisor', sup_money = false, sup_patients = false where id = a.id; end if;
  end if;
  return jsonb_build_object('branch_id', public.ro_sup_branch(p_admin), 'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by s.sort, b.name), '[]')
    from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id and s.kind = 'branch' where b.active));
end $$;
revoke all on function public.system_supervisor_set(uuid, uuid) from public, anon;
grant execute on function public.system_supervisor_set(uuid, uuid) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
insert into _r(step, ok, detail) values ('01 nobody holds the role', pg_temp.sup_count() = 0, pg_temp.sup_count()::text);
do $t$
declare x record; u uuid; a uuid; br uuid; other uuid; ws uuid; wso uuid; j jsonb; k jsonb; s text; bad text := ''; odd text := ''; m_ int; n int := 0; f record; i int; at text := 'people'; home text := current_user;
begin
begin
  br := public.default_branch_id();
  select b.id into other from public.inventory_branches b join public.branch_settings q on q.branch_id = b.id and q.kind = 'branch' where b.active and b.id <> br order by q.sort limit 1;
  for x in select * from (values ('boss', 'super_admin', 'مالك تجربة وهمي'), ('one', 'nursing', 'مشرف تجربة أول'), ('two', 'nursing', 'مشرف تجربة ثان')) q(k, r, nm) loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'sone-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'sone-' || left(u::text, 8) || '@invalid.test', x.nm, x.r, true) returning id into a;
    insert into _v values ('u.' || x.k, u), ('a.' || x.k, a);
  end loop;
  insert into _v values ('one', br), ('two', other);
  at := '02 role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.v('u.boss'), 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', pg_temp.v('u.boss')::text, true);
  begin update public.admins set role = 'system_supervisor' where id = pg_temp.v('a.one'); s := 'accepted'; exception when others then s := sqlstate; end;
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  insert into _r(step, ok, detail) values ('02 the role without an entity is refused', s = '42501', s);
  at := '03 set';
  j := pg_temp.as_('one', format('select public.system_supervisor_set(%L, %L)', pg_temp.v('a.one'), br)); k := pg_temp.as_('boss', format('select public.system_supervisor_set(%L, %L)', pg_temp.v('a.one'), br));
  insert into _r(step, ok, detail) values ('03 only the super admin gives it, with one entity', j ? '_error' and k->>'branch_id' = br::text, coalesce(j->>'_error', '') || ' / ' || coalesce(k->>'_error', 'ok'));
  k := pg_temp.as_('boss', format('select public.system_supervisor_set(%L, %L)', pg_temp.v('a.two'), other));
  insert into _r(step, ok, detail) values ('04 a second supervisor for the other entity', k->>'branch_id' = other::text and pg_temp.sup_count() = 2, coalesce(k->>'_error', 'ok'));
  at := '05 second branch';
  set constraints public.ro_supervisor_branch_guard immediate;
  begin insert into public.admin_branches(admin_id, branch_id) values (pg_temp.v('a.one'), other); s := 'accepted'; exception when others then s := sqlstate; end;
  insert into _r(step, ok, detail) values ('05 a second entity for one supervisor is refused', s = '42501', s);
  at := '06 workspaces';
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' and coalesce(w.branch_id, br) = br order by w.created_at, w.id limit 1;
  select w.id into wso from clinic_reception.workspaces w where w.mode = 'live' and coalesce(w.branch_id, br) <> br order by w.created_at, w.id limit 1;   -- may be none
  j := pg_temp.as_('one', 'select public.clinic_reception_workspaces()'); k := pg_temp.as_('two', 'select public.clinic_reception_workspaces()');
  insert into _r(step, ok, detail) values ('06 the list of workspaces: his entity only', position(ws::text in j::text) > 0 and position(ws::text in k::text) = 0 and (wso is null or position(wso::text in j::text) = 0), coalesce(j->>'_error', jsonb_array_length(j)::text) || ' / ' || coalesce(k->>'_error', jsonb_array_length(k)::text));
  at := '07 snapshot';
  j := pg_temp.as_('one', pg_temp.sql_('clinic_reception_snapshot', ws)); k := pg_temp.as_('two', pg_temp.sql_('clinic_reception_snapshot', ws));
  insert into _r(step, ok, detail) values ('07 the reception of an entity opens for its supervisor and is refused for the other one', not j ? '_error' and k->>'_error' like '42501%', coalesce(j->>'_error', 'ok') || ' / ' || coalesce(k->>'_error', 'opened'));
  at := '08 reception reads'; n := 0; bad := '';
  -- each wrapped reception read that takes a workspace first, asked for the other entity's workspace: a refusal or nothing
  for f in select p.proname, p.pronargs, p.pronargdefaults, p.proargtypes::oid[] t from ro_inner.wrapped w join pg_proc p on p.pronamespace = 'public'::regnamespace and p.proname = w.fname and pg_get_function_identity_arguments(p.oid) = w.ia where w.mode = 'patients' and p.pronargs > 0 and p.proargnames[1] ~ 'workspace' loop
    k := pg_temp.as_('two', pg_temp.sql_(f.proname, ws)); n := n + 1;
    if not coalesce(k ? '_error', false) and jsonb_path_exists(k, '$.** ? ((@.type() == "string" && @ != "") || (@.type() == "number" && @ != 0) || @ == true)') then bad := bad || ' ' || f.proname; end if;   -- any word, number or yes
    if k->>'_error' is not null and k->>'_error' not like '42501%' then odd := odd || ' ' || f.proname || '=' || left(k->>'_error', 5); end if;
  end loop;
  insert into _r(step, ok, detail) values ('08 every reception read for the other entity''s workspace gives nothing', bad = '' and n > 0, n || ' reads;' || bad || case when odd <> '' then ' stopped before the right was asked:' || odd else '' end);
  at := '09 money off'; j := pg_temp.as_('two', pg_temp.sql_('clinic_finance_snapshot'));
  insert into _r(step, ok, detail) values ('09 money switch off: no treasury', j->>'_error' like '42501%', left(coalesce(j->>'_error', 'opened'), 60));
  at := '10 money on';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.v('u.boss'), 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', coalesce(pg_temp.v('u.boss')::text, ''), true);
  update public.admins set sup_money = true where id in (pg_temp.v('a.one'), pg_temp.v('a.two'));
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  for x in select * from (values ('one', '10', 'main'), ('two', '11', 'other')) q(k, no_, nm) loop
    bad := ''; m_ := 0;
    for f in select p.proname from ro_inner.wrapped w join pg_proc p on p.pronamespace = 'public'::regnamespace and p.proname = w.fname and pg_get_function_identity_arguments(p.oid) = w.ia where w.fname in ('clinic_finance_snapshot', 'clinic_finance_overview', 'clinic_finance_cash_vouchers', 'clinic_finance_my_collections') loop
      j := pg_temp.as_(x.k, pg_temp.sql_(f.proname)); m_ := m_ + 1;
      if jsonb_typeof(j) = 'object' and j ? '_error' then bad := bad || ' ' || f.proname || ': ' || left(j->>'_error', 70); end if;
      -- the statements of the whole company never come, and no register and no entry of the other entity anywhere in the answer
      if jsonb_typeof(j) = 'object' and coalesce(jsonb_typeof(j->'financial_reports'), 'null') <> 'null' then bad := bad || ' ' || f.proname || ': company statements'; end if;
      if jsonb_typeof(j) = 'object' and coalesce(j->'bank_unmatched', '[]') <> '[]' then bad := bad || ' ' || f.proname || ': bank lines without a branch'; end if;
      select count(*) into n from (select distinct m[1]::uuid id from regexp_matches(j::text, '([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})', 'g') m) q
       where exists (select 1 from clinic_finance.registers g where g.id = q.id and coalesce(g.branch_id, br) <> pg_temp.v(x.k)) or exists (select 1 from clinic_finance.entries e where e.id = q.id and coalesce(e.branch_id, br) <> pg_temp.v(x.k));
      if n > 0 then bad := bad || ' ' || f.proname || ': ' || n || ' rows of the other'; end if;
    end loop;
    insert into _r(step, ok, detail) values (x.no_ || ' money switch on, the supervisor of the ' || x.nm || ' entity: nothing of the other one', bad = '' and m_ > 0, m_ || ' reads;' || bad);
  end loop;
  at := '12 closed reads'; bad := ''; n := 0;
  for f in select w.fname, p.pronargs, p.pronargdefaults from ro_inner.wrapped w join pg_proc p on p.pronamespace = 'public'::regnamespace and p.proname = w.fname and pg_get_function_identity_arguments(p.oid) = w.ia where w.fname in ('clinic_finance_reports', 'clinic_finance_day_movements', 'clinic_finance_account_breakdown', 'clinic_finance_approval_cases', 'clinic_rcm_day_summary') loop
    j := pg_temp.as_('one', pg_temp.sql_(f.fname)); n := n + 1;
    if coalesce(j->>'_error', '') not like '42501%' then bad := bad || ' ' || f.fname || ': ' || left(coalesce(j->>'_error', 'opened'), 50); end if; end loop;
  insert into _r(step, ok, detail) values ('12 the finance reads that are not limited by entity refuse him', bad = '' and n > 0, n || ' reads;' || bad);
exception when others then perform set_config('role', home, true); insert into _r(step, ok, detail) values ('XX stopped at ' || at, false, sqlstate || ' ' || sqlerrm);
end;
  -- the role is taken back, so the rollback file may run
  perform set_config('ssmpd.ro', '', true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.v('u.boss'), 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', coalesce(pg_temp.v('u.boss')::text, ''), true);
  update public.admins set role = 'nursing' where role = 'system_supervisor' and id in (pg_temp.v('a.one'), pg_temp.v('a.two'));
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
end $t$;
set constraints all immediate;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare f record; m text; begin
  if to_regprocedure('public.system_supervisor_set(uuid,uuid)') is null then raise exception 'الملف غير مطبَّق'; end if;
  if exists (select 1 from public.admins where role = 'system_supervisor') then raise exception 'يوجد حساب بدور «مشرف النظام». غيّر دوره أولًا'; end if;
  for f in select * from ro_inner.one_entity_saved_defs loop
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if m is distinct from f.after_md5 then raise exception 'الدالة % تغيرت بعد هذا الملف. لم يُرجَع شيء', f.sig; end if;
    execute f.def;
  end loop;
end $$;
drop trigger ro_supervisor_branch_guard on public.admin_branches;
drop function public.ro_supervisor_branch_guard(), public.system_supervisor_set(uuid, uuid), public.ro_sup_branch(uuid);
drop function ro_inner.clinic_reception_workspaces();
drop table ro_inner.one_entity_saved_defs;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '13 the rollback leaves every function and right exactly as it was', count(*) = 0, count(*) || ' differ ' || coalesce(left(string_agg(coalesce(x.sig, y.sig), ', '), 200), '') from pg_temp.defs() x full join _defs y on y.sig = x.sig where x.d is distinct from y.d;
insert into _r(step, ok, detail) select '14 under 110 seconds', extract(epoch from clock_timestamp() - now()) < 110, round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s';
select case when ok then 'PASS' else 'FAIL' end as result, step, detail from _r order by ok, n;
rollback;
