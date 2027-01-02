-- The yearly change of a price list keeps the laser pulse to the piastre.
-- Before: every price was rounded to the unit picked on the screen, so a pulse of 0.75 with +10% became 1.00 (+33%), and with a unit of 5 it became 0, which stopped the whole change with an
-- English message. Now a laser pulse and a price under 1 pound (the two cases the desk price keeps as they are: clinic_prices.is_pulse, clinic_prices.round_unit) are rounded to 0.01 whatever the unit; every other service as before. price_lists_workspace also names the pulses
-- (pulse_services), so the window shows the same «بعد» before saving. Saved lists are not touched.
-- Rollback: supabase/rollbacks/20270104218000_annual_pulse_price.rollback.sql — live test: tests/check-fix-annual-pulse-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.price_import_command(text,jsonb)', array['f22b77adf8d8d03c430d8f8a3b7251b7'], array['d4592ece3471b97dc6a3d5709b0ba2e1']),
    ('public.price_lists_workspace_before_money_scope()', array['ad169598e44a9c59a01352c71a6fd0f9'], array['125a90d5b7c264b4dc59e8be4344d50f'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.price_import_command(text,jsonb)', $q$fixed_price=round((fixed_price*(1+(r->>'percent')::numeric/100))/(p_payload->>'rounding')::numeric)*(p_payload->>'rounding')::numeric where list_id=lid$q$,
     $q$fixed_price=case when fixed_price<1 or clinic_prices.is_pulse(service_id) then round(fixed_price*(1+(r->>'percent')::numeric/100),2) else round((fixed_price*(1+(r->>'percent')::numeric/100))/(p_payload->>'rounding')::numeric)*(p_payload->>'rounding')::numeric end where list_id=lid$q$),
    ('public.price_lists_workspace_before_money_scope()', $q$jsonb_build_object('is_super',public.is_super(),$q$,
     $q$jsonb_build_object('pulse_services',(select coalesce(jsonb_agg(s.id),'[]') from public.pricing_services s where clinic_prices.is_pulse(s.id)),'is_super',public.is_super(),$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
