-- Rollback of 20261219200000_arrival_void_fields.sql: every wrapped snapshot and public.clinic_review_inbox back exactly as before
-- (same schema, same name, same grants), the helpers and the saved table dropped. Nothing was written by the migration, so nothing else.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.av_decorate(jsonb)') is null or to_regclass('clinic_reception.av_fields_saved') is null
     or to_regprocedure('clinic_finance.review_inbox_before_av_file()') is null then
    raise exception 'ملف «حقول رد فلوس الوصول» (20261219200000) مش متطبّق'; end if;
end $$;

drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_av_file() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

do $$
declare s record;
begin
  for s in select * from clinic_reception.av_fields_saved order by name loop
    execute format('drop function %I.%I(%s)', s.schema_name, s.name, s.ident_args);
    if s.schema_name <> 'clinic_reception' then
      execute format('alter function clinic_reception.%I(%s) set schema %I', 'av_before_' || s.name, s.ident_args, s.schema_name); end if;
    execute format('alter function %I.%I(%s) rename to %I', s.schema_name, 'av_before_' || s.name, s.ident_args, s.name);
    execute format('revoke all on function %I.%I(%s) from public, anon, authenticated', s.schema_name, s.name, s.ident_args);
    if cardinality(s.grantees) > 0 then
      execute format('grant execute on function %I.%I(%s) to %s', s.schema_name, s.name, s.ident_args, array_to_string(s.grantees, ', ')); end if;
  end loop;
end $$;

drop function clinic_reception.av_decorate(jsonb);
drop function clinic_reception.av_uuid(text);
drop table clinic_reception.av_fields_saved;
-- <<< rollback <<<
commit;
