-- «مراجعة إيصال الفيزا من الصورة» (owner 2026-12-21 «موافق على تصور الإيصال والصورة تفضل محفوظة»).
-- The machine's receipt has two numbers: «الرقم المرجعي» stays in payments.reference; the long «رقم العملية», the device, the time, the amount
-- and the service cost are kept as details of the photo and of the payment. A receipt recorded before (by either number) is refused on the save,
-- and so is an amount that differs from the one read on the photo. Photos without details save exactly as before.
-- Nothing existing is redefined; no old row changes. Rollback: supabase/rollbacks/20261222150000_receipt_photo_check.rollback.sql
begin;
set local lock_timeout = '3s';
-- >>> body (copied verbatim into tests/receipt-photo-check-live-rollback.sql) >>>
do $$ begin
  if to_regprocedure('clinic_reception.payment_numbering()') is null or to_regclass('clinic_reception.payment_proofs') is null then raise exception 'المتطلبات ناقصة: 20261119030000'; end if;
  if to_regprocedure('public.clinic_reception_receipt_used(uuid,text,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table clinic_reception.payment_proofs add column details jsonb;
alter table clinic_reception.payments add column receipt_details jsonb;
-- one machine operation = one payment, even when two cashiers save at the same second
create unique index reception_payment_receipt_long on clinic_reception.payments(workspace_id, (receipt_details->>'long')) where method = 'pos' and receipt_details->>'long' is not null;

-- who recorded this receipt before (either of its two numbers), or null
create function clinic_reception.receipt_used(p_workspace uuid, p_reference text, p_long text) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('at', to_char(p.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD'), 'by', a.name, 'receipt_no', p.receipt_no)
    from clinic_reception.payments p left join public.admins a on a.id = p.created_by
   where p.workspace_id = p_workspace and p.method = 'pos'
     and (trim(p.reference) in (nullif(trim(coalesce(p_reference, '')), ''), nullif(p_long, ''))
       or p.receipt_details->>'long' in (nullif(trim(coalesce(p_reference, '')), ''), nullif(p_long, '')))
   order by p.created_at limit 1 $$;
revoke all on function clinic_reception.receipt_used(uuid, text, text) from public, anon, authenticated;

create function public.clinic_reception_receipt_used(p_workspace uuid, p_reference text, p_long text default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform clinic_reception.access(p_workspace, 'collect');
  return clinic_reception.receipt_used(p_workspace, p_reference, p_long);
end $$;
revoke all on function public.clinic_reception_receipt_used(uuid, text, text) from public, anon;
grant execute on function public.clinic_reception_receipt_used(uuid, text, text) to authenticated;

create function clinic_reception.receipt_refusal(p_used jsonb) returns text language sql immutable set search_path = pg_catalog as $$
  select 'الإيصال ده متسجل قبل كده: ' || to_char((p_used->>'at')::date, 'DD/MM/YYYY') || coalesce('، سجّله ' || (p_used->>'by'), '') $$;
revoke all on function clinic_reception.receipt_refusal(jsonb) from public, anon, authenticated;

-- the facts read from the photo, saved on the cashier's own unused photo row. Only the keys below are kept: a card number has nowhere to go.
create function public.clinic_reception_receipt_details(p_workspace uuid, p_path text, p_details jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'collect'); pf clinic_reception.payment_proofs%rowtype; d jsonb; used jsonb;
begin
  if jsonb_typeof(p_details) is distinct from 'object' or octet_length(p_details::text) > 2000 then raise exception 'بيانات الإيصال غير صالحة'; end if;
  select * into pf from clinic_reception.payment_proofs where path = p_path and workspace_id = p_workspace and admin_id = me and payment_id is null for update;
  if not found then raise exception 'صورة الإيصال مش موجودة — ارفعها تاني'; end if;
  if p_details->>'status' = 'failed' then raise exception 'العملية مش ناجحة. ماينفعش تتسجل.'; end if;
  if p_details->>'service' = 'other' then raise exception 'ده مش إيصال دفع بالكارت.'; end if;
  d := jsonb_strip_nulls(jsonb_build_object(
    'source', case when p_details->>'source' = 'machine' then 'machine' else 'photo' end,
    'long', case when p_details->>'long' ~ '^[0-9]{20,30}$' then p_details->>'long' end,
    'device', case when p_details->>'device' ~ '^[0-9]{6,12}$' then p_details->>'device' end,
    'day', case when p_details->>'day' ~ '^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$' then p_details->>'day' end,
    'time', case when p_details->>'time' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then p_details->>'time' end,
    'status', case when p_details->>'status' in ('ok', 'unclear') then p_details->>'status' end,
    'service', case when p_details->>'service' in ('ok', 'unclear') then p_details->>'service' end,
    'amount', case when p_details->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (p_details->>'amount')::numeric end,
    'fee', case when p_details->>'fee' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (p_details->>'fee')::numeric end,
    'reason', nullif(left(trim(coalesce(p_details->>'reason', '')), 200), '')));
  if d ? 'day' and (d->>'day') <> to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD') and length(coalesce(d->>'reason', '')) < 3 then raise exception 'الإيصال من يوم تاني — اكتب السبب'; end if;
  used := clinic_reception.receipt_used(p_workspace, pf.reference, d->>'long');
  if used is not null then raise exception '%', clinic_reception.receipt_refusal(used); end if;
  update clinic_reception.payment_proofs set details = d where id = pf.id;
  return jsonb_build_object('id', pf.id);
end $$;
revoke all on function public.clinic_reception_receipt_details(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_receipt_details(uuid, text, jsonb) to authenticated;

-- runs after payment_numbering (triggers fire in name order), which picked the photo
create function clinic_reception.payment_receipt_details() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare d jsonb; used jsonb;
begin
  if new.method <> 'pos' or new.proof_path is null then return new; end if;
  select details into d from clinic_reception.payment_proofs where path = new.proof_path and workspace_id = new.workspace_id;
  used := clinic_reception.receipt_used(new.workspace_id, new.reference, d->>'long');
  if used is not null then raise exception '%', clinic_reception.receipt_refusal(used); end if;
  if d is null then return new; end if;
  if (d->>'amount')::numeric <> new.amount then raise exception 'الإيصال فيه % ج.م والمطلوب % ج.م. ماينفعش يتسجل كده.', to_char((d->>'amount')::numeric, 'FM999,999,990.00'), to_char(new.amount, 'FM999,999,990.00'); end if;
  new.receipt_details := d;
  return new;
end $$;
revoke all on function clinic_reception.payment_receipt_details() from public, anon, authenticated;
create trigger payment_receipt_details before insert on clinic_reception.payments for each row execute function clinic_reception.payment_receipt_details();
-- <<< body <<<
commit;
