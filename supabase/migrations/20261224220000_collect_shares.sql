-- «على المريض» و«على الجهة» before «تنفيذ» (owner 2026-12-24 «ابني التلاتة», picture 2): the collect screen shows both amounts, and a patient whose
-- share is 0 is not asked for an amount, a payment method or a shift.
--   1. clinic_reception.order_share(order): the two shares of one line, from the SAME calculation the invoice uses — a waiting line = the patient's
--      estimate (order_patient_estimate) and the entity's coverage from its quote; an executed line = its invoice (amount − payer_amount / payer_amount).
--   2. public.clinic_reception_arrival: 'due' also answers each line's payer / payer_mode / payer_name / package and the totals patient_total /
--      payer_total. A new read 'shares' answers the patient share of the waiting lines of up to 200 visits (the visit card and «خدمات مفتوحة عندك»
--      took the full price of a covered line before). Callers whose money is hidden (money_scope 'none') get neither. Nothing else changes in it.
--   3. public.clinic_reception_order_add_letter: «ضيف خدمة» → «أيوه، ليها جواب»: the SAME two commands (order_add, then order_payer with the letter) in
--      one step — a refused letter leaves no service behind — and the letter's photo is kept on the line's quote, where the older coverage path keeps its own.
-- Only reads are added to 'clinic_reception_arrival'; no price, coverage, posting, shift rule or right changes. «تنفيذ» never asked for a shift or an amount.
-- Rename-wrap: the live body is kept as clinic_reception.arrival_before_collect_share.
-- Rollback: supabase/rollbacks/20261224220000_collect_shares.rollback.sql — live dry-run: tests/collect-shares-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.arrival_before_collect_share(uuid,text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_arrival(uuid,text,jsonb)') is null or to_regprocedure('public.money_scope()') is null
     or to_regprocedure('clinic_reception.order_patient_estimate(uuid)') is null then raise exception 'طبّق التحصيل عند الوصول وفصل الأرقام الأول'; end if;
  if to_regclass('clinic_reception.entity_letters') is null or to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null then
    raise exception 'طبّق 20261222100000 (أنواع الجهات) الأول'; end if;
end $$;
-- >>> body >>>
create function clinic_reception.order_share(p_order uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object(
      'patient', case when o.status = 'ordered' then clinic_reception.order_patient_estimate(o.id) else coalesce(i.amount - i.payer_amount, 0) end,
      'payer', case when o.entitlement_id is not null then 0
                    when o.status = 'ordered' then coalesce(round(n.net * (q.snapshot->>'coverage')::numeric / 100, 2), 0)
                    else coalesce(i.payer_amount, 0) end,
      'payer_mode', case when q.order_id is not null and o.entitlement_id is null then coalesce(q.snapshot->>'payer_mode', 'contract') end,
      'payer_name', case when q.order_id is not null and o.entitlement_id is null then q.snapshot->>'entity_name' end,
      'package', o.entitlement_id is not null)
    from clinic_reception.orders o
    cross join lateral (select round(o.price * o.quantity, 2) - round(round(o.price * o.quantity, 2) * coalesce(o.discount, 0) / 100, 2) net) n
    left join clinic_reception.order_quotes q on q.order_id = o.id
    left join lateral (select x.amount, x.payer_amount from clinic_reception.invoices x where x.order_id = o.id order by x.created_at limit 1) i on true
   where o.id = p_order
$$;
revoke all on function clinic_reception.order_share(uuid) from public, anon, authenticated;

alter function public.clinic_reception_arrival(uuid, text, jsonb) rename to arrival_before_collect_share;
alter function public.arrival_before_collect_share(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.arrival_before_collect_share(uuid, text, jsonb) from public, anon, authenticated;

create function public.clinic_reception_arrival(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- collect_shares wrapper
declare r jsonb; ls jsonb; ids uuid[];
begin
  if p_action = 'shares' then
    perform clinic_reception.access(p_workspace, 'view');
    if public.money_scope() = 'none' then return jsonb_build_object('rows', '[]'::jsonb, 'money_hidden', true); end if;
    begin
      select array_agg(x::uuid) into ids from jsonb_array_elements_text(coalesce(p_payload->'visit_ids', '[]'::jsonb)) x;
    exception when others then ids := null; end;
    return jsonb_build_object('rows', coalesce((
      select jsonb_agg(jsonb_build_object('order_id', o.id, 'visit_id', o.visit_id) || clinic_reception.order_share(o.id))
        from clinic_reception.orders o where o.workspace_id = p_workspace and o.status = 'ordered' and o.visit_id = any(ids[1:200])), '[]'::jsonb));
  end if;
  r := clinic_reception.arrival_before_collect_share(p_workspace, p_action, p_payload);   -- access check first, unchanged
  if p_action <> 'due' or jsonb_typeof(r->'lines') is distinct from 'array' or r ? 'money_hidden' then return r; end if;
  select coalesce(jsonb_agg(x || coalesce(clinic_reception.order_share((x->>'order_id')::uuid), '{}'::jsonb) order by n), '[]'::jsonb) into ls
    from jsonb_array_elements(r->'lines') with ordinality t(x, n);
  return r || jsonb_build_object('lines', ls,
    'patient_total', coalesce((select sum((x->>'patient')::numeric) from jsonb_array_elements(ls) x), 0),
    'payer_total', coalesce((select sum((x->>'payer')::numeric) from jsonb_array_elements(ls) x), 0));
end $$;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;

create function public.clinic_reception_order_add_letter(p_workspace uuid, p_order jsonb, p_letter jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare a jsonb; b jsonb; proof text; has_file boolean; oid uuid;
begin
  perform clinic_reception.access(p_workspace, 'book');
  if p_token is null then raise exception 'طلب غير صالح'; end if;
  proof := btrim(coalesce(p_letter->>'payer_proof_path', ''));
  if length(proof) < 4 then raise exception 'ارفع صورة الجواب'; end if;
  if to_regclass('storage.objects') is not null then
    execute 'select exists (select 1 from storage.objects o where o.bucket_id = ''booking-discount-cards'' and o.name = $1)' into has_file using proof;
    if not has_file then raise exception 'ارفع صورة الجواب'; end if;
  end if;
  a := public.clinic_reception_command(p_workspace, 'order_add', p_order, md5(p_token::text || ':order')::uuid);
  oid := (a->>'id')::uuid;
  if oid is null then raise exception 'الخدمة ما اتضافتش — جرّب تاني'; end if;
  b := public.clinic_reception_command(p_workspace, 'order_payer',
         p_letter || jsonb_build_object('order_id', oid, 'payer_kind', 'contract', 'payer_mode', 'letter'), md5(p_token::text || ':letter')::uuid);
  -- one letter is for one service; the shared check lets a visit repeat its OWN number (to correct it), which here would cover a second service
  if exists (select 1 from clinic_reception.entity_letters l join clinic_reception.entity_letters x on x.appointment_id = l.appointment_id
       and x.entity_id = l.entity_id and x.mode = l.mode and x.doc_key = l.doc_key and x.id <> l.id and x.dropped_at is null
      where l.order_id = oid and l.dropped_at is null) then raise exception 'رقم الجواب ده مستخدم لخدمة تانية في نفس الزيارة'; end if;
  update clinic_reception.order_quotes q set snapshot = q.snapshot || jsonb_build_object('proof_path', proof)
   where q.order_id = oid and q.snapshot->>'proof_path' is distinct from proof;
  return a || b;
end $$;
revoke all on function public.clinic_reception_order_add_letter(uuid, jsonb, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_order_add_letter(uuid, jsonb, jsonb, uuid) to authenticated;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
