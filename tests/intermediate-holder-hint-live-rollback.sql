-- Live dry-run of 20261218110000_intermediate_holder_hint — ONE transaction ending in ROLLBACK (nothing kept).
-- As a plain RECEPTION account (docs/LIVE-TESTS.md snippet): the function returns exactly {register, holder, open} for the active
-- intermediate treasury, «open» matches its open non-main shift; anon has no execute. Output: one table + «999 all checks».
begin;
set local statement_timeout = '60s';
create temp table ih_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table ih_ctx(k text primary key, v text) on commit drop;
do $pre$
declare cu uuid;
begin
  select xr_a.user_id into cu from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at limit 1;
  insert into ih_ctx values ('cu', cu);
  insert into ih_res(chk, ok, detail) values ('00 fixture (plain reception account)', cu is not null, left(coalesce(cu::text, 'none'), 8));
end $pre$;

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.clinic_finance_intermediate_holder()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.intermediate_registers') is null then raise exception 'طبّق الخزينة الوسيطة أولًا'; end if;
end $$;

create function public.clinic_finance_intermediate_holder() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  return (select jsonb_build_object('register', r.name, 'holder', a.name,
                   'open', exists (select 1 from clinic_finance.shifts s where s.register_id = r.id and s.status = 'open' and s.ended_at is null and not s.is_main))
            from clinic_finance.intermediate_registers i join clinic_finance.registers r on r.id = i.register_id
            left join public.admins a on a.id = r.assigned_to
           where i.active order by i.created_at limit 1);
end $$;
revoke all on function public.clinic_finance_intermediate_holder() from public, anon;
grant execute on function public.clinic_finance_intermediate_holder() to authenticated;

-- <<< body <<<

do $chk$
declare cu uuid := (select v from ih_ctx where k = 'cu'); r jsonb; e text; exp_open boolean; exp_reg text;
begin
  select r2.name, exists (select 1 from clinic_finance.shifts s where s.register_id = r2.id and s.status = 'open' and s.ended_at is null and not s.is_main)
    into exp_reg, exp_open
    from clinic_finance.intermediate_registers i join clinic_finance.registers r2 on r2.id = i.register_id where i.active order by i.created_at limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', cu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cu::text, true);
  perform set_config('role', 'authenticated', true);
  begin r := public.clinic_finance_intermediate_holder(); exception when others then e := left(sqlerrm, 140); end;
  perform set_config('role', 'postgres', true);
  insert into ih_res(chk, ok, detail) values ('01 plain reception gets {register, holder, open} only',
    e is null and r is not null and (select array_agg(k order by k) from jsonb_object_keys(r) k) = array['holder','open','register'], coalesce(e, r::text));
  insert into ih_res(chk, ok, detail) values ('02 it is the intermediate treasury and «open» matches its shift',
    r->>'register' = exp_reg and (r->>'open')::boolean = exp_open, coalesce(r->>'register', '-') || ' open=' || coalesce(r->>'open', '-'));
  insert into ih_res(chk, ok, detail) values ('03 anon has no execute',
    not has_function_privilege('anon', 'public.clinic_finance_intermediate_holder()', 'execute'), '');
end $chk$;

insert into ih_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where ok) || '/' || count(*) from ih_res;
select n, ok, chk, detail from ih_res order by n;
rollback;
