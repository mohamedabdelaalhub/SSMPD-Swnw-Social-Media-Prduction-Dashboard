-- Rollback of 20261218610000_system_supervisor.sql («مشرف النظام (اطّلاع فقط)»). Refuses while any account still has the base role
-- (change its role first). Restores every wrapped function to its old body / grants, removes the wall from every table, the storage policies,
-- the event trigger, the switches and the key from both role checks.
-- Two steps like the apply (never lock all tables at once): (a) the wall triggers are dropped table by table, COMMIT after each (lock_timeout 2s,
-- busy tables retried) — run this file with psql -f, NOT --single-transaction; (b) one short transaction for everything else.
-- While (a) runs the role cannot be assigned (ro_wall_missing() > 0 → refused), and nobody holds it (checked first).
do $$ begin
  if to_regprocedure('public.is_supervisor()') is null then raise exception 'الملف 20261218610000 مش متطبق'; end if;
  if exists (select 1 from public.admins where role = 'system_supervisor') then
    raise exception 'فيه حسابات بدور «مشرف النظام» — غيّر دورها الأول'; end if;
end $$;

create or replace procedure public.ro_wall_detach_all(p_rounds integer default 30) language plpgsql as $$
declare r record; rounds integer := 0; bad text[]; left_ integer;
begin
  loop
    rounds := rounds + 1; bad := '{}';
    for r in select t.tgrelid::regclass::text rel from pg_catalog.pg_trigger t where t.tgname = '_ro_wall' and not t.tgisinternal and t.tgparentid = 0 order by 1 loop
      begin
        execute format('lock table %s in access exclusive mode nowait', r.rel);   -- never WAIT for the lock: busy = retry later
        execute format('drop trigger if exists _ro_wall on %s', r.rel);
      exception when lock_not_available or deadlock_detected then bad := bad || r.rel;
      end;
      commit;
    end loop;
    select count(*) into left_ from pg_catalog.pg_trigger t where t.tgname = '_ro_wall' and not t.tgisinternal and t.tgparentid = 0;
    exit when left_ = 0;
    if rounds >= p_rounds then raise exception 'لسه % جدول عليه الحائط بعد % محاولة: %', left_, rounds, array_to_string(bad[1:10], ', '); end if;
    perform pg_catalog.pg_sleep(2);
    commit;
  end loop;
end $$;
call public.ro_wall_detach_all();

begin;
set local lock_timeout = '2s';
-- every table lock step (a) needs, in ONE statement, NOWAIT, retried for up to ~5 s: after this nothing below waits for a table lock while holding
-- another one, so step (a) cannot be part of a deadlock (a busy moment only makes it retry, then fail cleanly → re-run)
do $$ declare i integer := 0; begin
  loop
    begin
      lock table public.admins, public.admin_extra_roles, storage.objects in access exclusive mode nowait;
      exit;
    exception when lock_not_available or deadlock_detected then
      i := i + 1;
      if i >= 100 then raise exception 'الجداول مشغولة دلوقتي (admins / admin_extra_roles / storage.objects) — أعد التشغيل في وقت أهدى' using errcode = '55P03'; end if;
      perform pg_sleep(0.05);
    end;
  end loop;
end $$;
do $$ begin
  if exists (select 1 from public.admins where role = 'system_supervisor') then
    raise exception 'فيه حسابات بدور «مشرف النظام» — غيّر دورها الأول'; end if;
  if exists (select 1 from pg_trigger where tgname = '_ro_wall') then raise exception 'الحائط لسه على جداول — شغّل call public.ro_wall_detach_all();'; end if;
end $$;
drop procedure public.ro_wall_detach_all(integer);
drop event trigger if exists ro_wall_on_create;
drop policy if exists ro_wall_storage_insert on storage.objects;
drop policy if exists ro_wall_storage_update on storage.objects;
drop policy if exists ro_wall_storage_delete on storage.objects;

