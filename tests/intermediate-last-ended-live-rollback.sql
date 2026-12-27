-- Live dry-run of 20261219240000_intermediate_last_ended — ONE transaction ending in ROLLBACK (nothing kept).
-- As a plain RECEPTION account: the function returns exactly {register, holder, open, last_ended_at}; last_ended_at = the last ended
-- non-main shift of the active intermediate register; register/holder/open unchanged from before; anon has no execute; then the verbatim
-- rollback restores the exact old body (md5) and ACL. Output: one table + «999 all checks». No names printed.
begin;
set local statement_timeout = '60s';
create temp table le_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table le_ctx(k text primary key, v text) on commit drop;
do $pre$
declare cu uuid; r jsonb;
begin
  select xr_a.user_id into cu from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at limit 1;
  insert into le_ctx values ('cu', cu),
    ('md5', md5(pg_get_functiondef('public.clinic_finance_intermediate_holder()'::regprocedure))),
    ('acl', (select coalesce(proacl::text, '') from pg_proc where oid = 'public.clinic_finance_intermediate_holder()'::regprocedure));
  perform set_config('request.jwt.claims', jsonb_build_object('sub', cu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cu::text, true);
  perform set_config('role', 'authenticated', true);
  begin r := public.clinic_finance_intermediate_holder(); exception when others then r := null; end;
  perform set_config('role', 'postgres', true);
  insert into le_ctx values ('before', coalesce(r::text, ''));
  insert into le_res(chk, ok, detail) values ('00 fixture (plain reception account; old answer read)', cu is not null and r is not null,
    left(coalesce(cu::text, 'none'), 8) || ' keys=' || coalesce((select string_agg(k, ',' order by k) from jsonb_object_keys(r) k), '-'));
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.inter_last_ended_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_intermediate_holder()') is null then raise exception 'طبّق اسم صاحبة الخزينة الوسيطة (20261218110000) الأول'; end if;
end $$;

create table clinic_finance.inter_last_ended_saved(name text primary key, def text not null);
alter table clinic_finance.inter_last_ended_saved enable row level security;
revoke all on clinic_finance.inter_last_ended_saved from public, anon, authenticated;
insert into clinic_finance.inter_last_ended_saved values
  ('intermediate_holder', pg_get_functiondef('public.clinic_finance_intermediate_holder()'::regprocedure));

do $$
declare d text; n int;
  a constant text := $a$'open', exists (select 1 from clinic_finance.shifts s where s.register_id = r.id and s.status = 'open' and s.ended_at is null and not s.is_main))$a$;
  b constant text := $b$'open', exists (select 1 from clinic_finance.shifts s where s.register_id = r.id and s.status = 'open' and s.ended_at is null and not s.is_main),
                   'last_ended_at', (select max(s.ended_at) from clinic_finance.shifts s where s.register_id = r.id and not s.is_main))$b$;
begin
  d := pg_get_functiondef('public.clinic_finance_intermediate_holder()'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في clinic_finance_intermediate_holder اتغيّرت (% مرة، md5 %)', n, md5(d); end if;
  execute replace(d, a, b);
end $$;
revoke all on function public.clinic_finance_intermediate_holder() from public, anon;
grant execute on function public.clinic_finance_intermediate_holder() to authenticated;

-- system-supervisor write wall (#1605): the new table gets the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<

do $chk$
declare cu uuid := (select v from le_ctx where k = 'cu'); r jsonb; old jsonb := nullif((select v from le_ctx where k = 'before'), '')::jsonb;
  e text; exp_last timestamptz;
begin
  select (select max(s.ended_at) from clinic_finance.shifts s where s.register_id = i.register_id and not s.is_main) into exp_last
    from clinic_finance.intermediate_registers i where i.active order by i.created_at limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', cu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cu::text, true);
  perform set_config('role', 'authenticated', true);
  begin r := public.clinic_finance_intermediate_holder(); exception when others then e := left(sqlerrm, 140); end;
  perform set_config('role', 'postgres', true);
  insert into le_res(chk, ok, detail) values ('01 plain reception gets {register, holder, open, last_ended_at} only',
    e is null and r is not null and (select array_agg(k order by k) from jsonb_object_keys(r) k) = array['holder','last_ended_at','open','register'],
    coalesce(e, (select string_agg(k, ',' order by k) from jsonb_object_keys(r) k)));
  insert into le_res(chk, ok, detail) values ('02 last_ended_at = last ended non-main shift of the intermediate register',
    e is null and (r->>'last_ended_at')::timestamptz is not distinct from exp_last,
    coalesce(to_char((r->>'last_ended_at')::timestamptz at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), 'null') || ' (Cairo)');
  insert into le_res(chk, ok, detail) values ('03 register / holder / open unchanged',
    e is null and (r - 'last_ended_at') = old, 'open=' || coalesce(r->>'open', '-'));
  insert into le_res(chk, ok, detail) values ('04 anon has no execute',
    not has_function_privilege('anon', 'public.clinic_finance_intermediate_holder()', 'execute'), '');
end $chk$;

-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
declare d text;
begin
  if to_regclass('clinic_finance.inter_last_ended_saved') is null then raise exception 'الملف 20261219240000 مش متطبّق'; end if;
  select def into d from clinic_finance.inter_last_ended_saved where name = 'intermediate_holder'; execute d;
end $$;
revoke all on function public.clinic_finance_intermediate_holder() from public, anon;
grant execute on function public.clinic_finance_intermediate_holder() to authenticated;
drop table clinic_finance.inter_last_ended_saved;
notify pgrst, 'reload schema';
-- <<< rollback <<<

insert into le_res(chk, ok, detail) select '05 rollback restores exact body + ACL',
  md5(pg_get_functiondef('public.clinic_finance_intermediate_holder()'::regprocedure)) = (select v from le_ctx where k = 'md5')
  and (select coalesce(proacl::text, '') from pg_proc where oid = 'public.clinic_finance_intermediate_holder()'::regprocedure) = (select v from le_ctx where k = 'acl')
  and to_regclass('clinic_finance.inter_last_ended_saved') is null, '';
insert into le_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where ok) || '/' || count(*) from le_res;
select n, ok, chk, detail from le_res order by n;
rollback;
