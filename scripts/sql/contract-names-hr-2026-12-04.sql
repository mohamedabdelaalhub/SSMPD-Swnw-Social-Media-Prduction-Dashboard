-- One-time: unify doctor_contracts.doctor_name (and payload->>'doctor_name') to the HR name (owner 2026-12-04 «موافق نوحد الأسماء»).
-- ROLLBACK BY DEFAULT: run as postgres; it prints BEFORE / AFTER and ends in ROLLBACK. To apply, the main chat changes the last line to COMMIT
-- (only with the owner's words) and runs it again. Nothing else is changed: amounts, rates, dates, status, reviewers stay as they are.
-- Scope = the 6 keys whose HR name is the same person (checked by hand on live 2026-12-04). The HR name must still be exactly the expected one,
-- or the script stops. LEFT OUT on purpose (different first/middle name — the owner decides): EMP-000044 («د.أيمن احمد عبدالله» vs HR
-- «د.أيمن عبدالله») and EMP-000048 («د.أحمد محمد أبو طالب» vs HR «د.محمد أبو طالب»).
-- Note: EMP-000006 has no «د.» in HR («خلود علاء الدين شلتوت», kind both) — the contracts follow HR exactly; HR can add the prefix there.
begin;
create temp table nm_keys(code text primary key, hr text not null) on commit drop;
insert into nm_keys values
  ('EMP-000006', 'خلود علاء الدين شلتوت'), ('EMP-000023', 'د.شادي حسام'), ('EMP-000031', 'د.أحمد سمير'),
  ('EMP-000035', 'د.شيماء خليفة'), ('EMP-000036', 'د.داليا سعيد'), ('EMP-000038', 'د.عمر خالد');
do $$ declare bad text; begin
  select string_agg(k.code, ', ') into bad from nm_keys k left join clinic_people.people p on p.code = k.code where p.full_name is distinct from k.hr;
  if bad is not null then raise exception 'اسم الموارد البشرية اتغير لـ: % — راجع قبل التشغيل', bad; end if;
end $$;

select 'BEFORE' phase, c.doctor_key, c.doctor_name, c.payload->>'doctor_name' payload_name, count(*) n
  from clinic_finance.doctor_contracts c join nm_keys k on k.code = c.doctor_key
 where c.doctor_name is distinct from k.hr or (c.payload ? 'doctor_name' and c.payload->>'doctor_name' is distinct from k.hr)
 group by 2, 3, 4 order by 2, 3;

with ch as (
  update clinic_finance.doctor_contracts c
     set doctor_name = k.hr,
         payload = case when c.payload ? 'doctor_name' then jsonb_set(c.payload, '{doctor_name}', to_jsonb(k.hr)) else c.payload end
    from nm_keys k
   where k.code = c.doctor_key
     and (c.doctor_name is distinct from k.hr or (c.payload ? 'doctor_name' and c.payload->>'doctor_name' is distinct from k.hr))
  returning c.doctor_key, c.id)
insert into clinic_finance.audit(actor, action, entity_id, detail)
select 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', 'doctor_contract_name_unify', min(ch.id::text)::uuid,
       jsonb_build_object('doctor_key', ch.doctor_key, 'hr_name', (select hr from nm_keys where code = ch.doctor_key), 'rows', count(*),
                          'reason', 'قرار المالك 2026-12-04: نوحد الأسماء على اسم الموارد البشرية')
  from ch group by ch.doctor_key;

select 'AFTER' phase, c.doctor_key, c.doctor_name, count(*) n, count(*) filter (where c.payload ? 'doctor_name' and c.payload->>'doctor_name' <> c.doctor_name) payload_mismatch
  from clinic_finance.doctor_contracts c where c.doctor_key in (select code from nm_keys) or c.doctor_key in ('EMP-000044', 'EMP-000048')
 group by 2, 3 order by 2, 3;
select 'AUDIT' phase, detail from clinic_finance.audit where action = 'doctor_contract_name_unify' and created_at >= now() - interval '1 minute' order by id;
rollback;   -- change to COMMIT to apply (main chat, owner's words)
