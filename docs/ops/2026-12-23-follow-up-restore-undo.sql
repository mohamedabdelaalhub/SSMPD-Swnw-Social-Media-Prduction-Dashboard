-- UNDO of docs/ops/2026-12-23-follow-up-restore.sql: removes exactly the rows it wrote. Refused if a patient already booked or extended one of the
-- follow-ups, or a rule was changed after it. DRY-RUN as shipped (ROLLBACK); real run = COMMIT, only with the owner's words in the main chat.
begin;
set local lock_timeout = '3s';
-- >>> undo >>>
do $do$
declare used int; changed int;
begin
  if to_regclass('clinic_reception.follow_up_restore_20261223') is null then raise exception 'السكريبت ده مش متشغّل'; end if;
  select count(*) into used from clinic_reception.follow_up_restore_20261223 t where t.kind = 'follow_up' and (exists (select 1 from clinic_reception.follow_up_uses u where u.follow_up_id = t.target)
      or exists (select 1 from clinic_reception.follow_up_extensions x where x.follow_up_id = t.target) or exists (select 1 from clinic_reception.appointments a where a.follow_up_id = t.target));
  select count(*) into changed from clinic_reception.follow_up_restore_20261223 t left join clinic_reception.follow_up_rules r on t.kind = 'rule' and r.service_id = t.target
      left join clinic_reception.visit_follow_ups f on t.kind = 'follow_up' and f.id = t.target where t.row_md5 is distinct from md5(coalesce(to_jsonb(r), to_jsonb(f))::text);
  if used + changed > 0 then raise exception 'فيه % متابعة اتحجزت أو اتمدّت و% صف اتغيّر بعد التشغيل — الرجوع هيضيّع شغل، راجع الأول', used, changed; end if;
  delete from clinic_reception.visit_follow_ups f using clinic_reception.follow_up_restore_20261223 t where t.kind = 'follow_up' and f.id = t.target;
  delete from clinic_reception.follow_up_rules r using clinic_reception.follow_up_restore_20261223 t where t.kind = 'rule' and r.service_id = t.target;
end $do$;
drop table clinic_reception.follow_up_restore_20261223;
-- <<< undo <<<
rollback;
