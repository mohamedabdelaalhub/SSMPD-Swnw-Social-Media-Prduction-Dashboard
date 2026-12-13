-- Rollback of 20261213200000: back to STABLE (re-opens the «ابدأ» NULL answer; nothing else changes).
begin;
alter function clinic_reception.approval_case_json(uuid, boolean, uuid) stable;
commit;
