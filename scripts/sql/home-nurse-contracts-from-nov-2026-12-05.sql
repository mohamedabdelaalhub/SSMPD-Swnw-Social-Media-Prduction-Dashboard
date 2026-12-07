-- Owner 2026-12-05 (via main chat 7), verbatim: «التمريض هياخد نسبة ٢٠ ٪ من خدمات المنزلي بداية من ١ نوفمبر ٢٠٢٦ وده هيتطبق علي اي ممرض جديد
-- نعتمد ده في عقده».
-- Moves valid_from of every ACTIVE home-nursing contract («تمريض منزلي — ممرض/ة لوحده 20% …» — the 20 home scopes incl. NUR-F61284) of the
-- nurses to 2026-11-01 (today 2026-11-20 / 2026-11-27). Rates, valid_to, status and reviewers stay as they are; one audit row per contract
-- (doctor_contract_valid_from) quoting the owner. Stops if another ACTIVE contract of the same nurse + scope would overlap.
-- Checked on live 2026-12-05: 6 nurses × 20 = 120 rows, no overlap.
-- ROLLBACK BY DEFAULT: prints BEFORE / AFTER / AUDIT; the main chat changes the last line to COMMIT (owner's words) and runs it again.
begin;
set local lock_timeout = '5s';
create temp table hv(id uuid primary key, doctor_key text, service_scope text, old_from date) on commit drop;
insert into hv select id, doctor_key, service_scope, valid_from from clinic_finance.doctor_contracts
 where status = 'active' and reference like 'تمريض منزلي — ممرض/ة لوحده 20%%' and valid_from > date '2026-11-01' and valid_to >= date '2026-11-01' for update;
select 'BEFORE' phase, doctor_key, old_from, count(*) from hv group by 2, 3 order by 2, 3;
do $$ declare n int; begin
  if (select count(*) from hv) <> 120 then raise exception 'المتوقع 120 عقد منزلي، لقيت % — راجع قبل التشغيل', (select count(*) from hv); end if;
  select count(*) into n from hv join clinic_finance.doctor_contracts c on c.doctor_key = hv.doctor_key and c.service_scope = hv.service_scope and c.id <> hv.id
   where c.status = 'active' and c.valid_from <= hv.old_from and c.valid_to >= date '2026-11-01';
  if n > 0 then raise exception '% عقد تاني ساري هيتداخل — راجع قبل التشغيل', n; end if;
end $$;
with up as (
  update clinic_finance.doctor_contracts c set valid_from = date '2026-11-01' from hv where hv.id = c.id
  returning c.id, c.doctor_key, c.service_scope, hv.old_from)
insert into clinic_finance.audit(actor, action, entity_id, detail)
select 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', 'doctor_contract_valid_from', up.id,
       jsonb_build_object('from', up.old_from, 'to', date '2026-11-01', 'doctor_key', up.doctor_key, 'service_scope', up.service_scope,
                          'reason', 'قرار المالك: «التمريض هياخد نسبة ٢٠ ٪ من خدمات المنزلي بداية من ١ نوفمبر ٢٠٢٦»', 'script', 'home-nurse-contracts-from-nov-2026-12-05')
  from up;
select 'AFTER' phase, doctor_key, valid_from, count(*) from clinic_finance.doctor_contracts where id in (select id from hv) group by 2, 3 order by 2, 3;
select 'AUDIT' phase, count(*) from clinic_finance.audit where action = 'doctor_contract_valid_from' and detail->>'script' = 'home-nurse-contracts-from-nov-2026-12-05';
rollback;   -- change to COMMIT to apply (main chat, owner's words)
