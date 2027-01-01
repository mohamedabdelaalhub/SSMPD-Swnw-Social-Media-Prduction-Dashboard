-- 20261219370000 — «للمراجعة النهاردة» (orange button), finance batch 2a. Owner standing rule 2026-12-19 (typed in the main chat, relayed
-- by Main 10): «الاورنج انا عايز اي طلب يتعمل يوصل للي المفروض يعتمده في الزرار الاورنج». Seven requests that wait for a second person
-- but appear in no inbox are added to the «requests» group, each decided by its EXISTING RPC (no new write path), visible only to the
-- people that RPC lets decide (same SQL gate), never to a system supervisor (every write is refused for them):
--   supplier_discount — clinic_finance.supplier_month_discounts pending → clinic_finance_supplier_discount('review', {id, approve, note}); allowed('review')
--   float_refill      — clinic_finance.float_moves refill pending      → clinic_finance_drawer_float('refill_decide', p {id, approve, note}); float_refill_approver()
--   platform_audit    — clinic_finance.platform_audits pending         → clinic_finance_month_end('audit_review', p {id, ok, note}); FM / GM / super
--   partner_move      — clinic_finance.partner_moves pending           → clinic_finance_partner('review', p {id, ok, note}); FM / GM / super
--   employee_debt     — clinic_finance.employee_debts pending          → clinic_finance_employee_debt('review', p {id, ok, note}); FM / super
--   debt_change       — clinic_finance.employee_debt_changes pending   → clinic_finance_employee_debt_change('review', p {id, ok, note}); FM / super
--   interbranch       — clinic_finance.interbranch_moves pending       → clinic_finance_interbranch('approve' | 'reject', {id, note}); allowed('review') + both branches
-- mine = the maker (maker ≠ checker in every RPC) → no buttons, not counted. approve_blocked = the RPC would refuse approval (shift closed,
-- float balance changed, schedule changed, visit not executed yet) → only «رفض». Each part sits in its own begin … exception block, so a
-- missing table / function on a database leaves the inbox as it was.
-- Wrapper by rename (old body → clinic_finance.review_inbox_before_fin2a, still called first). Read-only; no data touched.
-- Rollback: supabase/rollbacks/20261219370000_inbox_finance_2a.rollback.sql — Live dry-run: tests/inbox-finance-2a-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.review_inbox_before_fin2a()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null then raise exception 'طبّق «للمراجعة النهاردة» الأول'; end if;
end $$;
-- >>> body >>>
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_fin2a;
revoke all on function clinic_finance.review_inbox_before_fin2a() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_finance_2a wrapper
declare r jsonb := clinic_finance.review_inbox_before_fin2a(); me uuid := public.my_admin_id();
  sup boolean := false; rev boolean; fm boolean; mgr boolean; part jsonb := '[]'::jsonb; x jsonb; n int;
  today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin execute 'select public.is_supervisor()' into sup; exception when others then sup := false; end;
  if coalesce(sup, false) then return r; end if;
  rev := coalesce(clinic_finance.allowed('review'), false);
  fm  := public.has_role('financial_manager') or public.has_role('super_admin');
  mgr := fm or public.has_role('general_manager');
  if rev then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'supplier_discount', 'kind', 'supplier_discount', 'id', d.id,
               'amount', d.amount, 'supplier', s.name, 'month', d.month, 'percent', d.percent, 'basis', d.basis, 'reason', nullif(d.note, ''),
               'document_url', nullif(d.document_url, ''), 'at', d.created_at, 'by', (select a.name from public.admins a where a.id = d.created_by),
               'mine', d.created_by = me, 'approve_blocked', null, 'note_required', false,
               'rpc', 'clinic_finance_supplier_discount', 'action', 'review') order by d.created_at), '[]'::jsonb)
        into x
        from clinic_finance.supplier_month_discounts d left join public.inventory_suppliers s on s.id = d.supplier_id
       where d.status = 'pending';
      part := part || x;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'interbranch', 'kind', 'interbranch', 'id', m.id,
               'amount', m.amount, 'from', fb.name, 'to', tb.name, 'from_account', m.from_account, 'to_account', m.to_account,
               'reason', m.reason, 'evidence', m.evidence, 'at', m.requested_at, 'by', (select a.name from public.admins a where a.id = m.requested_by),
               'mine', m.requested_by = me, 'approve_blocked', null, 'note_required', false,
               'rpc', 'clinic_finance_interbranch', 'action', 'approve') order by m.requested_at), '[]'::jsonb)
        into x
        from clinic_finance.interbranch_moves m
        left join public.inventory_branches fb on fb.id = m.from_branch left join public.inventory_branches tb on tb.id = m.to_branch
       where m.status = 'pending' and public.can_see_branch(m.from_branch) and public.can_see_branch(m.to_branch);
      part := part || x;
    exception when others then null; end;
  end if;
  begin
    if coalesce(clinic_finance.float_refill_approver(), false) then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'float_refill', 'kind', m.source, 'id', m.id,
               'amount', m.amount, 'float', f.name, 'reason', nullif(m.reason, ''), 'register', rg.name, 'account', m.credit_account,
               'at', m.created_at, 'by', (select a.name from public.admins a where a.id = m.created_by), 'mine', m.created_by = me,
               'approve_blocked', case
                 when m.amount <> f0.target - clinic_finance.float_balance(f0.id) then 'رصيد العهدة اتغيّر من وقت الطلب — اعمل طلب جديد'
                 when m.source in ('shift', 'main') and not exists (select 1 from clinic_finance.shifts s2 where s2.id = m.source_shift_id
                        and s2.status = 'open' and s2.ended_at is null) then 'الوردية اللي هيطلع منها المبلغ اتقفلت — ارفضه واعمل طلب جديد' end,
               'note_required', false, 'rpc', 'clinic_finance_drawer_float', 'action', 'refill_decide') order by m.created_at), '[]'::jsonb)
        into x
        from clinic_finance.float_moves m
        join clinic_finance.drawer_floats f on f.id = m.float_id
        cross join lateral (select ff.id, ff.target from clinic_finance.drawer_floats ff where ff.active order by ff.created_at limit 1) f0
        left join clinic_finance.shifts sh on sh.id = m.source_shift_id left join clinic_finance.registers rg on rg.id = sh.register_id
       where m.kind = 'refill' and m.status = 'pending';
      part := part || x;
    end if;
  exception when others then null; end;
  if mgr then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'platform_audit', 'kind', 'platform_audit', 'id', au.id,
               'amount', au.agreed, 'party', coalesce(pt.name, au.party), 'from_month', au.from_month, 'to_month', au.to_month,
               'ours', au.ours, 'theirs', au.theirs, 'theirs_ref', au.theirs_ref, 'cases', au.cases, 'reason', au.reason,
               'at', au.created_at, 'by', (select a.name from public.admins a where a.id = au.created_by), 'mine', au.created_by = me,
               'approve_blocked', null, 'note_required', false, 'rpc', 'clinic_finance_month_end', 'action', 'audit_review') order by au.created_at), '[]'::jsonb)
        into x
        from clinic_finance.platform_audits au left join clinic_finance.month_end_parties pt on pt.key = au.party
       where au.status = 'pending';
      part := part || x;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'partner_move', 'kind', mv.kind, 'id', mv.id,
               'amount', mv.amount, 'partner', p.name, 'method', mv.method, 'reference', mv.reference, 'reason', mv.reason,
               'at', mv.created_at, 'by', (select a.name from public.admins a where a.id = mv.created_by), 'mine', mv.created_by = me,
               'approve_blocked', case when mv.method = 'cash' and not exists (select 1 from clinic_finance.shifts s2 where s2.id = mv.shift_id
                                         and s2.status = 'open' and s2.ended_at is null)
                                       then 'وردية الخزينة الرئيسية اتقفلت — ارفضه واعمل طلب جديد' end,
               'note_required', false, 'rpc', 'clinic_finance_partner', 'action', 'review') order by mv.created_at), '[]'::jsonb)
        into x
        from clinic_finance.partner_moves mv left join clinic_finance.partners p on p.id = mv.partner_id
       where mv.status = 'pending';
      part := part || x;
    exception when others then null; end;
  end if;
  if fm then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'employee_debt', 'kind', e.kind, 'id', e.id,
               'amount', e.amount, 'employee', e.person_name, 'months', e.months, 'first_month', e.first_month, 'reason', e.reason,
               'at', e.requested_at, 'by', (select a.name from public.admins a where a.id = e.requested_by), 'mine', e.requested_by = me,
               'approve_blocked', case when e.invoice_id is null and e.visit_id is not null and not exists (select 1 from clinic_reception.invoices i
                                         where i.visit_id = e.visit_id and i.kind = 'service')
                                       then 'الزيارة لسه ما اتنفذتش — الموافقة بعد «تنفيذ»' end,
               'note_required', false, 'rpc', 'clinic_finance_employee_debt', 'action', 'review') order by e.requested_at), '[]'::jsonb)
        into x
        from clinic_finance.employee_debts e
       where e.status = 'pending';
      part := part || x;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'debt_change', 'kind', c.kind, 'id', c.id,
               'amount', e.amount, 'employee', e.person_name, 'before', c.before_schedule, 'after', c.after_schedule, 'reason', c.reason,
               'at', c.requested_at, 'by', (select a.name from public.admins a where a.id = c.requested_by), 'mine', c.requested_by = me,
               'approve_blocked', case when clinic_finance.employee_debt_open_schedule(c.debt_id) is distinct from c.before_schedule
                                       then 'جدول الأقساط اتغيّر من وقت الطلب — ارفضه واعمل طلب جديد' end,
               'note_required', false, 'rpc', 'clinic_finance_employee_debt_change', 'action', 'review') order by c.requested_at), '[]'::jsonb)
        into x
        from clinic_finance.employee_debt_changes c join clinic_finance.employee_debts e on e.id = c.debt_id
       where c.status = 'pending';
      part := part || x;
    exception when others then null; end;
  end if;
  if jsonb_array_length(part) = 0 then return r; end if;
  select count(*) into n from jsonb_array_elements(part) e where not coalesce((e->>'mine')::boolean, false);
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part);
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< body <<<
commit;
