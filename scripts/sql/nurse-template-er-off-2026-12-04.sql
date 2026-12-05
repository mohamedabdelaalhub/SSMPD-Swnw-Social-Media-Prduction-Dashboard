-- Owner 2026-12-04: «التمريض مش بياخذ اي نسب علي خدمات تحدث داخل المركز ولكن بياخد من خدمات تحدث منزلية».
-- Switches OFF the in-centre ER rows («تمريض طوارئ داخل المركز — ممرض/ة 20% …») of the automatic nurse-contracts template (20261205250000,
-- live), so a NEW nurse no longer gets 20% requests on them. The home rows («تمريض منزلي …») stay on. Nothing is deleted ('off' keeps the row).
-- Runs the real RPC public.clinic_finance_nurse_template('off') as the REAL owner account (super admin) in an authenticated window, so the
-- audit rows (nurse_template_off) carry his id. ROLLBACK BY DEFAULT: prints BEFORE / AFTER; the main chat changes the last line to COMMIT
-- (owner's words) and runs it again. Expected: 17 rows switched off, 0 home rows touched.
begin;
select 'BEFORE' phase, active, (reference like 'تمريض طوارئ داخل المركز%') er, count(*) from clinic_finance.nurse_contract_template group by 2, 3 order by 2, 3;
do $$
declare owner_u uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and active and role = 'super_admin');
  s text; n int := 0;
begin
  if owner_u is null then raise exception 'حساب المالك مش موجود أو مش سوبر أدمن'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', owner_u::text, true);
  for s in select scope from clinic_finance.nurse_contract_template where active and reference like 'تمريض طوارئ داخل المركز%' order by scope loop
    execute 'set local role authenticated';
    perform public.clinic_finance_nurse_template('off', jsonb_build_object('scope', s));
    execute 'reset role';
    n := n + 1;
  end loop;
  if n <> 17 then raise exception 'المتوقع 17 خدمة طوارئ في القايمة، لقيت % — راجع قبل التشغيل', n; end if;
  if exists (select 1 from clinic_finance.nurse_contract_template where reference like 'تمريض منزلي%' and not active and updated_at >= now() - interval '1 minute') then
    raise exception 'سطر منزلي اتقفل بالغلط'; end if;
end $$;
select 'AFTER' phase, active, (reference like 'تمريض طوارئ داخل المركز%') er, count(*) from clinic_finance.nurse_contract_template group by 2, 3 order by 2, 3;
select 'AUDIT' phase, count(*) from clinic_finance.audit where action = 'nurse_template_off' and created_at >= now() - interval '1 minute';
rollback;   -- change to COMMIT to apply (main chat, owner's words)
