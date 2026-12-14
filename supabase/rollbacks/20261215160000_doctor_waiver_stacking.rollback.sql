-- Exact rollback of 20261215160000_doctor_waiver_stacking: the three replaced functions back to their saved text (same signatures →
-- grants kept), the keep-waiver trigger, line_relief_total and line_relief_other dropped. Refused while a still-«ordered» line carries a
-- doctor waiver ON TOP of another discount (its price was made by this file — decide / collect it first). Roll back newer files first (LIFO).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.waiver_stacking_saved_defs') is null then raise exception 'الملف 20261215160000 مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.line_relief_other x join clinic_reception.orders o on o.id = x.order_id and o.status = 'ordered'
              join clinic_reception.line_reliefs r on r.order_id = o.id and r.kind = 'waiver' and r.status in ('pending', 'approved')
             where x.percent > 0) then
    raise exception 'فيه خدمة لسه ما اتحصّلتش عليها تنازل طبيب فوق خصم تاني — مينفعش الرجوع قبل ما يتقرر'; end if;
end $$;
drop trigger line_relief_keep_waiver on clinic_reception.orders;
drop function clinic_reception.line_relief_keep_waiver();
do $$ declare s record; begin
  for s in select name, def from clinic_reception.waiver_stacking_saved_defs order by name loop execute s.def; end loop;
end $$;
drop function clinic_reception.line_relief_total(uuid, numeric);
drop table clinic_reception.line_relief_other;
drop table clinic_reception.waiver_stacking_saved_defs;
notify pgrst, 'reload schema';
commit;
