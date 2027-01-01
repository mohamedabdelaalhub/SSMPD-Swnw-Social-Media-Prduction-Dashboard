-- «استهلاكي اليوم وأمس» (staff request 86): what the signed-in nurse recorded today and yesterday, and her finished services that still have no supplies on them.
-- One read-only function, public.nursing_my_use(): it writes nothing, returns no price or cost, and only the caller's own rows (a nurse does not see another's work;
-- the head nurse sees everybody in «حركة المخازن»). It takes no argument, so nobody can ask for another person or another day.
-- The counting is that of 20261227190000_head_nurse_stores (stores_ops, stores_services): Cairo days, transfers out, a return is taken off, consultations out.
-- Branches as everywhere: public.branch_read_ids(). Rollback: supabase/rollbacks/20261229840000_nursing_my_use.rollback.sql. Live dry-run: tests/nursing-my-use-live-rollback.sql
begin;
set local lock_timeout = '5s';

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.nursing_my_use()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.stores_ops(timestamptz, timestamptz, uuid[])') is null or to_regprocedure('clinic_reception.stores_services(timestamptz, timestamptz, uuid[])') is null
    then raise exception 'محتاج 20261227190000_head_nurse_stores الأول'; end if;
end $$;

create function public.nursing_my_use() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare
  me uuid := public.my_admin_id(); today date := (now() at time zone 'Africa/Cairo')::date; br uuid[]; t1 timestamptz; t2 timestamptz;
begin
  if me is null or not (public.has_role('nursing') or public.has_role('head_nursing') or public.has_role('doctor_assistant') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'الشاشة دي للتمريض' using errcode = '42501'; end if;
  br := public.branch_read_ids();
  t1 := (today - 1)::timestamp at time zone 'Africa/Cairo'; t2 := (today + 1)::timestamp at time zone 'Africa/Cairo';
  return (
    with ops as materialized (select o.*, (o.at at time zone 'Africa/Cairo')::date d from clinic_reception.stores_ops(t1, t2, br) o where o.actor = me and o.kind <> 'transfer'),
    sv as materialized (select s.*, (s.at at time zone 'Africa/Cairo')::date d from clinic_reception.stores_services(t1, t2, br) s where s.nurse = me)
    select jsonb_build_object('today', today, 'days', jsonb_agg(jsonb_build_object('day', x.d,
        'items', coalesce((select jsonb_agg(jsonb_build_object('item', z.item, 'unit', z.unit, 'used', z.used, 'wasted', z.wasted) order by z.item, z.unit)
          from (select o.item, o.unit, coalesce(sum(o.quantity) filter (where o.kind = 'issue'), 0) - coalesce(sum(o.quantity) filter (where o.kind = 'back'), 0) used,
                       coalesce(sum(o.quantity) filter (where o.kind in ('waste', 'expired')), 0) wasted from ops o where o.d = x.d group by o.item, o.unit) z), '[]'),
        'moves', coalesce((select jsonb_agg(jsonb_build_object('at', o.at, 'kind', o.kind, 'item', o.item, 'unit', o.unit, 'quantity', o.quantity, 'store', o.store) order by o.at desc, o.item) from ops o where o.d = x.d), '[]'),
        'services', (select count(*) from sv s where s.d = x.d),
        'missing', coalesce((select jsonb_agg(jsonb_build_object('service', s.name, 'file_no', s.file_no, 'at', s.at) order by s.at) from sv s where s.d = x.d and not s.recorded), '[]')) order by x.d desc))
      from (values (today), (today - 1)) x(d));
end $$;
revoke all on function public.nursing_my_use() from public, anon;
grant execute on function public.nursing_my_use() to authenticated;
-- <<< body <<<

notify pgrst, 'reload schema';
commit;
