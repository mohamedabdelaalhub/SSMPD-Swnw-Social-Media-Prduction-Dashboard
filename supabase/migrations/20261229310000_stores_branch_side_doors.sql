-- DRAFT for the owner, not applied. Stores of the branches, step 3 of 4: THE SIDE DOORS. Needs 20261229300000 and 20261228130000 (missing items: it changed three of these functions).
-- Functions and tables that reach the stores without the gate: requests, batches, alerts, the review inbox, store structure and people, stock of a transfer's source,
-- the head nurse's screens, the stock reports, supplier invoices / returns / discounts, and the stores linked to a reception workspace.
-- Purchase and issue requests have no branch yet (step 6), so they belong to the main branch and are refused from another one.
-- What stays open on purpose, and what is still debt: tests/fixtures/store-branch-register.json
-- Rollback: supabase/rollbacks/20261229310000_stores_branch_side_doors.rollback.sql · Live dry-run of the three files: tests/stores-branch-split-live-rollback.sql
begin;
set local lock_timeout = '5s';

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.inventory_store_read(uuid)') is null then raise exception 'طبّق 20261229300000 أولًا'; end if;
  if to_regprocedure('clinic_finance.ws_branch(uuid)') is null or to_regprocedure('clinic_finance.supplier_opening_branch_ok()') is null then raise exception 'نظام الفروع غير مكتمل'; end if;
  if to_regprocedure('public.inventory_lot_seen(uuid,uuid[],boolean)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- Direct reads of the tables (the functions above them do not pass through these rules).
-- store-branch: public.inventory_lot_seen — compares with the stores the policy hands it (inventory_read_stores)
-- store-branch: public.inventory_audit_seen — compares with the stores the policy hands it (inventory_read_stores)
-- a batch is seen by whoever reads a branch it moved in; one that never moved belongs to the main branch
create function public.inventory_lot_seen(p_lot uuid, p_stores uuid[], p_main boolean) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.inventory_movements m where m.lot_id = p_lot and m.location_id = any(p_stores))
      or (p_main and not exists (select 1 from public.inventory_movements m where m.lot_id = p_lot)) $$;
-- a log line follows its transfer, import, request or store; anything else (items, prices, branches) belongs to the main branch
create function public.inventory_audit_seen(p_entity uuid, p_stores uuid[], p_main boolean) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(
    (select t.source_id = any(p_stores) or t.destination_id = any(p_stores) from public.inventory_transfers t where t.id = p_entity),
    (select b.location_id = any(p_stores) from public.inventory_import_batches b where b.id = p_entity),
    (select case when r.supply_location_id is null then p_main else r.supply_location_id = any(p_stores) end from public.inventory_requests r where r.id = p_entity),
    (select l.id = any(p_stores) from public.inventory_locations l where l.id = p_entity), p_main) $$;
revoke all on function public.inventory_lot_seen(uuid, uuid[], boolean) from public, anon;
grant execute on function public.inventory_lot_seen(uuid, uuid[], boolean) to authenticated, service_role;
revoke all on function public.inventory_audit_seen(uuid, uuid[], boolean) from public, anon;
grant execute on function public.inventory_audit_seen(uuid, uuid[], boolean) to authenticated, service_role;

create policy inventory_branch_scope on public.inventory_requests as restrictive for select to authenticated
  using (requester_id = (select public.my_admin_id()) or case when supply_location_id is null then (select public.inventory_store_read(null)) else supply_location_id = any((select public.inventory_read_stores())::uuid[]) end);
create policy inventory_branch_scope on public.inventory_lots as restrictive for select to authenticated using (public.inventory_lot_seen(id, (select public.inventory_read_stores()), (select public.inventory_store_read(null))));
create policy inventory_branch_scope on public.inventory_alerts as restrictive for select to authenticated using ((select public.inventory_store_read(null)));
create policy inventory_branch_scope on public.inventory_import_batches as restrictive for select to authenticated using (location_id = any((select public.inventory_read_stores())::uuid[]));
create policy inventory_branch_scope on public.inventory_location_staff as restrictive for select to authenticated using (admin_id = (select public.my_admin_id()) or location_id = any((select public.inventory_read_stores())::uuid[]));
create policy inventory_branch_scope on public.inventory_audit_events as restrictive for select to authenticated using (public.inventory_audit_seen(entity_id, (select public.inventory_read_stores()), (select public.inventory_store_read(null))));
create policy inventory_branch_scope on public.inventory_count_schedules as restrictive for select to authenticated using (location_id = any((select public.inventory_read_stores())::uuid[]));
create policy inventory_branch_work on public.inventory_count_schedules as restrictive for all to authenticated using (public.inventory_store_act(location_id)) with check (public.inventory_store_act(location_id));

