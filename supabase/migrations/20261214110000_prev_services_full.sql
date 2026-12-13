-- «خدمات سابقة — التفاصيل الكاملة» (owner 2026-12-13 via main chat 9: «FULL details for super admin and FM only»; fields 1–6 confirmed).
-- New public.clinic_reception_previous_services_full(workspace, patient): the same last executed services as
-- public.clinic_reception_previous_services (20261213970000, unchanged) PLUS, per service:
--   1 list price (price × quantity), 2 discount (% + amount + the booking's discount type), 3 what the patient paid and the methods,
--   4 the payer (cash / entity amount / package visit no.), 5 the doctor fee recorded, 6 collected or the amount still due.
-- Only the super admin or whoever passes clinic_finance.allowed('review') (financial manager / management) — refused for everyone else on
-- the server. No patient identifiers beyond what the strip already shows (nothing about the patient is returned at all). Reception and
-- everyone else keep service · date · doctor. Read-only (stable). Nothing removed.
-- Rollback: supabase/rollbacks/20261214110000_prev_services_full.rollback.sql — Live dry-run: tests/prev-services-full-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_previous_services(uuid,uuid)') is null then raise exception 'طبّق 20261213970000 الأول'; end if;
  if to_regprocedure('public.clinic_reception_previous_services_full(uuid,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.allowed(text)') is null or to_regprocedure('public.is_super()') is null or to_regprocedure('clinic_reception.due(uuid)') is null then
    raise exception 'clinic_finance.allowed / is_super / due غير موجودين'; end if;
end $$;

create function public.clinic_reception_previous_services_full(p_workspace uuid, p_patient uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform clinic_reception.access(p_workspace, 'view');
  if not (public.is_super() or clinic_finance.allowed('review')) then
    raise exception 'التفاصيل الكاملة للسوبر أدمن والمدير المالي بس' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'service', x.service, 'date', x.d, 'doctor', x.doctor,
      'list_price', x.list_price, 'discount_percent', x.discount, 'discount_amount', greatest(0, x.list_price - coalesce(x.amount, x.list_price)),
      'discount_kind', x.discount_kind, 'paid', x.paid, 'methods', x.methods, 'credit_used', x.credit_used,
      'payer', case when x.package_visit is not null or x.package_id is not null then 'package' when coalesce(x.payer_amount, 0) > 0 then 'entity' else 'cash' end,
      'payer_amount', coalesce(x.payer_amount, 0), 'package_visit_no', x.package_visit,
      'doctor_fee', x.doctor_fee, 'due', x.due, 'collected', coalesce(x.due, 0) <= 0) order by x.d desc, x.at desc)
    from (select s.name service, (v.opened_at at time zone 'Africa/Cairo')::date d, pr.name doctor, o.created_at at,
                 round(o.price * o.quantity, 2) list_price, o.discount, i.amount, i.payer_amount, i.package_id, o.doctor_fee,
                 to_jsonb(ap)->>'discount_kind' discount_kind,
                 (select e.visit_no from clinic_reception.entitlements e where e.id = o.entitlement_id) package_visit,
                 coalesce((select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = i.id and al.source = 'payment'), 0) paid,
                 coalesce((select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = i.id and al.source = 'credit'), 0) credit_used,
                 (select string_agg(distinct p.method, '، ') from clinic_reception.allocations al join clinic_reception.payments p on p.id = al.payment_id
                   where al.invoice_id = i.id and al.source = 'payment') methods,
                 case when i.id is null then null else clinic_reception.due(i.id) end due
            from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
            join clinic_reception.services s on s.id = o.service_id join clinic_reception.providers pr on pr.id = o.provider_id
            left join clinic_reception.appointments ap on ap.id = v.appointment_id
            left join clinic_reception.invoices i on i.order_id = o.id
           where o.workspace_id = p_workspace and v.patient_id = p_patient and o.status = 'completed' and not coalesce((to_jsonb(s)->>'placeholder')::boolean, false)
           order by v.opened_at desc, o.created_at desc limit 12) x), '[]'::jsonb);
end $$;
revoke all on function public.clinic_reception_previous_services_full(uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_previous_services_full(uuid, uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
