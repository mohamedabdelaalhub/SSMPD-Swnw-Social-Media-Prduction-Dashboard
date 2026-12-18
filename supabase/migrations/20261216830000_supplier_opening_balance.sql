-- «رصيد افتتاحي لمورد» — owner 2026-12-16 اعمله زي العينة (رصيد افتتاحي لمورد).
-- A supplier's OWN opening balance, on its own path (NOT the clinic-wide opening batch clinic_finance_manual_command 'opening' /
-- finance_one_opening, which stays untouched):
--   * request  (clinic_finance.allowed('create'): accountant, financial manager, general manager, super admin) — kind
--     'supplier_opening' in the existing clinic_finance.supplier_actions: supplier, direction «علينا للمورد» (payable) or
--     «لينا عند المورد» (receivable), positive amount, «لحد تاريخ» date (not in the future), document number (required), optional note.
--     Pending → nothing counts yet.
--   * review   (clinic_finance.allowed('review'), never the person who created it — enforced here, not only hidden on the screen):
--     approve → one supplier_events row (+amount payable / −amount receivable, so clinic_finance.supplier_balance and every statement
--     built on supplier_events see it) and one journal entry, source 'supplier_opening', source_id = the request (= the supplier):
--       payable    Dr 3199 «أرصدة افتتاحية تحت التسوية» / Cr 2111 «مستحقات الموردين»
--       receivable Dr 2111 / Cr 3199
--     reject  → status only, nothing posted.
--   * one per supplier: a second one is refused while one is pending or approved (unique index); a rejected one can be redone. A supplier
--     whose balance is already a 2111 line of the clinic-wide opening batch (pending or approved) is refused too (no double opening);
--     that check only READS the batch when its table exists.
--   * branch: suppliers are the default branch's (finance branch scope C / H2 empty them for a viewer who does not see it), so a request
--     or a review needs the default branch among the person's branches (sees-all roles always have it).
-- public.clinic_finance_supplier_command becomes a thin wrapper: 'supplier_opening' requests and reviews are handled here, EVERY other
-- action / kind goes to the previous function unchanged (moved to clinic_finance.supplier_command_pre_opening, body untouched).
-- Balance visibility (same sample): the suppliers list of the finance snapshot carried the balance only for reviewers (others saw
-- «للمراجع»); now also for whoever may create finance requests (the accountant). The base snapshot body changes by ONE condition.
-- Rollback: supabase/rollbacks/20261216830000_supplier_opening_balance.rollback.sql
-- Tests: tests/supplier-opening-balance-sql.cjs (PGlite), tests/supplier-opening-balance-dom.cjs, tests/supplier-opening-balance-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_supplier_command(text,jsonb,uuid)') is null or to_regclass('clinic_finance.supplier_actions') is null
     or to_regclass('clinic_finance.supplier_events') is null or to_regprocedure('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)') is null
     or to_regprocedure('clinic_finance.allowed(text)') is null or to_regprocedure('clinic_finance.require_access(text)') is null
     or to_regprocedure('clinic_finance.lock_day()') is null or to_regprocedure('clinic_finance.bank_snapshot_base(date,date,integer)') is null
     or to_regprocedure('public.default_branch_id()') is null or to_regprocedure('public.my_branch_ids()') is null then
    raise exception 'مكونات حسابات الموردين مش موجودة';
  end if;
  if not exists (select 1 from clinic_finance.accounts where code = '3199') or not exists (select 1 from clinic_finance.accounts where code = '2111') then
    raise exception 'الحساب 3199 أو 2111 مش موجود في الشجرة';
  end if;
end $$;

-- the new kind (existing kinds unchanged) + one pending/approved opening per supplier
alter table clinic_finance.supplier_actions drop constraint supplier_actions_kind_check;
alter table clinic_finance.supplier_actions add constraint supplier_actions_kind_check
  check (kind in ('supplier_payment','supplier_refund','supplier_return','patient_return','supplier_opening'));
create unique index supplier_one_opening on clinic_finance.supplier_actions(supplier_id)
  where kind = 'supplier_opening' and status in ('pending','approved');

-- the previous command, untouched, out of the public API
alter function public.clinic_finance_supplier_command(text,jsonb,uuid) set schema clinic_finance;
alter function clinic_finance.clinic_finance_supplier_command(text,jsonb,uuid) rename to supplier_command_pre_opening;
revoke all on function clinic_finance.supplier_command_pre_opening(text,jsonb,uuid) from public, anon, authenticated;

-- owner 2026-12-16 اعمله زي العينة (رصيد افتتاحي لمورد): may this person touch the suppliers' (default branch's) opening balances?
create function clinic_finance.supplier_opening_branch_ok() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.default_branch_id() is null or coalesce(public.default_branch_id() = any (public.my_branch_ids()), false) $$;
revoke all on function clinic_finance.supplier_opening_branch_ok() from public, anon, authenticated;

