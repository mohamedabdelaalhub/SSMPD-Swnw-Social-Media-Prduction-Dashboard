-- Rollback of 20261231650000_payout_withdraw: the withdraw step goes away; requests already withdrawn stay rejected.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_doctor_command(text,jsonb,uuid)', $q$declare k text; amt numeric;
begin
  if p_action = 'payout_withdraw' then return clinic_finance.payout_withdraw(p_payload); end if;
$q$,
     $q$declare k text; amt numeric;
begin
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.payout_withdraw(jsonb);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
