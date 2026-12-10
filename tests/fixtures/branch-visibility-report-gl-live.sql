CREATE OR REPLACE FUNCTION public.report_gl(p_branch uuid)
 RETURNS TABLE(entry_id uuid, day date, account text, account_name text, kind text, parent_code text, parent_name text, debit numeric, credit numeric, in_branch boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  with eb as (
    select e.id, e.business_date, w.branch_id
      from clinic_finance.entries e
      left join clinic_reception.journal j on e.source like 'reception\_%' and j.id = e.source_id and j.finance_entry_id = e.id
      left join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live')
  select l.entry_id, eb.business_date, l.account, a.name, a.kind, cfg.parent_code, pa.name, l.debit, l.credit,
         (p_branch is null or coalesce(eb.branch_id = p_branch, false))
    from clinic_finance.lines l
    join eb on eb.id = l.entry_id
    join clinic_finance.accounts a on a.code = l.account
    left join clinic_finance.account_config cfg on cfg.code = l.account
    left join clinic_finance.accounts pa on pa.code = cfg.parent_code
$function$
