-- Rollback of 20261229500000_entity_level_base.sql. Refused once it holds decisions: a person with group access, an entity or a branch added after it, or a table rule decided after it.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$ begin
  if to_regclass('public.org_entities') is null then raise exception 'الملف غير مطبق'; end if;
  if exists (select 1 from public.group_access) or (select count(*) from public.org_entities) <> 3 or exists (select 1 from public.branch_settings group by entity_id having count(*) > 1)
    then raise exception 'سُجلت كيانات أو فروع أو صلاحيات بعد هذا الملف. لا يمكن الرجوع تلقائيًا'; end if;
  if exists (select 1 from public.branch_rules r where r.updated_at > (select min(created_at) from public.org_entities))
    then raise exception 'سُجلت قرارات جداول بعد هذا الملف. لا يمكن الرجوع تلقائيًا'; end if;
end $$;
drop function public.branch_rule_report();
drop function public.branch_rule_missing();
drop function public.branch_rule_set(text, text, text);
drop function public.branch_rule_tables();
drop table public.branch_rules;
drop function public.group_access_mode();
drop function public.my_entity_ids();
drop function public.entity_branches(uuid);
drop function public.entity_of(uuid);
drop table public.group_access;
alter table public.branch_settings drop column entity_id;
drop table public.org_entities;
-- <<< rollback
notify pgrst, 'reload schema';
commit;
