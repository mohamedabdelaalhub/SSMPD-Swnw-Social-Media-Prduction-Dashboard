-- Way back of 20270104600000_prepaid_receipt_readers: every changed line exactly as it was, then the list and the date go. No row was changed by the file, none is changed here.
-- A share already handed to the platforms' custody stays there. 20270104600500 reads the list: take that one back first (refused otherwise).
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from pg_proc p where p.oid = to_regprocedure('clinic_finance.dept_net_month(date,uuid)') and p.prosrc like '%receipt_pays%') then raise exception 'ارجع عن 20270104600500 الأول'; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.platform_share_rows(uuid,date)', 'c0eea65f7fd35f926546dc41175a57a3', 'ef39dec2c42995101df75948b29e2568'),
    ('public.clinic_reception_visit_reopen(uuid,uuid,text,uuid)', 'ea3c7a985359fe485a7aa0b2fc61ad01', 'b743f21a337fc01357bc6dd4631bc9c7'),
    ('public.report_case_lines(date,date,uuid)', '9336d45341b99ea835dd0b2ff8c17f47', '1316a1c7c61d41f69411aa5550b476a2'),
    ('clinic_finance.movement_people(uuid)', '91867e6a838f628909f4d03b731ddce6', 'd8fcc8e4a9d885c2ccc18b64a98b66f5'),
    ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', '16b23c503210cb4e6925957c4253cf07', '9b623f46a08866a423ccaa913a0fa0cc')) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = x.now_ then raise exception 'هذا الملف غير مطبَّق'; end if;
    if d <> x.was then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', $q$select e.name payer,c.amount claim,i.amount total from clinic_reception.receipt_pays a$q$,
     $q$select e.name payer,c.amount claim,i.amount total from clinic_reception.allocations a$q$),
    ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', $q$select string_agg(distinct i.description,' + ') descr from clinic_reception.receipt_pays a$q$,
     $q$select string_agg(distinct i.description,' + ') descr from clinic_reception.allocations a$q$),
    ('clinic_finance.movement_people(uuid)', $q$coalesce((select adv.doc from adv), (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id))$q$,
     $q$coalesce((select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id), (select adv.doc from adv))$q$),
    ('clinic_finance.movement_people(uuid)', $q$select a.invoice_id id from pay, clinic_reception.receipt_pays a where a.payment_id = p_source$q$,
     $q$select a.invoice_id id from pay join clinic_reception.allocations a on a.payment_id = pay.id$q$),
    ('public.report_case_lines(date,date,uuid)', $q$from clinic_reception.receipt_pays al join clinic_reception.payments p on p.id = al.payment_id$q$,
     $q$from clinic_reception.allocations al join clinic_reception.payments p on p.id = al.payment_id$q$),
    ('public.clinic_reception_visit_reopen(uuid,uuid,text,uuid)', $q$where i.visit_id = v.id and al.source in ('payment', 'credit'))$q$,
     $q$where i.visit_id = v.id and al.source = 'payment')$q$),
    ('clinic_finance.platform_share_rows(uuid,date)', $q$    join clinic_reception.receipt_pays al on al.payment_id = pp.id and (al.via = 'direct' or al.used_at >= clinic_finance.platform_prepaid_from())   -- also paid before it was posted (20270104600000)
$q$,
     $q$    join clinic_reception.allocations al on al.payment_id = pp.id
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.platform_prepaid_from();
drop view clinic_reception.receipt_pays;
drop index clinic_reception.allocations_payment;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
