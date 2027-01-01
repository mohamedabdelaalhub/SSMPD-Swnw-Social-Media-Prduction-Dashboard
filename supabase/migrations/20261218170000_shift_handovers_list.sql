-- «تسليمات هذه الوردية» (owner «موافق» 2026-12-18 on mockup docs/ui-references/mockups/handed-shift-status.html @4c8f5eba): ONE
-- read-only function for the cashier's «درجي» and the «الخزن والورديات» rows — every handover of a finance shift (to a colleague /
-- the intermediate treasury via peer_handovers, to the main treasury via treasury_transfers) with amount, receiver, status, difference,
-- plus one total line (total handed, net difference, pending), and whether the shift is ENDED (so a handed shift shows «تم التسليم —
-- بانتظار الاستلام», not «مفتوحة»). Works before and after Finance 5's counts columns (read through to_jsonb).
-- p_shifts null = the caller's own collection shifts not yet reviewed (the cashier's «درجي» doesn't know its finance shift id).
-- Who sees what: the shift's own cashier and finance / management roles get the rows; anyone else only {shift_id, ended, pending_count}.
-- Blind count: the cashier never gets the expected amount or the difference (nor net_difference) before the shift is reviewed.
-- No write. Rollback: supabase/rollbacks/20261218170000_shift_handovers_list.rollback.sql
begin;
do $$ begin
  if to_regprocedure('public.clinic_reception_shift_handovers(uuid[])') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.peer_handovers') is null or to_regclass('clinic_finance.treasury_transfers') is null then raise exception 'جداول التسليم مش موجودة'; end if;
end $$;

create function public.clinic_reception_shift_handovers(p_shifts uuid[]) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); boss boolean; out jsonb := '[]'::jsonb; s record; items jsonb;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  boss := public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager') or public.has_role('accountant');
  for s in select fs.id, fs.cashier_id, (fs.ended_at is not null or fs.status <> 'open') as ended, fs.status = 'reviewed' as reviewed
             from clinic_finance.shifts fs
            where (p_shifts is null and fs.cashier_id = me and fs.status <> 'reviewed' and not fs.is_main)
               or fs.id = any ((coalesce(p_shifts, '{}'::uuid[]))[1:60])
            order by fs.opened_at desc limit 60 loop
    select coalesce(jsonb_agg(x order by x->>'at'), '[]'::jsonb) into items from (
      select jsonb_build_object('kind', 'peer', 'id', h.id, 'amount', h.amount, 'at', h.created_at, 'status', h.status, 'end_of_shift', h.end_of_shift,
               'to', coalesce((select a.name from public.admins a where a.id = t.cashier_id), 'زميل'),
               'difference', nullif(to_jsonb(h)->>'difference', '')::numeric, 'expected', nullif(to_jsonb(h)->>'expected_amount', '')::numeric) x
        from clinic_finance.peer_handovers h join clinic_finance.shifts t on t.id = h.to_shift where h.from_shift = s.id
      union all
      select jsonb_build_object('kind', 'main', 'id', tt.id, 'amount', tt.amount, 'at', tt.created_at, 'status', tt.status, 'end_of_shift', false,
               'to', coalesce((select r.name from clinic_finance.registers r where r.id = tt.to_register), 'الخزينة الرئيسية'),
               'difference', nullif(to_jsonb(tt)->>'difference', '')::numeric, 'expected', nullif(to_jsonb(tt)->>'expected_amount', '')::numeric)
        from clinic_finance.treasury_transfers tt where tt.from_shift = s.id) q;
    -- blind count (owner 2026-12-18 «سيب العدّ الأعمى زي ما هو»): the cashier sees what was handed, never the expected amount or the
    -- difference while the shift is not reviewed — only finance / management do
    if not boss and s.cashier_id = me and not s.reviewed then
      select coalesce(jsonb_agg(i - 'difference' - 'expected'), '[]'::jsonb) into items from jsonb_array_elements(items) i;
    end if;
    out := out || jsonb_build_array(case when boss or s.cashier_id = me then jsonb_build_object(
        'shift_id', s.id, 'ended', s.ended, 'mine', s.cashier_id = me, 'items', items,
        'total', coalesce((select sum((i->>'amount')::numeric) from jsonb_array_elements(items) i where i->>'status' in ('pending', 'accepted', 'approved')), 0),
        'net_difference', case when boss or s.reviewed then coalesce((select sum((i->>'difference')::numeric) from jsonb_array_elements(items) i where i->>'status' in ('accepted', 'approved') and i->>'difference' is not null), 0) end,
        'pending', coalesce((select sum((i->>'amount')::numeric) from jsonb_array_elements(items) i where i->>'status' = 'pending'), 0),
        'pending_count', (select count(*) from jsonb_array_elements(items) i where i->>'status' = 'pending'))
      else jsonb_build_object('shift_id', s.id, 'ended', s.ended, 'mine', false,
        'pending_count', (select count(*) from jsonb_array_elements(items) i where i->>'status' = 'pending')) end);
  end loop;
  return out;
end $$;
revoke all on function public.clinic_reception_shift_handovers(uuid[]) from public, anon;
grant execute on function public.clinic_reception_shift_handovers(uuid[]) to authenticated;

commit;
