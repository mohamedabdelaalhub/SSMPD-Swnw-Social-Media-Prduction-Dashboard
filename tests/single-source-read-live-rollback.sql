-- LIVE DRY-RUN of 20261218310000_single_source_read.sql (single source, step 1) — run the WHOLE file; everything ROLLS BACK.
-- Read-only: no fixture, no write except the body itself. For every OPEN shift + shifts closed in the last 7 days and every visit opened in
-- the last 2 days it lists the OLD numbers next to the NEW one (ids are shortened, no names, no patient data):
--   01 body applied, not callable by the app · 02 shift_difference: difference = Σ handover differences + end piece, and = the cash-case
--   number for ended shifts (must hold) · 03 shifts where an old «difference» disagrees (info, one row each, max 40) · 04 drawers: old
--   cash_limit / shift_cash / register balance vs «المتاح للصرف» (info, max 40) · 05 visit_owed_view: to_collect = its parts (must hold)
--   · 06 visits where the cross-shift cap (invoiced only) or the invoiced-only «owed» disagrees with «المطلوب على الزيارة» (info, max 40)
--   · 07 rollback body drops everything.
do $g$ begin
  if to_regprocedure('clinic_finance.shift_difference(uuid)') is not null then raise exception '20261218310000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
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
-- <<< body <<<

