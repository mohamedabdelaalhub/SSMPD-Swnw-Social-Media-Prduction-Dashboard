-- J1 of the 2026-12-18 finance audit (docs/audits/2026-12-18-finance-audit.md #6, D-packages-insurance-journal-reports.md J1): a credit
-- note could be approved on a service that was already voided («إلغاء خدمة اتدخلت بالغلط», or a whole-visit void), because its approval
-- counts only earlier credit notes and never looks at the order. Revenue (4192), the patient credit (2150) and the doctor fee (2120/5111)
-- were then reversed twice.
--   * Filing a credit note (BEFORE INSERT): refused when the service is no longer executed (order not 'completed') or a service_void on the
--     same invoice is waiting for review.
--   * Approving a credit note (BEFORE UPDATE OF status, pending → approved — whichever function approves it): refused when the order is
--     no longer 'completed', or when this note + every approved credit_note / service_void on the invoice would exceed the patient share
--     (amount − payer_amount, the same bound service_void uses). The approval's postings run in the same transaction and roll back with it.
--   * A credit note still pending on a voided service can only be rejected (that review is untouched).
-- Triggers only; no function body rewritten. Nothing removed.
-- Rollback: supabase/rollbacks/20261218240000_credit_note_voided.rollback.sql — live dry-run: tests/credit-note-voided-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.credit_note_void_guard()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.requests') is null or to_regclass('clinic_reception.orders') is null or to_regclass('clinic_reception.invoices') is null
     or to_regprocedure('clinic_reception.correction_request_check()') is null then
    raise exception 'طبّق تصحيحات الاستقبال (20261115240000 إلغاء خدمة اتدخلت بالغلط) الأول'; end if;
end $$;

create function clinic_reception.credit_note_void_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare inv clinic_reception.invoices%rowtype; ord clinic_reception.orders%rowtype; credited numeric;
begin
  select * into inv from clinic_reception.invoices where id = new.subject_id and workspace_id = new.workspace_id;
  if not found or inv.kind <> 'service' then return new; end if;            -- the review keeps its own «اختر فاتورة خدمة منفذة»
  if tg_op = 'INSERT' then
    select * into ord from clinic_reception.orders where id = inv.order_id;
  else
    select * into ord from clinic_reception.orders where id = inv.order_id for update;
  end if;
  if not found or ord.status <> 'completed' then
    raise exception 'الخدمة دي اتلغت — مينفعش يتعمل عليها إشعار دائن (اتعكست قيمتها بالكامل قبل كده)' using hint = 'credit_note_voided'; end if;
  if tg_op = 'INSERT' then
    if exists (select 1 from clinic_reception.requests q where q.workspace_id = new.workspace_id and q.kind = 'service_void'
                and q.subject_id = inv.id and q.status = 'pending') then
      raise exception 'فيه طلب إلغاء للخدمة دي مستني المراجعة — استنى قراره الأول' using hint = 'credit_note_voided'; end if;
    return new;
  end if;
  select coalesce(sum(q.amount), 0) into credited from clinic_reception.requests q
   where q.workspace_id = new.workspace_id and q.kind in ('credit_note', 'service_void') and q.subject_id = inv.id and q.status = 'approved' and q.id <> new.id;
  if credited + new.amount > inv.amount - coalesce(inv.payer_amount, 0) then
    raise exception 'قيمة الإشعار مع اللي اتعكس قبل كده أكبر من قيمة الخدمة' using hint = 'credit_note_voided'; end if;
  return new;
end $$;
revoke all on function clinic_reception.credit_note_void_guard() from public, anon, authenticated;

create trigger trg_000_credit_note_void_file before insert on clinic_reception.requests
  for each row when (new.kind = 'credit_note') execute function clinic_reception.credit_note_void_guard();
create trigger trg_credit_note_void_review before update of status on clinic_reception.requests
  for each row when (new.kind = 'credit_note' and old.status = 'pending' and new.status = 'approved') execute function clinic_reception.credit_note_void_guard();
commit;
