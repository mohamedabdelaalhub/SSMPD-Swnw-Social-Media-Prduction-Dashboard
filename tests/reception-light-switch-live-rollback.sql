-- LIVE dry-run of 20270103470000_reception_light_switch (ends in ROLLBACK). Any time: it adds one small table and one function, and undoes them.
-- The real apply needs #1739 and #1740 first; only the migration file checks that; the body here runs without them.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '15s';
-- throwaway staff (@invalid.test): every check signs in as one of them, never as a real person
do $pre$ declare r text; u uuid; w uuid; begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  foreach r in array array['reception:موظف تجربة أول', 'nursing:موظف تجربة تاني'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'light-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(id, user_id, email, name, role, active) values (u, u, 'light-' || left(u::text, 8) || '@invalid.test', split_part(r, ':', 2), split_part(r, ':', 1), true);
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (w, u, array['view', 'book', 'execute']);
  end loop;
end $pre$;
create temp table ls_out(n int, chk text, ok boolean, detail text) on commit drop;
-- migration body, verbatim: supabase/migrations/20270103470000_reception_light_switch.sql
-- >>> body >>>
create table clinic_reception.light_screen_users (
  admin_id uuid primary key references public.admins(id) on delete cascade,
  is_on boolean not null default true,
  note text not null check (length(btrim(note)) >= 3),
  added_at timestamptz not null default now(),
  changed_at timestamptz not null default now()
);
alter table clinic_reception.light_screen_users enable row level security;
revoke all on clinic_reception.light_screen_users from public, anon, authenticated;
create table clinic_reception.light_screen_all (
  id boolean primary key default true check (id),
  is_on boolean not null default false,
  changed_at timestamptz not null default now()
);
alter table clinic_reception.light_screen_all enable row level security;
revoke all on clinic_reception.light_screen_all from public, anon, authenticated;
insert into clinic_reception.light_screen_all default values;

create function public.clinic_reception_light_screen(p_on boolean default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v boolean;
begin
  if me is null or not exists (select 1 from public.admins a where a.id = me and a.active) then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if (select t.is_on from clinic_reception.light_screen_all t where t.id) then return jsonb_build_object('allowed', false, 'on', true); end if;   -- open for everyone
  if p_on is not null then
    update clinic_reception.light_screen_users set is_on = p_on, changed_at = now() where admin_id = me returning is_on into v;
    if not found then raise exception 'الشاشة الخفيفة مش مفتوحة لحسابك' using errcode = '42501'; end if;
  else
    select u.is_on into v from clinic_reception.light_screen_users u where u.admin_id = me;
  end if;
  return jsonb_build_object('allowed', v is not null, 'on', coalesce(v, false));
end $$;
revoke all on function public.clinic_reception_light_screen(boolean) from public, anon;
grant execute on function public.clinic_reception_light_screen(boolean) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $do$ declare u record; o record; j jsonb; msg text; begin
  select a.id, a.user_id into u from public.admins a where a.active and a.email like 'light-%@invalid.test' and a.role = 'reception' and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id) order by a.id limit 1;
  select a.id, a.user_id into o from public.admins a where a.active and a.email like 'light-%@invalid.test' and a.id <> u.id order by a.id limit 1;   -- any other account
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u.user_id, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u.user_id::text, true), set_config('test.admin', u.id::text, true);
  insert into ls_out values (1, 'nobody is on the list: off', public.clinic_reception_light_screen() = '{"allowed": false, "on": false}', null);
  begin perform public.clinic_reception_light_screen(true); exception when others then msg := sqlerrm; end;
  insert into ls_out values (2, 'nobody can put himself on it', msg like '%مش مفتوحة لحسابك%' and not exists (select 1 from clinic_reception.light_screen_users), msg);
  insert into clinic_reception.light_screen_users(admin_id, note) values (u.id, 'تجربة');
  insert into ls_out values (3, 'the named user: on', public.clinic_reception_light_screen() = '{"allowed": true, "on": true}', null);
  j := public.clinic_reception_light_screen(false);
  insert into ls_out values (4, 'his own button: back to the old screen, and it stays', j = '{"allowed": true, "on": false}' and public.clinic_reception_light_screen() = j, null);
  insert into ls_out values (5, 'and again', public.clinic_reception_light_screen(true) = '{"allowed": true, "on": true}', null);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', o.user_id, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', o.user_id::text, true), set_config('test.admin', o.id::text, true);
  insert into ls_out values (6, 'another account: off', o.id is not null and public.clinic_reception_light_screen() = '{"allowed": false, "on": false}', null);
  insert into ls_out values (7, 'the table is closed, the function is not for visitors', not has_table_privilege('authenticated', 'clinic_reception.light_screen_users', 'select,insert,update,delete') and not has_table_privilege('authenticated', 'clinic_reception.light_screen_all', 'select,insert,update,delete') and not has_function_privilege('anon', 'public.clinic_reception_light_screen(boolean)', 'execute'), null);
  update clinic_reception.light_screen_all set is_on = true;
  insert into ls_out values (8, 'the day it opens for everyone: on, without the trial line', public.clinic_reception_light_screen() = '{"allowed": false, "on": true}', null);
end $do$;
select n, case when ok then 'PASS' else 'FAIL' end result, chk, ok, detail from ls_out order by n;
rollback;
