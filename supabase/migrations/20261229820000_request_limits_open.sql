-- Modification requests: a person whose limits the owner opened sends any number of requests a day, and one request may be 100,000 letters (technical bound). Everybody else stays at 20 a day and 2,000 letters.
--   Nobody is opened here: our side does it by name with modreq.limits_set(admin, true), after the page that understands it is released.
-- Rollback: supabase/rollbacks/20261229820000_request_limits_open.rollback.sql · Live dry-run: tests/request-limits-open-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('modreq.open_limits') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from pg_constraint where conrelid = 'modreq.requests'::regclass and conname = 'requests_body_check' and pg_get_constraintdef(oid) like '%2000%') then raise exception 'حد نص الطلب مش زي المتوقع'; end if;
end $$;
create table modreq.open_limits(admin_id uuid primary key references public.admins(id) on delete cascade, at timestamptz not null default now());
alter table modreq.open_limits enable row level security;
revoke all on modreq.open_limits from public, anon, authenticated, service_role;
create function modreq.limits_open(p_admin uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$ select exists (select 1 from modreq.open_limits x where x.admin_id = p_admin) $$;
create function modreq.limits_set(p_admin uuid, p_open boolean) returns text language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_open is not true then delete from modreq.open_limits where admin_id = p_admin; return 'as everybody'; end if;
  if not exists (select 1 from public.admins a where a.id = p_admin and a.active) then raise exception 'الحساب ده مش موجود أو موقوف'; end if;
  insert into modreq.open_limits(admin_id) values (p_admin) on conflict do nothing; return 'open';
end $$;
revoke all on function modreq.limits_open(uuid) from public, anon, authenticated, service_role;
revoke all on function modreq.limits_set(uuid, boolean) from public, anon, authenticated, service_role;
alter table modreq.requests drop constraint requests_body_check;
alter table modreq.requests add constraint requests_body_check check (length(btrim(body)) between 10 and 100000);
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.modification_request_submit(jsonb)', 'if modreq.used_today(me) >= modreq.daily_limit() then', 'if not modreq.limits_open(me) and modreq.used_today(me) >= modreq.daily_limit() then'),
    ('public.modification_request_submit(jsonb)', 'if length(txt) > 2000 then', 'if length(txt) > 100000 or length(txt) > 2000 and not modreq.limits_open(me) then'),
    ('public.modification_request_submit(jsonb)', '''daily_limit'', modreq.daily_limit()', '''daily_limit'', case when modreq.limits_open(me) then null else modreq.daily_limit() end, ''max_chars'', case when modreq.limits_open(me) then 100000 else 2000 end'),
    ('public.modification_request_mine()', '''daily_limit'', modreq.daily_limit()', '''daily_limit'', case when modreq.limits_open(me) then null else modreq.daily_limit() end, ''max_chars'', case when modreq.limits_open(me) then 100000 else 2000 end')) v(f, a, b) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.a, ''))) / length(x.a) <> 1 then raise exception 'الدالة % مش زي المتوقع', x.f; end if;
    execute replace(d, x.a, x.b);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
