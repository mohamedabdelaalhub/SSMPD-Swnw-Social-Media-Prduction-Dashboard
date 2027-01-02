-- «مراجعة إيصال الفيزا من الصورة» (owner 2026-12-21 «موافق على تصور الإيصال والصورة تفضل محفوظة»).
-- The machine's receipt has two numbers: «الرقم المرجعي» stays in payments.reference; the long «رقم العملية», the device, the time, the amount
-- and the service cost are kept as details of the photo and of the payment. A receipt recorded before (by either number) is refused on the save,
-- and so is an amount that differs from the one read on the photo. Photos without details save exactly as before.
-- BEHIND A SWITCH, OFF: clinic_reception.receipt_check_settings opens it for named cashiers first, then for everyone. Off → the upload box and the save are
-- exactly as before, nothing is stored and nothing is refused.
-- «من يوم تاني»: a receipt of today's date or of the open working day (the day that ends at the night cutoff) is today's: a payment after midnight needs no reason.
-- Nothing existing is redefined; no old row changes. Rollback: supabase/rollbacks/20270103430000_receipt_photo_check.rollback.sql
begin;
set local lock_timeout = '3s';
-- >>> body >>>
do $$ begin
  if to_regprocedure('clinic_reception.payment_numbering()') is null or to_regprocedure('clinic_reception.business_day(timestamptz)') is null or to_regclass('clinic_reception.payment_proofs') is null then raise exception 'المتطلبات ناقصة: 20261119030000'; end if;
  if to_regprocedure('public.clinic_reception_receipt_used(uuid,text,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- who it is open for: '{}' = nobody, null = everyone
create table clinic_reception.receipt_check_settings(
  id boolean primary key default true check (id),
  is_on boolean not null default false,
  only_users uuid[] default '{}',
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now(),
  check (not is_on or only_users is null or cardinality(only_users) > 0)
);
insert into clinic_reception.receipt_check_settings default values;
alter table clinic_reception.receipt_check_settings enable row level security;
revoke all on clinic_reception.receipt_check_settings from public, anon, authenticated;
create function clinic_reception.receipt_check_on(p_admin uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select s.is_on and (s.only_users is null or p_admin = any(s.only_users)) from clinic_reception.receipt_check_settings s), false) $$;
revoke all on function clinic_reception.receipt_check_on(uuid) from public, anon, authenticated;

-- 'mine' → is it open for me · 'set' (super admin): {"on": true, "only_users": [..]} | {"on": true, "everyone": true} | {"on": false}
create function public.clinic_reception_receipt_check(p_workspace uuid, p_action text default 'mine', p_payload jsonb default '{}'::jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view'); p jsonb := coalesce(p_payload, '{}'::jsonb); u uuid[] := '{}'; yes boolean;
begin
  if p_action = 'mine' then return jsonb_build_object('on', clinic_reception.receipt_check_on(me)); end if;
  if p_action <> 'set' or p_action is null or jsonb_typeof(p) <> 'object' or p->>'on' is null or p->>'on' not in ('true', 'false') then raise exception 'طلب غير صالح'; end if;
  if not public.has_role('super_admin') then raise exception 'الإعداد ده للسوبر أدمن بس' using errcode = '42501'; end if;
  yes := (p->>'on')::boolean;
  if yes then
    if (p ? 'only_users') = (coalesce(p->>'everyone', '') = 'true') then raise exception 'اختار موظف بالاسم أو «الكل»'; end if;
    if p ? 'only_users' then
      begin select array_agg(distinct x::uuid) into u from jsonb_array_elements_text(p->'only_users') x; exception when others then raise exception 'رقم الحساب غير صالح'; end;
      if u is null or (select count(*) from public.admins a where a.id = any(u) and a.active) <> cardinality(u) then raise exception 'فيه حساب مش موجود أو موقوف'; end if;
    else u := null; end if;
  end if;
  update clinic_reception.receipt_check_settings set is_on = yes, only_users = u, updated_by = me, updated_at = now();
  insert into clinic_reception.audit(workspace_id, actor_id, action, detail) values (p_workspace, me, 'receipt_check_setting', jsonb_build_object('on', yes, 'everyone', yes and u is null, 'only_users', to_jsonb(u)));
  return jsonb_build_object('on', yes, 'everyone', yes and u is null, 'only_users', to_jsonb(u));
end $$;
revoke all on function public.clinic_reception_receipt_check(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_receipt_check(uuid, text, jsonb) to authenticated;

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
  if not clinic_reception.receipt_check_on(clinic_reception.access(p_workspace, 'collect')) then return null; end if;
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
  if not clinic_reception.receipt_check_on(me) then return jsonb_build_object('off', true); end if;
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
  if d ? 'day' and (d->>'day') not in (to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD'), to_char(clinic_reception.business_day(now()), 'YYYY-MM-DD')) and length(coalesce(d->>'reason', '')) < 3 then raise exception 'الإيصال من يوم تاني — اكتب السبب'; end if;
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
  if new.method <> 'pos' or new.proof_path is null or not clinic_reception.receipt_check_on(new.created_by) then return new; end if;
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
notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
