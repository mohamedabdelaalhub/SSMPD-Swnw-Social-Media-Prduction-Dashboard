-- Live dry-run for 20261205360000_nurse_fee_follows_correction.sql. ONE transaction ending in ROLLBACK, run as postgres. Calls run in an
-- authenticated window as the REAL general manager (allowed to correct the performer; there is no active primary head_nursing account) and
-- a reception account (refused). Fixture = the latest completed home-visit order NUR-F61284 (on «وضاحة الشيخ الحاج», fee 30) and the nurse
-- «شهد مختار» (her own provider + an active NUR-F61284 20% contract). Nothing is kept. Expected VERDICT: PASS (13/13).
begin;
select set_config('rr_live.in_txn', 'yes', true);
create temp table rr_res(n serial, step text, ok boolean, detail text);
grant select, insert on rr_res to authenticated; grant usage on sequence rr_res_n_seq to authenticated;
do $p$ begin if current_setting('rr_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if; end $p$;

-- >>> migration body >>>

set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_set_performer(uuid,uuid,uuid,text)') is null or to_regprocedure('clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null
     or to_regprocedure('clinic_reception.home_nurse_provider(uuid,uuid)') is null or to_regprocedure('clinic_finance.doctor_contract_for_service(text,text,text,text,date)') is null
     or to_regclass('clinic_finance.desk_payout_rx') is null then raise exception 'مكونات الأتعاب / المنفّذ مش موجودة'; end if;
  if to_regprocedure('clinic_reception.set_performer_before_reroute(uuid,uuid,uuid,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.clinic_reception_set_performer(uuid,uuid,uuid,text)'::regprocedure) <> '608741e39884e1de819fae65489e9e1e' then
    raise exception 'clinic_reception_set_performer اتغيرت على السيرفر — راجع قبل التطبيق'; end if;
end $$;

create table clinic_reception.fee_reroutes(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null, order_id uuid not null, invoice_id uuid,
  from_provider uuid, to_provider uuid, from_key text, to_key text,
  from_rate numeric, to_rate numeric, moved numeric not null default 0, paid_part numeric not null default 0, new_fee numeric not null default 0,
  status text not null check (status in ('moved', 'skipped')), note text,
  actor_id uuid, reason text, created_at timestamptz not null default now());
create index fee_reroutes_order on clinic_reception.fee_reroutes(order_id);
alter table clinic_reception.fee_reroutes enable row level security;
revoke all on clinic_reception.fee_reroutes from public, anon, authenticated;

-- is this HR code a nurse who may earn on day D?
create function clinic_reception.nurse_key_ok(p_key text, p_day date) returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_people.people p join public.admins a on a.id = p.admin_id
    where (p.code = p_key or p.doctor_key = p_key) and coalesce(p.kind, '') <> 'unclassified'
      and (p.status = 'ended' or a.active)   -- HR review 2026-12-05: an ended nurse's login is often switched off; her last day still pays
      and ((p.status in ('active', 'on_leave') and (p.end_date is null or p.end_date >= p_day)) or (p.status = 'ended' and p.end_date >= p_day))
      and (a.role in ('nursing', 'head_nursing') or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('nursing', 'head_nursing'))))
$$;
revoke all on function clinic_reception.nurse_key_ok(text, date) from public, anon, authenticated;

create function clinic_reception.fee_reroute(p_order uuid, p_reason text) returns jsonb language plpgsql security definer
set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; pa clinic_reception.providers%rowtype; inv uuid; d date; svc record; nb record; cb clinic_finance.doctor_contracts%rowtype;
  rate_a numeric; moved numeric; paid numeric; unpaid numeric; fee_b numeric; rid uuid := gen_random_uuid(); dims jsonb; me uuid := public.my_admin_id();
  skip text;
