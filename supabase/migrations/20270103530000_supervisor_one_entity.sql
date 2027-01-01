-- «مشرف النظام (اطّلاع فقط)»: one supervisor for each entity, and he never sees the other one (owner 2026-12-29). On top of 20261218610000.
--   1. A supervisor works in EXACTLY ONE branch (each entity has one branch with settings today). The role is refused without it, a second one is refused, and if the
--      row is ever missing every read of the role is closed: public.is_supervisor() / sup_money() / sup_patients() answer false. The write wall does not depend on it.
--      The single rights of an account (HR, archive, price lists, …) are refused with the role, like the extra roles.
--   2. clinic_reception.access(): the live workspace of his branch only. clinic_reception_workspaces(): the same, for the list.
--   3. Money («يرى الأرقام المالية»): opened function by function. clinic_finance.allowed() is true for him only inside the reads that are limited by branch
--      (20261210150000, 20261210160000); any other finance function refuses him, and the five wrapped reads that count more than one branch refuse him by name; inside an opened read (the treasury snapshot carries the company's statements) they come empty.
--   4. public.system_supervisor_set(admin, branch): the super admin gives the role and the entity in one step, or moves him. Without a branch: the choices only.
-- Requests of the support follow the same branch already (20261229710000). Gives the role to NOBODY, and nobody holds it. Everybody else: the same answers.
-- Rollback: supabase/rollbacks/20270103530000_supervisor_one_entity.rollback.sql · PGlite: tests/supervisor-one-entity-sql.cjs · Live dry-run: tests/supervisor-one-entity-live-rollback.sql
-- grant-decision: public.system_supervisor_set(uuid,uuid) — authenticated; super admin only, checked inside
-- replaced with the rights they have (create or replace keeps them):
-- grant-decision: public.is_supervisor
-- grant-decision: public.sup_money
-- grant-decision: public.sup_patients
-- grant-decision: public.clinic_reception_workspaces
-- grant-decision: clinic_finance.allowed
begin;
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
notify pgrst, 'reload schema';
commit;
