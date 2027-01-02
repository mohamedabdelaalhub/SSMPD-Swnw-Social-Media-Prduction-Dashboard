-- Exact way back of 20270104302000_qr_arrival_extras.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.visit_opened_extras()', array['2ea5d0a755a0590f0ba23b28bc06029d'], array['13d6c14a56a7755327ddc0edd6643789']),
    ('clinic_reception.appointment_extra_lines_apply(uuid,uuid)', array['ec2cc868cfa96a3c49adde7b40a421c9'], array['665270adf77124cbc8f55c7f287b4831'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.visit_opened_extras()', $q$me uuid := coalesce(public.my_admin_id(), (select w.owner_id from clinic_reception.workspaces w where w.id = new.workspace_id));$q$,
     $q$me uuid := public.my_admin_id();$q$),
    ('clinic_reception.appointment_extra_lines_apply(uuid,uuid)', $q$      if public.my_admin_id() is null then   -- the patient's own QR arrival: nobody is signed in (20270104302000)
        perform 1 from clinic_reception.workspaces w where w.id = ws for update;
        perform clinic_reception.sync_catalog_for_command(ws, 'order_add', jsonb_build_object('service_id', x.service_id));
        select s.id into sid from clinic_reception.services s where s.workspace_id = ws and s.active and (s.pricing_service_id is not null or s.placeholder)
           and (s.id = x.service_id or s.code = (select b.code from clinic_reception.services b where b.id = x.service_id)) order by s.version desc limit 1;
        if sid is null then raise exception 'الخدمة تغيرت أو غير مفعلة في التسعير؛ حدّث قائمة الخدمات'; end if;
        res := clinic_reception.service_operation(ws, 'order_add', jsonb_build_object('visit_id', p_visit, 'service_id', sid, 'provider_id', x.provider_id, 'quantity', x.quantity),
                 (select w.owner_id from clinic_reception.workspaces w where w.id = ws));
      else
        res := public.clinic_reception_command(ws, 'order_add',
               jsonb_build_object('visit_id', p_visit, 'service_id', x.service_id, 'provider_id', x.provider_id, 'quantity', x.quantity,
                                  'confirm_duplicate', true), gen_random_uuid());
      end if;$q$,
     $q$      res := public.clinic_reception_command(ws, 'order_add',
               jsonb_build_object('visit_id', p_visit, 'service_id', x.service_id, 'provider_id', x.provider_id, 'quantity', x.quantity,
                                  'confirm_duplicate', true), gen_random_uuid());$q$),
    ('clinic_reception.appointment_extra_lines_apply(uuid,uuid)', $q$res jsonb; n integer := 0; oid uuid; sid uuid;$q$,
     $q$res jsonb; n integer := 0; oid uuid;$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
