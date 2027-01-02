-- A receipt taken before its service is posted becomes the patient's credit, and the posting uses it. The readers below looked only for invoices paid DIRECTLY by a receipt, so they missed it.
--   The fault is old (money taken before «تنفيذ»); with «التسجيل عند إنهاء الزيارة» on it is every receipt taken before «إنهاء».
-- One closed list, clinic_reception.receipt_pays: what each receipt paid, directly or through the credit an invoice used (credit_uses names the receipt). The same invoices as receipt_owes of
--   20270104301000 and receipt_lowers of 20270104307000. Those two and this file touch different functions: any order, with or without each other.
-- Now read from it:
--   1) the platforms' share of a cash visit (platform_share_rows, and through it _due, _next, _out): due once, after the service is posted, from the drawer that took the cash, by what each receipt paid
--      of it. What stays as credit owes nothing. Credit used before clinic_finance.platform_prepaid_from() stays as it was (not set aside): those drawers are handed in; the accounts decide on it.
--   2) public.clinic_reception_visit_reopen: a paid visit is not opened again, also when it was paid first.
--   3) report_case_lines: the way of payment.  4) movement_people and the shift movements: department, branch, services and insurer of the receipt. The doctor is the same as before.
-- One index on allocations(payment_id): these readers stay as fast as they were.
-- Nothing is posted and no row is changed. A receipt that pays its invoice directly reads exactly as before.
-- A share that is due lowers what the cashier hands in by the same amount and goes to the platforms' custody, as it does today for a visit paid after «إنهاء».
-- Rollback: supabase/rollbacks/20270104600000_prepaid_receipt_readers.rollback.sql — live test: tests/prepaid-readers-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
-- what each receipt paid: 'direct' = its own line on the invoice, 'credit' = the invoice used the patient's credit and this receipt is where that credit came from
create view clinic_reception.receipt_pays as
  select a.payment_id, a.invoice_id, a.amount, 'direct'::text via, a.created_at used_at, a.id allocation_id from clinic_reception.allocations a where a.payment_id is not null
  union all
  select u.payment_id, a.invoice_id, u.amount, 'credit'::text, u.created_at, a.id from clinic_reception.credit_uses u join clinic_reception.allocations a on a.id = u.allocation_id;
revoke all on clinic_reception.receipt_pays from public, anon, authenticated;
-- the receipt's own lines were read by a full scan of the table, once for every receipt on a screen
create index allocations_payment on clinic_reception.allocations (payment_id) where payment_id is not null;
-- from when a prepaid visit's platform share is set aside: the work day on which posting at «إنهاء» was turned on
create function clinic_finance.platform_prepaid_from() returns timestamptz language sql stable set search_path = pg_catalog as $$ select '2027-01-02 04:00:00+02'::timestamptz $$;
revoke all on function clinic_finance.platform_prepaid_from() from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then
  revoke all on clinic_reception.receipt_pays from service_role; revoke all on function clinic_finance.platform_prepaid_from() from service_role; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.platform_share_rows(uuid,date)', 'ef39dec2c42995101df75948b29e2568', 'c0eea65f7fd35f926546dc41175a57a3'),
    ('public.clinic_reception_visit_reopen(uuid,uuid,text,uuid)', 'b743f21a337fc01357bc6dd4631bc9c7', 'ea3c7a985359fe485a7aa0b2fc61ad01'),
    ('public.report_case_lines(date,date,uuid)', '1316a1c7c61d41f69411aa5550b476a2', '9336d45341b99ea835dd0b2ff8c17f47'),
    ('clinic_finance.movement_people(uuid)', 'd8fcc8e4a9d885c2ccc18b64a98b66f5', '91867e6a838f628909f4d03b731ddce6'),
    ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', '9b623f46a08866a423ccaa913a0fa0cc', '16b23c503210cb4e6925957c4253cf07')) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = x.now_ then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> x.was then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.platform_share_rows(uuid,date)', $q$    join clinic_reception.allocations al on al.payment_id = pp.id
$q$,
     $q$    join clinic_reception.receipt_pays al on al.payment_id = pp.id and (al.via = 'direct' or al.used_at >= clinic_finance.platform_prepaid_from())   -- also paid before it was posted (20270104600000)
$q$),
    ('public.clinic_reception_visit_reopen(uuid,uuid,text,uuid)', $q$where i.visit_id = v.id and al.source = 'payment')$q$,
     $q$where i.visit_id = v.id and al.source in ('payment', 'credit'))$q$),
    ('public.report_case_lines(date,date,uuid)', $q$from clinic_reception.allocations al join clinic_reception.payments p on p.id = al.payment_id$q$,
     $q$from clinic_reception.receipt_pays al join clinic_reception.payments p on p.id = al.payment_id$q$),
    ('clinic_finance.movement_people(uuid)', $q$select a.invoice_id id from pay join clinic_reception.allocations a on a.payment_id = pay.id$q$,
     $q$select a.invoice_id id from pay, clinic_reception.receipt_pays a where a.payment_id = p_source$q$),
    ('clinic_finance.movement_people(uuid)', $q$coalesce((select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id), (select adv.doc from adv))$q$,
     $q$coalesce((select adv.doc from adv), (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id))$q$),
    ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', $q$select string_agg(distinct i.description,' + ') descr from clinic_reception.allocations a$q$,
     $q$select string_agg(distinct i.description,' + ') descr from clinic_reception.receipt_pays a$q$),
    ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', $q$select e.name payer,c.amount claim,i.amount total from clinic_reception.allocations a$q$,
     $q$select e.name payer,c.amount claim,i.amount total from clinic_reception.receipt_pays a$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
