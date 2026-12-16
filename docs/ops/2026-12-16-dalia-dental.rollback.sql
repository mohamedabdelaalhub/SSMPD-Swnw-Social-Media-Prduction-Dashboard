-- Rollback of docs/ops/2026-12-16-dalia-dental.sql: removes the «الاسنان» extra-department row(s) it added for EMP-000036 (live
-- c51b2a21 + training twin 8cf14a30…). Refused while she has a booked / arrived dental booking (it would be refused at arrival).
begin;
do $$ declare n int; begin
  select count(*) into n from clinic_reception.appointments a join clinic_reception.services s on s.id = a.service_id
   where a.provider_id = 'c51b2a21-becb-4c11-908a-54e1bd0accec' and a.status in ('booked', 'arrived') and clinic_reception.norm_ar(s.department) = 'الاسنان';
  if n > 0 then raise exception 'rollback refused: % open dental booking(s) for Dr Dalia — move them first', n; end if;
  delete from clinic_reception.provider_departments pd using clinic_reception.providers p
   where pd.provider_id = p.id and p.doctor_key = 'EMP-000036' and (p.id = 'c51b2a21-becb-4c11-908a-54e1bd0accec' or p.id::text like '8cf14a30%')
     and clinic_reception.norm_ar(pd.department) = 'الاسنان';
  get diagnostics n = row_count; raise notice 'removed % row(s)', n;
end $$;
commit;
