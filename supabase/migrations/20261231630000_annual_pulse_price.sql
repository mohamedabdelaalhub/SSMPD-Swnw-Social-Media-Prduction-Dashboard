-- The yearly change of a price list keeps the laser pulse to the piastre.
-- Before: every price was rounded to the unit picked on the screen, so a pulse of 0.75 with +10% became 1.00 (+33%), and with a unit of 5 it became 0, which stopped the whole change with an
-- English message. Now a laser pulse and a price under 1 pound (the two cases the desk price keeps as they are: clinic_prices.is_pulse, clinic_prices.round_unit) are rounded to 0.01 whatever the unit; every other service as before. price_lists_workspace also names the pulses
-- (pulse_services), so the window shows the same «بعد» before saving. Saved lists are not touched.
-- Rollback: supabase/rollbacks/20261231630000_annual_pulse_price.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.price_import_command(text,jsonb)', $q$fixed_price=round((fixed_price*(1+(r->>'percent')::numeric/100))/(p_payload->>'rounding')::numeric)*(p_payload->>'rounding')::numeric where list_id=lid$q$,
     $q$fixed_price=case when fixed_price<1 or clinic_prices.is_pulse(service_id) then round(fixed_price*(1+(r->>'percent')::numeric/100),2) else round((fixed_price*(1+(r->>'percent')::numeric/100))/(p_payload->>'rounding')::numeric)*(p_payload->>'rounding')::numeric end where list_id=lid$q$),
    ('public.price_lists_workspace_before_money_scope()', $q$jsonb_build_object('is_super',public.is_super(),$q$,
     $q$jsonb_build_object('pulse_services',(select coalesce(jsonb_agg(s.id),'[]') from public.pricing_services s where clinic_prices.is_pulse(s.id)),'is_super',public.is_super(),$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
