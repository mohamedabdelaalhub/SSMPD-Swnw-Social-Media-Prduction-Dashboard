-- «لا توجد حساسية» is understood in the words people really write.
-- Before: public.allergy_none knew «لا يوجد» only when it was ALL the text. Two nurses who both wrote «no» («لا يوجد، مفيش», joined by the pre-examination since 20261231950000), or one who
--   wrote «لا يعاني من حساسية», showed the doctor a red «مسجَّل» warning for a patient without an allergy; a warning that is often wrong is soon not read.
-- Now: the text is cut at its commas and lines, and it means «none» only when EVERY part says so. One part that names anything («لا يوجد، بنسلين», «لا توجد حساسية إلا من السلفا») keeps the
--   whole text as a recorded allergy, as before. An empty text is still «not asked».
-- Same signature, grants (none) and search_path; patient_allergy_core and patient_allergy_record read it and are not touched. No row is changed.
-- Rollback: supabase/rollbacks/20270104130000_allergy_none_words.rollback.sql — tests: tests/allergy-none-words-sql.cjs, tests/patient-safety-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if md5(pg_get_functiondef('public.allergy_none(text)'::regprocedure)) = 'd8b3c377590abb1856a3168e5e718855' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if md5(pg_get_functiondef('public.allergy_none(text)'::regprocedure)) <> '7a1815c549fb006c76b013e9ce2ea7fc' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.allergy_none
create or replace function public.allergy_none(p text) returns boolean language sql immutable set search_path = pg_catalog, public as $$
  select coalesce(bool_and(n ~ ('^(لا|لا يوجد|لا توجد|لايوجد|لاتوجد|مفيش|مافيش|بدون|ليس (لديه|لديها|عنده|عندها)|لا (يعاني|تعاني)( من)?|(ما ?)?(عندوش|عندهاش)|معندوش|معندهاش|no|no known|none|nil|nka|nkda)'
      || '( (اي )?(drug )?(حساسيه|allergy|allergies)( (من|ضد) (اي )?(ال)?(ادويه|دواء))?)?$')), false)
    from (select public.allergy_norm(x) n from regexp_split_to_table(coalesce(p, ''), '[،,؛;/|' || chr(10) || chr(13) || ']+') x) z where n <> ''
$$;
do $$ begin
  if md5(pg_get_functiondef('public.allergy_none(text)'::regprocedure)) <> 'd8b3c377590abb1856a3168e5e718855' then raise exception 'نص الدالة بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
