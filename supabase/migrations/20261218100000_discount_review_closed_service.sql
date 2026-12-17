-- Discount review on a service that is no longer open (owner bug 2026-12-18, visit 634: a pending «خصم 20%» on a line that was cancelled
-- afterwards; «اعتماد» AND «رفض» both failed with «الخدمة لم تعد قابلة للخصم», so the request was stuck in the approvals list).
-- clinic_reception.service_operation 'discount_review' — ONE line patched (exact anchor counted once, previous body saved):
--   * «رفض» always works on a pending request (nothing changes on the order — the request is just closed);
--   * «اعتماد» on a line that is not 'ordered' any more says what to do: reject, and reception files the discount again on the open line.
-- Owner 2026-12-18 «وهو ليه الملغي يظهر في الطلبات؟»: when a waiting line stops being open (cancelled / voided / replaced) or its service is
-- swapped, every PENDING discount request on it closes by itself — status 'rejected' + review_note «اتقفل — الخدمة اتلغت» (or «اتغيّرت»),
-- so the approver's list never shows it; the existing decision-notice trigger (20261205430000) tells the requester on their bell.
-- Requests already pending on closed lines are NOT touched here (listed read-only first; a separate ops step).
-- Rollback: supabase/rollbacks/20261218100000_discount_review_closed_service.rollback.sql
begin;

do $$ declare d text := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  a text := $a$if not exists(select 1 from clinic_reception.orders where id=dr.order_id and status='ordered') then raise exception 'الخدمة لم تعد قابلة للخصم';end if;$a$;
begin
  if to_regclass('clinic_reception.discount_review_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'discount_requests' and column_name = 'review_note') then
    raise exception 'discount_requests.review_note موجود من قبل'; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'سطر مراجعة الخصم في service_operation اتغيّر (md5 %)', md5(d); end if;
end $$;

create table clinic_reception.discount_review_saved_defs(name text primary key, def text not null);
alter table clinic_reception.discount_review_saved_defs enable row level security;
revoke all on clinic_reception.discount_review_saved_defs from public, anon, authenticated;
insert into clinic_reception.discount_review_saved_defs values
  ('service_operation', pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure));

do $$ declare d text := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  a text := $a$if not exists(select 1 from clinic_reception.orders where id=dr.order_id and status='ordered') then raise exception 'الخدمة لم تعد قابلة للخصم';end if;$a$;
  b text := $b$if review and not exists(select 1 from clinic_reception.orders where id=dr.order_id and status='ordered') then raise exception 'الخدمة دي اتلغت أو اتنفذت — الخصم ما ينفعش يتعتمد عليها. ارفض الطلب وخلي الاستقبال يطلب الخصم تاني على الخدمة اللي لسه مفتوحة';end if;$b$;
begin
  execute replace(d, a, b);
end $$;

alter table clinic_reception.discount_requests add column review_note text;

create function clinic_reception.close_line_discounts() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if old.status = 'ordered' and (new.status is distinct from 'ordered' or new.service_id is distinct from old.service_id) then
    update clinic_reception.discount_requests
       set status = 'rejected',
           review_note = case when new.status = 'ordered' then 'اتقفل — الخدمة اتغيّرت' else 'اتقفل — الخدمة اتلغت' end
     where order_id = new.id and status = 'pending';
  end if;
  return new;
end $$;
revoke all on function clinic_reception.close_line_discounts() from public, anon, authenticated;
create trigger trg_close_line_discounts after update of status, service_id on clinic_reception.orders
  for each row execute function clinic_reception.close_line_discounts();

commit;
