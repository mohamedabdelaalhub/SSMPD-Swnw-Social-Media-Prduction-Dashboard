-- Rollback of 20261216570000_ortho_installment_plan. Restores service_operation byte-for-byte, unwraps command + snapshot.
-- Keeps the data: packages.lab_cost and ortho_lab_takes are copied to clinic_reception.ortho_lab_backup before being dropped.
-- Plans already merged by «التقويم خلص بدري» stay merged (their previous terms are in plan_amendments.previous_terms).
begin;
do $$ begin
  if to_regclass('clinic_reception.ortho_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if;
end $$;
create table clinic_reception.ortho_lab_backup as
  select b.id package_id, b.lab_cost, t.order_id, t.amount, t.created_at
    from clinic_reception.packages b left join clinic_reception.ortho_lab_takes t on t.package_id = b.id
   where b.lab_cost > 0 or t.order_id is not null;
alter table clinic_reception.ortho_lab_backup enable row level security;
revoke all on clinic_reception.ortho_lab_backup from public, anon, authenticated;

do $$ begin execute (select def from clinic_reception.ortho_saved_defs where name = 'service_operation'); end $$;

drop function public.clinic_reception_command(uuid,text,jsonb,uuid);
alter function clinic_reception.command_before_ortho_finish(uuid,text,jsonb,uuid) set schema public;
alter function public.command_before_ortho_finish(uuid,text,jsonb,uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public, anon, authenticated;
grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated;

drop function public.clinic_reception_snapshot(uuid,date,date);
alter function clinic_reception.snapshot_before_ortho_plan(uuid,date,date) set schema public;
alter function public.snapshot_before_ortho_plan(uuid,date,date) rename to clinic_reception_snapshot;
revoke all on function public.clinic_reception_snapshot(uuid,date,date) from public, anon, authenticated;
grant execute on function public.clinic_reception_snapshot(uuid,date,date) to authenticated;

do $$ begin
  if to_regprocedure('clinic_reception.line_relief_supplies_before_ortho(uuid)') is not null then
    drop function clinic_reception.line_relief_supplies(uuid);
    alter function clinic_reception.line_relief_supplies_before_ortho(uuid) rename to line_relief_supplies;
  end if;
end $$;
do $$ begin
  if to_regprocedure('clinic_reception.package_waiver_share_before_ortho(uuid)') is not null then
    drop function clinic_reception.package_waiver_share(uuid);
    alter function clinic_reception.package_waiver_share_before_ortho(uuid) rename to package_waiver_share;
  end if;
end $$;
drop function clinic_reception.ortho_finish_early(uuid, jsonb, uuid);
drop function clinic_reception.ortho_lab_take(uuid, numeric);
drop function clinic_reception.ortho_lab_used(uuid, uuid);
drop function clinic_reception.ortho_lab_cost(jsonb, numeric);
drop function clinic_reception.ortho_deposit(jsonb, numeric);
drop table clinic_reception.ortho_lab_takes;
alter table clinic_reception.packages drop column lab_cost;
drop table clinic_reception.ortho_saved_defs;
commit;
