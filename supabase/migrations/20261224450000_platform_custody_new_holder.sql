-- «عهدة المنصات»: another person can take charge while envelopes are still on their way (via the main chat, 2026-12-25).
-- Until now the change was refused while any share was «في الطريق». Nobody can press «استلمت» for a holder who has left, so the envelopes
-- kept the change blocked, and the change kept the envelopes waiting. An envelope on its way is in no one's custody yet: it stays on 1119 and
-- appears to the new person in charge, who counts it and presses «استلمت».
-- Still refused, as before: a custody shift that is not closed and reviewed, money held in the custody, a payment or a return not decided yet
-- (each platform counts by itself now, so +100 on one and -100 on another no longer reads as an empty custody).
-- Changed: that one condition in clinic_finance.platform_custody_ensure_register. No table, grant, entry or row changes.
begin;
set local lock_timeout = '5s';

do $mig$
declare d text; a text := $a$select coalesce(sum(h.held + h.in_transit + h.pending_pay + h.returning_), 0) into busy from clinic_finance.platform_custody_held() h;$a$; b text := $b$select coalesce(sum(abs(h.held) + h.pending_pay + h.returning_), 0) into busy from clinic_finance.platform_custody_held() h;$b$;
begin
  if to_regprocedure('clinic_finance.platform_custody_ensure_register(uuid)') is null then raise exception '20261207300000 (خزنة عهدة المنصات) مش متطبّق'; end if;
  d := pg_get_functiondef('clinic_finance.platform_custody_ensure_register(uuid)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception '20261224450000: platform_custody_ensure_register is not the expected version'; end if;
  execute replace(d, a, b);
end $mig$;

notify pgrst, 'reload schema';
commit;
