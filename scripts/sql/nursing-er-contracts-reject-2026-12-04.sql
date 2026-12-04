-- SUPERSEDED 2026-12-05: the 102 rows were approved before this ran — use scripts/sql/nursing-er-contracts-end-2026-12-05.sql. This file
-- stops by itself (it expects 102 PENDING rows) and is kept as the record (rule 11).
-- Owner 2026-12-04, verbatim: «التمريض مش بياخذ اي نسب علي خدمات تحدث داخل المركز ولكن بياخد من خدمات تحدث منزلية».
-- Rejects the 102 PENDING in-centre ER requests filed by scripts/sql/nursing-er-contracts-2026-12-04.sql (#1124): reference exactly
-- «تمريض طوارئ داخل المركز — ممرض/ة 20% — قرار المالك 2026-12-04», status pending. Nothing else is touched — the 5 pending NUR-F61284
-- (home visit) requests and every active contract stay as they are. A rejection moves no money (pending contracts never paid anything).
-- Reviewer = the owner's admin (he filed them and ordered the undo); review_note quotes him; one audit row per contract
-- (doctor_contract_review, same action name the RPC writes) with the owner's words. Direct status update (not the RPC) so it does not
-- depend on the owner-override migration being live.
-- ROLLBACK BY DEFAULT: prints BEFORE / AFTER / AUDIT; the main chat changes the last line to COMMIT (owner's words) and runs it again.
begin;
set local lock_timeout = '5s';
create temp table rj(id uuid primary key) on commit drop;
insert into rj select id from clinic_finance.doctor_contracts
 where status = 'pending' and reference = 'تمريض طوارئ داخل المركز — ممرض/ة 20% — قرار المالك 2026-12-04' for update;
select 'BEFORE' phase, c.status, c.reference, count(*), count(distinct c.doctor_key) nurses, count(distinct c.service_scope) scopes
  from clinic_finance.doctor_contracts c where c.reference like 'تمريض طوارئ داخل المركز%' or (c.service_scope = 'NUR-F61284' and c.status = 'pending') group by 2, 3 order by 2, 3;
do $$ begin
  if (select count(*) from rj) <> 102 then raise exception 'المتوقع 102 طلب معلّق، لقيت % — راجع قبل التشغيل', (select count(*) from rj); end if;
  if not exists (select 1 from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and active) then raise exception 'حساب المالك مش موجود'; end if;
end $$;
with up as (
  update clinic_finance.doctor_contracts c
     set status = 'rejected', reviewed_by = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', reviewed_at = now(),
         review_note = 'رفض بقرار المالك 2026-12-04: «التمريض مش بياخذ اي نسب علي خدمات تحدث داخل المركز ولكن بياخد من خدمات تحدث منزلية»'
    from rj where rj.id = c.id and c.status = 'pending'
  returning c.id, c.doctor_key, c.service_scope)
insert into clinic_finance.audit(actor, action, entity_id, detail)
select 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', 'doctor_contract_review', up.id,
       jsonb_build_object('note', 'رفض بقرار المالك 2026-12-04: «التمريض مش بياخذ اي نسب علي خدمات تحدث داخل المركز ولكن بياخد من خدمات تحدث منزلية»',
                          'approve', false, 'doctor_key', up.doctor_key, 'service_scope', up.service_scope, 'script', 'nursing-er-contracts-reject-2026-12-04')
  from up;
do $$ begin
  if (select count(*) from clinic_finance.doctor_contracts where id in (select id from rj) and status = 'rejected') <> 102 then raise exception 'مش كل الـ102 اترفضوا'; end if;
  if (select count(*) from clinic_finance.doctor_contracts where service_scope = 'NUR-F61284' and status = 'pending') = 0 then
    raise notice 'مفيش طلبات NUR-F61284 معلّقة (ممكن تكون اتعتمدت قبل كده)'; end if;
end $$;
select 'AFTER' phase, c.status, c.reference, count(*) from clinic_finance.doctor_contracts c
 where c.reference like 'تمريض طوارئ داخل المركز%' or (c.service_scope = 'NUR-F61284' and c.status = 'pending') group by 2, 3 order by 2, 3;
select 'AUDIT' phase, count(*) from clinic_finance.audit where action = 'doctor_contract_review' and detail->>'script' = 'nursing-er-contracts-reject-2026-12-04';
rollback;   -- change to COMMIT to apply (main chat, owner's words)
