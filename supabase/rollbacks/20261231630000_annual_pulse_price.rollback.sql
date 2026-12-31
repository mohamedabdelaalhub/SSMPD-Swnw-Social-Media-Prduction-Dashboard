-- Rollback of 20261231630000_annual_pulse_price: the changed lines go back letter for letter. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.price_lists_workspace_before_money_scope()', $q$jsonb_build_object('pulse_services',(select coalesce(jsonb_agg(s.id),'[]') from public.pricing_services s where clinic_prices.is_pulse(s.id)),'is_super',public.is_super(),$q$,
     $q$jsonb_build_object('is_super',public.is_super(),$q$),
    ('public.price_import_command(text,jsonb)', $q$fixed_price=case when fixed_price<1 or clinic_prices.is_pulse(service_id) then round(fixed_price*(1+(r->>'percent')::numeric/100),2) else round((fixed_price*(1+(r->>'percent')::numeric/100))/(p_payload->>'rounding')::numeric)*(p_payload->>'rounding')::numeric end where list_id=lid$q$,
     $q$fixed_price=round((fixed_price*(1+(r->>'percent')::numeric/100))/(p_payload->>'rounding')::numeric)*(p_payload->>'rounding')::numeric where list_id=lid$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
