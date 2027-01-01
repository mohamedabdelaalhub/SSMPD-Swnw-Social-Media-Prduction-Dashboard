-- Exact rollback of 20261224170000_desk_source_fix. Corrections already made stay (source and normal entries). Refused while one still waits for «راجعت».
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$
declare z record;
begin
  if to_regclass('clinic_reception.source_direct_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_reception.source_fixes where direct and reviewed_at is null) then raise exception 'فيه تصحيحات لسه ما اتراجعتش — راجعها الأول'; end if;
  if position('source_direct wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = 0
     or position('source_direct wrapper' in pg_get_functiondef('public.clinic_reception_source_fix(uuid,text,jsonb)'::regprocedure)) = 0 then
    raise exception 'فيه ملف أحدث فوق الملف ده — ارجع عنه الأول'; end if;
  if (select count(*) from clinic_reception.source_direct_saved_defs) <> 2 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for z in select * from clinic_reception.source_direct_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', z.sig; end if;
    execute z.def;
  end loop;
  drop function public.clinic_review_inbox();
  alter function clinic_finance.review_inbox_before_source_direct() rename to clinic_review_inbox;
  alter function clinic_finance.clinic_review_inbox() set schema public;
  revoke all on function public.clinic_review_inbox() from public, anon;
  grant execute on function public.clinic_review_inbox() to authenticated;
  drop function public.clinic_reception_source_fix(uuid, text, jsonb);
  alter function clinic_reception.source_fix_before_direct(uuid, text, jsonb) rename to clinic_reception_source_fix;
  alter function clinic_reception.clinic_reception_source_fix(uuid, text, jsonb) set schema public;
  revoke all on function public.clinic_reception_source_fix(uuid, text, jsonb) from public, anon;
  grant execute on function public.clinic_reception_source_fix(uuid, text, jsonb) to authenticated;
  drop function clinic_reception.source_direct_ok(uuid, uuid);
  drop table clinic_reception.source_direct_saved_defs;
  alter table clinic_reception.source_fixes drop constraint source_fixes_direct_reviewer, drop column direct, drop column reviewed_by, drop column reviewed_at, drop column review_note, drop column fee_before, drop column fee_after;
end $$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
