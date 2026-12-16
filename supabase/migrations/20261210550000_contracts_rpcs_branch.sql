-- Contracts per branch — step B2-2: the 9 definer RPCs behind the contracts screen (owner 2026-12-10: «كل فرع لوحده … جهات التعاقد»).
-- They are SECURITY DEFINER, so the restrictive «contracts_branch_scope» RLS of 20261210540000 does not reach them. Each now keeps to the entities
-- of the branch the person reads now (public.contracting_entity_in_scope):
--   lists: contracting_entities_overview_before_money_scope (→ overview / overview_categories), contract_entity_financial_rows_before_money_scope
--          + clinic_reception.contract_entity_financial_rows_before_reception (→ contract_entity_financial_rows), list_active_contracts_for_registration,
--          list_contracts_for_patient_visit;
--   one entity / contract: delete_contracting_entity («غير موجودة»), contracting_contract_activate (new «العقد ده مش متاح لحسابك»),
--          contracting_create_settlement_before_money_scope («الجهة غير موجودة»), contracting_hub_rows (new «جهة التعاقد دي مش متاحة لحسابك»).
-- 9 exact anchored patches on the bodies read live 2026-12-10 (md5 checked in tests/helpers/contracts-rpcs-branch-live-defs.json); each anchor
-- must be found exactly once; every previous body is saved first. Every entity is Sono today → byte-identical for Sono readers and «كل الفروع».
-- Rollback: supabase/rollbacks/20261210550000_contracts_rpcs_branch.rollback.sql — live dry-run: tests/contracts-rpcs-branch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.contracts_rpcs_branch_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.contracting_entity_in_scope(uuid)') is null then raise exception 'محتاج 20261210540000_contracts_branch الأول'; end if;
end $$;

create table public.contracts_rpcs_branch_saved_defs (fn regprocedure primary key, def text not null, saved_at timestamptz not null default now());
alter table public.contracts_rpcs_branch_saved_defs enable row level security;
revoke all on public.contracts_rpcs_branch_saved_defs from public, anon, authenticated;

do $$
declare r record; f regprocedure; d text; n int;
begin
  create temp table crb_patch(seq serial, fn text, a text, b text) on commit drop;
  insert into crb_patch(fn, a, b) values
  ($q$public.contracting_entities_overview_before_money_scope()$q$, $q$  where public.can_manage_contracting_entities()
  order by case lc.status$q$, $q$  where public.can_manage_contracting_entities() and public.contracting_entity_in_scope(e.id)
  order by case lc.status$q$),
  ($q$public.contract_entity_financial_rows_before_money_scope(uuid)$q$, $q$and (p_entity_id is null or c.entity_id=p_entity_id)),$q$, $q$and (p_entity_id is null or c.entity_id=p_entity_id) and public.contracting_entity_in_scope(c.entity_id)),$q$),
  ($q$clinic_reception.contract_entity_financial_rows_before_reception(uuid)$q$, $q$    and (p_entity_id is null or c.entity_id = p_entity_id)
$q$, $q$    and (p_entity_id is null or c.entity_id = p_entity_id)
    and public.contracting_entity_in_scope(c.entity_id)
$q$),
  ($q$public.contracting_hub_rows(text,uuid)$q$, $q$  end if;
  if p_source = 'transactions' then$q$, $q$  end if;
  if exists (select 1 from public.contracting_entities x where x.id = p_entity) and not public.contracting_entity_in_scope(p_entity) then
    raise exception 'جهة التعاقد دي مش متاحة لحسابك' using errcode = '42501';
  end if;
  if p_source = 'transactions' then$q$),
  ($q$public.delete_contracting_entity(uuid)$q$, $q$select id into deleted_id from public.contracting_entities where id=p_entity_id for update;$q$, $q$select id into deleted_id from public.contracting_entities where id=p_entity_id and public.contracting_entity_in_scope(id) for update;$q$),
  ($q$public.contracting_contract_activate(uuid)$q$, $q$if not found then raise exception 'العقد غير موجود';end if;$q$, $q$if not found then raise exception 'العقد غير موجود';end if;
 if not public.contracting_entity_in_scope(c.entity_id) then raise exception 'العقد ده مش متاح لحسابك' using errcode='42501';end if;$q$),
  ($q$public.contracting_create_settlement_before_money_scope(uuid,date)$q$, $q$if p_entity is null or not exists (select 1 from public.contracting_entities where id = p_entity) then$q$, $q$if p_entity is null or not exists (select 1 from public.contracting_entities where id = p_entity and public.contracting_entity_in_scope(id)) then$q$),
  ($q$public.list_active_contracts_for_registration()$q$, $q$    where c.status = 'active' and (c.start_date is null or c.start_date <= d)$q$, $q$    where c.status = 'active' and (c.start_date is null or c.start_date <= d) and public.contracting_entity_in_scope(e.id)$q$),
  ($q$public.list_contracts_for_patient_visit(uuid)$q$, $q$    where c.status = 'active'
      and c.start_date <= current_date$q$, $q$    where c.status = 'active' and public.contracting_entity_in_scope(e.id)
      and c.start_date <= current_date$q$);
  for f in select distinct p.fn::regprocedure from crb_patch p loop
    insert into public.contracts_rpcs_branch_saved_defs(fn, def) values (f, pg_get_functiondef(f));
  end loop;
  for f in select fn from public.contracts_rpcs_branch_saved_defs loop
    d := pg_get_functiondef(f);
    for r in select * from crb_patch p where p.fn::regprocedure = f order by p.seq loop
      n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
      if n <> 1 then raise exception 'نقطة التعديل رقم % في % اتغيرت (لقيتها % مرة) — راجع', r.seq, f, n; end if;
      d := replace(d, r.a, r.b);
    end loop;
    execute d;
  end loop;
  if (select count(*) from public.contracts_rpcs_branch_saved_defs) <> 9 then raise exception 'عدد الدوال مش 9'; end if;
end $$;
commit;
