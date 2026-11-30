-- «تحصيلاتي بالتفصيل» — money of a cancelled service (hub 2026-11-29, Hagar's case: visit #236, RC-2026-000049 = 600 collected, the
-- consultation was then cancelled with «إلغاء خدمة اتدخلت بالغلط» → the 600 became patient credit and 360 of it was used on visit 252).
-- Before: public.clinic_finance_day_movements dropped cancelled services (o.status <> 'cancelled'), so the visit showed 0 ج.م and only
-- «نصيب الطبيب 0» although the receipt was taken in this shift.
-- Now (in-place anchor patch, read-only RPC, same scope / same arguments / same grants):
--   * every service of the visit is listed, cancelled ones too, with 'void': reason, who asked, who approved, when, and how much of it
--     went to the patient's credit;
--   * per visit 'credit': what of this visit became patient credit (service_void_credit / credit_note_credit), the credit uses of the
--     same patient after that (amount, visit no., service) and the patient's current credit balance.
-- The screen counts a cancelled service's receipts in «اتحصّل هنا» and marks the row «اتحوّل رصيد»; due / doctor share / discounts
-- skip cancelled services (the doctor fee was reversed). Nothing else is changed or removed.
-- Rollback: supabase/rollbacks/20261129250000_day_movements_void_credit.rollback.sql (restores the saved definition).
begin;

do $$ begin
  if to_regprocedure('public.clinic_finance_day_movements(uuid,date,date,uuid)') is null then
    raise exception 'طبّق ملف حركات اليوم (20261126220000) أولًا'; end if;
  if to_regclass('clinic_finance.day_movements_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.day_movements_saved_defs(name text primary key, def text not null);
revoke all on clinic_finance.day_movements_saved_defs from public, anon, authenticated;
insert into clinic_finance.day_movements_saved_defs
  values ('clinic_finance_day_movements', pg_get_functiondef('public.clinic_finance_day_movements(uuid,date,date,uuid)'::regprocedure));

do $patch$
declare def text := (select def from clinic_finance.day_movements_saved_defs where name = 'clinic_finance_day_movements');
  a1 text := $a$         where o.visit_id = v.id and o.status <> 'cancelled'),$a$;
  b1 text := $a$         where o.visit_id = v.id),$a$;
  a2 text := $a$          'collected_here', coalesce((select sum(a.amount) from al a where a.invoice_id = i.id), 0),$a$;
  b2 text := $a$          'void', (select jsonb_build_object('reason', q.reason, 'note', q.review_note,
                      'by', (select coalesce(nullif(trim(to_jsonb(x3)->>'name'), ''), 'موظف') from public.admins x3 where x3.id = q.created_by),
                      'approved_by', (select coalesce(nullif(trim(to_jsonb(x4)->>'name'), ''), 'موظف') from public.admins x4 where x4.id = q.reviewed_by),
                      'at', (select min(jv.created_at) from clinic_reception.journal jv where jv.workspace_id = q.workspace_id and jv.source_id = q.id
                               and jv.source in ('service_void_ar', 'service_void_credit', 'service_void_doctor')),
                      'to_credit', coalesce((select sum(jl.credit) from clinic_reception.journal jv join clinic_reception.journal_lines jl on jl.entry_id = jv.id and jl.account = '2150'
                                              where jv.workspace_id = q.workspace_id and jv.source = 'service_void_credit' and jv.source_id = q.id), 0))
                    from clinic_reception.requests q where q.workspace_id = i.workspace_id and q.kind = 'service_void' and q.subject_id = i.id and q.status = 'approved'
                   order by q.created_at desc limit 1),
          'collected_here', coalesce((select sum(a.amount) from al a where a.invoice_id = i.id), 0),$a$;
  a3 text := $a$      'fixes', ($a$;
  b3 text := $a$      'credit', (with cr as (
          select jv.created_at, jl.credit amount from clinic_reception.journal jv
            join clinic_reception.journal_lines jl on jl.entry_id = jv.id and jl.account = '2150' and jl.credit > 0
           where jv.workspace_id = v.workspace_id and jv.source in ('service_void_credit', 'credit_note_credit')
             and jv.dimensions->>'invoice_id' in (select ix.id::text from clinic_reception.invoices ix where ix.visit_id = v.id))
        select case when not exists (select 1 from cr) then null else jsonb_build_object(
          'to_credit', (select sum(cr.amount) from cr), 'at', (select min(cr.created_at) from cr),
          'uses', coalesce((select jsonb_agg(jsonb_build_object('amount', ca.amount, 'at', ca.created_at, 'visit_id', vx.id, 'visit_no', vx.visit_no,
                     'service', coalesce(ox.snapshot->>'name', 'خدمة')) order by ca.created_at)
                     from clinic_reception.allocations ca join clinic_reception.invoices ix on ix.id = ca.invoice_id
                     left join clinic_reception.orders ox on ox.id = ix.order_id left join clinic_reception.visits vx on vx.id = ix.visit_id
                    where ca.workspace_id = v.workspace_id and ca.source = 'credit' and ix.patient_id = v.patient_id
                      and ca.created_at >= (select min(cr.created_at) from cr)), '[]'),
          'balance', -clinic_reception.balance(v.workspace_id, '2150', 'patient_id', v.patient_id::text)) end),
      'fixes', ($a$;
begin
  if (length(def) - length(replace(def, a1, ''))) / length(a1) <> 1 or (length(def) - length(replace(def, a2, ''))) / length(a2) <> 1
     or (length(def) - length(replace(def, a3, ''))) / length(a3) <> 1 then
    raise exception 'شكل دالة حركات اليوم اتغيّر؛ راجع الملف قبل التطبيق'; end if;
  execute replace(replace(replace(def, a1, b1), a2, b2), a3, b3);
end $patch$;
revoke all on function public.clinic_finance_day_movements(uuid, date, date, uuid) from public, anon;
grant execute on function public.clinic_finance_day_movements(uuid, date, date, uuid) to authenticated;

commit;
