-- Rollback of 20261218474000_treasury_officer.sql: removes the key from anyone who has it, puts back admin_extra_roles_role_check,
-- clinic_finance_arrival_void_review, clinic_finance_review_shift and clinic_review_inbox exactly as before, drops what was added.
-- Shift reviews and «راجعت» already done by a treasury officer stay as they are (they are the record of who checked what).
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.treasury_officer()') is null or to_regclass('clinic_finance.treasury_officer_saved') is null
     or to_regprocedure('clinic_finance.review_shift_before_officer(uuid,text)') is null
     or to_regprocedure('clinic_finance.review_inbox_before_officer()') is null then
    raise exception 'ملف «مسئول الخزنة» (20261218474000) مش متطبّق'; end if;
end $$;

delete from public.admin_extra_roles where role = 'treasury_officer';

drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_officer() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

drop function public.clinic_finance_review_shift(uuid, text);
alter function clinic_finance.review_shift_before_officer(uuid, text) rename to clinic_finance_review_shift;
alter function clinic_finance.clinic_finance_review_shift(uuid, text) set schema public;
revoke all on function public.clinic_finance_review_shift(uuid, text) from public, anon;
grant execute on function public.clinic_finance_review_shift(uuid, text) to authenticated;

do $$ begin
  execute (select def from clinic_finance.treasury_officer_saved where name = 'arrival_void_review');
  execute 'alter table public.admin_extra_roles drop constraint admin_extra_roles_role_check';
  execute 'alter table public.admin_extra_roles add constraint admin_extra_roles_role_check '
          || (select def from clinic_finance.treasury_officer_saved where name = 'extra_roles_check');
end $$;

drop function clinic_finance.treasury_officer_shift_ok(uuid);
drop function clinic_finance.treasury_officer();
drop table clinic_finance.treasury_officer_saved;
-- <<< rollback <<<
commit;
