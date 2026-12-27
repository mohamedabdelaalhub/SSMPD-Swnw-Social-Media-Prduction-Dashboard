-- Rollback of 20261223250000_price_resolve_shortcut: clinic_prices.resolve comes back exactly as saved.
begin;
set local lock_timeout = '3s';
do $do$ declare d text; m text; begin
  if to_regclass('clinic_prices.resolve_shortcut_saved') is null then raise exception 'الملف ده مش متطبق'; end if;
  select md5(prosrc) into m from pg_proc where oid = 'clinic_prices.resolve(uuid,numeric,date,uuid)'::regprocedure;
  if m <> 'b9de5d09a13559c3b153e9b85c338952' then raise exception 'clinic_prices.resolve اتغيّرت بعد التطبيق (md5 %) — راجع الفرق الأول', m; end if;
  select def into d from clinic_prices.resolve_shortcut_saved; execute d;
end $do$;
drop table clinic_prices.resolve_shortcut_saved;
commit;
