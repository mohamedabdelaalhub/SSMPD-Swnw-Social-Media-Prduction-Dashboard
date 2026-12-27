-- Single source, STEP 1 of docs/audits/2026-12-18-single-source-proposal.md (finance audit #8: F2 + T9 + R8; Main 10 order): three
-- READ-ONLY functions, one number per concept. Nothing calls them yet and nobody can call them from the app (no grant to authenticated):
-- no screen, guard or number changes for staff. The live dry-run (tests/single-source-read-live-rollback.sql) lists, for every open
-- shift, recent closed shifts and today's visits, the old numbers next to the new one, so the owner sees where they disagree before step 2.
--   * clinic_finance.shift_difference(shift) → {counted, book, own_difference, handover_total, end_piece, difference, handovers[]}
--       difference = the shift's own difference (count − own cash lines up to its end: the cash-case number) once it ended, else the
--       running total of its handover differences; = Σ handover differences + the end piece (owner 2026-12-18 «اجمالي واحد»).
--   * clinic_finance.drawer_cash(shift) → {book, in_transit_out, handover_difference, available, reserved, spendable}
--       available = shift_available (book − in transit + handover differences); reserved = intermediate payouts still pending;
--       spendable = max(0, available − reserved) («المتاح للصرف»).
--   * clinic_reception.visit_owed_view(visit) → {invoiced_due, estimate_due, credit, held, to_collect}
--       to_collect = visit_to_collect (live: max(0, max(0, estimate + invoiced − credit) − held)) — «المطلوب على الزيارة».
-- Built only from the live helpers (shift_cash, shift_own_difference, shift_in_transit, shift_handover_diff, shift_available,
-- intermediate_pending, visit_owed, order_patient_estimate, credit_free, visit_held, visit_to_collect). Nothing existing is changed.
-- Rollback: supabase/rollbacks/20261218310000_single_source_read.rollback.sql (drops the three).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.shift_difference(uuid)') is not null or to_regprocedure('clinic_finance.drawer_cash(uuid)') is not null
     or to_regprocedure('clinic_reception.visit_owed_view(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.shift_available(uuid)') is null or to_regprocedure('clinic_finance.shift_handover_diff(uuid)') is null
     or to_regprocedure('clinic_finance.shift_own_difference(uuid)') is null or to_regprocedure('clinic_finance.intermediate_pending(uuid,uuid)') is null
     or to_regprocedure('clinic_reception.visit_held(uuid)') is null or to_regprocedure('clinic_reception.visit_to_collect(uuid)') is null
     or to_regprocedure('clinic_reception.order_patient_estimate(uuid)') is null or to_regprocedure('clinic_reception.credit_free(uuid,uuid)') is null then
    raise exception 'طبّق المتاح في الدرج (20261218160000) والخزينة الوسيطة (20261218210000) والمحجوز قبل الخدمة (20261218230000) الأول'; end if;
end $$;

create function clinic_finance.shift_difference(p_shift uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('shift_id', s.id, 'ended', coalesce(s.ended_at, s.closed_at) is not null,
           'counted', coalesce(s.counted, s.end_counted), 'book', clinic_finance.shift_cash(s.id),
           'own_difference', od.v, 'handover_total', hd.v,
           'end_piece', case when od.v is null then null else round(od.v - hd.v, 2) end,
           'difference', coalesce(od.v, hd.v),
           'handovers', coalesce((select jsonb_agg(x.j order by x.at) from (
               select h.created_at at, jsonb_build_object('source', 'peer', 'id', h.id, 'status', h.status, 'amount', h.amount,
                        'expected_amount', h.expected_amount, 'difference', h.difference, 'end_of_shift', h.end_of_shift) j
                 from clinic_finance.peer_handovers h where h.from_shift = s.id and h.status in ('pending', 'accepted')
               union all
               select t.created_at, jsonb_build_object('source', 'main', 'id', t.id, 'status', t.status, 'amount', t.amount,
                        'expected_amount', t.expected_amount, 'difference', t.difference)
                 from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status in ('pending', 'approved')) x), '[]'::jsonb))
    from clinic_finance.shifts s
    cross join lateral (select clinic_finance.shift_own_difference(s.id) v) od
    cross join lateral (select clinic_finance.shift_handover_diff(s.id) v) hd
   where s.id = p_shift $$;

create function clinic_finance.drawer_cash(p_shift uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('shift_id', s.id, 'book', clinic_finance.shift_cash(s.id), 'in_transit_out', clinic_finance.shift_in_transit(s.id),
           'handover_difference', clinic_finance.shift_handover_diff(s.id), 'available', a.v, 'reserved', r.v,
           'spendable', greatest(0, round(a.v - r.v, 2)))
    from clinic_finance.shifts s
    cross join lateral (select clinic_finance.shift_available(s.id) v) a
    cross join lateral (select coalesce(clinic_finance.intermediate_pending(s.id, null), 0) v) r
   where s.id = p_shift $$;

create function clinic_reception.visit_owed_view(p_visit uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('visit_id', v.id, 'invoiced_due', clinic_reception.visit_owed(v.id),
           'estimate_due', coalesce((select sum(clinic_reception.order_patient_estimate(o.id)) from clinic_reception.orders o
                                      where o.visit_id = v.id and o.status = 'ordered'), 0),
           'credit', clinic_reception.credit_free(v.workspace_id, v.patient_id), 'held', clinic_reception.visit_held(v.id),
           'to_collect', clinic_reception.visit_to_collect(v.id))
    from clinic_reception.visits v where v.id = p_visit $$;

-- step 1 is read-only and internal: no grant to the app (screens read them from step 2, through blind_mask for the counter)
revoke all on function clinic_finance.shift_difference(uuid) from public, anon, authenticated;
revoke all on function clinic_finance.drawer_cash(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.visit_owed_view(uuid) from public, anon, authenticated;
commit;