-- shaping wrappers → the original functions back in public with their grants
do $$ declare r record; begin
  for r in select * from ro_inner.wrapped loop
    execute format('drop function public.%I(%s)', r.fname, r.ia);
    execute format('alter function ro_inner.%I(%s) set schema public', r.fname, r.ia);
    execute format('revoke all on function public.%I(%s) from public, anon, authenticated', r.fname, r.ia);
    if cardinality(r.grants) > 0 then execute format('grant execute on function public.%I(%s) to %s', r.fname, r.ia, array_to_string(r.grants, ', ')); end if;
  end loop;
end $$;
drop function ro_inner.wrap(text, text);
drop table ro_inner.apply_log;
drop table ro_inner.wrapped;
drop schema ro_inner;

-- edit requests
do $$ declare r record; begin for r in select * from modreq.ro_saved_defs loop execute r.def; end loop; end $$;
drop table modreq.ro_saved_defs;
drop function modreq.can_read_all();

-- read wrappers
drop function public.money_scope();
alter function public.money_scope_before_supervisor() rename to money_scope;
grant execute on function public.money_scope() to authenticated, service_role;

do $$ declare g boolean := has_function_privilege('authenticated', 'clinic_finance.allowed(text)', 'execute'); begin
  drop function clinic_finance.allowed(text);
  alter function clinic_finance.allowed_before_supervisor(text) rename to allowed;
  if g then grant execute on function clinic_finance.allowed(text) to authenticated; end if;
end $$;

drop function clinic_reception.sync_catalog(uuid);
alter function clinic_reception.sync_catalog_before_supervisor(uuid) rename to sync_catalog;
drop function clinic_reception.sync_catalog_for_read(uuid);
alter function clinic_reception.sync_catalog_for_read_before_supervisor(uuid) rename to sync_catalog_for_read;

do $$ declare g boolean := has_function_privilege('authenticated', 'clinic_reception.is_pilot_participant()', 'execute'); begin
  drop function clinic_reception.is_pilot_participant();
  alter function clinic_reception.is_pilot_participant_before_supervisor() rename to is_pilot_participant;
  if g then grant execute on function clinic_reception.is_pilot_participant() to authenticated; end if;
end $$;

drop function clinic_reception.access(uuid, text);
alter function clinic_reception.access_before_supervisor(uuid, text) rename to access;
revoke all on function clinic_reception.access(uuid, text) from public, anon, authenticated;

-- the wall
drop function public.ro_wall_on_create();
drop procedure public.ro_wall_attach_all(integer);
drop function public.ro_wall_attach();
drop function public.ro_wall_attach_one(text, text);
drop function public.ro_wall_missing();
drop function public.ro_wall();
drop function public.ro_wall_allows(text, text, text, jsonb, jsonb);
drop function public.ro_wall_schema(text);
drop function clinic_reception.ro_is_training(uuid);
drop function public.ro_shape(text, jsonb);
drop function public.ro_refuse_hr();
drop function public.ro_strip_payroll(jsonb);
drop function public.ro_mask_patients(jsonb);

-- role key + switches
drop trigger ro_supervisor_role_guard on public.admin_extra_roles;
drop trigger ro_supervisor_role_guard on public.admins;
drop function public.ro_supervisor_role_guard();
drop function public.sup_patients();
drop function public.sup_money();
drop function public.is_supervisor();
drop function public.ro_is_sup_user();
alter table public.admins drop column sup_patients, drop column sup_money;
do $$
declare t text; c text; d text; vals text[];
begin
  foreach t in array array['public.admins:admins_role_check', 'public.admin_extra_roles:admin_extra_roles_role_check'] loop
    c := split_part(t, ':', 2);
    select pg_get_constraintdef(oid) into d from pg_constraint where conname = c and conrelid = split_part(t, ':', 1)::regclass;
    if d ~ '''\{[^}]*\}''' then vals := string_to_array(substring(d from '''\{([^}]*)\}'''), ',');
    else select array_agg(distinct m[1] order by m[1]) into vals from regexp_matches(d, '''([a-z_]+)''', 'g') m; end if;
    vals := array(select x from unnest(vals) x where x <> 'system_supervisor' order by 1);
    execute format('alter table %s drop constraint %I', split_part(t, ':', 1), c);
    execute format('alter table %s add constraint %I check (role = any (%L::text[]))', split_part(t, ':', 1), c, vals);
  end loop;
end $$;

notify pgrst, 'reload schema';
commit;
