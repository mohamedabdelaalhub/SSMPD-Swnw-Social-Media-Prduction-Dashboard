-- READ-ONLY: coming bookings on a switched-off version of their service (Main 10, 2026-12-23: 58, only 1 with another price).
-- File numbers and codes only; no names, no phones.
begin transaction read only;
set local statement_timeout = '15s';
with b as (
  select a.id, p.file_no, o.code, o.name service, (a.starts_at at time zone 'Africa/Cairo')::date as day, o.price booked_price, v.price price_now, o.version booked_version, v.version version_now,
         to_jsonb(a)->>'package_id' is not null from_package, coalesce(to_jsonb(a)->>'payer_kind', 'cash') payer, to_jsonb(a)->>'discount_kind' discount
    from clinic_reception.appointments a join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
    join clinic_reception.services o on o.id = a.service_id and not o.active and not coalesce(o.placeholder, false)
    join clinic_reception.patients p on p.id = a.patient_id
    left join clinic_reception.services v on v.workspace_id = a.workspace_id and v.code = o.code and v.active
   where a.status = 'booked' and a.starts_at >= clinic_reception.today()::timestamp at time zone 'Africa/Cairo')
select 0 n, 'all' what, null file_no, null code, null service, null::date as day, count(*)::numeric booked_price, null::numeric price_now, null::text note from b
union all select 1, 'follows (same price)', null, null, null, null, count(*), null, null from b where price_now = booked_price and not from_package
union all select 2, 'from a package: keeps its version', null, null, null, null, count(*), null, null from b where from_package
union all select 3, 'service stopped (no active version)', file_no, code, service, day, booked_price, null, null from b where price_now is null
union all select 4, 'another price now: keeps the booked price', file_no, code, service, day, booked_price, price_now, concat_ws(' · ', case when from_package then 'package' end, 'payer ' || payer, 'discount ' || discount) from b where price_now <> booked_price
order by 1, 3;
rollback;