do $t$
declare r record; bad int := 0; n int := 0; k int := 0; d jsonb; c jsonb; o jsonb; calc numeric;
begin
  insert into _r(step, ok, detail) values ('01 body applied, not callable by the app',
    to_regprocedure('clinic_finance.shift_difference(uuid)') is not null and to_regprocedure('clinic_finance.drawer_cash(uuid)') is not null
    and to_regprocedure('clinic_reception.visit_owed_view(uuid)') is not null
    and not has_function_privilege('authenticated', 'clinic_finance.shift_difference(uuid)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_finance.drawer_cash(uuid)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_reception.visit_owed_view(uuid)', 'execute'), null);

  -- 02 + 03 shifts
  for r in select s.id, s.status, s.is_main, coalesce(s.counted, s.end_counted) cnt, cc.difference case_diff,
                  (select rs.difference from clinic_reception.shifts rs where rs.finance_shift_id = s.id order by rs.opened_at desc limit 1) rec_diff
             from clinic_finance.shifts s left join clinic_finance.cash_cases cc on cc.shift_id = s.id
            where s.status = 'open' or coalesce(s.closed_at, s.ended_at) > now() - interval '7 days'
            order by s.opened_at loop
    n := n + 1;
    d := clinic_finance.shift_difference(r.id);
    if (d->>'own_difference') is not null and ((d->>'difference')::numeric <> (d->>'handover_total')::numeric + (d->>'end_piece')::numeric
        or (d->>'difference')::numeric <> clinic_finance.shift_own_difference(r.id)) then bad := bad + 1; end if;
    if k < 40 and (
         (r.cnt is not null and (d->>'difference') is not null and round(r.cnt - clinic_finance.shift_cash(r.id), 2) <> (d->>'difference')::numeric)
      or (r.case_diff is not null and r.case_diff <> coalesce((d->>'difference')::numeric, 0))
      or (r.rec_diff is not null and r.rec_diff <> coalesce((d->>'difference')::numeric, 0))) then
      k := k + 1;
      insert into _r(step, ok, detail) values ('03 shift ' || left(r.id::text, 8) || ' (' || r.status || case when r.is_main then ', main' else '' end || ')', true,
        'NEW «الفرق» ' || coalesce(d->>'difference', '—') || ' (handovers ' || coalesce(d->>'handover_total', '0') || ' + end ' || coalesce(d->>'end_piece', '—')
        || ') · old: counted − book now ' || coalesce(round(r.cnt - clinic_finance.shift_cash(r.id), 2)::text, '—')
        || ' · cash case ' || coalesce(r.case_diff::text, '—') || ' · reception mirror ' || coalesce(r.rec_diff::text, '—'));
    end if;
  end loop;
  insert into _r(step, ok, detail) values ('02 shift_difference = handovers + end piece = cash-case number (ended shifts)', bad = 0,
    n || ' shifts checked, ' || bad || ' inconsistent, ' || k || ' with an old number that disagrees (listed as 03)');

  -- 04 drawers (open shifts)
  k := 0; n := 0;
  for r in select s.id, s.register_id, s.is_main from clinic_finance.shifts s where s.status = 'open' order by s.opened_at loop
    n := n + 1; c := clinic_finance.drawer_cash(r.id);
    if k < 40 and (clinic_finance.cash_limit(r.id) <> (c->>'spendable')::numeric or clinic_finance.shift_cash(r.id) <> (c->>'spendable')::numeric) then
      k := k + 1;
      insert into _r(step, ok, detail) values ('04 drawer ' || left(r.id::text, 8) || case when r.is_main then ' (main)' else '' end, true,
        'NEW «المتاح للصرف» ' || (c->>'spendable') || ' (book ' || (c->>'book') || ' − in transit ' || (c->>'in_transit_out') || ' + handover diff '
        || (c->>'handover_difference') || ' − reserved ' || (c->>'reserved') || ') · old: cash_limit ' || clinic_finance.cash_limit(r.id)
        || ' · shift_cash ' || clinic_finance.shift_cash(r.id) || ' · register balance ' || coalesce(clinic_finance.treasury_balance(r.register_id)::text, '—'));
    end if;
  end loop;
  insert into _r(step, ok, detail) values ('04 drawers summary (info)', true, n || ' open shifts, ' || k || ' where an old number differs from «المتاح للصرف»');

  -- 05 + 06 visits
  bad := 0; k := 0; n := 0;
  for r in select v.id from clinic_reception.visits v where v.opened_at > now() - interval '2 days' order by v.opened_at loop
    n := n + 1; o := clinic_reception.visit_owed_view(r.id);
    calc := greatest(0, round(greatest(0, round((o->>'estimate_due')::numeric + (o->>'invoiced_due')::numeric - (o->>'credit')::numeric, 2))
                                 - (o->>'held')::numeric, 2));
    if calc <> (o->>'to_collect')::numeric then bad := bad + 1; end if;
    if k < 40 and (o->>'invoiced_due')::numeric <> (o->>'to_collect')::numeric then
      k := k + 1;
      insert into _r(step, ok, detail) values ('06 visit ' || left(r.id::text, 8), true,
        'NEW «المطلوب على الزيارة» ' || (o->>'to_collect') || ' (invoiced ' || (o->>'invoiced_due') || ' + estimate ' || (o->>'estimate_due')
        || ' − credit ' || (o->>'credit') || ' − held ' || (o->>'held') || ') · old: cross-shift cap / visit_owed (invoiced only) ' || (o->>'invoiced_due'));
    end if;
  end loop;
  insert into _r(step, ok, detail) values ('05 visit_owed_view: to_collect = its parts (last 2 days)', bad = 0,
    n || ' visits checked, ' || bad || ' inconsistent, ' || k || ' where the invoiced-only number differs (listed as 06)');
end $t$;

-- >>> rollback >>>
set local lock_timeout = '5s';
drop function clinic_finance.shift_difference(uuid);
drop function clinic_finance.drawer_cash(uuid);
drop function clinic_reception.visit_owed_view(uuid);
-- <<< rollback <<<
insert into _r(step, ok, detail) select '07 rollback body drops everything',
  to_regprocedure('clinic_finance.shift_difference(uuid)') is null and to_regprocedure('clinic_finance.drawer_cash(uuid)') is null
  and to_regprocedure('clinic_reception.visit_owed_view(uuid)') is null, null;
select step, ok, detail from _r order by n;
rollback;
