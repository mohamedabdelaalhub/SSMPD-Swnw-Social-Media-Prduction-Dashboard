-- LIVE dry-run of 20261222150000_receipt_photo_check.sql. ONE transaction, everything is rolled back; no photo is uploaded, nothing is sent.
-- Fixture: one throwaway patient («مريض تجربة») on the live workspace, and the newest open drawer of a real cashier who may collect. The photo rows
-- are paths only. Money goes through the REAL clinic_reception_command('collect'). Invented numbers.
-- Output: step / ok / detail rows only (no names, no phones).
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create temp table _md5(name text primary key, h text) on commit drop;
insert into _md5 select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname in ('public', 'ro_inner', 'clinic_reception', 'clinic_finance') and p.prokind = 'f';
create function pg_temp.sign_in(p_uid uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true); end $f$;

-- >>> body >>>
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

-- as the cashier: the message of a refused call, or null when it went through
create function pg_temp.run(p_sql text) returns text language plpgsql as $f$ begin
  execute 'set local role authenticated'; execute p_sql; execute 'reset role'; return null;
exception when others then return sqlerrm; end $f$;

do $t$
declare ws uuid; sh record; pt uuid; m text; p jsonb; x jsonb; today text := to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD'); base text;
  n int;
  l1 text := '90010020030040050061'; r1 text := '90203040501'; r2 text := '90203040502';
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.created_at limit 1;
  select s.id, s.cashier_id, a.user_id into sh from clinic_reception.shifts s join public.admins a on a.id = s.cashier_id and a.active and a.user_id is not null
    join clinic_reception.registers g on g.id = s.register_id left join clinic_finance.shifts f on f.id = s.finance_shift_id
   where s.workspace_id = ws and s.status = 'open' and g.direction <> 'pay' and (f.id is null or f.status = 'open') order by s.opened_at desc limit 1;
  if sh.id is null then insert into _r(step, ok, detail) values ('01 fixture', false, 'no open reception drawer — rerun while a drawer is open'); return; end if;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'DRY-' || substr(md5(random()::text), 1, 8), 'مريض تجربة', '0', sh.cashier_id) returning id into pt;
  perform pg_temp.sign_in(sh.user_id);
  base := ws::text || '/' || sh.cashier_id::text || '/dry-';
  insert into _r(step, ok, detail) values ('01 fixture', true, 'an open drawer and its cashier');

  m := pg_temp.run(format('select public.clinic_reception_payment_proof(%L, %L, %L)', ws, r1, base || '1.jpg'));
  insert into _r(step, ok, detail) values ('02 photo registered (existing function)', m is null, coalesce(m, 'ok'));
  m := pg_temp.run(format('select public.clinic_reception_receipt_details(%L, %L, %L)', ws, base || '1.jpg', jsonb_build_object('long', l1, 'device', '1000200030', 'day', today, 'time', '14:05', 'status', 'ok', 'service', 'ok', 'amount', 7, 'fee', 0, 'card', '4111111111111111')));
  insert into _r(step, ok, detail) values ('03 details saved', m is null, coalesce(m, 'ok'));
  select details into x from clinic_reception.payment_proofs where path = base || '1.jpg';
  insert into _r(step, ok, detail) values ('04 only the known keys are kept', x->>'long' = l1 and not x ? 'card', (select string_agg(k, ',' order by k) from jsonb_object_keys(x) k));
  m := pg_temp.run(format('select public.clinic_reception_command(%L, %L, %L, gen_random_uuid())', ws, 'collect', jsonb_build_object('patient_id', pt, 'amount', 8, 'method', 'pos', 'reference', r1, 'shift_id', sh.id)));
  insert into _r(step, ok, detail) values ('05 another amount than the photo: refused', coalesce(m, '') like 'الإيصال فيه 7.00%', coalesce(m, 'WENT THROUGH'));
  m := pg_temp.run(format('select public.clinic_reception_command(%L, %L, %L, gen_random_uuid())', ws, 'collect', jsonb_build_object('patient_id', pt, 'amount', 7, 'method', 'pos', 'reference', r1, 'shift_id', sh.id)));
  insert into _r(step, ok, detail) values ('06 the right amount: saved', m is null, coalesce(m, 'ok'));
  select count(*) into n from clinic_reception.payments where patient_id = pt and reference = r1 and receipt_details->>'long' = l1 and proof_path = base || '1.jpg';
  insert into _r(step, ok, detail) values ('07 both numbers and the photo on the payment', n = 1, n::text);
  execute 'set local role authenticated'; x := public.clinic_reception_receipt_used(ws, r2, l1); execute 'reset role';
  insert into _r(step, ok, detail) values ('08 the long number is found again', x->>'at' = today and x->>'receipt_no' is not null, 'at ' || coalesce(x->>'at', '—'));
  execute 'set local role authenticated'; x := public.clinic_reception_receipt_used(ws, r2, null); execute 'reset role';
  insert into _r(step, ok, detail) values ('09 a new number is free', x is null, 'ok');
  m := pg_temp.run(format('select public.clinic_reception_payment_proof(%L, %L, %L)', ws, r2, base || '2.jpg'));
  m := pg_temp.run(format('select public.clinic_reception_receipt_details(%L, %L, %L)', ws, base || '2.jpg', jsonb_build_object('long', l1, 'day', today, 'amount', 7)));
  insert into _r(step, ok, detail) values ('10 same receipt under another number: refused', coalesce(m, '') like 'الإيصال ده متسجل قبل كده%', case when m like 'الإيصال ده متسجل قبل كده%' then 'refused' else coalesce(m, 'WENT THROUGH') end);
  m := pg_temp.run(format('select public.clinic_reception_receipt_details(%L, %L, %L)', ws, base || '2.jpg', jsonb_build_object('day', '2020-01-01', 'amount', 9)));
  insert into _r(step, ok, detail) values ('11 another day without a reason: refused', coalesce(m, '') like 'الإيصال من يوم تاني%', coalesce(m, 'WENT THROUGH'));
  m := pg_temp.run(format('select public.clinic_reception_receipt_details(%L, %L, %L)', ws, base || '2.jpg', jsonb_build_object('status', 'failed')));
  insert into _r(step, ok, detail) values ('12 a failed operation: refused', coalesce(m, '') like 'العملية مش ناجحة%', coalesce(m, 'WENT THROUGH'));
  m := pg_temp.run(format('select public.clinic_reception_command(%L, %L, %L, gen_random_uuid())', ws, 'collect', jsonb_build_object('patient_id', pt, 'amount', 9, 'method', 'pos', 'reference', r2, 'shift_id', sh.id)));
  insert into _r(step, ok, detail) values ('13 a photo without details saves as today', m is null, coalesce(m, 'ok'));
exception when others then insert into _r(step, ok, detail) values ('99 stopped', false, sqlerrm);
end $t$;

-- >>> rollback >>>
drop trigger if exists payment_receipt_details on clinic_reception.payments;
drop function if exists clinic_reception.payment_receipt_details();
drop function if exists public.clinic_reception_receipt_details(uuid, text, jsonb);
drop function if exists public.clinic_reception_receipt_used(uuid, text, text);
drop function if exists clinic_reception.receipt_refusal(jsonb);
drop function if exists clinic_reception.receipt_used(uuid, text, text);
drop index if exists clinic_reception.reception_payment_receipt_long;
alter table clinic_reception.payments drop column if exists receipt_details;
alter table clinic_reception.payment_proofs drop column if exists details;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '14 rollback body: every function as before', count(*) = 0, count(*) || ' differ' from (
  select name, h from _md5 except select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'ro_inner', 'clinic_reception', 'clinic_finance') and p.prokind = 'f') z;
select step, ok, detail from _r order by n;
rollback;
