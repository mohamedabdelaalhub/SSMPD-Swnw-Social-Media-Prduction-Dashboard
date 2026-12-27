-- READ-ONLY check AFTER applying 20261218610000_system_supervisor (step a + `call public.ro_wall_attach_all();`). Changes nothing; takes no table lock
-- beyond catalog reads. One table, FAIL first. Every row must be PASS before the owner assigns the role (the role is refused anyway until C1 passes).
with app as (
  select c.oid, n.nspname, c.relname, exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall') walled
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where c.relkind in ('r', 'p') and not c.relispartition and public.ro_wall_schema(n.nspname)
), chk(step, ok, actual) as (
  select 'C1 every app table has the _ro_wall trigger', (select count(*) = 0 from app where not walled),
         (select count(*) filter (where walled) || ' walled / ' || count(*) || ' app tables; missing: ' ||
                 coalesce(string_agg(nspname || '.' || relname, ', ') filter (where not walled), '—') from app)
  union all select 'C2 public.ro_wall_missing() = 0', public.ro_wall_missing() = 0, public.ro_wall_missing()::text
  union all select 'C3 the wall function is the one of this migration', (select prosrc like '%system_supervisor write wall (20261218610000)%' from pg_proc where oid = 'public.ro_wall()'::regprocedure), 'public.ro_wall()'
  union all select 'C4 role guards on admins + admin_extra_roles', (select count(*) = 2 from pg_trigger where tgname = 'ro_supervisor_role_guard' and tgenabled = 'O'),
         (select count(*)::text from pg_trigger where tgname = 'ro_supervisor_role_guard' and tgenabled = 'O')
  union all select 'C5 storage.objects restrictive policies (3)', (select count(*) = 3 from pg_policy where polname like 'ro_wall_storage_%' and not polpermissive),
         (select count(*)::text from pg_policy where polname like 'ro_wall_storage_%' and not polpermissive)
  union all select 'C6 switches on admins (default off)', (select count(*) = 2 from information_schema.columns where table_schema = 'public' and table_name = 'admins'
                                                            and column_name in ('sup_money', 'sup_patients') and column_default = 'false' and is_nullable = 'NO'), 'sup_money, sup_patients'
  union all select 'C7 the browser role cannot run the wall helpers',
         not exists (select 1 from unnest(array['public.ro_wall()', 'public.ro_wall_allows(text,text,text,jsonb,jsonb)', 'public.ro_wall_attach()', 'public.ro_wall_attach_one(text,text)'])
                      f where has_function_privilege('authenticated', f::regprocedure, 'execute')), 'authenticated has no EXECUTE'
  union all select 'C8 read gates wrapped', (select count(*) = 6 from unnest(array['clinic_reception.access_before_supervisor(uuid,text)', 'clinic_reception.is_pilot_participant_before_supervisor()',
                                                   'clinic_reception.sync_catalog_before_supervisor(uuid)', 'clinic_reception.sync_catalog_for_read_before_supervisor(uuid)',
                                                   'clinic_finance.allowed_before_supervisor(text)', 'public.money_scope_before_supervisor()']) f
                                          where to_regprocedure(f) is not null), 'access / pilot / sync_catalog / sync_catalog_for_read / allowed / money_scope'
  union all select 'C9 event trigger for new tables (INFO if absent: CI + ro_wall_attach() cover them)', null,
         (select count(*)::text from pg_event_trigger where evtname = 'ro_wall_on_create')
  union all select 'C10 shaping wrappers (INFO)', null, (select count(*) || ': ' || coalesce(string_agg(fname || '/' || mode, ', ' order by fname), '') from ro_inner.wrapped)
  union all select 'C11 accounts holding the role (INFO; 0 until the owner assigns it)', null, (select count(*)::text from public.admins where role = 'system_supervisor')
  union all select 'C12 step (a) held admins / admin_extra_roles / storage.objects for (ms)', null, (select coalesce(string_agg(held_ms::text || ' ms at ' || at::text, '; ' order by at), 'no record') from ro_inner.apply_log)
)
select case when ok then 'PASS' when ok is null then 'INFO' else 'FAIL' end result, step, left(actual, 300) actual
  from chk order by case when ok = false then 0 when ok is null then 2 else 1 end, step;
