-- 20261218280000 — finance audit 2026-12-18 item 10 (T6 + T8 + T5 inbox part): requests that wait for a second person but appear in no inbox.
-- «للمراجعة النهاردة» (public.clinic_review_inbox) now also lists, in its «requests» group, each with the EXISTING RPC that decides it
-- (no new write path) and the SAME visibility rule as that RPC:
--   * month_end_settlement — a pending «حسابات آخر الشهر» settlement (platforms / partners, cash or bank / wallet).
--       Decided by clinic_finance_month_end('settle_review', {id, ok, note}); listed for FM / GM / super (the RPC's own `mgr`).
--       The intermediate screen already tells approvers to go to «للمراجعة النهاردة» (finance-intermediate.js:56) — it was never there (T8).
--   * cash_voucher — a pending سند صرف / قبض. clinic_finance_cash_voucher_command('review', {id, approve, note}); finance 'review'.
--   * cash_case_settle — a cash-case settlement waiting for the second person (settle_status 'pending', T6).
--       clinic_finance_case_settle('review', {id, approve, note}); finance 'review'.
-- mine = true where the RPC refuses the caller (maker ≠ checker; for a case also the shift's own cashier) → the screen shows no buttons.
-- approve_blocked carries the reason when approval would be refused because the cash shift already ended (requests orphaned before
-- 20261218270000): only «رفض» may be shown for it. note_required = the RPC needs a note on approve too.
-- Wrapper by rename (old body → clinic_finance.review_inbox_before_stuck, still called first). Read-only; no data touched.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.review_inbox_before_stuck()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null or to_regprocedure('public.clinic_finance_month_end(text,jsonb)') is null
     or to_regprocedure('public.clinic_finance_cash_voucher_command(text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_finance_case_settle(text,jsonb,uuid)') is null then
    raise exception 'طبّق «للمراجعة النهاردة» وحسابات آخر الشهر والسندات وتسوية فروق الخزن الأول'; end if;
end $$;

alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_stuck;
revoke all on function clinic_finance.review_inbox_before_stuck() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_stuck_requests wrapper
declare r jsonb := clinic_finance.review_inbox_before_stuck(); me uuid := public.my_admin_id(); mgr boolean; rev boolean;
  part jsonb := '[]'::jsonb; x jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  mgr := public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin');
  rev := coalesce(clinic_finance.allowed('review'), false);
  if mgr then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'month_end_settlement', 'kind', 'month_end_settlement', 'id', st.id,
               'amount', st.amount, 'party', coalesce(pt.name, st.party), 'direction', pt.direction, 'method', st.method,
               'month', st.month, 'reference', st.reference, 'note', st.note, 'register', rg.name, 'at', st.created_at,
               'by', (select a.name from public.admins a where a.id = st.created_by), 'mine', st.created_by = me,
               'approve_blocked', case when st.method = 'cash' and not (sh.status = 'open' and sh.ended_at is null)
                                       then 'الوردية اللي اتعمل عليها الطلب اتقفلت — ارفضه واعمل طلب جديد' end,
               'note_required', false, 'rpc', 'clinic_finance_month_end', 'action', 'settle_review') order by st.created_at), '[]'::jsonb)
        into x
        from clinic_finance.month_end_settlements st
        left join clinic_finance.month_end_parties pt on pt.key = st.party
        left join clinic_finance.shifts sh on sh.id = st.shift_id left join clinic_finance.registers rg on rg.id = sh.register_id
       where st.status = 'pending';
      part := part || x;
    exception when others then null; end;
  end if;
  if rev then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'cash_voucher', 'kind', v.kind, 'id', v.id, 'voucher_no', v.voucher_no,
               'amount', v.gross - v.withheld, 'gross', v.gross, 'withheld', v.withheld, 'account', v.account, 'reference', v.reference,
               'recipient', v.recipient, 'reason', v.description, 'register', rg.name, 'at', v.created_at,
               'by', (select a.name from public.admins a where a.id = v.created_by), 'mine', v.created_by = me,
               'approve_blocked', case when not (sh.status = 'open' and sh.ended_at is null)
                                       then 'الوردية اللي اتعمل عليها السند اتقفلت — ارفضه واعمل سند جديد' end,
               'note_required', true, 'rpc', 'clinic_finance_cash_voucher_command', 'action', 'review') order by v.created_at), '[]'::jsonb)
        into x
        from clinic_finance.cash_vouchers v
        join clinic_finance.shifts sh on sh.id = v.shift_id left join clinic_finance.registers rg on rg.id = sh.register_id
       where v.status = 'pending';
      part := part || x;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'cash_case_settle', 'kind', c.settle_kind, 'id', c.id,
               'amount', abs(c.difference), 'difference', c.difference, 'register', rg.name, 'reason', c.settle_note, 'at', c.settle_at,
               'by', (select a.name from public.admins a where a.id = c.settle_by),
               'mine', c.settle_by = me or sh.cashier_id = me, 'approve_blocked', null,
               'note_required', true, 'rpc', 'clinic_finance_case_settle', 'action', 'review') order by c.settle_at), '[]'::jsonb)
        into x
        from clinic_finance.cash_cases c
        join clinic_finance.shifts sh on sh.id = c.shift_id left join clinic_finance.registers rg on rg.id = sh.register_id
       where c.settle_status = 'pending';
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
commit;
