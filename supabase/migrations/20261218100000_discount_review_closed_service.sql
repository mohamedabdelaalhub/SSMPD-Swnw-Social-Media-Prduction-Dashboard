-- Discount review on a service that is no longer open (owner bug 2026-12-18, visit 634: a pending «خصم 20%» on a line that was cancelled
-- afterwards; «اعتماد» AND «رفض» both failed with «الخدمة لم تعد قابلة للخصم», so the request was stuck in the approvals list).
-- clinic_reception.service_operation 'discount_review' — ONE line patched (exact anchor counted once, previous body saved):
--   * «رفض» always works on a pending request (nothing changes on the order — the request is just closed);
--   * «اعتماد» on a line that is not 'ordered' any more says what to do: reject, and reception files the discount again on the open line.
-- Rollback: supabase/rollbacks/20261218100000_discount_review_closed_service.rollback.sql
begin;

do $$ declare d text := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  a text := $a$if not exists(select 1 from clinic_reception.orders where id=dr.order_id and status='ordered') then raise exception 'الخدمة لم تعد قابلة للخصم';end if;$a$;
begin
  if to_regclass('clinic_reception.discount_review_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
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

commit;