do $patch$
declare f record; e record; o oid; d text; m text;
begin
  -- 1) the function and the md5 of its text (pg_proc.prosrc): what must be there, and what is there after
  for f in select * from (values
    ('public.inventory_review_request_legacy_supply(uuid,boolean,text)', 'f72a0cd8f5e915c6590f123073853a22', '8fe68ec1c5ced3aae5367d98f456c5bb'),
    ('clinic_finance.inventory_request_before_dates(text,text,text,jsonb)', '6473b448027c41d518db93f8e05115b8', '0798d4147a74b59cd515d9198be6bb2f'),
    ('public.inventory_supply_can_read(uuid)', 'c773dd452ebf49114b40f4fc7b7683b2', '42d2ac23c53a866fb5b23bbe3930e08a'),
    ('public.inventory_supply_can_request(uuid)', '7a0f0bd5eb805b30a36caa1741243c38', '0ce8c35afa5c6ccfd7032bd5a8c477fd'),
    ('public.inventory_supply_snapshot()', '9e0dff2490a60a697d5a0b832a9db402', 'f1e8f738288e89ab91ba055cdfa1c192'),
    ('clinic_finance.review_inbox_before_hr5a()', '9af3733cd7e0b489ca6eab99c36611fb', 'b4e3e7c4ce2e91ad7dd82fde75c2984e'),
    ('clinic_finance.review_inbox_before_entity_kinds()', '752bf10cb05fbde349f2435e58fb85e6', '1fb58d7814a8ee115fb223534d8ec20f'),
    ('public.inventory_resolve_alert(uuid)', '273b475d6ef10aa6b882d345d471c61f', '2cd71dc43b65a6d71e8eefeeea1d1670'),
    ('public.report_daily_flash(date,uuid)', '0b2d0018366cde637ec1d987f71a4fbc', 'e9b58af2be9dcd0b1596c1dc279afe63'),
    ('public.inventory_assign_location(uuid,uuid,text,boolean)', '01fbc185bbc06e706779740065b8c311', 'd60790624f0b89e5c41d700905938888'),
    ('public.inventory_rename_structure(uuid,text,text)', '20469d366e51b24bb1e9240019094631', 'da4c4a806103a3a3ef3cc2c623488ccd'),
    ('public.inventory_save_structure(text,uuid,uuid,boolean)', '3670a815ba643efde3b61dc97f73f3d3', '232c32949aa171c02196b6543686081d'),
    ('public.inventory_transfer_stock(uuid)', '7a52a72881c5b66bbef597ea99b58456', 'a62594d596da2ec1a2bd235c02bbcfd2'),
    ('clinic_finance.beauty_can_report()', 'f221c8de5b5edd8133132fcc8146612c', '7f5607fb5ea2f944f237469ef03be18c'),
    ('public.beauty_supplies_report(uuid,text)', '2b746c6b6ba1895da0d136082bb32879', '55883674b57fb819104956057cee86ef'),
    ('public.nursing_stores(text,jsonb)', 'cc3a83f564dfe9c9b873833ea72d1aeb', '81d09bbf8184f5ee3ff2f95e07894084'),
    ('clinic_reception.stores_ops(timestamp with time zone,timestamp with time zone,uuid[])', 'ca978c5f4f326fe4ac14ee0c92173e3c', '3f1d7e2fe9905d01262da37a433a75df'),
    ('public.report_locations(uuid)', '40fbd958b0c5f7a0caf65573989b1abc', '959cdfb95eb85a9e8a82e0f4f6d4f500'),
    ('public.clinic_finance_supplier_invoices(text,jsonb)', 'b3e33b723938a5f2ad8e5258f9810354', 'a53cecbe8f3b79b4df65cd0da2970ade'),
    ('public.clinic_finance_supplier_return(text,jsonb)', 'ff4ebb34a12466a08c6a74c7f857a64f', 'e0544902d3163b62269f9adf7af4f673'),
    ('public.clinic_finance_supplier_discount(text,jsonb)', '659ad9c63a4b3c7a4ff2b6d9b458e4a4', '69509fe19b7db2cc6f1849935606afa2'),
    ('public.clinic_reception_supply_sale(uuid,text,jsonb)', 'd2ca44f2d81bb4b5687d5cfd290f6886', 'af9585f85ac3b8b43bd452f567163937'),
    ('public.clinic_reception_store_stock(uuid,uuid[])', 'c7bdd907f10980905a19ea0c27a2801a', '6ede71f1c8278a284d3632c3a1f537c8'),
    ('public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)', '85c0a2d98a9145f3d29b263b869eba74', '33ef37edbf594d2fe6812b687e954a34'),
    ('clinic_reception.sync_native_links(uuid)', '0a0f3ad69f949a6e139162c7fe5d84ba', 'a22dbcf98d64699674d4147dfbc8b924'),
    ('clinic_reception.native_links_differ(uuid)', 'a0d13b976c31080226faf0b10eccc7e3', '69acb154992e388300410a90cc1ec667'),
    ('public.clinic_reception_masters(uuid)', 'a8f7e9d6e9cf6c4383d3430c3e639e40', '2d17e9ac74b4b487cec22dcc61e6c3b3'),
    ('clinic_reception.visit_usage_full(uuid,text,jsonb)', 'f5171b29aa1187baadcaff36c25d90d7', '8abbfa43391bd809812fcde210ce6a60')) t(sig, before_, after_) loop
    o := to_regprocedure(f.sig);
    if o is null then raise exception 'الدالة % غير موجودة. لم يُطبَّق شيء', f.sig; end if;
    select md5(p.prosrc) into m from pg_proc p where p.oid = o;
    if m <> f.before_ then raise exception 'نص الدالة % مختلف عن المتوقع (%). لم يُطبَّق شيء', f.sig, m; end if;
    d := pg_get_functiondef(o);
    -- 2) only these lines change, each found the expected number of times
    for e in select * from (values
      ('public.inventory_review_request_legacy_supply(uuid,boolean,text)', 1, 1, $x$  update public.inventory_requests set
$x$,
        $x$  if exists(select 1 from public.inventory_requests r where r.id=p_id and not public.inventory_store_act(r.supply_location_id)) then raise exception 'هذا المخزن خارج فروعك' using errcode='42501'; end if;
  update public.inventory_requests set
$x$),
      ('clinic_finance.inventory_request_before_dates(text,text,text,jsonb)', 1, 1, $x$raise exception 'غير مسموح بطلب مستلزمات';end if;
$x$,
        $x$raise exception 'غير مسموح بطلب مستلزمات';end if;
 if not public.inventory_store_act(null) then raise exception 'طلبات الشراء والصرف متاحة حاليًا لمخزن الفرع الرئيسي فقط' using errcode='42501';end if;
$x$),
      ('public.inventory_supply_can_read(uuid)', 1, 1, $x$or public.inventory_supply_can_manage(r.supply_location_id))$x$,
        $x$or (public.inventory_store_read(r.supply_location_id) and public.inventory_supply_can_manage(r.supply_location_id)))$x$),
      ('public.inventory_supply_can_request(uuid)', 1, 1, $x$and l.active and l.id=p_location and not$x$,
        $x$and l.active and l.id=p_location and public.inventory_store_act(l.id) and not$x$),
      ('public.inventory_supply_snapshot()', 1, 1, $x$where l.active and (public.inventory_supply_can_request(l.id)$x$,
        $x$where l.active and public.inventory_store_read(l.id) and (public.inventory_supply_can_request(l.id)$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 1, 1, $x$where q.staff_supply and q.status = 'pending' and case when$x$,
        $x$where q.staff_supply and q.status = 'pending' and public.inventory_store_read(q.supply_location_id) and case when$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 2, 1, $x$where not q.staff_supply and q.status = 'pending';$x$,
        $x$where not q.staff_supply and q.status = 'pending' and (select public.inventory_store_read(null));$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 3, 1, $x$where t.lane is not null;$x$,
        $x$where t.lane is not null and (public.inventory_store_read(t.source_id) or public.inventory_store_read(t.destination_id));$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 4, 1, $x$where s.status = 'submitted' and public.inventory_location_can(s.location_id, 'manager');$x$,
        $x$where s.status = 'submitted' and public.inventory_store_read(s.location_id) and public.inventory_location_can(s.location_id, 'manager');$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 5, 1, $x$where b.status = 'pending' and public.inventory_location_can(b.location_id, 'manager');$x$,
        $x$where b.status = 'pending' and public.inventory_store_read(b.location_id) and public.inventory_location_can(b.location_id, 'manager');$x$),
      ('clinic_finance.review_inbox_before_entity_kinds()', 1, 1, $x$       and public.inventory_location_can(t.destination_id, 'receive');$x$,
        $x$       and (public.inventory_store_read(t.source_id) or public.inventory_store_read(t.destination_id)) and public.inventory_location_can(t.destination_id, 'receive');$x$),
      ('clinic_finance.review_inbox_before_entity_kinds()', 2, 1, $x$and t.received_at > now() - interval '14 days'
$x$,
        $x$and t.received_at > now() - interval '14 days' and public.inventory_store_act(t.source_id) and (public.inventory_store_read(t.source_id) or public.inventory_store_read(t.destination_id))
$x$),
      ('public.inventory_resolve_alert(uuid)', 1, 1, $x$raise exception 'Not allowed'; end if;
$x$,
        $x$raise exception 'Not allowed'; end if;
  if not public.inventory_store_act(null) then raise exception 'هذا المخزن خارج فروعك' using errcode='42501'; end if;
$x$),
      ('public.report_daily_flash(date,uuid)', 1, 1, $x$where alert_type = 'low_stock' and resolved_at is null)$x$,
        $x$where alert_type = 'low_stock' and resolved_at is null and (p_branch is null or p_branch = public.default_branch_id())
                     and (public.my_admin_id() is null or public.inventory_store_act(null)))$x$),
      ('public.inventory_assign_location(uuid,uuid,text,boolean)', 1, 1, $x$raise exception 'غير مسموح بتعديل المسؤوليات'; end if;
$x$,
        $x$raise exception 'غير مسموح بتعديل المسؤوليات'; end if;
 if not public.inventory_store_act(p_location) then raise exception 'هذا المخزن خارج فروعك' using errcode='42501'; end if;
$x$),
      ('public.inventory_rename_structure(uuid,text,text)', 1, 1, $x$ if p_kind='branch' then
$x$,
        $x$ if (p_kind='branch' and not public.inventory_branch_act(p_id)) or (p_kind='location' and not public.inventory_store_act(p_id)) then raise exception 'هذا المكان خارج فروعك' using errcode='42501'; end if;
 if p_kind='branch' then
$x$),
      ('public.inventory_save_structure(text,uuid,uuid,boolean)', 1, 1, $x$ if p_new_branch then
$x$,
        $x$ if (not coalesce(p_new_branch,false) and not public.inventory_branch_act(p_branch)) or (p_copy_branch is not null and not public.inventory_branch_act(p_copy_branch)) then raise exception 'هذا الفرع خارج فروعك' using errcode='42501'; end if;
 if p_new_branch then
$x$),
      ('public.inventory_transfer_stock(uuid)', 1, 1, $x$  if me is null or not (public.inventory_location_can(p_source, 'view')$x$,
        $x$  if me is null or not public.inventory_store_act(p_source) or not (public.inventory_location_can(p_source, 'access')$x$),
      ('clinic_finance.beauty_can_report()', 1, 1, $x$where id = public.my_admin_id() and active)
$x$,
        $x$where id = public.my_admin_id() and active)
     and public.inventory_store_act(null)
$x$),
      ('public.beauty_supplies_report(uuid,text)', 1, 1, $x$from public.inventory_movements m where m.item_id = p_item
$x$,
        $x$from public.inventory_movements m where m.item_id = p_item
                  and m.location_id in (select l.id from public.inventory_locations l where public.inventory_store_branch(l.id) = public.inventory_store_branch(null))
$x$),
      ('public.nursing_stores(text,jsonb)', 1, 2, $x$(br is null or l.branch_id is null or l.branch_id = any(br))$x$,
        $x$(br is null or public.inventory_store_branch(l.id) = any(br))$x$),
      ('clinic_reception.stores_ops(timestamp with time zone,timestamp with time zone,uuid[])', 1, 1, $x$(p_branches is null or l.branch_id is null or l.branch_id = any(p_branches))$x$,
        $x$(p_branches is null or public.inventory_store_branch(l.id) = any(p_branches))$x$),
      ('public.report_locations(uuid)', 1, 1, $x$   where p_branch is null or l.branch_id = p_branch
$x$,
        $x$   where (p_branch is null or l.branch_id = p_branch)
     -- no person = a scheduled report; a person reads only the stores of the branches they may act in, and with no branch asked for, the picked one
     and (public.my_admin_id() is null or (public.inventory_store_act(l.id) and (p_branch is not null or public.inventory_store_read(l.id))))
$x$),
      ('public.clinic_finance_supplier_invoices(text,jsonb)', 1, 1, $x$  me := clinic_finance.require_access('view');
  p := coalesce(p, '{}');
$x$,
        $x$  me := clinic_finance.require_access('view');
  if public.my_admin_id() is not null and not clinic_finance.supplier_opening_branch_ok() then raise exception 'الموردين تبع الفرع الرئيسي' using errcode = '42501'; end if;
  p := coalesce(p, '{}');
$x$),
      ('public.clinic_finance_supplier_return(text,jsonb)', 1, 1, $x$  p := coalesce(p, '{}');
$x$,
        $x$  p := coalesce(p, '{}');
  if public.my_admin_id() is not null and not clinic_finance.supplier_opening_branch_ok() then raise exception 'الموردين تبع الفرع الرئيسي' using errcode = '42501'; end if;
$x$),
      ('public.clinic_finance_supplier_discount(text,jsonb)', 1, 1, $x$  else raise exception 'إجراء غير معروف'; end if;
$x$,
        $x$  else raise exception 'إجراء غير معروف'; end if;
  if public.my_admin_id() is not null and not clinic_finance.supplier_opening_branch_ok() then raise exception 'الموردين تبع الفرع الرئيسي' using errcode = '42501'; end if;
$x$),
      ('public.clinic_reception_supply_sale(uuid,text,jsonb)', 1, 1, $x$raise exception 'بيع المستلزمات في المساحة الفعلية بس'; end if;
$x$,
        $x$raise exception 'بيع المستلزمات في المساحة الفعلية بس'; end if;
  if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
$x$),
      ('public.clinic_reception_store_stock(uuid,uuid[])', 1, 1, $x$begin
  if p_items is null$x$,
        $x$begin
  if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
  if p_items is null$x$),
      ('public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)', 1, 1, $x$raise exception 'الشراء من برا متاح في مساحة التشغيل بس'; end if;
$x$,
        $x$raise exception 'الشراء من برا متاح في مساحة التشغيل بس'; end if;
  if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
$x$),
      ('clinic_reception.sync_native_links(uuid)', 1, 1, $x$from public.inventory_locations l where l.active and not exists($x$,
        $x$from public.inventory_locations l where l.active and public.inventory_store_branch(l.id)=clinic_finance.ws_branch(p_workspace) and not exists($x$),
      ('clinic_reception.native_links_differ(uuid)', 1, 1, $x$from public.inventory_locations l where l.active and not exists ($x$,
        $x$from public.inventory_locations l where l.active and public.inventory_store_branch(l.id) = clinic_finance.ws_branch(p_workspace) and not exists ($x$),
      ('public.clinic_reception_masters(uuid)', 1, 1, $x$raise exception 'راجع صلاحية الحسابات';end if;
$x$,
        $x$raise exception 'راجع صلاحية الحسابات';end if;
 if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
$x$),
      ('public.clinic_reception_masters(uuid)', 2, 1, $x$from public.inventory_locations where active)$x$,
        $x$from public.inventory_locations where active and public.inventory_store_branch(id)=clinic_finance.ws_branch(p_workspace))$x$),
      ('clinic_reception.visit_usage_full(uuid,text,jsonb)', 1, 1, $x$    raise exception 'استخدم مساحة الاستقبال المتصلة';
  end if;
$x$,
        $x$    raise exception 'استخدم مساحة الاستقبال المتصلة';
  end if;
  if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
$x$),
      ('clinic_reception.visit_usage_full(uuid,text,jsonb)', 2, 1, $x$from public.inventory_locations l where l.active),$x$,
        $x$from public.inventory_locations l where l.active and public.inventory_store_branch(l.id) = clinic_finance.ws_branch(p_workspace)),$x$),
      ('clinic_reception.visit_usage_full(uuid,text,jsonb)', 3, 1, $x$where item_id = i.id and lot_id is not null group by location_id$x$,
        $x$where item_id = i.id and lot_id is not null
                                 and location_id in (select sl.id from public.inventory_locations sl where public.inventory_store_branch(sl.id) = clinic_finance.ws_branch(p_workspace)) group by location_id$x$)) t(sig, i, times, old_, new_) where t.sig = f.sig order by t.i loop
      if (length(d) - length(replace(d, e.old_, ''))) / length(e.old_) <> e.times then raise exception 'موضع التعديل % في % غير مطابق. لم يُطبَّق شيء', e.i, f.sig; end if;
      d := replace(d, e.old_, e.new_);
    end loop;
    execute d;
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if m <> f.after_ then raise exception 'نص الدالة % بعد التعديل غير مطابق (%). لم يُطبَّق شيء', f.sig, m; end if;
  end loop;
end $patch$;
-- <<< body <<<

notify pgrst, 'reload schema';
commit;
