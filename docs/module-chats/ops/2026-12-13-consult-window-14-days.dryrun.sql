-- DRY-RUN (ROLLBACK) — meeting 2026-12-13 item 2 «الاستشارة خلال أسبوعين»: one included follow-up valid 14 days with the SAME doctor on every
-- active «كشف» service of the live Sono workspace that has NO follow-up rule yet (existing rules are listed, never overwritten).
-- Uses the existing «متابعة» system (20261128160000): after the free one / after 14 days → the follow-up fee (100) with the doctor's «كشف» %.
-- Proposed defaults for the owner: included 1 (free consultation), 14 days. Output: counts per department + the services that already have a rule.
begin;
set local statement_timeout = '60s';
create temp table r on commit drop as select 0 n, ''::text k, ''::text v limit 0;
do $$
declare ws uuid; who uuid; n int;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select id into who from public.admins where active and role = 'super_admin' order by created_at limit 1;
  insert into r select 1, 'already has a rule (kept): ' || s.department, count(*)::text from clinic_reception.services s join clinic_reception.follow_up_rules fr on fr.service_id = s.id
   where s.workspace_id = ws and s.active and clinic_reception.consult_kind(s.name) = 'K' group by s.department;
  with ins as (
    insert into clinic_reception.follow_up_rules(service_id, workspace_id, included_count, valid_days, active, note, updated_by, updated_at)
    select s.id, ws, 1, 14, true, 'اجتماع 2026-12-13: استشارة خلال أسبوعين', who, now() from clinic_reception.services s
     where s.workspace_id = ws and s.active and clinic_reception.consult_kind(s.name) = 'K'
       and not exists (select 1 from clinic_reception.follow_up_rules fr where fr.service_id = s.id)
    returning service_id)
  insert into r select 2, 'would add (1 free / 14 days): ' || s.department, count(*)::text from ins join clinic_reception.services s on s.id = ins.service_id group by s.department;
  select count(*) into n from clinic_reception.follow_up_rules where workspace_id = ws and valid_days = 14 and note like 'اجتماع 2026-12-13%';
  insert into r values (3, 'total new rules', n::text);
end $$;
select * from r order by n, k;
rollback;
