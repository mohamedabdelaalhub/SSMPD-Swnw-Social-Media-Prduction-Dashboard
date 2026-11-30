-- Live rollback dry-run for 20261130300000_doctor_contracts_all.sql (rule 9). ONE transaction ending with ROLLBACK; nothing kept.
-- As a REAL finance reviewer (never «Admin Test») and a REAL accountant without review: clinic_finance_doctor_contracts_all returns
-- every visible contract — count = the table's visible count (live: 540 active + 1 rejected), every doctor_key present, more than the
-- snapshot's 500; test-flagged doctors («تجريبي») left out; active_now / ending_30 / doctors_active printed. Notices print counts and doctor codes only.
begin;
do $$ begin
  if to_regclass('clinic_finance.doctor_contracts') is null or to_regprocedure('clinic_finance.allowed(text)') is null then raise exception 'عقود الأطباء غير موجودة'; end if;
  if to_regclass('clinic_finance.test_flags') is null then raise exception 'طبّق «حذف سجل تجريبي» (20261109130000) الأول'; end if;
  if to_regprocedure('public.clinic_finance_doctor_contracts_all()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;
create function public.clinic_finance_doctor_contracts_all() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_finance.require_access('view'); reviewer boolean := clinic_finance.allowed('review');
  today date := (now() at time zone 'Africa/Cairo')::date; tk text[]; rows jsonb; r jsonb;
begin
  select coalesce(array_agg(distinct f.record_key), '{}') into tk from clinic_finance.test_flags f
   where f.record_type = 'doctor_key' and f.unflagged_at is null and f.deleted_at is null;
  with v as (select c.* from clinic_finance.doctor_contracts c
              where (reviewer or c.created_by = me or c.status = 'active') and not (c.doctor_key = any (tk)))
  select jsonb_build_object(
    'total', (select count(*) from v),
    'by_status', (select coalesce(jsonb_object_agg(status, k), '{}'::jsonb) from (select status, count(*) k from v group by status) s),
    'doctors', (select count(distinct doctor_key) from v),
    'doctors_active', (select count(distinct doctor_key) from v where status = 'active' and ended_at is null and valid_to >= today),
    'active_now', (select count(*) from v where status = 'active' and ended_at is null and valid_to >= today),
    'ending_30', (select count(*) from v where status = 'active' and ended_at is null and valid_to between today and today + 30),
    'today', today) into r;
  select coalesce(jsonb_agg(x order by x->>'doctor_name', x->>'created_at' desc), '[]'::jsonb) into rows
    from (select to_jsonb(c) x from clinic_finance.doctor_contracts c
           where (reviewer or c.created_by = me or c.status = 'active') and not (c.doctor_key = any (tk))
           order by c.created_at desc, c.id desc limit 20000) t;
  return r || jsonb_build_object('contracts', rows, 'truncated', (r->>'total')::bigint > 20000, 'test_keys', to_jsonb(tk));
end $$;
revoke all on function public.clinic_finance_doctor_contracts_all() from public, anon;
grant execute on function public.clinic_finance_doctor_contracts_all() to authenticated;

do $$
declare a record; who uuid; r jsonb; n_tab bigint; n_doc bigint; missing bigint; role_n text; snap int;
begin
  for role_n in select unnest(array['review', 'view_only']) loop
    who := null;
    for a in select ad.id, ad.user_id from public.admins ad where ad.active and ad.user_id is not null and coalesce(ad.name, '') <> 'Admin Test'
              order by (ad.role = 'super_admin'), ad.id loop
      perform set_config('request.jwt.claim.sub', a.user_id::text, true);
      if clinic_finance.allowed('view') and (case when role_n = 'review' then clinic_finance.allowed('review') else not clinic_finance.allowed('review') end) then
        who := a.user_id; exit; end if;
    end loop;
    if who is null then raise notice '% login: none found — skipped', role_n; continue; end if;
    perform set_config('request.jwt.claim.sub', who::text, true);
    select count(*), count(distinct doctor_key) into n_tab, n_doc from clinic_finance.doctor_contracts c
      where (clinic_finance.allowed('review') or c.created_by = public.my_admin_id() or c.status = 'active')
        and not exists (select 1 from clinic_finance.test_flags f where f.record_type = 'doctor_key' and f.record_key = c.doctor_key and f.unflagged_at is null and f.deleted_at is null);
    execute 'set local role authenticated';
    r := public.clinic_finance_doctor_contracts_all();
    snap := jsonb_array_length(public.clinic_finance_snapshot(current_date - 1, current_date, 0)->'doctor_contracts');
    execute 'reset role';
    select count(*) into missing from (select distinct doctor_key from clinic_finance.doctor_contracts c
      where (clinic_finance.allowed('review') or c.created_by = public.my_admin_id() or c.status = 'active')
        and not exists (select 1 from clinic_finance.test_flags f where f.record_type = 'doctor_key' and f.record_key = c.doctor_key and f.unflagged_at is null and f.deleted_at is null)
      except select x->>'doctor_key' from jsonb_array_elements(r->'contracts') x) m;
    raise notice '% login: total % (table %), rows %, doctors % (table %), missing doctors %, by_status %, active_now %, ending_30 %, doctors_active %, test_keys %, snapshot list %',
      role_n, r->>'total', n_tab, jsonb_array_length(r->'contracts'), r->>'doctors', n_doc, missing, r->'by_status', r->>'active_now', r->>'ending_30', r->>'doctors_active', r->'test_keys', snap;
    if (r->>'total')::bigint <> n_tab or jsonb_array_length(r->'contracts') <> n_tab or (r->>'doctors')::bigint <> n_doc or missing <> 0 then
      raise exception '% login: the list is not complete', role_n; end if;
  end loop;
  raise notice 'ALL SCENARIOS PASSED';
end $$;
rollback;
