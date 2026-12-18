-- Live rollback test for 20261218240000_credit_note_voided.sql (J1: no credit note on a voided service). Run the WHOLE file as postgres,
-- BEFORE the apply. ONE transaction, ends with ROLLBACK. No fixture is created except one credit-note request row on an invoice whose
-- service was ALREADY voided on live (rolled back); no posting runs (the approval is a bare status update the guard must refuse).
--   01 body applied · 02 a credit note filed on a voided service → refused (hint credit_note_voided) · 03 a pending one (inserted without
--   the filing triggers) → «approved» refused, nothing changed · 04 info: pending credit notes on live the guard would now refuse
--   · 05 rollback body drops everything. No voided service on live → 02-03 skipped (ok).
do $g$ begin
  if to_regprocedure('clinic_reception.credit_note_void_guard()') is not null then raise exception '20261218240000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;

-- ===== migration body (verbatim between the markers; tests/credit-note-voided-sql.cjs checks it) =====
-- >>> body >>>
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
-- <<< body <<<

-- ===== the checks (owner session: the guard is a trigger, no role is needed; everything below is rolled back) =====
do $t$
declare inv clinic_reception.invoices%rowtype; who uuid; rid uuid; err text; hint text; n int; ok2 boolean := false;
begin
  insert into _r(step, ok, detail) select '01 body applied: guard + two triggers',
    (select count(*) from pg_trigger where tgname in ('trg_000_credit_note_void_file', 'trg_credit_note_void_review')) = 2, null;

  select i.* into inv from clinic_reception.invoices i join clinic_reception.orders o on o.id = i.order_id
   where i.kind = 'service' and o.status = 'cancelled'
     and exists (select 1 from clinic_reception.requests q where q.subject_id = i.id and q.kind = 'service_void' and q.status = 'approved')
   order by i.created_at desc limit 1;
  if inv.id is null then
    insert into _r(step, ok, detail) values ('02 credit note on a voided service', true, 'no voided service on live — 02-03 skipped');
  else
    select q.created_by into who from clinic_reception.requests q where q.subject_id = inv.id and q.kind = 'service_void' and q.status = 'approved' limit 1;
    begin
      insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
        values (inv.workspace_id, 'credit_note', inv.id, 0.01, '{}'::jsonb, 'اختبار تراجع', 'اختبار تراجع', who);
      err := null; hint := null;
    exception when others then get stacked diagnostics err = message_text, hint = pg_exception_hint; end;
    ok2 := hint = 'credit_note_voided';
    insert into _r(step, ok, detail) values ('02 credit note filed on a voided service → refused', ok2, coalesce(err, 'accepted'));
    if ok2 then
      begin
        execute 'set local session_replication_role = replica';
        insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
          values (inv.workspace_id, 'credit_note', inv.id, 0.01, '{}'::jsonb, 'اختبار تراجع', 'اختبار تراجع', who) returning id into rid;
        execute 'set local session_replication_role = origin';
      exception when others then
        execute 'set local session_replication_role = origin';
        insert into _r(step, ok, detail) values ('03 fixture: a pending credit note row', false, left(sqlerrm, 300)); return;
      end;
      begin
        update clinic_reception.requests set status = 'approved' where id = rid;
        err := null; hint := null;
      exception when others then get stacked diagnostics err = message_text, hint = pg_exception_hint; end;
      insert into _r(step, ok, detail) values ('03 a pending credit note on a voided service → «approved» refused, still pending',
        hint = 'credit_note_voided' and (select status from clinic_reception.requests where id = rid) = 'pending', coalesce(err, 'approved'));
    end if;
  end if;

  select count(*) into n from clinic_reception.requests q join clinic_reception.invoices i on i.id = q.subject_id and i.kind = 'service'
    left join clinic_reception.orders o on o.id = i.order_id
   where q.kind = 'credit_note' and q.status = 'pending' and (o.id is null or o.status <> 'completed');
  insert into _r(step, ok, detail) values ('04 info: pending credit notes on a voided service (can only be rejected now)', true, n::text);
end $t$;

-- ===== rollback body (verbatim between the markers; tests/credit-note-voided-sql.cjs checks it) =====
-- >>> rollback >>>
set local lock_timeout = '5s';
drop trigger trg_credit_note_void_review on clinic_reception.requests;
drop trigger trg_000_credit_note_void_file on clinic_reception.requests;
drop function clinic_reception.credit_note_void_guard();
-- <<< rollback <<<
insert into _r(step, ok, detail) select '05 rollback body drops everything',
  to_regprocedure('clinic_reception.credit_note_void_guard()') is null
  and not exists (select 1 from pg_trigger where tgname in ('trg_000_credit_note_void_file', 'trg_credit_note_void_review')), null;
select step, ok, detail from _r order by n;
rollback;
