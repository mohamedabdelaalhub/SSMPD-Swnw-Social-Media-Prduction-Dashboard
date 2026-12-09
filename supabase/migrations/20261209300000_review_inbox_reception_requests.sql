-- «أي طلب يطلع من الريسبشن محتاج اعتماد يظهر في الكارت الأورنج» (owner 2026-12-09 via main chat 8: «دلوقتي الاستقبال بيعملوا طلبات تصليح
-- مصدر الحجز … ولازم اخش الحسابات وادور عليها … عايزها برضو تظهر اي طلب يطلع من الريسبشن محتاج اعتماد يظهر في الكارت الاورنج اللي بيبقى
-- موجود من فوق خالص ده»). The orange bar (assets/js/approvals-banner.js) and «طلبات مستنية موافقة» in تشغيل اليوم both read
-- public.clinic_review_inbox. Requests from reception that already reach it: clinic_reception.requests (all kinds), discounts, cross payments,
-- desk payouts, source fixes, supplies mode. This layer adds the SIX that did not:
--   legacy_package   clinic_reception.legacy_package_requests 'pending'   → super admin / financial manager
--                    (public.clinic_reception_legacy_package_review)
--   family_legacy    clinic_reception.family_legacy_visits 'pending'      → family_legacy_config.approver_roles, minus the ones I approved
--                    (public.clinic_reception_family_legacy_review)
--   patient_note     clinic_reception.patient_note_requests 'pending'     → reception manager of that workspace / super admin
--                    (public.clinic_reception_patient_extras 'note_review')
--   follow_up_ext    clinic_reception.follow_up_extensions 'pending'      → accountant / financial manager / general manager / super admin
--                    (public.clinic_reception_follow_up 'extend_review')
--   pharmacy         clinic_reception.pharmacy_purchases 'needs_approval' → inventory manager / finance reviewer
--                    (public.clinic_reception_pharmacy_review 'approve' / 'reject')
--   drawer           clinic_finance.drawer_requests: supplier 'pending' → accountant / FM; others 'pending' → GM / super admin (step 1),
--                    'first_ok' → FM, not the step-1 approver (step 2) (public.clinic_finance_drawer_request 'review')
--   error_report     clinic_reception.error_reports 'open' «في غلطة» (main chat 8: what the owner really meant — reception reports he had to
--                    dig out of الحسابات) → the roles that may file the correction (the 'list' can_prepare rule: correction staff with
--                    finance view, and finance create / GM / super admin). Its card opens the EXISTING «تعديل» window of الحسابات
--                    (public.clinic_finance_corrections 'context' / 'impact' / 'prepare'); once sent, the correction already reaches
--                    this inbox as the usual rx_request / source_fix item.
-- Each item is listed only for the roles its OWN review RPC accepts (the same checks); the requester sees it as «طلبك» and it is not counted
-- for them. The decision buttons call each request's EXISTING review RPC — no new money logic, nothing changes in those RPCs.
-- Rename-wrap: the previous inbox is kept as clinic_reception.review_inbox_before_reception_requests. Nothing removed.
-- Rollback: supabase/rollbacks/20261209300000_review_inbox_reception_requests.rollback.sql
-- Live dry-run (rolled back): tests/review-inbox-reception-requests-live-rollback.sql

begin;

do $$ begin
  if to_regprocedure('public.clinic_review_inbox()') is null then raise exception 'clinic_review_inbox مش موجودة'; end if;
  if to_regprocedure('clinic_reception.review_inbox_before_reception_requests()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the six kinds for the current user (each part guarded: a missing table / helper just adds nothing)
create function clinic_reception.review_inbox_reception_requests() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); out_rows jsonb := '[]'::jsonb; part jsonb; ok boolean; fam_role text;
  sa boolean := coalesce(public.has_role('super_admin'), false); gm boolean := coalesce(public.has_role('general_manager'), false);
  fm boolean := coalesce(public.has_role('financial_manager'), false); acc boolean := coalesce(public.has_role('accountant'), false);
