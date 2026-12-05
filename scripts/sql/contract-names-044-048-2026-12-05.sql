-- Follow-up to scripts/sql/contract-names-hr-2026-12-04.sql (#1135). Owner 2026-12-04, verbatim: «أيمن هو نفس الشخص / أحمد محمد أبو طالب هو
-- نفس الاسم / خلود شلتوت هي خلود علاء الدين شلتوت».
--   EMP-000044 → the HR name «د.أيمن عبدالله» (same person).
--   EMP-000048 → the FULL name «د.أحمد محمد أبو طالب» (same person). HR is asked to set people.full_name to the same, so the new-contract trigger
--                (20261205310000) keeps it; until then the script accepts either HR spelling and writes the full name.
--   EMP-000006 is already handled by the first script (HR name «خلود علاء الدين شلتوت»).
-- Updates doctor_name and payload->>'doctor_name' (only where that key exists); one audit row per code (doctor_contract_name_unify).
-- ROLLBACK BY DEFAULT: prints BEFORE / AFTER / AUDIT; the main chat changes the last line to COMMIT (owner's words) and runs it again.
begin;
create temp table nm2(code text primary key, name text not null, hr_ok text[] not null) on commit drop;
insert into nm2 values ('EMP-000044', 'د.أيمن عبدالله', array['د.أيمن عبدالله']),
                       ('EMP-000048', 'د.أحمد محمد أبو طالب', array['د.محمد أبو طالب', 'د.أحمد محمد أبو طالب']);
do $$ declare bad text; begin
  select string_agg(k.code, ', ') into bad from nm2 k left join clinic_people.people p on p.code = k.code where not (p.full_name = any (k.hr_ok));
  if bad is not null then raise exception 'اسم الموارد البشرية مش المتوقع لـ: % — راجع قبل التشغيل', bad; end if;
end $$;
select 'BEFORE' phase, c.doctor_key, c.doctor_name, c.payload->>'doctor_name' payload_name, count(*) n
  from clinic_finance.doctor_contracts c join nm2 k on k.code = c.doctor_key group by 2, 3, 4 order by 2, 3;
with ch as (
  update clinic_finance.doctor_contracts c
     set doctor_name = k.name,
         payload = case when c.payload ? 'doctor_name' then jsonb_set(c.payload, '{doctor_name}', to_jsonb(k.name)) else c.payload end
    from nm2 k
   where k.code = c.doctor_key and (c.doctor_name is distinct from k.name or (c.payload ? 'doctor_name' and c.payload->>'doctor_name' is distinct from k.name))
  returning c.doctor_key, c.id)
insert into clinic_finance.audit(actor, action, entity_id, detail)
select 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', 'doctor_contract_name_unify', min(ch.id::text)::uuid,
       jsonb_build_object('doctor_key', ch.doctor_key, 'name', (select name from nm2 where code = ch.doctor_key), 'rows', count(*),
                          'reason', 'قرار المالك 2026-12-04: «أيمن هو نفس الشخص / أحمد محمد أبو طالب هو نفس الاسم»')
  from ch group by ch.doctor_key;
select 'AFTER' phase, c.doctor_key, c.doctor_name, count(*) n, count(*) filter (where c.payload ? 'doctor_name' and c.payload->>'doctor_name' <> c.doctor_name) payload_mismatch
  from clinic_finance.doctor_contracts c join nm2 k on k.code = c.doctor_key group by 2, 3 order by 2, 3;
select 'AUDIT' phase, detail from clinic_finance.audit where action = 'doctor_contract_name_unify' and created_at >= now() - interval '1 minute' order by id;
rollback;   -- change to COMMIT to apply (main chat, owner's words)
