-- Exact way back of 20270104300000_waiver_first_case.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.line_relief_term_share(uuid)', array['569129dd9f4f230c33f9a9273c30a95e'], array['7cc766741e7959b86673aafd77121c0a']),
    ('clinic_reception.line_relief_share(uuid,numeric)', array['cd0bb6be57579fdce13b6424e84f48ba'], array['fd88f97348951d1d1f13253a92cfa920'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.line_relief_term_share(uuid)', $q$ag := clinic_reception.line_relief_agreement(o.id);
  if ag.finance_contract_id is null then return null;$q$,
     $q$select * into ag from clinic_reception.doctor_agreements x
   where x.workspace_id = o.workspace_id and x.provider_id = o.provider_id and x.service_code = o.snapshot->>'code' and x.status = 'active'
     and v_today between x.valid_from and x.valid_to and x.finance_contract_id is not null
   order by x.valid_from desc limit 1;
  if not found then return null;$q$),
    ('clinic_reception.line_relief_share(uuid,numeric)', $q$ag := clinic_reception.line_relief_agreement(o.id);
  if ag.provider_id is null then return$q$,
     $q$select * into ag from clinic_reception.doctor_agreements x
   where x.workspace_id = o.workspace_id and x.provider_id = o.provider_id and x.service_code = o.snapshot->>'code' and x.status = 'active'
     and (now() at time zone 'Africa/Cairo')::date between x.valid_from and x.valid_to
   order by x.valid_from desc limit 1;
  if not found then return$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_reception.line_relief_agreement(uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
