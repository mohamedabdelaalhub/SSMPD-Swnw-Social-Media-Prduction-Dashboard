-- Exact rollback of 20261215540000_correction_late_add. Refused once a late add was filed (its requests rows need a decision first).
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_reception.late_adds') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_reception.late_adds) or exists (select 1 from clinic_reception.requests where kind = 'late_add') then
    raise exception 'الرجوع ممنوع — فيه طلبات «خدمة اتاخدت ونُسيت» اتعملت'; end if;
  if position('correction_late_add wrapper' in pg_get_functiondef('clinic_reception.review_operation(uuid,jsonb,uuid)'::regprocedure)) = 0
     or position('correction_late_add wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = 0
     or position('correction_late_add wrapper' in pg_get_functiondef('public.clinic_finance_corrections(text,jsonb,uuid)'::regprocedure)) = 0 then
    raise exception 'فيه ملف تاني لفّ نفس الدوال بعد الملف ده — ارجعه الأول'; end if;
end $$;
drop function public.clinic_finance_corrections(text, jsonb, uuid);
alter function clinic_reception.corrections_before_late_add(text, jsonb, uuid) set schema public;
alter function public.corrections_before_late_add(text, jsonb, uuid) rename to clinic_finance_corrections;
revoke all on function public.clinic_finance_corrections(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_corrections(text, jsonb, uuid) to authenticated;
drop function public.clinic_review_inbox();
alter function clinic_reception.review_inbox_before_late_add() set schema public;
alter function public.review_inbox_before_late_add() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function public.clinic_reception_late_add(uuid, text, jsonb);
drop trigger trg_late_add_on_execute on clinic_reception.orders;
drop function clinic_reception.late_add_on_execute();
drop function clinic_reception.review_operation(uuid, jsonb, uuid);
alter function clinic_reception.review_operation_before_late_add(uuid, jsonb, uuid) rename to review_operation;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;
drop table clinic_reception.late_adds;
do $$ declare r record; c text; begin
  for r in select * from clinic_reception.late_add_saved_defs loop
    if r.sig like 'constraint:%' then
      c := substring(r.sig from 12);
      if c = 'requests_kind_check' then
        execute 'alter table clinic_reception.requests drop constraint requests_kind_check';
        execute 'alter table clinic_reception.requests add constraint requests_kind_check ' || r.def;
      else
        execute format('alter table clinic_reception.error_reports drop constraint %I', c);
        execute format('alter table clinic_reception.error_reports add constraint %I ', c) || r.def;
      end if;
    else
      execute r.def;
    end if;
  end loop;
end $$;
drop table clinic_reception.late_add_saved_defs;
notify pgrst, 'reload schema';
commit;
