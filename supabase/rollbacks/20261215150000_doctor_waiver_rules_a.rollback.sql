-- Exact rollback of 20261215150000_doctor_waiver_rules_a: every replaced function back to its saved text (same signature → grants kept),
-- the new helpers dropped. Roll back newer files first (LIFO): a later file that patched public.clinic_reception_line_relief must be
-- rolled back before this one. Waiver rows already applied to offer lines stay as decided (refused below while one exists — decide it first).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.waiver_rules_a_saved_defs') is null then raise exception 'الملف 20261215150000 مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.line_reliefs r join clinic_reception.orders o on o.id = r.order_id
              where r.kind = 'waiver' and r.status in ('pending', 'approved') and clinic_reception.order_is_offer(o.id)) then
    raise exception 'فيه تنازل طبيب على خدمة بسعر عرض — مينفعش الرجوع قبل ما يتقرر'; end if;
end $$;
do $$ declare s record; begin
  for s in select name, def from clinic_reception.waiver_rules_a_saved_defs order by name loop execute s.def; end loop;
end $$;
drop function clinic_reception.line_relief_waiver_block(uuid);
drop function clinic_reception.line_relief_block_for(uuid, boolean);
drop function clinic_reception.line_relief_payer(uuid);
drop function clinic_reception.line_relief_supplies(uuid);
drop table clinic_reception.waiver_rules_a_saved_defs;
notify pgrst, 'reload schema';
commit;