-- owner 2026-12-16 اعمله زي العينة (رصيد افتتاحي لمورد): the wrapper
create function public.clinic_finance_supplier_command(p_action text, p_payload jsonb, p_token uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  me uuid; r clinic_finance.supplier_actions%rowtype; v uuid; rid uuid; rkind text; sup uuid; amt numeric; dir text; asof date;
  ref text; approval boolean; sname text;
begin
  if p_action = 'request' and p_payload->>'kind' = 'supplier_opening' then
    perform clinic_finance.lock_day();
    me := clinic_finance.require_access('create');
    if not clinic_finance.supplier_opening_branch_ok() then raise exception 'أرصدة الموردين الافتتاحية للفرع الرئيسي بس' using errcode = '42501'; end if;
    select * into r from clinic_finance.supplier_actions where created_by = me and token = p_token;
    if found then
      if r.payload is distinct from p_payload then raise exception 'مفتاح طلب مختلف'; end if;
      return r.id;
    end if;
    begin sup := (p_payload->>'supplier_id')::uuid; exception when others then sup := null; end;
    begin amt := (p_payload->>'amount')::numeric; exception when others then amt := null; end;
    begin asof := (p_payload->>'as_of')::date; exception when others then asof := null; end;
    dir := p_payload->>'direction'; ref := trim(coalesce(p_payload->>'reference', ''));
    if sup is null or not exists (select 1 from public.inventory_suppliers where id = sup and active) then raise exception 'اختار المورد من القايمة'; end if;
    if dir is null or dir not in ('payable','receivable') then raise exception 'اختار الرصيد ده علينا للمورد ولا لينا عند المورد'; end if;
    if amt is null or amt::text in ('NaN','Infinity','-Infinity') or amt <= 0 or amt <> round(amt, 2) then raise exception 'المبلغ لازم يكون أكبر من صفر وبقرشين بالكتير'; end if;
    if asof is null or asof > (now() at time zone 'Africa/Cairo')::date then raise exception 'اكتب تاريخ الرصيد (مش بعد النهارده)'; end if;
    if length(ref) < 2 then raise exception 'اكتب رقم المستند (كشف حساب المورد أو فاتورة)'; end if;
    if exists (select 1 from clinic_finance.supplier_actions where supplier_id = sup and kind = 'supplier_opening' and status in ('pending','approved')) then
      raise exception 'المورد ده ليه رصيد افتتاحي متسجل أو مستني المراجعة — رصيد واحد بس لكل مورد';
    end if;
    if to_regclass('clinic_finance.manual_batches') is not null and exists (
         select 1 from clinic_finance.manual_batches b, jsonb_array_elements(case when jsonb_typeof(b.payload->'lines') = 'array' then b.payload->'lines' else '[]'::jsonb end) l
          where b.kind = 'opening' and b.status in ('pending','approved') and l->>'account' = '2111' and trim(coalesce(l->>'subject', '')) = sup::text) then
      raise exception 'رصيد المورد ده متسجل في القيد الافتتاحي العام — مينفعش يتسجل مرتين';
    end if;
    insert into clinic_finance.supplier_actions(kind, supplier_id, amount, reference, note, payload, created_by, token)
      values ('supplier_opening', sup, amt, ref, coalesce(nullif(trim(p_payload->>'note'), ''), 'رصيد افتتاحي'), p_payload, me, p_token)
      returning id into v;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'supplier_request', v, jsonb_build_object('note', p_payload->>'note', 'kind', 'supplier_opening'));
    return v;
  end if;

  if p_action = 'review' then
    begin rid := (p_payload->>'id')::uuid; exception when others then rid := null; end;
    select kind into rkind from clinic_finance.supplier_actions where id = rid;
    if rkind = 'supplier_opening' then
      perform clinic_finance.lock_day();
      me := clinic_finance.require_access('review');
      if not clinic_finance.supplier_opening_branch_ok() then raise exception 'أرصدة الموردين الافتتاحية للفرع الرئيسي بس' using errcode = '42501'; end if;
      select * into r from clinic_finance.supplier_actions where id = rid for update;
      begin approval := (p_payload->>'approve')::boolean; exception when others then approval := null; end;
      if r.created_by = me then raise exception 'مينفعش تعتمد الرصيد اللي انت سجلته — لازم شخص تاني' using errcode = '42501'; end if;
      if r.status <> 'pending' or approval is null or length(trim(coalesce(p_payload->>'note', ''))) < 3 then
        raise exception 'الطلب غير متاح أو لا يمكنك اعتماد طلبك';
      end if;
      if approval then
        dir := r.payload->>'direction';
        select name into sname from public.inventory_suppliers where id = r.supplier_id and active;
        if sname is null then raise exception 'المورد غير موجود أو غير نشط'; end if;
        if dir not in ('payable','receivable') then raise exception 'اتجاه الرصيد غير صالح'; end if;
        insert into clinic_finance.supplier_events(supplier_id, amount, description)
          values (r.supplier_id, case when dir = 'payable' then r.amount else -r.amount end, 'رصيد افتتاحي — ' || r.reference);
        perform clinic_finance.post('supplier_opening', r.id,
          'رصيد افتتاحي لمورد — ' || sname || ' — ' || r.reference || ' (لحد ' || coalesce(r.payload->>'as_of', '') || ')',
          null, case when dir = 'payable' then '3199' else '2111' end, case when dir = 'payable' then '2111' else '3199' end, r.amount);
      end if;
      update clinic_finance.supplier_actions set status = case when approval then 'approved' else 'rejected' end, reviewed_by = me,
             reviewed_at = now(), review_note = p_payload->>'note'
       where id = r.id;
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'supplier_review', r.id, jsonb_build_object('note', p_payload->>'note'));
      return r.id;
    end if;
  end if;

  return clinic_finance.supplier_command_pre_opening(p_action, p_payload, p_token);
end $$;
revoke all on function public.clinic_finance_supplier_command(text,jsonb,uuid) from public, anon;
grant execute on function public.clinic_finance_supplier_command(text,jsonb,uuid) to authenticated;

-- owner 2026-12-16 اعمله زي العينة (رصيد افتتاحي لمورد): the accountant sees each supplier's balance (was «للمراجع»)
do $$
declare
  d text := pg_get_functiondef('clinic_finance.bank_snapshot_base(date,date,integer)'::regprocedure);
  a text := $s$'suppliers',case when reviewer then($s$;
  b text := $s$'suppliers',case when reviewer or clinic_finance.allowed('create') then($s$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'clinic_finance.bank_snapshot_base اتغيّرت عن النص المتوقع'; end if;
  execute replace(d, a, b);
end $$;

commit;
