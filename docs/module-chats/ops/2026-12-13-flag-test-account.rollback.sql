-- ROLLBACK of 2026-12-13-flag-test-account.apply.sql: removes exactly the two flag rows it added (by label + reason).
begin;
set local lock_timeout = '5s';
delete from clinic_finance.test_flags where record_type in ('patient', 'admin') and reason like '%للاختبارات الحية (اجتماع 2026-12-13)'
  and label in ('تجربة اختبار', 'مريض تجربة اختبار');
commit;
