-- Live dry-run of 20261206213100_masa_archive_money_scope.sql in ONE transaction that ends in ROLLBACK (nothing persists,
-- the lookup-log rows written by the calls are rolled back too). The migration body is copied here verbatim
-- (tests/masa-archive-money-scope-sql.cjs checks it). Then on the live server, for a Masa patient that has invoices with amounts:
--   1) customer service (money_scope 'none'; a real primary-role customer_service user, else a temporary
--      customer_service admin + auth user inserted inside this rolled-back transaction — no real row changed, no guard bypassed) opens the file: money_hidden = true, no net/discount/paid/remaining on any invoice,
--      no amount on any receipt, bookings/invoices/receipts counts unchanged;
--   2) an active reception user opens the same file: amounts present, no money_hidden;
--   3) the kept old body is not executable by clients.
-- Prints step | PASS/FAIL | detail. Run: psql -v ON_ERROR_STOP=1 -f tests/masa-archive-money-scope-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.masa_archive_lookup(jsonb)') is null then raise exception 'طبّق أرشيف ماسا (20261120350000) الأول'; end if;
  if to_regprocedure('public.masa_archive_lookup_before_money_scope(jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق فصل الأرقام المالية (money_scope) الأول'; end if;
end $$;

alter function public.masa_archive_lookup(jsonb) rename to masa_archive_lookup_before_money_scope;
revoke all on function public.masa_archive_lookup_before_money_scope(jsonb) from public, anon, authenticated;

create function public.masa_archive_lookup(p jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare res jsonb;
begin
  res := public.masa_archive_lookup_before_money_scope(p);
  if coalesce(p->>'action', '') <> 'open' or coalesce((res->>'ok')::boolean, false) is not true or public.money_scope() <> 'none' then
    return res;
  end if;
  return res
    || jsonb_build_object('money_hidden', true)
    || jsonb_build_object('invoices', coalesce((select jsonb_agg((i - 'net' - 'discount' - 'paid' - 'remaining')
                                                  || jsonb_build_object('has_remaining', coalesce((i->>'remaining')::numeric, 0) > 0) order by o)
                                                from jsonb_array_elements(coalesce(res->'invoices', '[]'::jsonb)) with ordinality t(i, o)), '[]'::jsonb))
    || jsonb_build_object('receipts', coalesce((select jsonb_agg((r - 'amount') order by o)
                                                from jsonb_array_elements(coalesce(res->'receipts', '[]'::jsonb)) with ordinality t(r, o)), '[]'::jsonb));
end $$;
revoke all on function public.masa_archive_lookup(jsonb) from public, anon;
grant execute on function public.masa_archive_lookup(jsonb) to authenticated;


notify pgrst, 'reload schema';

create temp table mm_result(step text, ok boolean, detail text) on commit drop;
do $$ declare cs uuid; rc uuid; src text; pid text; arg jsonb; a jsonb; b jsonb; csid uuid; how text := 'real customer_service user';
begin
  -- customer service whose money_scope() is 'none': primary role customer_service (the lookup gate reads the primary role) and no
  -- reception / money role as an extra role.
  -- plain-admin pick (docs/LIVE-TESTS.md) + no reception extra role either (reception sees money): active, role = 'customer_service'
  select xr_a.id into csid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'customer_service' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if csid is null then
    -- none on live: a throw-away auth user + a NEW admin row with role customer_service, inserted inside this rolled-back
    -- transaction (no real admin row is changed, no trigger is bypassed; same pattern as tests/instinct-assistant-live-rollback.sql)
    cs := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (cs, 'authenticated', 'authenticated', 'masa-cs-dryrun-' || left(cs::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (cs, 'masa-cs-dryrun-' || left(cs::text, 8) || '@invalid.test', 'تجربة خدمة عملاء (rollback)', 'customer_service', true)
      returning id into csid;
    how := 'temporary customer_service admin inserted inside this transaction (rolled back)';
  end if;
  select user_id into cs from public.admins where id = csid;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.user_id into rc
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rc is null then raise exception 'no plain reception account to test with'; end if;
  select m.source, m.masa_patient_id into src, pid
    from clinic_finance.masa_invoices i
    join clinic_reception.masa_patients m on m.masa_patient_id = i.masa_patient_id and (m.source = 'old') = (i.masa_invoice_id like 'old:%')
   where not coalesce(i.is_deleted, false) and coalesce(i.net_amount, 0) > 0
   order by i.day desc limit 1;
  if pid is null then raise exception 'no Masa patient with invoice amounts found'; end if;
  arg := jsonb_build_object('action', 'open', 'source', src, 'masa_patient_id', pid);

  perform set_config('request.jwt.claims', jsonb_build_object('sub', cs, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cs::text, true);
  execute 'set local role authenticated';
  a := public.masa_archive_lookup(arg);
  execute 'reset role';
  insert into mm_result values ('1 customer_service: amounts hidden',
    coalesce((a->>'money_hidden')::boolean, false) and jsonb_array_length(a->'invoices') > 0
      and not exists (select 1 from jsonb_array_elements(a->'invoices') e where e ?| array['net','discount','paid','remaining'])
      and not exists (select 1 from jsonb_array_elements(a->'receipts') e where e ? 'amount'),
    how || '; money_scope=none; invoices ' || jsonb_array_length(a->'invoices') || ', receipts ' || jsonb_array_length(a->'receipts') || ', bookings ' || jsonb_array_length(a->'bookings')
      || ' | first invoice: ' || coalesce((a->'invoices'->0)::text, '-'));

  perform set_config('request.jwt.claims', jsonb_build_object('sub', rc, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rc::text, true);
  execute 'set local role authenticated';
  b := public.masa_archive_lookup(arg);
  execute 'reset role';
  insert into mm_result values ('2 reception: amounts shown, same counts',
    not (b ? 'money_hidden') and (b->'invoices'->0) ? 'net'
      and jsonb_array_length(b->'invoices') = jsonb_array_length(a->'invoices') and jsonb_array_length(b->'receipts') = jsonb_array_length(a->'receipts')
      and jsonb_array_length(b->'bookings') = jsonb_array_length(a->'bookings'),
    'first invoice: ' || coalesce((b->'invoices'->0)::text, '-'));

  perform set_config('request.jwt.claims', jsonb_build_object('sub', cs, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cs::text, true);
  begin
    execute 'set local role authenticated';
    a := public.masa_archive_lookup_before_money_scope(arg);
    execute 'reset role';
    insert into mm_result values ('3 old body not executable by clients', false, 'NOT refused');
  exception when insufficient_privilege then execute 'reset role'; insert into mm_result values ('3 old body not executable by clients', true, sqlerrm);
  end;
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from mm_result order by step;
do $$ begin if exists (select 1 from mm_result where not ok) then raise exception 'masa_archive_lookup money scope live check failed'; end if; end $$;
rollback;