begin
  if me is null then return out_rows; end if;

  -- باكج مدفوع قبل السيستم
  if sa or fm then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'legacy_package', 'id', x.id, 'kind', 'legacy_package', 'workspace_id', x.workspace_id,
          'amount', x.total, 'patient', p.name, 'service', x.name, 'paid_on', x.paid_on, 'receipt_ref', nullif(x.receipt_ref, ''),
          'reason', x.name || ' — مدفوع ' || to_char(x.paid_on, 'YYYY-MM-DD') || coalesce(' · إيصال ' || nullif(x.receipt_ref, ''), ''),
          'by', coalesce(nullif(trim(ad.name), ''), ad.email), 'at', x.created_at, 'mine', x.created_by = me) order by x.created_at), '[]'::jsonb)
        into part
        from clinic_reception.legacy_package_requests x
        left join clinic_reception.patients p on p.id = x.patient_id
        left join public.admins ad on ad.id = x.created_by
       where x.status = 'pending';
      out_rows := out_rows || part;
    exception when others then null; end;
  end if;

  -- زيارات كارت العيلة القديمة
  begin
    fam_role := clinic_reception.family_legacy_role();
    if fam_role is not null then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'family_legacy', 'id', l.id, 'kind', 'family_legacy', 'workspace_id', l.workspace_id,
          'visits', l.visits, 'patient', p.name, 'reason', l.reason || coalesce(' · ' || nullif(l.proof_note, ''), ''),
          'old_visits', (select o.visits from clinic_reception.family_legacy_visits o where o.patient_id = l.patient_id and o.status = 'approved'),
          'approvals', (select count(*) from clinic_reception.family_legacy_approvals a where a.request_id = l.id),
          'required', (select c.required from clinic_reception.family_legacy_config c limit 1),
          'by', coalesce(nullif(trim(ad.name), ''), ad.email), 'at', l.created_at, 'mine', l.created_by = me) order by l.created_at), '[]'::jsonb)
        into part
        from clinic_reception.family_legacy_visits l
        left join clinic_reception.patients p on p.id = l.patient_id
        left join public.admins ad on ad.id = l.created_by
       where l.status = 'pending'
         and not exists (select 1 from clinic_reception.family_legacy_approvals a where a.request_id = l.id and a.admin_id = me);
      out_rows := out_rows || part;
    end if;
  exception when others then null; end;

  -- تعديل / مسح ملاحظة المريض (مدير الاستقبال بتاع المساحة)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'patient_note', 'id', q.id, 'kind', 'patient_note', 'workspace_id', q.workspace_id,
        'patient', p.name, 'old_note', q.old_note, 'new_note', q.new_note,
        'reason', (case when q.new_note is null then 'مسح الملاحظة' else 'تعديل الملاحظة' end) || ' — ' || q.reason,
        'by', coalesce(nullif(trim(ad.name), ''), ad.email), 'at', q.requested_at, 'mine', q.requested_by = me) order by q.requested_at), '[]'::jsonb)
      into part
      from clinic_reception.patient_note_requests q
      left join clinic_reception.patients p on p.id = q.patient_id
      left join public.admins ad on ad.id = q.requested_by
     where q.status = 'pending' and clinic_reception.can_manage(q.workspace_id);
    out_rows := out_rows || part;
  exception when others then null; end;

  -- مدّ صلاحية المتابعة
  begin
    if clinic_reception.follow_up_can_manage() then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'follow_up_ext', 'id', x.id, 'kind', 'follow_up_ext', 'workspace_id', f.workspace_id,
          'days', x.days, 'visit_no', v.visit_no, 'patient', pt.name, 'doctor', pr.name, 'expires_on', f.expires_on,
          'reason', 'مدّ ' || x.days || (case when x.days = 1 then ' يوم' else ' أيام' end) || ' — ' || x.reason,
          'by', coalesce(nullif(trim(ad.name), ''), ad.email), 'at', x.requested_at, 'mine', x.requested_by = me) order by x.requested_at), '[]'::jsonb)
        into part
        from clinic_reception.follow_up_extensions x
        join clinic_reception.visit_follow_ups f on f.id = x.follow_up_id
        left join clinic_reception.patients pt on pt.id = f.patient_id
        left join clinic_reception.visits v on v.id = f.origin_visit_id
        left join clinic_reception.providers pr on pr.id = f.provider_id
        left join public.admins ad on ad.id = x.requested_by
       where x.status = 'pending';
      out_rows := out_rows || part;
    end if;
  exception when others then null; end;

  -- شراء من برا (فوق حد الاعتماد أو من غير إيصال)
  begin
    ok := coalesce(public.inventory_is_manager(), false) or coalesce(clinic_finance.allowed('review'), false);
    if ok then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'pharmacy', 'id', x.id, 'kind', 'pharmacy', 'workspace_id', x.workspace_id,
          'amount', x.total, 'visit_no', v.visit_no, 'patient', pt.name, 'service', i.name, 'pharmacy', x.pharmacy, 'paid_from', x.paid_from,
          'reason', x.pharmacy || ' — ' || coalesce(x.approval_reason, 'محتاج اعتماد'),
          'by', coalesce(nullif(trim(ad.name), ''), ad.email), 'at', x.created_at, 'mine', x.created_by = me) order by x.created_at), '[]'::jsonb)
        into part
        from clinic_reception.pharmacy_purchases x
        left join public.inventory_items i on i.id = x.inventory_item_id
        left join clinic_reception.visits v on v.id = x.visit_id
        left join clinic_reception.patients pt on pt.id = v.patient_id
        left join public.admins ad on ad.id = x.created_by
       where x.status = 'needs_approval';
      out_rows := out_rows || part;
    end if;
  exception when others then null; end;

  -- بلاغات الغلطات من الاستقبال «في غلطة» (open → the accountant files the correction from the «تعديل» window)
  begin
    if coalesce(clinic_reception.correction_staff(), false)
       and (coalesce(clinic_finance.allowed('view'), false) or gm or sa)
       and (coalesce(clinic_finance.allowed('create'), false) or gm or sa) then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'error_report', 'id', x.id, 'kind', x.kind, 'workspace_id', x.workspace_id,
          'amount', (select coalesce(sum(i.amount), 0) from clinic_reception.invoices i where i.visit_id = v.id and i.kind = 'service'),
          'visit_no', v.visit_no, 'patient', pt.name, 'doctor', pr.name, 'service', sv.name, 'reason', x.description,
          'by', coalesce(nullif(trim(ad.name), ''), ad.email), 'at', x.reported_at, 'mine', x.reported_by = me,
          'report', clinic_reception.error_report_row(x)) order by x.reported_at), '[]'::jsonb)
        into part
        from clinic_reception.error_reports x
        join clinic_reception.appointments a on a.id = x.appointment_id
        left join clinic_reception.visits v on v.appointment_id = a.id
        left join clinic_reception.patients pt on pt.id = a.patient_id
        left join clinic_reception.providers pr on pr.id = a.provider_id
        left join clinic_reception.services sv on sv.id = a.service_id
        left join public.admins ad on ad.id = x.reported_by
       where x.status = 'open';
      out_rows := out_rows || part;
    end if;
  exception when others then null; end;

  -- صرف من الدرج (خطوتين)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'drawer', 'id', x.id, 'kind', x.kind, 'step', case when x.status = 'first_ok' then 2 else 1 end,
        'amount', x.amount, 'subject', coalesce(x.subject_name, su.name), 'supplier', su.name,
        'reason', x.reason || coalesce(' · ' || x.evidence, ''),
        'first_by', (select coalesce(nullif(trim(a1.name), ''), a1.email) from public.admins a1 where a1.id = x.first_by),
        'by', coalesce(nullif(trim(ad.name), ''), ad.email), 'at', x.requested_at, 'mine', x.requested_by = me) order by x.requested_at), '[]'::jsonb)
      into part
      from clinic_finance.drawer_requests x
      left join public.inventory_suppliers su on su.id = x.supplier_id
      left join public.admins ad on ad.id = x.requested_by
     where (x.kind = 'supplier' and x.status = 'pending' and (acc or fm))
        or (x.kind <> 'supplier' and x.status = 'pending' and (gm or sa))
        or (x.kind <> 'supplier' and x.status = 'first_ok' and fm and x.first_by is distinct from me)
        or (x.status in ('pending', 'first_ok') and x.requested_by = me);
    out_rows := out_rows || part;
  exception when others then null; end;

  return out_rows;
end $$;
revoke all on function clinic_reception.review_inbox_reception_requests() from public, anon, authenticated;

alter function public.clinic_review_inbox() rename to review_inbox_before_reception_requests;
alter function public.review_inbox_before_reception_requests() set schema clinic_reception;
revoke all on function clinic_reception.review_inbox_before_reception_requests() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := clinic_reception.review_inbox_before_reception_requests(); part jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) then return r; end if;
  begin part := clinic_reception.review_inbox_reception_requests(); exception when others then part := '[]'::jsonb; end;
  if part is null or jsonb_array_length(part) = 0 then return r; end if;
  select count(*) into n from jsonb_array_elements(part) e where not coalesce((e->>'mine')::boolean, false);
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part);
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

commit;