begin
  select * into o from clinic_reception.orders where id = p_order for update;
  select * into pa from clinic_reception.providers where id = o.provider_id;
  d := (coalesce(o.completed_at, now()) at time zone 'Africa/Cairo')::date;
  if pa.doctor_key is null or not clinic_reception.nurse_key_ok(pa.doctor_key, d) then return null; end if;   -- not a nurse provider: nothing to do
  select i.id into inv from clinic_reception.invoices i where i.order_id = o.id;
  select * into nb from clinic_reception.home_nurse_provider(o.workspace_id, o.performed_by);
  select s.department into svc from clinic_reception.services s where s.workspace_id = o.workspace_id and s.code = o.snapshot->>'code' limit 1;
  select coalesce(sum(l.credit - l.debit), 0) into moved from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
   where j.workspace_id = o.workspace_id and j.dimensions->>'provider_id' = pa.id::text and j.dimensions->>'invoice_id' = inv::text
     and j.source not in ('doctor_payout', 'doctor_receivable_offset');
  select g.rate into rate_a from clinic_reception.doctor_agreements g where g.id = o.agreement_id;
  if nb.provider_id is null then skip := 'المنفّذ الجديد مالوش حساب مقدّم خدمة بكوده';
  elsif nb.provider_id = pa.id then skip := 'نفس الممرض/ة';
  elsif not clinic_reception.nurse_key_ok(nb.nurse_key, d) then skip := 'المنفّذ الجديد مش ممرض/ة نشط/ة يوم الخدمة';
  elsif inv is null then skip := 'الخدمة مالهاش فاتورة';
  elsif moved <= 0 then skip := 'مفيش نسبة باقية على الفاتورة دي';
  elsif coalesce(rate_a, 0) <= 0 then skip := 'نسبة المنفّذ القديم صفر';
  else
    select * into cb from clinic_finance.doctor_contract_for_service(nb.nurse_key, o.snapshot->>'code', nullif(btrim(coalesce(o.snapshot->>'name', '')), ''), svc.department, d) limit 1;
    if cb.id is null or cb.fee_kind = 'fixed' then skip := 'المنفّذ الجديد مالوش عقد نسبة على الخدمة دي'; end if;
  end if;
  if skip is not null then
    insert into clinic_reception.fee_reroutes(id, workspace_id, order_id, invoice_id, from_provider, to_provider, from_key, to_key, from_rate, moved, status, note, actor_id, reason)
    values (rid, o.workspace_id, o.id, inv, pa.id, nb.provider_id, pa.doctor_key, nb.nurse_key, rate_a, 0, 'skipped', skip, me, p_reason);
    return jsonb_build_object('fee', 'skipped', 'note', skip);
  end if;
  select least(moved, coalesce(sum(x.fee), 0)) into paid from clinic_finance.desk_payout_rx x join clinic_finance.doctor_payouts p on p.id = x.payout_id
   where x.rx_invoice_id = inv and x.doctor_key = pa.doctor_key and p.status in ('pending', 'approved');
  unpaid := moved - paid; fee_b := round(moved * cb.rate / rate_a, 2);
  -- same dimensions as the order's own fee entry (patient / visit / department / invoice …), provider swapped per line
  select j.dimensions into dims from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = 'doctor_fee' and j.source_id = o.id;
  dims := coalesce(dims, jsonb_build_object('order_id', o.id, 'visit_id', o.visit_id, 'invoice_id', inv, 'department', svc.department)) - 'provider_id' || jsonb_build_object('reroute_id', rid, 'invoice_id', inv, 'order_id', o.id);
  if unpaid > 0 then perform clinic_reception.post(o.workspace_id, 'doctor_fee_reroute_out', rid, 'نقل نسبة خدمة لمنفّذ تاني بعد التصحيح', '2120', '5111', unpaid, dims || jsonb_build_object('provider_id', pa.id)); end if;
  if paid > 0 then perform clinic_reception.post(o.workspace_id, 'doctor_fee_reroute_paid', rid, 'مبلغ على الممرض/ة: نسبة اتصرفت قبل تصحيح المنفّذ', '1194', '5111', paid, dims || jsonb_build_object('provider_id', pa.id)); end if;
  if fee_b > 0 then perform clinic_reception.post(o.workspace_id, 'doctor_fee_reroute_in', rid, 'نسبة خدمة للمنفّذ الصحيح بعد التصحيح', '5111', '2120', fee_b, dims || jsonb_build_object('provider_id', nb.provider_id)); end if;
  update clinic_reception.orders set provider_id = nb.provider_id, doctor_fee = fee_b where id = o.id;
  insert into clinic_reception.fee_reroutes(id, workspace_id, order_id, invoice_id, from_provider, to_provider, from_key, to_key, from_rate, to_rate, moved, paid_part, new_fee, status, actor_id, reason)
  values (rid, o.workspace_id, o.id, inv, pa.id, nb.provider_id, pa.doctor_key, nb.nurse_key, rate_a, cb.rate, moved, paid, fee_b, 'moved', me, p_reason);
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  values (o.workspace_id, me, 'fee_reroute', o.id, jsonb_build_object('from_key', pa.doctor_key, 'to_key', nb.nurse_key, 'moved', moved, 'paid_part', paid, 'new_fee', fee_b, 'reroute_id', rid, 'reason', p_reason));
  return jsonb_build_object('fee', 'moved', 'moved', moved, 'paid_part', paid, 'new_fee', fee_b);
end $$;
revoke all on function clinic_reception.fee_reroute(uuid, text) from public, anon, authenticated;

alter function public.clinic_reception_set_performer(uuid, uuid, uuid, text) rename to set_performer_before_reroute;
alter function public.set_performer_before_reroute(uuid, uuid, uuid, text) set schema clinic_reception;
revoke all on function clinic_reception.set_performer_before_reroute(uuid, uuid, uuid, text) from public, anon, authenticated;

