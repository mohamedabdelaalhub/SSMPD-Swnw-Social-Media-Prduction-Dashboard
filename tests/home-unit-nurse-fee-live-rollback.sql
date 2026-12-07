-- Live dry-run for 20261205390000_home_unit_nurse_fee.sql. ONE transaction ending in ROLLBACK, run as postgres. Fixture = the real home-nursing
-- order of 2026-12-04 (0000172 on the unit «التمريض», booking «ممرض/ة لوحده», performed by شهد مختار EMP-000003), plus a temporary 20%
-- contract on that code for EMP-000003 and EMP-000011 (home injections are not in today's home set — see the PR). Triggers of other modules are
-- kept out of the fixture updates (session_replication_role = replica) and the new functions are called directly, acting as an active head-nursing
-- account (journal.actor_id = my_admin_id() is NOT NULL; as bare postgres every post failed with 'error'). A failing step shows the issue text. Nothing is kept.
-- Expected VERDICT: PASS (10/10).
begin;
select set_config('hu_live.in_txn', 'yes', true);
create temp table hu_res(n serial, step text, ok boolean, detail text);
do $p$ begin if current_setting('hu_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if; end $p$;

-- >>> migration body >>>

set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.home_nurse_provider(uuid,uuid)') is null or to_regprocedure('clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null
     or to_regprocedure('clinic_finance.doctor_contract_for_service(text,text,text,text,date)') is null or to_regclass('clinic_finance.desk_payout_rx') is null
     or to_regprocedure('clinic_finance.ensure_nurse_contracts(uuid,uuid)') is null then raise exception 'المكونات المطلوبة مش موجودة'; end if;
  if to_regclass('clinic_reception.home_unit_nurse') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'clinic_finance.ensure_nurse_contracts(uuid,uuid)'::regprocedure) <> '37881b73460e75f768c576f3faa48598' then
    raise exception 'ensure_nurse_contracts اتغيرت على السيرفر — راجع قبل التطبيق'; end if;
end $$;

create table clinic_reception.home_unit_nurse(
  order_id uuid primary key, workspace_id uuid not null, provider_id uuid not null, nurse_key text not null, nurse_admin uuid,
  rate numeric not null, updated_at timestamptz not null default now());
create table clinic_reception.home_unit_nurse_issues(
  order_id uuid primary key, workspace_id uuid, reason text not null, detail text, created_at timestamptz not null default now(), resolved_at timestamptz);
alter table clinic_reception.home_unit_nurse enable row level security; alter table clinic_reception.home_unit_nurse_issues enable row level security;
revoke all on clinic_reception.home_unit_nurse, clinic_reception.home_unit_nurse_issues from public, anon, authenticated;

create function clinic_reception.is_nurse_admin(p_admin uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p_admin is not null and exists (select 1 from public.admins a where a.id = p_admin
    and (a.role in ('nursing', 'head_nursing') or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('nursing', 'head_nursing'))))
$$;

-- what the nurse provider currently holds on this order (fee + adjustments)
create function clinic_reception.home_unit_nurse_held(p_order uuid, p_provider uuid) returns numeric language sql stable security definer
set search_path = pg_catalog, public as $$
  select coalesce(sum(l.credit - l.debit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
   where j.source in ('home_unit_nurse_fee', 'home_unit_nurse_adjust') and nullif(j.dimensions->>'order_id', '')::uuid = p_order
     and j.dimensions->>'provider_id' = p_provider::text
$$;

-- keeps the current nurse's share equal to its target (credit note / contractual cut / void)
create function clinic_reception.home_unit_nurse_sync(p_order uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; h clinic_reception.home_unit_nurse%rowtype; i clinic_reception.invoices%rowtype; target numeric; cur numeric; cut numeric; dims jsonb;
begin
  select * into h from clinic_reception.home_unit_nurse where order_id = p_order; if not found then return; end if;
  select * into o from clinic_reception.orders where id = p_order;
  select * into i from clinic_reception.invoices where order_id = p_order order by created_at limit 1;
  if o.status = 'cancelled' or i.id is null or coalesce(i.amount, 0) <= 0 then target := 0;
  else
    cut := coalesce(i.credit_amount, 0) + coalesce((select c.contractual from clinic_reception.claims c where c.invoice_id = i.id), 0);
    target := round(coalesce(o.net_revenue, 0) * h.rate / 100 * greatest(0, 1 - cut / i.amount), 2);
  end if;
  cur := clinic_reception.home_unit_nurse_held(p_order, h.provider_id);
  dims := coalesce((select j.dimensions from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = 'service' and j.source_id = o.id), '{}'::jsonb)
          || jsonb_build_object('order_id', o.id, 'invoice_id', i.id, 'provider_id', h.provider_id, 'home_unit_nurse', true);
  if cur > target then
    perform clinic_reception.post(o.workspace_id, 'home_unit_nurse_adjust', gen_random_uuid(), 'رد نسبة ممرض/ة زيارة منزلية (إشعار دائن / خصم تعاقدي / إلغاء)', '2120', '5111', cur - target, dims);
  elsif cur < target then
    perform clinic_reception.post(o.workspace_id, 'home_unit_nurse_adjust', gen_random_uuid(), 'نسبة ممرض/ة زيارة منزلية', '5111', '2120', target - cur, dims);
  end if;
end $$;

-- who is the nurse of this order, and her provider + rate (null when not applicable / not possible)
create function clinic_reception.home_unit_nurse_pick(p_order uuid, out nurse uuid, out provider_id uuid, out nurse_key text, out rate numeric, out why text)
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; ap record; np record; dep text; c clinic_finance.doctor_contracts%rowtype;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found or o.status <> 'completed' then why := 'skip'; return; end if;
  if not exists (select 1 from clinic_reception.providers p where p.id = o.provider_id and p.doctor_key is null) then why := 'skip'; return; end if;
  if not exists (select 1 from clinic_reception.services s where s.id = o.service_id and s.nursing) then why := 'skip'; return; end if;
  select a.performer_mode, a.nurse_admin_id into ap from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = o.visit_id;
  if ap.performer_mode is distinct from 'nurse_alone' then why := 'skip'; return; end if;
  nurse := case when clinic_reception.is_nurse_admin(o.performed_by) then o.performed_by else ap.nurse_admin_id end;
  if nurse is null then why := 'no_nurse'; return; end if;
  select * into np from clinic_reception.home_nurse_provider(o.workspace_id, nurse);
  provider_id := np.provider_id; nurse_key := np.nurse_key;
  if provider_id is null then why := 'missing_provider'; return; end if;
  select s.department into dep from clinic_reception.services s where s.id = o.service_id;
  select * into c from clinic_finance.doctor_contract_for_service(nurse_key, o.snapshot->>'code', nullif(btrim(coalesce(o.snapshot->>'name', '')), ''), dep,
                                                                    (o.completed_at at time zone 'Africa/Cairo')::date) limit 1;
  if c.id is null or c.fee_kind = 'fixed' then why := 'no_contract'; provider_id := null; return; end if;
  rate := c.rate;
end $$;

-- post / move the share of one order (idempotent; never raises)
create function clinic_reception.home_unit_nurse_try(p_order uuid) returns text language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; k record; h clinic_reception.home_unit_nurse%rowtype; held numeric; paid numeric; inv uuid; dims jsonb; rid uuid := gen_random_uuid();
begin
  select * into o from clinic_reception.orders where id = p_order;
  begin
    select * into k from clinic_reception.home_unit_nurse_pick(p_order);
    select * into h from clinic_reception.home_unit_nurse where order_id = p_order;
    if k.why = 'skip' and h.order_id is null then return 'skip'; end if;
    -- already paid by the one-time November script (home_nurse_retro): leave it as is
    if h.order_id is null and exists (select 1 from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = 'home_nurse_retro' and j.source_id = o.id) then return 'retro'; end if;
    if k.why is not null and k.why <> 'skip' and h.order_id is null then
      insert into clinic_reception.home_unit_nurse_issues(order_id, workspace_id, reason, detail) values (o.id, o.workspace_id, k.why, k.nurse_key)
        on conflict (order_id) do update set reason = excluded.reason, detail = excluded.detail, resolved_at = null;
      return k.why;
    end if;
    if h.order_id is null then
      insert into clinic_reception.home_unit_nurse(order_id, workspace_id, provider_id, nurse_key, nurse_admin, rate) values (o.id, o.workspace_id, k.provider_id, k.nurse_key, k.nurse, k.rate);
      select id into inv from clinic_reception.invoices where order_id = o.id order by created_at limit 1;
      dims := coalesce((select j.dimensions from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = 'service' and j.source_id = o.id), '{}'::jsonb)
              || jsonb_build_object('order_id', o.id, 'invoice_id', inv, 'provider_id', k.provider_id, 'home_unit_nurse', true);
      if round(coalesce(o.net_revenue, 0) * k.rate / 100, 2) > 0 then
        perform clinic_reception.post(o.workspace_id, 'home_unit_nurse_fee', o.id, 'نسبة ممرض/ة زيارة منزلية — ' || coalesce(o.snapshot->>'name', ''), '5111', '2120',
          round(coalesce(o.net_revenue, 0) * k.rate / 100, 2), dims);
      end if;
      perform clinic_reception.home_unit_nurse_sync(o.id);
      update clinic_reception.home_unit_nurse_issues set resolved_at = now() where order_id = o.id;
      return 'posted';
    end if;
    -- already posted: the nurse changed (performer correction) → move the share
    if k.provider_id is not null and k.provider_id <> h.provider_id then
      held := clinic_reception.home_unit_nurse_held(o.id, h.provider_id);
      select id into inv from clinic_reception.invoices where order_id = o.id order by created_at limit 1;
      select least(held, coalesce(sum(x.fee), 0)) into paid from clinic_finance.desk_payout_rx x join clinic_finance.doctor_payouts p on p.id = x.payout_id
       where x.rx_invoice_id = inv and x.doctor_key = h.nurse_key and p.status in ('pending', 'approved');
      dims := coalesce((select j.dimensions from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = 'service' and j.source_id = o.id), '{}'::jsonb)
              || jsonb_build_object('order_id', o.id, 'invoice_id', inv, 'provider_id', h.provider_id, 'home_unit_nurse', true);
      if held - paid > 0 then perform clinic_reception.post(o.workspace_id, 'home_unit_nurse_adjust', rid, 'نقل نسبة الزيارة المنزلية لممرض/ة تاني بعد التصحيح', '2120', '5111', held - paid, dims); end if;
      if paid > 0 then perform clinic_reception.post(o.workspace_id, 'home_unit_nurse_paid', rid, 'مبلغ على الممرض/ة: نسبة اتصرفت قبل تصحيح المنفّذ', '1194', '5111', paid, dims); end if;
      update clinic_reception.home_unit_nurse set provider_id = k.provider_id, nurse_key = k.nurse_key, nurse_admin = k.nurse, rate = k.rate, updated_at = now() where order_id = o.id;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (o.workspace_id, public.my_admin_id(), 'home_unit_nurse_move', o.id, jsonb_build_object('from_key', h.nurse_key, 'to_key', k.nurse_key, 'held', held, 'paid_part', paid));
    end if;
    perform clinic_reception.home_unit_nurse_sync(o.id);
    return 'synced';
  exception when others then
    insert into clinic_reception.home_unit_nurse_issues(order_id, workspace_id, reason, detail) values (o.id, o.workspace_id, 'error', left(sqlerrm, 500))
      on conflict (order_id) do update set reason = 'error', detail = excluded.detail, resolved_at = null;
    return 'error';
  end;
end $$;
revoke all on function clinic_reception.is_nurse_admin(uuid), clinic_reception.home_unit_nurse_held(uuid, uuid), clinic_reception.home_unit_nurse_sync(uuid),
  clinic_reception.home_unit_nurse_pick(uuid), clinic_reception.home_unit_nurse_try(uuid) from public, anon, authenticated;

create function clinic_reception.home_unit_nurse_on_order() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if (new.status = 'completed' and (old.status is distinct from 'completed' or new.performed_by is distinct from old.performed_by))
     or (new.status = 'cancelled' and old.status = 'completed') then
    perform clinic_reception.home_unit_nurse_try(new.id);
  end if;
  return new;
end $$;
create trigger home_unit_nurse_on_order after update of status, performed_by on clinic_reception.orders for each row execute function clinic_reception.home_unit_nurse_on_order();

create function clinic_reception.home_unit_nurse_follow_cut() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare inv uuid := case when tg_table_name = 'claims' then (to_jsonb(new)->>'invoice_id')::uuid else (to_jsonb(new)->>'id')::uuid end; ord uuid;
begin
  select order_id into ord from clinic_reception.invoices where id = inv;
  if ord is not null and exists (select 1 from clinic_reception.home_unit_nurse where order_id = ord) then perform clinic_reception.home_unit_nurse_try(ord); end if;
  return new;
end $$;
create trigger home_unit_nurse_follow_credit after update of credit_amount on clinic_reception.invoices for each row
  when (new.credit_amount is distinct from old.credit_amount) execute function clinic_reception.home_unit_nurse_follow_cut();
create trigger home_unit_nurse_follow_contractual after insert or update of contractual on clinic_reception.claims for each row execute function clinic_reception.home_unit_nurse_follow_cut();

-- (B) template start date for new nurses (live body, only the start date changed)
CREATE OR REPLACE FUNCTION clinic_finance.ensure_nurse_contracts(p_person uuid, p_maker uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare p clinic_people.people%rowtype; t record; maker uuid; today date := (now() at time zone 'Africa/Cairo')::date; n integer := 0; vf date;
  filed text[] := '{}'; pl jsonb;
begin
  if not clinic_finance.is_nurse_person(p_person) then return 0; end if;
  perform pg_advisory_xact_lock(hashtext('nurse_contracts_auto:' || p_person::text));   -- two saves at once file a scope once
  select * into p from clinic_people.people where id = p_person;
  maker := coalesce(p_maker, public.my_admin_id(), p.created_by,
    (select a.id from public.admins a where a.active and a.role = 'super_admin' order by a.created_at limit 1));
  if maker is null then return 0; end if;
  for t in select * from clinic_finance.nurse_contract_template where active and valid_to >= today order by scope loop
    -- owner 2026-12-05: the home set starts from the nurse's start date, or 2026-11-01 if she started before it
    vf := case when t.reference like 'تمريض منزلي%' then greatest(coalesce(p.start_date, today), date '2026-11-01') else today end;
    continue when exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p.code and c.service_scope = t.scope
                           and (c.status in ('active', 'pending') and c.valid_to >= today or c.status = 'rejected' or c.ended_at is not null));
    pl := jsonb_build_object('doctor_key', p.code, 'doctor_name', p.full_name, 'scope', t.scope, 'from', vf, 'to', t.valid_to,
      'fee_kind', t.fee_kind, 'rate', t.rate, 'basis', t.basis, 'base_scope', t.base_scope, 'deduction', t.deduction,
      'refund_policy', t.refund_policy, 'reference', t.reference,
      'note', 'تلقائي لممرض/ة جديد — قرار المالك 2026-12-04 «واي ممرض جديد يتعمل له نفس التفاصيل دي اوتوماتيك»');
    insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction,
      refund_policy, reference, payload, created_by, token, status, fee_kind)
    values (p.code, p.full_name, t.scope, vf, t.valid_to, t.rate, t.basis, t.base_scope, t.deduction, t.refund_policy, t.reference,
      pl, maker, gen_random_uuid(), 'pending', t.fee_kind);
    n := n + 1; filed := filed || t.scope;
  end loop;
  if n > 0 then
    insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (maker, 'nurse_contracts_auto', p.id, jsonb_build_object('person', p.code, 'scopes', to_jsonb(filed), 'count', n));
  end if;
  return n;
end $function$;

-- <<< migration body <<<

create temp table hu_fx as
select o.id oid, o.workspace_id ws, o.snapshot->>'code' code, o.net_revenue net, i.id inv, i.amount inv_amount,
       (select id from clinic_reception.providers where doctor_key = 'EMP-000003' and active limit 1) pv_a,
       (select id from clinic_reception.providers where doctor_key = 'EMP-000011' and active limit 1) pv_b,
       (select a.id from clinic_people.people p join public.admins a on a.id = p.admin_id where p.code = 'EMP-000011') nurse_b
  from clinic_reception.orders o join clinic_reception.invoices i on i.order_id = o.id
  join clinic_reception.visits v on v.id = o.visit_id join clinic_reception.appointments a on a.id = v.appointment_id and a.performer_mode = 'nurse_alone'
  join clinic_reception.providers p on p.id = o.provider_id and p.doctor_key is null
 where o.status = 'completed' and o.performed_by = (select a.id from clinic_people.people pp join public.admins a on a.id = pp.admin_id where pp.code = 'EMP-000003')
 order by o.completed_at desc limit 1;
insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, payload, created_by, token, status, fee_kind)
select k, 'تجربة', (select code from hu_fx), date '2026-11-01', date '2027-12-31', 20, 'performed', 'service', 'none', 'proportional_revenue', 'تجربة — زيارة منزلية', '{}',
       'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', gen_random_uuid(), 'active', 'percent'
  from unnest(array['EMP-000003', 'EMP-000011']) k
 where not exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = k and c.service_scope = (select code from hu_fx) and c.status = 'active');

do $t$
declare fx record; r text; h numeric; e text;
  -- the trigger runs inside a real user's call (reception «تنفيذ» / head nursing «تعديل المنفّذ»): journal.actor_id = my_admin_id() is NOT NULL,
  -- so act as an active head-nursing account (else a super admin), exactly like the live trigger would.
  hn uuid := coalesce((select a.user_id from public.admins a where a.active and a.user_id is not null and (a.role = 'head_nursing'
                         or exists (select 1 from public.admin_extra_roles xr where xr.admin_id = a.id and xr.role = 'head_nursing')) order by a.created_at limit 1),
                      (select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' order by a.created_at limit 1));
begin
  perform set_config('request.jwt.claims', json_build_object('sub', hn, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', hn::text, true);
  select * into fx from hu_fx;
  insert into hu_res(step, ok, detail) values ('fixture: home order on the unit, net > 0', fx.oid is not null and fx.net > 0 and fx.pv_a is not null and fx.pv_b is not null, coalesce(fx.code, 'none') || ' / ' || coalesce(fx.net::text, ''));
  r := clinic_reception.home_unit_nurse_try(fx.oid);
  h := clinic_reception.home_unit_nurse_held(fx.oid, fx.pv_a);
  insert into hu_res(step, ok, detail) values ('posted 20% to the performing nurse (A)', r = 'posted' and h = round(fx.net * 0.20, 2), r || ' / ' || h || coalesce(' / ' || (select reason || ': ' || coalesce(detail, '') from clinic_reception.home_unit_nurse_issues where order_id = fx.oid and resolved_at is null), ''));
  insert into hu_res(step, ok, detail) values ('A''s «صرف الحساب» shows the invoice', exists (select 1 from clinic_finance.desk_rx_fees('EMP-000003') x where x.invoice_id = fx.inv), '');
  r := clinic_reception.home_unit_nurse_try(fx.oid);
  insert into hu_res(step, ok, detail) values ('idempotent: second run moves nothing', clinic_reception.home_unit_nurse_held(fx.oid, fx.pv_a) = h, r || coalesce(' / ' || (select reason || ': ' || coalesce(detail, '') from clinic_reception.home_unit_nurse_issues where order_id = fx.oid and resolved_at is null), ''));
  -- credit note for half the invoice → the share halves
  set local session_replication_role = replica;
  update clinic_reception.invoices set credit_amount = round(fx.inv_amount / 2, 2) where id = fx.inv;
  set local session_replication_role = origin;
  perform clinic_reception.home_unit_nurse_try(fx.oid);
  insert into hu_res(step, ok, detail) values ('credit note: share follows (half)', clinic_reception.home_unit_nurse_held(fx.oid, fx.pv_a) = round(fx.net * 0.20 * 0.5, 2),
    clinic_reception.home_unit_nurse_held(fx.oid, fx.pv_a)::text);
  -- head nursing corrects the performer to B → the share moves (not paid yet)
  set local session_replication_role = replica;
  update clinic_reception.orders set performed_by = fx.nurse_b where id = fx.oid;
  set local session_replication_role = origin;
  r := clinic_reception.home_unit_nurse_try(fx.oid);
  insert into hu_res(step, ok, detail) values ('correction: A holds 0, B holds the share', clinic_reception.home_unit_nurse_held(fx.oid, fx.pv_a) = 0
    and clinic_reception.home_unit_nurse_held(fx.oid, fx.pv_b) = round(fx.net * 0.20 * 0.5, 2), r || ' / ' || clinic_reception.home_unit_nurse_held(fx.oid, fx.pv_b) || coalesce(' / ' || (select reason || ': ' || coalesce(detail, '') from clinic_reception.home_unit_nurse_issues where order_id = fx.oid and resolved_at is null), ''));
  insert into hu_res(step, ok, detail) values ('audit home_unit_nurse_move', exists (select 1 from clinic_reception.audit where action = 'home_unit_nurse_move' and entity_id = fx.oid), '');
  -- voided → 0
  set local session_replication_role = replica;
  update clinic_reception.orders set status = 'cancelled' where id = fx.oid;
  set local session_replication_role = origin;
  perform clinic_reception.home_unit_nurse_try(fx.oid);
  insert into hu_res(step, ok, detail) values ('void: share back to 0', clinic_reception.home_unit_nurse_held(fx.oid, fx.pv_b) = 0, clinic_reception.home_unit_nurse_held(fx.oid, fx.pv_b)::text);
  -- template: new nurses' home rows from greatest(start_date, 2026-11-01)
  insert into hu_res(step, ok, detail) values ('template start = greatest(start_date, 2026-11-01) for the home set',
    position('greatest(coalesce(p.start_date, today), date ''2026-11-01'')' in (select prosrc from pg_proc where oid = 'clinic_finance.ensure_nurse_contracts(uuid,uuid)'::regprocedure)) > 0, '');
end $t$;

-- >>> rollback body >>>

drop trigger home_unit_nurse_on_order on clinic_reception.orders;
drop trigger home_unit_nurse_follow_credit on clinic_reception.invoices;
drop trigger home_unit_nurse_follow_contractual on clinic_reception.claims;
drop function clinic_reception.home_unit_nurse_on_order(); drop function clinic_reception.home_unit_nurse_follow_cut();
drop function clinic_reception.home_unit_nurse_try(uuid); drop function clinic_reception.home_unit_nurse_pick(uuid);
drop function clinic_reception.home_unit_nurse_sync(uuid); drop function clinic_reception.home_unit_nurse_held(uuid, uuid); drop function clinic_reception.is_nurse_admin(uuid);
drop table clinic_reception.home_unit_nurse_issues; drop table clinic_reception.home_unit_nurse;
CREATE OR REPLACE FUNCTION clinic_finance.ensure_nurse_contracts(p_person uuid, p_maker uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare p clinic_people.people%rowtype; t record; maker uuid; today date := (now() at time zone 'Africa/Cairo')::date; n integer := 0;
  filed text[] := '{}'; pl jsonb;
begin
  if not clinic_finance.is_nurse_person(p_person) then return 0; end if;
  perform pg_advisory_xact_lock(hashtext('nurse_contracts_auto:' || p_person::text));   -- two saves at once file a scope once
  select * into p from clinic_people.people where id = p_person;
  maker := coalesce(p_maker, public.my_admin_id(), p.created_by,
    (select a.id from public.admins a where a.active and a.role = 'super_admin' order by a.created_at limit 1));
  if maker is null then return 0; end if;
  for t in select * from clinic_finance.nurse_contract_template where active and valid_to >= today order by scope loop
    continue when exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p.code and c.service_scope = t.scope
                           and (c.status in ('active', 'pending') and c.valid_to >= today or c.status = 'rejected' or c.ended_at is not null));
    pl := jsonb_build_object('doctor_key', p.code, 'doctor_name', p.full_name, 'scope', t.scope, 'from', today, 'to', t.valid_to,
      'fee_kind', t.fee_kind, 'rate', t.rate, 'basis', t.basis, 'base_scope', t.base_scope, 'deduction', t.deduction,
      'refund_policy', t.refund_policy, 'reference', t.reference,
      'note', 'تلقائي لممرض/ة جديد — قرار المالك 2026-12-04 «واي ممرض جديد يتعمل له نفس التفاصيل دي اوتوماتيك»');
    insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction,
      refund_policy, reference, payload, created_by, token, status, fee_kind)
    values (p.code, p.full_name, t.scope, today, t.valid_to, t.rate, t.basis, t.base_scope, t.deduction, t.refund_policy, t.reference,
      pl, maker, gen_random_uuid(), 'pending', t.fee_kind);
    n := n + 1; filed := filed || t.scope;
  end loop;
  if n > 0 then
    insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (maker, 'nurse_contracts_auto', p.id, jsonb_build_object('person', p.code, 'scopes', to_jsonb(filed), 'count', n));
  end if;
  return n;
end $function$;
do $$ begin
  if (select md5(prosrc) from pg_proc where oid = 'clinic_finance.ensure_nurse_contracts(uuid,uuid)'::regprocedure) <> '37881b73460e75f768c576f3faa48598' then
    raise exception 'الاسترجاع مش مطابق'; end if;
end $$;
-- <<< rollback body <<<
do $r$ begin
  insert into hu_res(step, ok, detail) values ('rollback body: triggers + tables gone, template body back (md5 checked inside)',
    to_regclass('clinic_reception.home_unit_nurse') is null and not exists (select 1 from pg_trigger where tgname = 'home_unit_nurse_on_order'), '');
end $r$;

select n, step, ok, detail from hu_res order by n;
select case when bool_and(ok) and count(*) = 10 then 'VERDICT: PASS' else 'VERDICT: FAIL' end || ' (' || count(*) filter (where ok) || '/' || count(*) || ')' verdict from hu_res;
rollback;
