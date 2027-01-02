-- Rollback of 20270104130000_allergy_none_words.sql: allergy_none goes back letter for letter (md5 checked).
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if md5(pg_get_functiondef('public.allergy_none(text)'::regprocedure)) <> 'd8b3c377590abb1856a3168e5e718855' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
end $$;
-- grant-decision: public.allergy_none
CREATE OR REPLACE FUNCTION public.allergy_none(p text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select public.allergy_norm(p) ~ '^(لا|لا يوجد|لا توجد|لايوجد|لاتوجد|مفيش|مافيش|no|none|nil|nka|nkda)( (اي )?(حساسيه|allergy|allergies)( (من|ضد) (اي )?(ال)?(ادويه|دواء))?)?$'
$function$;
do $$ begin
  if md5(pg_get_functiondef('public.allergy_none(text)'::regprocedure)) <> '7a1815c549fb006c76b013e9ce2ea7fc' then raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