create function public.clinic_reception_set_performer(p_workspace uuid, p_order uuid, p_performer uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; f jsonb;
begin
  r := clinic_reception.set_performer_before_reroute(p_workspace, p_order, p_performer, p_reason);
  if coalesce((r->>'unchanged')::boolean, false) then return r; end if;
  f := clinic_reception.fee_reroute(p_order, btrim(coalesce(p_reason, '')));
  return r || coalesce(f, '{}'::jsonb);
end $$;
revoke all on function public.clinic_reception_set_performer(uuid, uuid, uuid, text) from public, anon;
grant execute on function public.clinic_reception_set_performer(uuid, uuid, uuid, text) to authenticated;

-- <<< migration body <<<

create temp table rr_fx as
select o.id oid, o.workspace_id ws, o.provider_id pa, o.doctor_fee fee0, i.id inv,
       (select pr.id from clinic_reception.providers pr where pr.workspace_id = o.workspace_id and pr.doctor_key = 'EMP-000003' and pr.active limit 1) pb,
       (select a.id from clinic_people.people p join public.admins a on a.id = p.admin_id where p.code = 'EMP-000001') nurse_a,
       (select a.id from clinic_people.people p join public.admins a on a.id = p.admin_id where p.code = 'EMP-000003') nurse_b
  from clinic_reception.orders o join clinic_reception.invoices i on i.order_id = o.id
 where o.status = 'completed' and o.snapshot->>'code' = 'NUR-F61284' and o.provider_id = (select id from clinic_reception.providers where doctor_key = 'EMP-000001' and active limit 1)
 order by o.completed_at desc limit 1;
grant select on rr_fx to authenticated;

do $t$
declare fx record; gm uuid := (select user_id from public.admins where active and role = 'general_manager' order by created_at limit 1);
  rc uuid := (select a.user_id from public.admins a where a.active and a.role = 'reception' and a.user_id is not null and not exists (select 1 from public.admin_extra_roles xr where xr.admin_id = a.id and xr.role in ('super_admin', 'general_manager', 'financial_manager', 'head_nursing', 'accountant')) order by a.created_at limit 1);
  r jsonb; e text; ok boolean; ha numeric; hb numeric; debt numeric; pay uuid := gen_random_uuid();
  held numeric;
begin
  select * into fx from rr_fx; if fx.oid is null then raise exception 'مفيش زيارة منزلية متنفذة للتجربة'; end if;
  insert into rr_res(step, ok, detail) values ('fixture: home order on nurse A with fee', fx.fee0 > 0 and fx.pb is not null and fx.nurse_b is not null, fx.fee0::text);
  -- what A holds on that invoice before
  select coalesce(sum(l.credit - l.debit), 0) into held from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
   where j.dimensions->>'provider_id' = fx.pa::text and j.dimensions->>'invoice_id' = fx.inv::text and j.source not in ('doctor_payout', 'doctor_receivable_offset');
  -- reception cannot correct
  perform set_config('request.jwt.claims', json_build_object('sub', rc, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rc::text, true);
  execute 'set local role authenticated'; ok := false; e := null;
  begin perform public.clinic_reception_set_performer(fx.ws, fx.oid, fx.nurse_b, 'تجربة'); exception when others then ok := sqlstate = '42501'; e := left(sqlerrm, 80); end;
  execute 'reset role';
  insert into rr_res(step, ok, detail) values ('reception refused', ok, coalesce(e, 'ALLOWED'));
  -- GM corrects A → B (not paid): share moves
  perform set_config('request.jwt.claims', json_build_object('sub', gm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', gm::text, true);
  execute 'set local role authenticated'; e := null;
  begin r := public.clinic_reception_set_performer(fx.ws, fx.oid, fx.nurse_b, 'تجربة تصحيح المنفّذ'); exception when others then e := sqlstate || ' ' || left(sqlerrm, 120); end;
  execute 'reset role';
  insert into rr_res(step, ok, detail) values ('correction A→B returns fee moved', e is null and r->>'fee' = 'moved', coalesce(e, r::text));
  select coalesce(sum(l.credit - l.debit), 0) into ha from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
   where j.dimensions->>'provider_id' = fx.pa::text and j.dimensions->>'invoice_id' = fx.inv::text and j.source not in ('doctor_payout', 'doctor_receivable_offset');
  select coalesce(sum(l.credit - l.debit), 0) into hb from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
   where j.dimensions->>'provider_id' = fx.pb::text and j.dimensions->>'invoice_id' = fx.inv::text;
  insert into rr_res(step, ok, detail) values ('A holds 0 on the invoice, B holds the share (same 20%)', ha = 0 and hb = held, ha || ' / ' || hb || ' / was ' || held);
  insert into rr_res(step, ok, detail) values ('order now on B with the new fee', (select provider_id = fx.pb and doctor_fee = held from clinic_reception.orders where id = fx.oid), '');
  insert into rr_res(step, ok, detail) values ('audit fee_reroute + fee_reroutes row', exists (select 1 from clinic_reception.audit where action = 'fee_reroute' and entity_id = fx.oid)
    and exists (select 1 from clinic_reception.fee_reroutes where order_id = fx.oid and status = 'moved' and paid_part = 0), '');
  insert into rr_res(step, ok, detail) values ('B''s «صرف الحساب» list shows the invoice', exists (select 1 from clinic_finance.desk_rx_fees('EMP-000003') x where x.invoice_id = fx.inv), '');
  insert into rr_res(step, ok, detail) values ('A''s list no longer shows it', not exists (select 1 from clinic_finance.desk_rx_fees('EMP-000001') x where x.invoice_id = fx.inv), '');
  -- B gets paid for it (fixture payout), then GM corrects back B → A: B owes it (1194), A gets the share
  insert into clinic_finance.doctor_payouts(id, doctor_key, gross, withheld, method, reference, period_from, period_to, payload, created_by, token, status)
  values (pay, 'EMP-000003', held, 0, 'bank', 'تجربة', date_trunc('month', now())::date, (date_trunc('month', now()) + interval '1 month - 1 day')::date, '{}',
          (select id from public.admins where user_id = gm), gen_random_uuid(), 'approved');
  insert into clinic_finance.desk_payout_rx(payout_id, rx_invoice_id, doctor_key, fee) values (pay, fx.inv, 'EMP-000003', held);
  select clinic_reception.balance(fx.ws, '1194', 'provider_id', fx.pb::text) into debt;
  execute 'set local role authenticated'; e := null;
  begin r := public.clinic_reception_set_performer(fx.ws, fx.oid, fx.nurse_a, 'تجربة رجوع'); exception when others then e := sqlstate || ' ' || left(sqlerrm, 120); end;
  execute 'reset role';
  insert into rr_res(step, ok, detail) values ('correction back after payout: paid part = share', e is null and r->>'fee' = 'moved' and (r->>'paid_part')::numeric = held, coalesce(e, r::text));
  insert into rr_res(step, ok, detail) values ('B now owes it on 1194', clinic_reception.balance(fx.ws, '1194', 'provider_id', fx.pb::text) - debt = held, (clinic_reception.balance(fx.ws, '1194', 'provider_id', fx.pb::text) - debt)::text);
  insert into rr_res(step, ok, detail) values ('order back on A', (select provider_id = fx.pa from clinic_reception.orders where id = fx.oid), '');
  -- same performer again → unchanged, nothing posted
  execute 'set local role authenticated';
  r := public.clinic_reception_set_performer(fx.ws, fx.oid, fx.nurse_a, 'نفس المنفّذ');
  execute 'reset role';
  insert into rr_res(step, ok, detail) values ('same performer: unchanged, no new reroute', coalesce((r->>'unchanged')::boolean, false) and (select count(*) from clinic_reception.fee_reroutes where order_id = fx.oid) = 2, r::text);
end $t$;

-- >>> rollback body >>>

drop function public.clinic_reception_set_performer(uuid, uuid, uuid, text);
alter function clinic_reception.set_performer_before_reroute(uuid, uuid, uuid, text) set schema public;
alter function public.set_performer_before_reroute(uuid, uuid, uuid, text) rename to clinic_reception_set_performer;
revoke all on function public.clinic_reception_set_performer(uuid, uuid, uuid, text) from public, anon;
grant execute on function public.clinic_reception_set_performer(uuid, uuid, uuid, text) to authenticated;
drop function clinic_reception.fee_reroute(uuid, text);
drop function clinic_reception.nurse_key_ok(text, date);
drop table clinic_reception.fee_reroutes;
do $$ begin
  if (select md5(prosrc) from pg_proc where oid = 'public.clinic_reception_set_performer(uuid,uuid,uuid,text)'::regprocedure) <> '608741e39884e1de819fae65489e9e1e' then
    raise exception 'الاسترجاع مش مطابق'; end if;
end $$;
-- <<< rollback body <<<
do $r$ begin
  insert into rr_res(step, ok, detail) values ('rollback body: wrapper gone, original back (md5 checked inside)', to_regprocedure('clinic_reception.set_performer_before_reroute(uuid,uuid,uuid,text)') is null
    and to_regclass('clinic_reception.fee_reroutes') is null, '');
end $r$;

select n, step, ok, detail from rr_res order by n;
select case when bool_and(ok) and count(*) = 13 then 'VERDICT: PASS' else 'VERDICT: FAIL' end || ' (' || count(*) filter (where ok) || '/' || count(*) || ')' verdict from rr_res;
rollback;
