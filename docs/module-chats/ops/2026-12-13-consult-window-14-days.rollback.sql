-- ROLLBACK of 2026-12-13-consult-window-14-days.apply.sql: removes exactly the rules apply added (not ones edited since by hand — those are
-- listed and kept), then the record table. Follow-ups already opened from those rules stay (they belong to executed visits).
begin;
set local lock_timeout = '5s';
do $$ begin if to_regclass('clinic_reception.follow_up_rules_added_20261213') is null then raise exception 'not applied'; end if; end $$;
select 'kept (edited since apply)' k, count(*) n from clinic_reception.follow_up_rules fr join clinic_reception.follow_up_rules_added_20261213 a on a.service_id = fr.service_id
 where not (fr.included_count = 1 and fr.valid_days = 14 and fr.note like 'اجتماع 2026-12-13%');
delete from clinic_reception.follow_up_rules fr using clinic_reception.follow_up_rules_added_20261213 a
 where fr.service_id = a.service_id and fr.included_count = 1 and fr.valid_days = 14 and fr.note like 'اجتماع 2026-12-13%';
drop table clinic_reception.follow_up_rules_added_20261213;
commit;
