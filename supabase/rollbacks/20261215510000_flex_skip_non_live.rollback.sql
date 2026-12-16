-- Exact rollback of 20261215510000_flex_skip_non_live: the saved body of clinic_people.flex_on_availability comes back.
begin;
set local lock_timeout = '5s';
do $$ declare d text; begin
  if to_regclass('clinic_people.flex_skip_saved_def') is null then raise exception 'الملف مش متطبق'; end if;
  if position('flex_skip_non_live' in pg_get_functiondef('clinic_people.flex_on_availability()'::regprocedure)) = 0 then
    raise exception 'flex_on_availability اتغيّرت بعد الملف ده — راجع'; end if;
  select def into d from clinic_people.flex_skip_saved_def where sig = 'clinic_people.flex_on_availability()';
  execute d;
  drop table clinic_people.flex_skip_saved_def;
end $$;
commit;
