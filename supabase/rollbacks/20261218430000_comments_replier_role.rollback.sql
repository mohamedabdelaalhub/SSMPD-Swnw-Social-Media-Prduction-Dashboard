-- Rollback of 20261218430000_comments_replier_role.sql: the gate returns to the four original roles, every user holding comments_replier as an EXTRA role loses it,
-- and both role checks drop the key. A user whose BASE role is comments_replier blocks the rollback (moving them to another role here would silently give them
-- that role's access): change their base role from the users screen first.
begin;
do $$ begin if exists (select 1 from public.admins where role = 'comments_replier') then raise exception 'a user has comments_replier as the BASE role — change it first'; end if; end $$;
delete from public.admin_extra_roles where role = 'comments_replier';
do $$
declare t text; c text; d text; vals text[];
begin
  foreach t in array array['public.admins:admins_role_check', 'public.admin_extra_roles:admin_extra_roles_role_check'] loop
    c := split_part(t, ':', 2);
    select pg_get_constraintdef(oid) into d from pg_constraint where conname = c and conrelid = split_part(t, ':', 1)::regclass;
    if d is null then raise exception 'constraint % not found', c; end if;
    -- the live definition is either ARRAY['a'::text, …] (original) or '{a,b,…}'::text[] (rebuilt by a later migration): read both
    if d ~ '''\{[^}]*\}''' then vals := string_to_array(substring(d from '''\{([^}]*)\}'''), ',');
    else select array_agg(distinct m[1] order by m[1]) into vals from regexp_matches(d, '''([a-z_]+)''', 'g') m; end if;
    vals := array(select x from unnest(vals) x where x <> 'comments_replier' order by 1);
    execute format('alter table %s drop constraint %I', split_part(t, ':', 1), c);
    execute format('alter table %s add constraint %I check (role = any (%L::text[]))', split_part(t, ':', 1), c, vals);
  end loop;
end $$;
do $$
declare r record;
begin
  for r in select p.oid from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public' and p.proname in ('social_reply_template_add', 'social_reply_template_set') and position('public.social_comments_staff()' in p.prosrc) > 0 loop
    execute replace(pg_get_functiondef(r.oid), 'public.social_comments_staff()', 'public.social_comments_access()');
  end loop;
end $$;
drop function if exists public.social_comments_staff();
create or replace function public.social_comments_access() returns boolean
language sql stable security definer set search_path = public as $$
 select public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('approver') or public.has_role('page_manager');
$$;
revoke all on function public.social_comments_access() from public, anon;
grant execute on function public.social_comments_access() to authenticated;
notify pgrst, 'reload schema';
commit;
