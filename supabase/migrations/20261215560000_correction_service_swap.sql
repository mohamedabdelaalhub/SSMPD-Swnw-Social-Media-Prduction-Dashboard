-- «تبديل الخدمة» in the accountant's «بلاغات الغلطات» (owner 2026-12-15 «عايز هنا أقدر أعدل الخدمة كمان», part 3 of 3; main 9 design:
-- «service_swap from the corrections window = file the existing #1441 'service_swap' request»). NO new money path and NO new request
-- kind: 'prepare' files exactly the request the reception's «تبديل خدمة بعد التنفيذ» files (public.clinic_reception_service_swap
-- 'request', same guards: executed, invoiced, not package / insurer, no pending request, not the same service), so it follows the same
-- chain — «اعتماد التشغيل» when the workspace has ops approvers, then the financial reviewer (maker ≠ checker; the owner when the visit is
-- older than 30 days) — and, on approval, the old service is cancelled through the existing service_void (what was paid becomes the
-- patient's credit) and the reception executes the new service from «تبديل خدمة بعد التنفيذ» → «طلباتي» → «نفّذ الخدمة الجديدة».
-- The report records correction_kind 'service_swap' (error_reports check + 'service_swap'; old text saved).
-- public.clinic_finance_corrections wrapped once more (→ clinic_reception.corrections_before_swap): 'impact' / 'prepare' for
-- correction = 'service_swap' (the impact = the swap line + the existing service_void impact of the old line + the new list price);
-- everything else is passed through unchanged. Nothing removed.
-- Requires 20261214140000 + 20261215540000. Rollback: supabase/rollbacks/20261215560000_correction_service_swap.rollback.sql (refused once
-- a report carries correction_kind 'service_swap'). Live dry-run: tests/correction-service-swap-live-rollback.sql.
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_service_swap(uuid,text,jsonb)') is null then raise exception 'طبّق «تبديل الخدمة» (20261214140000) الأول'; end if;
  if to_regprocedure('clinic_reception.corrections_before_late_add(text,jsonb,uuid)') is null then raise exception 'طبّق «خدمة اتاخدت ونُسيت» (20261215540000) الأول'; end if;
  if to_regprocedure('clinic_reception.corrections_before_swap(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.correction_swap_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.correction_swap_saved_defs enable row level security;
revoke all on clinic_reception.correction_swap_saved_defs from public, anon, authenticated;

do $$ declare d text; c text; begin
  select conname, pg_get_constraintdef(oid) into c, d from pg_constraint where conrelid = 'clinic_reception.error_reports'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%correction_kind%';
  if c is null or position('''late_add''::text' in d) = 0 then raise exception 'error_reports correction_kind check غير متوقع'; end if;
  insert into clinic_reception.correction_swap_saved_defs values ('constraint:' || c, d);
  execute format('alter table clinic_reception.error_reports drop constraint %I', c);
  execute format('alter table clinic_reception.error_reports add constraint %I ', c) || replace(d, '''late_add''::text', '''late_add''::text, ''service_swap''::text');
end $$;

alter function public.clinic_finance_corrections(text, jsonb, uuid) rename to corrections_before_swap;
alter function public.corrections_before_swap(text, jsonb, uuid) set schema clinic_reception;
revoke all on function clinic_reception.corrections_before_swap(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_corrections(p_action text, p_payload jsonb default '{}', p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- correction_service_swap wrapper
declare p jsonb := coalesce(p_payload, '{}'); e clinic_reception.error_reports%rowtype; i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype;
        s clinic_reception.services%rowtype; v clinic_reception.visits%rowtype; vo jsonb; r jsonb; why text; rid uuid; age int; me uuid := public.my_admin_id();
begin
  if p_action not in ('impact', 'prepare') or coalesce(p->>'correction', '') <> 'service_swap' then
    return clinic_reception.corrections_before_swap(p_action, p_payload, p_token);
  end if;
  select * into e from clinic_reception.error_reports where id = nullif(p->>'id', '')::uuid;
  if not found then raise exception 'البلاغ مش موجود'; end if;
  perform clinic_reception.access(e.workspace_id, 'view');
  select * into i from clinic_reception.invoices where id = nullif(p->>'subject_id', '')::uuid and workspace_id = e.workspace_id and visit_id = e.visit_id and kind = 'service';
  if not found then raise exception 'اختار الخدمة من الزيارة'; end if;
  select * into o from clinic_reception.orders where id = i.order_id;
  if not found or o.status <> 'completed' then raise exception 'الخدمة دي ما اتنفذتش'; end if;
  select * into s from clinic_reception.services where workspace_id = e.workspace_id and id = nullif(p->>'service_id', '')::uuid and coalesce(active, true);
  if not found then raise exception 'اختار الخدمة الصح من القايمة'; end if;
  if s.id = o.service_id then raise exception 'نفس الخدمة — مفيش تبديل'; end if;
  select * into v from clinic_reception.visits where id = o.visit_id;
  if v.status = 'open' then raise exception 'الزيارة لسه مفتوحة — الاستقبال يبدّل الخدمة من كارت المريض'; end if;
  if p_action = 'impact' then
    vo := clinic_reception.correction_impact(e.workspace_id, 'service_void', i.id, '{}'::jsonb);   -- the old line, as «إلغاء الخدمة» shows it
    return jsonb_build_object('kind', 'service_swap', 'credit', 0, 'old_void', vo, 'lines',
      jsonb_build_array(jsonb_build_object('key', 'swap', 'label', 'تبديل الخدمة', 'note', coalesce(o.snapshot->>'name', i.description) || ' ← ' || s.name))
      || coalesce(vo->'lines', '[]'::jsonb)
      || jsonb_build_array(
           jsonb_build_object('key', 'new', 'label', 'الخدمة الصح: ' || s.name || ' (سعر القائمة)', 'change', s.price),
           jsonb_build_object('key', 'how', 'label', 'إزاي', 'note', 'بعد «اعتماد التشغيل» والمدير المالي: القديمة بتتلغي واللي اتدفع بيبقى رصيد للمريض، والاستقبال ينفّذ الصح من «تبديل خدمة بعد التنفيذ» — الرصيد بيتخصم لوحده، والسعر الفعلي وقت التنفيذ')));
  end if;
  -- prepare
  if not (clinic_finance.allowed('create') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'مش مسموح لك تعمل تعديل — محتاج صلاحية إضافة في الحسابات' using errcode = '42501'; end if;
  select * into e from clinic_reception.error_reports where id = e.id for update;
  if e.status <> 'open' then raise exception 'البلاغ ده اتبعت أو اتقفل'; end if;
  why := btrim(coalesce(p->>'reason', ''));
  if length(why) < 5 then raise exception 'اكتب سبب التعديل (5 حروف على الأقل)'; end if;
  r := public.clinic_reception_service_swap(e.workspace_id, 'request', jsonb_build_object('order_id', o.id, 'service_id', s.id,
         'provider_id', nullif(p->>'provider_id', ''), 'reason', 'من بلاغ الغلطات: ' || why, 'token', coalesce(p_token::text, gen_random_uuid()::text)));
  rid := nullif(r->>'id', '')::uuid;
  if rid is null then raise exception 'التبديل ما اتبعتش — جرّب تاني'; end if;
  update clinic_reception.requests set payload = payload || jsonb_build_object('report_id', e.id) where id = rid;
  age := (clinic_reception.today() - (select a.starts_at from clinic_reception.appointments a where a.id = e.appointment_id)::date);
  update clinic_reception.error_reports
     set status = 'sent', correction_kind = 'service_swap', correction_id = rid, reason = left(why, 500),
         impact = jsonb_build_object('kind', 'service_swap', 'credit', 0, 'lines', jsonb_build_array(
                    jsonb_build_object('key', 'swap', 'label', 'تبديل الخدمة', 'note', coalesce(o.snapshot->>'name', i.description) || ' ← ' || s.name),
                    jsonb_build_object('key', 'new', 'label', 'الخدمة الصح: ' || s.name || ' (سعر القائمة)', 'change', s.price))),
         needs_owner = coalesce(age, 0) > 30, handled_by = me, handled_at = now(),
         history = history || jsonb_build_array(jsonb_build_object('at', now(), 'by', me, 'step', 'prepared', 'kind', 'service_swap', 'id', rid, 'note', why))
   where id = e.id;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (e.workspace_id, me, 'correction_prepared', e.appointment_id, jsonb_build_object('report', e.id, 'kind', 'service_swap', 'request', rid, 'new_service', s.name, 'age_days', age));
  return jsonb_build_object('id', e.id, 'status', 'sent', 'correction_id', rid, 'needs_owner', coalesce(age, 0) > 30,
                            'ops_pending', (select q.ops_status = 'pending' from clinic_reception.requests q where q.id = rid));
end $$;
revoke all on function public.clinic_finance_corrections(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_corrections(text, jsonb, uuid) to authenticated;

commit;
