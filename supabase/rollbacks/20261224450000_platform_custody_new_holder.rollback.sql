-- rollback of 20261224450000_platform_custody_new_holder: the condition as it was (a share on its way blocks the change of the person in charge)
begin;
set local lock_timeout = '5s';

do $mig$
declare d text; a text := $a$select coalesce(sum(abs(h.held) + h.pending_pay + h.returning_), 0) into busy from clinic_finance.platform_custody_held() h;$a$; b text := $b$select coalesce(sum(h.held + h.in_transit + h.pending_pay + h.returning_), 0) into busy from clinic_finance.platform_custody_held() h;$b$;
begin
  if to_regprocedure('clinic_finance.platform_custody_ensure_register(uuid)') is null then raise exception '20261207300000 (خزنة عهدة المنصات) مش متطبّق'; end if;
  d := pg_get_functiondef('clinic_finance.platform_custody_ensure_register(uuid)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception '20261224450000 is not applied'; end if;
  execute replace(d, a, b);
end $mig$;

notify pgrst, 'reload schema';
commit;
