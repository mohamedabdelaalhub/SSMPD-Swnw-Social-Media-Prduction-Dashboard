-- Owner 2026-12-04 (relayed by main chat 7), verbatim: «يتحسب النسبة للممرض الجديد اللي اتحط في التصحيح».
-- A home-nursing order is executed on the NURSE's own reception provider (doctor_key = her HR code), so her 20% is the normal doctor_fee
-- (5111 → 2120, dimensions provider_id + invoice_id). When head nursing / management corrects «مين نفّذ الخدمة» with
-- public.clinic_reception_set_performer, the share now moves to the NEW nurse:
--   * moved = what the OLD nurse still holds on that invoice (2120 by provider + invoice, excluding payouts and debt offsets);
--   * the NEW nurse's share = moved × her contract rate ÷ the old rate (her contract for that service on the order's business day, via
--     clinic_finance.doctor_contract_for_service — same resolution as execution);
--   * not yet paid → «doctor_fee_reroute_out» 2120 (old) → 5111;  already paid (a pending / approved payout covers that invoice) →
--     «doctor_fee_reroute_paid» 1194 (old nurse owes it) → 5111, so the existing offset nets it off her next doctor_fee (owner option B);
--   * «doctor_fee_reroute_in» 5111 → 2120 (new nurse's provider), same invoice / order dimensions, so her balance, «صرف الحساب» and
--     «صرف مستحقات بالفواتير» pick it up unchanged;
--   * the order now points to the new nurse's provider and fee (later credit notes / voids reverse against HER), one row in
--     clinic_reception.fee_reroutes and one clinic_reception.audit row 'fee_reroute'.
-- Only for orders whose provider is a NURSE (HR person with role nursing / head_nursing, primary or extra). The «التمريض» unit (0%) and
-- doctors are untouched. The correction itself never fails because of money: no provider / no contract / nothing to move → the performer
-- is still corrected and the reason is kept in fee_reroutes (status 'skipped') for finance.
-- HR end rule (HR chat 2026-12-04): eligible on the order's business day D when status in (active, on_leave) and (end_date null or ≥ D),
-- or status 'ended' with end_date ≥ D.
-- public.clinic_reception_set_performer is moved to clinic_reception.set_performer_before_reroute (md5-guarded) and wrapped.
-- Rollback: supabase/rollbacks/20261205360000_nurse_fee_follows_correction.rollback.sql. Live dry-run: tests/nurse-fee-follows-correction-live-rollback.sql
begin;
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

commit;
