-- Rollback of 20261204230000_branches_foundation.sql. Safe only while no non-Hadayek rows exist (checked below): every money row goes back
-- to the single-branch shape, and the single main-treasury rule returns.
begin;
set local lock_timeout = '5s';
do $$ declare t text; n bigint; begin
  foreach t in array array['clinic_finance.registers','clinic_finance.shifts','clinic_finance.entries','clinic_finance.lines','clinic_finance.invoices',
                           'clinic_finance.payments','clinic_finance.requests','clinic_finance.treasury_transfers'] loop
    if to_regclass(t) is not null then
      execute format('select count(*) from %s where branch_id <> %L', t, '00000000-0000-4000-8000-000000000002') into n;
      if n > 0 and t <> 'clinic_finance.lines' then raise exception '% has % rows of another branch; rollback would merge them into one', t, n; end if;
    end if;
  end loop;
  if exists (select 1 from clinic_finance.interbranch_moves where status = 'approved') then raise exception 'approved inter-branch entries exist; reverse them first'; end if;
end $$;
drop function public.clinic_finance_branch_report(date, date, uuid);
drop function public.branches_admin(text, jsonb);
drop function public.set_active_branch(uuid);
drop function public.branches_context();
drop function public.clinic_finance_interbranch(text, jsonb, uuid);
drop table clinic_finance.interbranch_moves;
delete from clinic_finance.account_config where code = '1180' and not exists (select 1 from clinic_finance.lines where account = '1180');
delete from clinic_finance.accounts where code = '1180' and not exists (select 1 from clinic_finance.lines where account = '1180');
drop index if exists clinic_finance.treasury_one_main;
create unique index treasury_one_main on clinic_finance.registers(treasury_kind) where treasury_kind = 'main';
do $$ declare t text; begin
  foreach t in array array['clinic_finance.registers','clinic_finance.shifts','clinic_finance.entries','clinic_finance.lines','clinic_finance.invoices',
                           'clinic_finance.payments','clinic_finance.requests','clinic_finance.treasury_transfers'] loop
    if to_regclass(t) is not null then
      execute format('drop trigger if exists aa_stamp_branch on %s', t);
      execute format('alter table %s drop column branch_id', t);
    end if;
  end loop;
end $$;
drop function clinic_finance.stamp_branch();
drop function public.branch_doc_no(uuid, text);
drop function public.write_branch_id(), public.active_branch_id(), public.can_see_branch(uuid), public.my_branch_ids(), public.sees_all_branches(), public.default_branch_id();
drop table public.branch_doc_counters, public.admin_active_branch, public.admin_branches;
drop view clinic_finance.branch_list;
drop table public.branch_settings;
-- the two rows this migration added to inventory_branches go only if nothing else (inventory, documents, workspaces) uses them
do $$ declare b uuid; used boolean; t text; begin
  foreach b in array array['b0000000-0000-4000-8000-000000000002','b0000000-0000-4000-8000-000000000003']::uuid[] loop
    used := false;
    foreach t in array array['public.inventory_locations','clinic_reception.workspaces','public.org_branch_details','public.org_documents','public.report_targets'] loop
      if not used and to_regclass(t) is not null then execute format('select exists(select 1 from %s where branch_id = $1)', t) into used using b; end if;
    end loop;
    if not used then delete from public.inventory_branches where id = b; end if;
  end loop;
end $$;
commit;
