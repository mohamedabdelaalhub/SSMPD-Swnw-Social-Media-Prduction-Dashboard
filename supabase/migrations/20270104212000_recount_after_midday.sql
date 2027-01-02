-- «عِد الجرد وسلّم تاني»: a refused end-of-shift handover can be counted again even when a midday handover of the same shift was received.
-- Before: any received handover of the shift stopped it, and with it every other way to move that cash. Now only a received handover made at or after the end of the shift does.
-- Rollback: supabase/rollbacks/20270104212000_recount_after_midday.rollback.sql — live test: tests/check-fix-recount-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.treasury_command_before_platform(text,jsonb,uuid)', array['bf9580b7e2d7b4c5840ff7a23ef28660'], array['c122de02e47968b375950ce004d159c4'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.treasury_command_before_platform(text,jsonb,uuid)', $q$where from_shift=s.id and status='approved') then raise exception 'إعادة الجرد$q$,
     $q$where from_shift=s.id and status='approved' and created_at>=s.ended_at) then raise exception 'إعادة الجرد$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
