-- Rollback of 20261130310000_doctor_contracts_all_v2.sql: public.clinic_finance_doctor_contracts_all() back to its 20261130300000 body
-- (no extra counts, test-flagged doctors shown again). The «تجريبي» flags themselves are untouched.
begin;
create or replace function public.clinic_finance_doctor_contracts_all() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_finance.require_access('view'); reviewer boolean := clinic_finance.allowed('review'); n bigint; rows jsonb;
begin
  select count(*) into n from clinic_finance.doctor_contracts c where reviewer or c.created_by = me or c.status = 'active';
  select coalesce(jsonb_agg(x order by x->>'doctor_name', x->>'created_at' desc), '[]'::jsonb) into rows
    from (select to_jsonb(c) x from clinic_finance.doctor_contracts c where reviewer or c.created_by = me or c.status = 'active'
          order by c.created_at desc, c.id desc limit 20000) t;
  return jsonb_build_object('contracts', rows, 'total', n, 'truncated', n > 20000,
    'by_status', (select coalesce(jsonb_object_agg(status, k), '{}'::jsonb) from (select c.status, count(*) k from clinic_finance.doctor_contracts c
                   where reviewer or c.created_by = me or c.status = 'active' group by c.status) s),
    'doctors', (select count(distinct c.doctor_key) from clinic_finance.doctor_contracts c where reviewer or c.created_by = me or c.status = 'active'));
end $$;
revoke all on function public.clinic_finance_doctor_contracts_all() from public, anon;
grant execute on function public.clinic_finance_doctor_contracts_all() to authenticated;
commit;
