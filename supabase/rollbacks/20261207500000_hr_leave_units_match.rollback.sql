-- Rollback of 20261207500000_hr_leave_units_match: removes the days-must-match-the-period guard (leaves already saved stay as they are).
begin;
set local lock_timeout = '5s';
do $$ begin if to_regprocedure('clinic_people.leave_units_match()') is null then raise exception '20261207500000 مش متطبّق'; end if; end $$;
drop trigger requests_leave_units_match on clinic_people.requests;
drop function clinic_people.leave_units_match();
commit;
