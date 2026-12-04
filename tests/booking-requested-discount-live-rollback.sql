-- Live dry-run of 20261204200000_booking_requested_discount.sql in ONE transaction that ends in ROLLBACK (nothing persists).
-- The migration body is copied here verbatim (without its own begin/commit; tests/booking-requested-discount-sql.cjs checks it is
-- the whole body). Run: psql -v ON_ERROR_STOP=1 -f tests/booking-requested-discount-live-rollback.sql
-- No booking is created: fallback_api 'book' is only called with an invalid requested_discount (refused before anything is parked).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('public.customer_bookings') is null or to_regclass('clinic_reception.fallback_bookings') is null then
    raise exception 'جداول الحجز غير موجودة'; end if;
  if to_regprocedure('clinic_reception.fallback_api_before_payer(text,jsonb)') is null then raise exception 'طبّق 20261127260000 الأول'; end if;
  if to_regprocedure('clinic_reception.set_booking_discount_before_vezeeta_sms_only(uuid,uuid,jsonb,uuid)') is null then
    raise exception 'طبّق 20261203100000 (رسالة فيزيتا بس) الأول'; end if;
  if to_regprocedure('clinic_reception.fallback_api_before_vezeeta_request(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table public.customer_bookings
  add column requested_discount text check (requested_discount is null or requested_discount = 'vezeeta');
alter table clinic_reception.fallback_bookings
  add column requested_discount text check (requested_discount is null or requested_discount = 'vezeeta');

alter function clinic_reception.fallback_row(clinic_reception.fallback_bookings) rename to fallback_row_before_vezeeta_request;
revoke all on function clinic_reception.fallback_row_before_vezeeta_request(clinic_reception.fallback_bookings) from public, anon, authenticated;
create function clinic_reception.fallback_row(f clinic_reception.fallback_bookings) returns jsonb language sql stable
security definer set search_path = pg_catalog, public as $$
  select clinic_reception.fallback_row_before_vezeeta_request(f) || jsonb_build_object('requested_discount', f.requested_discount)
$$;
revoke all on function clinic_reception.fallback_row(clinic_reception.fallback_bookings) from public, anon, authenticated;

alter function clinic_reception.fallback_api(text, jsonb) rename to fallback_api_before_vezeeta_request;
revoke all on function clinic_reception.fallback_api_before_vezeeta_request(text, jsonb) from public, anon, authenticated;
create function clinic_reception.fallback_api(p_op text, p jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; rd text; rid text;
begin
  p := coalesce(p, '{}');
  rd := nullif(btrim(coalesce(p->>'requested_discount', '')), '');
  if p_op <> 'book' or rd is null then return clinic_reception.fallback_api_before_vezeeta_request(p_op, p); end if;
  if rd <> 'vezeeta' then return jsonb_build_object('ok', false, 'error', 'invalid_requested_discount'); end if;
  rid := nullif(trim(p->>'booking_request_id'), '');
  r := clinic_reception.fallback_api_before_vezeeta_request(p_op, p);
  if coalesce((r->>'ok')::boolean, false) and rid is not null then
    update clinic_reception.fallback_bookings set requested_discount = 'vezeeta' where booking_request_id = rid;
  end if;
  return r;
end $$;
revoke all on function clinic_reception.fallback_api(text, jsonb) from public, anon, authenticated;

notify pgrst, 'reload schema';

-- checks (inside the transaction)
select table_schema, table_name, column_name, data_type from information_schema.columns where column_name = 'requested_discount' order by 1, 2;
select conrelid::regclass as tbl, pg_get_constraintdef(oid) as def from pg_constraint
 where contype = 'c' and pg_get_constraintdef(oid) like '%requested_discount%' order by 1;
select to_regprocedure('clinic_reception.fallback_api_before_vezeeta_request(text,jsonb)') is not null as fallback_api_wrapped,
       to_regprocedure('clinic_reception.fallback_row_before_vezeeta_request(clinic_reception.fallback_bookings)') is not null as fallback_row_wrapped;
select clinic_reception.fallback_api('book', '{"booking_request_id":"dry-run-vz","requested_discount":"staff"}'::jsonb) as must_be_invalid_requested_discount;
select count(*) as parked_dry_run_must_be_0 from clinic_reception.fallback_bookings where booking_request_id = 'dry-run-vz';
select (select count(*) from clinic_reception.fallback_bookings f where clinic_reception.fallback_row(f) ? 'requested_discount')
     = (select count(*) from clinic_reception.fallback_bookings) as every_row_has_requested_discount;
select has_function_privilege('authenticated', 'clinic_reception.fallback_api(text,jsonb)', 'execute') as auth_exec_must_be_false;
rollback;

-- after the rollback: nothing left
select count(*) as cols_after_rollback_must_be_0 from information_schema.columns where column_name = 'requested_discount';
select to_regprocedure('clinic_reception.fallback_api_before_vezeeta_request(text,jsonb)') as wrapper_after_rollback_must_be_null;
