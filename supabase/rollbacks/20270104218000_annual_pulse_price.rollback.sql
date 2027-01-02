-- Exact way back of 20270104218000_annual_pulse_price.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.price_lists_workspace_before_money_scope()', array['125a90d5b7c264b4dc59e8be4344d50f'], array['ad169598e44a9c59a01352c71a6fd0f9']),
    ('public.price_import_command(text,jsonb)', array['d4592ece3471b97dc6a3d5709b0ba2e1'], array['f22b77adf8d8d03c430d8f8a3b7251b7'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.price_lists_workspace_before_money_scope()', $q$jsonb_build_object('pulse_services',(select coalesce(jsonb_agg(s.id),'[]') from public.pricing_services s where clinic_prices.is_pulse(s.id)),'is_super',public.is_super(),$q$,
     $q$jsonb_build_object('is_super',public.is_super(),$q$),
    ('public.price_import_command(text,jsonb)', $q$fixed_price=case when fixed_price<1 or clinic_prices.is_pulse(service_id) then round(fixed_price*(1+(r->>'percent')::numeric/100),2) else round((fixed_price*(1+(r->>'percent')::numeric/100))/(p_payload->>'rounding')::numeric)*(p_payload->>'rounding')::numeric end where list_id=lid$q$,
     $q$fixed_price=round((fixed_price*(1+(r->>'percent')::numeric/100))/(p_payload->>'rounding')::numeric)*(p_payload->>'rounding')::numeric where list_id=lid$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
