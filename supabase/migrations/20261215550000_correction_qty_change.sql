-- «تعديل عدد الجلسات» in the accountant's «بلاغات الغلطات» (owner 2026-12-15 «وأقدر أعدل عدد الجلسات», part 2 of 3; main 9 design:
-- «qty down = existing credit_note, qty up = late_add of the delta»). NO new money path and NO new request kind:
--   · fewer sessions (e.g. 3 → 2): the request filed is the existing «تخفيض السعر» (credit_note) on that line's invoice for
--     (patient share ÷ quantity) × the difference — doctor fee, patient credit / refund and approval exactly as credit_note today;
--   · more sessions (e.g. 2 → 3): the request filed is «خدمة اتاخدت ونُسيت» (late_add, mig 20261215540000) for the difference, same service
--     and same doctor, «اتعملت مرة تانية» set — approval posts nothing; the reception re-opens the visit and executes the extra sessions.
-- The underlying request carries a marker payload.qty_change {invoice, from, to} so a second change on the same line starts from the
-- corrected count. The order row itself is not edited (history stays as executed).
-- Wraps public.clinic_finance_corrections once more (→ clinic_reception.corrections_before_qty_change): 'context' adds qty_lines,
-- 'impact' / 'prepare' handle correction = 'qty_change'; everything else is passed through unchanged. Nothing removed.
-- Requires 20261215540000. Rollback: supabase/rollbacks/20261215550000_correction_qty_change.rollback.sql. Live dry-run:
-- tests/correction-qty-change-live-rollback.sql.
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.corrections_before_late_add(text,jsonb,uuid)') is null then raise exception 'طبّق «خدمة اتاخدت ونُسيت» (20261215540000) الأول'; end if;
  if to_regprocedure('clinic_reception.corrections_before_qty_change(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the effective session count of a service line: executed quantity minus every approved / pending «fewer sessions» on its invoice
create function clinic_reception.qty_effective(p_invoice uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select o.quantity - coalesce((select sum((q.payload->'qty_change'->>'from')::numeric - (q.payload->'qty_change'->>'to')::numeric)
                                  from clinic_reception.requests q
                                 where q.kind = 'credit_note' and q.subject_id = i.id and q.status in ('pending', 'approved') and q.payload ? 'qty_change'), 0)
    from clinic_reception.invoices i join clinic_reception.orders o on o.id = i.order_id where i.id = p_invoice
$$;
revoke all on function clinic_reception.qty_effective(uuid) from public, anon, authenticated;

-- what is left of a service line's patient share after earlier approved credit_note / service_void
create function clinic_reception.qty_remaining(p_invoice uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select i.amount - coalesce(i.payer_amount, 0)
         - coalesce((select sum(q.amount) from clinic_reception.requests q where q.kind in ('credit_note', 'service_void') and q.subject_id = i.id and q.status = 'approved'), 0)
    from clinic_reception.invoices i where i.id = p_invoice
$$;
revoke all on function clinic_reception.qty_remaining(uuid) from public, anon, authenticated;

alter function public.clinic_finance_corrections(text, jsonb, uuid) rename to corrections_before_qty_change;
alter function public.corrections_before_qty_change(text, jsonb, uuid) set schema clinic_reception;
revoke all on function clinic_reception.corrections_before_qty_change(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_corrections(p_action text, p_payload jsonb default '{}', p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- correction_qty_change wrapper
declare p jsonb := coalesce(p_payload, '{}'); e clinic_reception.error_reports%rowtype; i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype;
        r jsonb; cur numeric; tgt numeric; remain numeric; payer boolean; q2 jsonb; rid uuid;
begin
  if p_action = 'context' then
    r := clinic_reception.corrections_before_qty_change(p_action, p_payload, p_token);
    select * into e from clinic_reception.error_reports where id = nullif(p->>'id', '')::uuid;
    if not found then return r; end if;
    return r || jsonb_build_object('qty_lines', coalesce((select jsonb_agg(jsonb_build_object('id', ii.id, 'description', ii.description,
             'quantity', trim_scale(clinic_reception.qty_effective(ii.id)), 'unit', round(clinic_reception.qty_remaining(ii.id) / nullif(clinic_reception.qty_effective(ii.id), 0), 2),
             'doctor', (select pr.name from clinic_reception.providers pr where pr.id = oo.provider_id),
             'pending', exists (select 1 from clinic_reception.requests q where q.subject_id = ii.id and q.kind in ('credit_note', 'service_void') and q.status = 'pending')
                     or exists (select 1 from clinic_reception.late_adds la where la.visit_id = oo.visit_id and la.service_id = oo.service_id and la.status in ('pending', 'approved', 'reopened')))
             order by ii.created_at, ii.id)
        from clinic_reception.invoices ii join clinic_reception.orders oo on oo.id = ii.order_id
       where ii.workspace_id = e.workspace_id and ii.visit_id = e.visit_id and ii.kind = 'service' and oo.status = 'completed' and oo.entitlement_id is null
         and coalesce(ii.payer_amount, 0) = 0), '[]'::jsonb));
  end if;
  if p_action not in ('impact', 'prepare') or coalesce(p->>'correction', '') <> 'qty_change' then
    return clinic_reception.corrections_before_qty_change(p_action, p_payload, p_token);
  end if;
  select * into e from clinic_reception.error_reports where id = nullif(p->>'id', '')::uuid;
  if not found then raise exception 'البلاغ مش موجود'; end if;
  perform clinic_reception.access(e.workspace_id, 'view');
  select * into i from clinic_reception.invoices where id = nullif(p->>'subject_id', '')::uuid and workspace_id = e.workspace_id and visit_id = e.visit_id and kind = 'service';
  if not found then raise exception 'اختار الخدمة من الزيارة'; end if;
  -- two accountants filing on the same line: one at a time (the preview does not lock — Finance 5 note)
  if p_action = 'prepare' then perform 1 from clinic_reception.invoices where id = i.id for update; end if;
  select * into o from clinic_reception.orders where id = i.order_id;
  if not found or o.status <> 'completed' then raise exception 'الخدمة دي ما اتنفذتش'; end if;
  if o.entitlement_id is not null then raise exception 'جلسة باقة — اتعامل من الباقة'; end if;
  -- Finance 5: an insurer / approval-case line → the claim would still bill the old count
  payer := coalesce(i.payer_amount, 0) > 0;
  if not payer and to_regclass('clinic_reception.approval_cases') is not null then
    execute 'select exists (select 1 from clinic_reception.approval_cases c where c.order_id = $1 and c.status <> ''cancelled'')' into payer using o.id;
  end if;
  if payer then raise exception 'خدمة عليها شركة — تعديل العدد من مطالبة الشركة'; end if;
  -- no stacking: a pending price / void correction on the line, or an open «خدمة اتاخدت ونُسيت» of that service on the visit
  if exists (select 1 from clinic_reception.requests q where q.subject_id = i.id and q.kind in ('credit_note', 'service_void') and q.status = 'pending')
     or exists (select 1 from clinic_reception.late_adds la where la.visit_id = o.visit_id and la.service_id = o.service_id and la.status in ('pending', 'approved', 'reopened')) then
    raise exception 'الخدمة دي عليها تعديل لسه ما خلصش — استنى اعتماده الأول'; end if;
  cur := clinic_reception.qty_effective(i.id);
  if cur <> trunc(cur) then raise exception 'العدد المسجّل مش رقم صحيح (%) — عدّله من «تخفيض السعر»', trim_scale(cur); end if;
  cur := trunc(cur);                                                               -- orders.quantity is numeric(14,3): 3.000 → 3 in texts / markers
  tgt := case when btrim(coalesce(p->>'qty_to', '')) ~ '^[0-9]{1,3}$' then btrim(p->>'qty_to')::numeric end;
  if tgt is null or tgt < 1 or tgt > 50 then raise exception 'اكتب العدد الصح (من 1 لـ 50) — لو الخدمة كلها غلط استخدم «إلغاء الخدمة»'; end if;
  if tgt = cur then raise exception 'العدد الصح زي المسجّل (%)', cur; end if;
  if tgt < cur then
    -- what is left of the line after earlier approved credits, for the sessions still counted; rounded ONCE (Finance 5)
    remain := clinic_reception.qty_remaining(i.id);
    if remain <= 0 then raise exception 'الخدمة دي اتخصمت بالكامل قبل كده'; end if;
    q2 := p || jsonb_build_object('correction', 'credit_note', 'amount', round(remain * (cur - tgt) / cur, 2)::text);
  else
    q2 := p || jsonb_build_object('correction', 'late_add', 'subject_id', o.service_id, 'qty', (tgt - cur)::int::text, 'provider_id', o.provider_id, 'again', 'true');
  end if;
  if p_action = 'prepare' then
    if not (clinic_finance.allowed('create') or public.has_role('general_manager') or public.has_role('super_admin')) then
      raise exception 'مش مسموح لك تعمل تعديل — محتاج صلاحية إضافة في الحسابات' using errcode = '42501'; end if;
    q2 := q2 || jsonb_build_object('reason', 'عدد الجلسات ' || cur || ' ← ' || tgt || ': ' || btrim(coalesce(p->>'reason', '')));
  end if;
  r := clinic_reception.corrections_before_qty_change(p_action, q2, p_token);
  if p_action = 'impact' then
    return r || jsonb_build_object('qty_from', cur, 'qty_to', tgt, 'via', q2->>'correction',
      'lines', jsonb_build_array(jsonb_build_object('key', 'qty', 'label', 'عدد الجلسات (' || i.description || ')', 'before', cur::text, 'after', tgt::text,
                 'note', cur::text || ' ← ' || tgt::text || case when tgt < cur then ' — الفرق بيرجع للمريض بـ«تخفيض السعر»' else ' — الزيادة بيضيفها الاستقبال بعد الاعتماد' end))
               || coalesce(r->'lines', '[]'::jsonb)
               || case when tgt < cur then jsonb_build_array(jsonb_build_object('key', 'stock', 'label', 'المستلزمات',
                    'note', 'المستلزمات والمخزن مش بيرجعوا — لو الجلسة ما اتعملتش فعلاً اعمل تسوية مخزن')) else '[]'::jsonb end);
  end if;
  rid := nullif(r->>'correction_id', '')::uuid;
  if rid is not null then
    update clinic_reception.requests set payload = payload || jsonb_build_object('qty_change', jsonb_build_object('invoice', i.id, 'from', cur, 'to', tgt)) where id = rid;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (e.workspace_id, public.my_admin_id(), 'correction_qty_change', e.appointment_id,
              jsonb_build_object('report', e.id, 'invoice', i.id, 'from', cur, 'to', tgt, 'via', q2->>'correction', 'request', rid));
  end if;
  return r || jsonb_build_object('qty_from', cur, 'qty_to', tgt, 'via', q2->>'correction');
end $$;
revoke all on function public.clinic_finance_corrections(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_corrections(text, jsonb, uuid) to authenticated;

commit;
