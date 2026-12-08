-- Live dry-run of «نفّذ» بضغطة واحدة (owner 2026-12-08: «مش عايز الموظف يدوس على زراير كتير»). No migration in this PR: «نفّذ» calls the
-- SAME public.clinic_reception_assistant('hold_…') and then ('confirm') one after the other, as the member — this runs exactly that pair,
-- AS A PLAIN reception account (xr_a / xr_e pick), for every kind the screen runs in one tap. Needs 20261207700000 + 20261208100000 +
-- 20261208110000 + 20261208120000 (#1274–#1276) applied. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept (the
-- booking, the cancel, the report, the refund request, the actions and the audit are rolled back; nothing is approved). Output: ONE table.
--   B1 book: hold_book + confirm on a free slot → a «booked» appointment, not pending, confirmed by the member
--   B2 cancel: hold_cancel + confirm on that booking → cancelled with the reason
--   B3 report: hold_report + confirm on a real visit → one open report by the member (awaiting the accounts — nothing approved)
--   B4 refund: hold_refund + confirm on a real paid case → one settlement by the member, its credit-note request «pending» (not approved)
begin;
set local lock_timeout = '5s';
create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare ws uuid; rec_uid uuid; rec_id uuid; r jsonb; c jsonb; src record; g timestamptz; mins int; pat uuid; appt uuid; ap uuid; inv record; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.user_id, xr_a.id into rec_uid, rec_id from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if ws is null or rec_uid is null then raise exception 'dry-run: no live workspace or plain reception account'; end if;
  if to_regprocedure('clinic_reception.assistant_before_refund(uuid,text,jsonb)') is null then raise exception 'dry-run: apply #1274–#1276 first'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);

  -- B1 book: a doctor + service pair the reception booked recently (current priced service), a free slot of that doctor, a free patient
  select a.provider_id, a.service_id, greatest(15, (extract(epoch from a.ends_at - a.starts_at) / 60)::int) m into src
    from clinic_reception.appointments a join clinic_reception.services s on s.id = a.service_id
   where a.workspace_id = ws and s.active and a.created_at > now() - interval '30 days'
     and exists (select 1 from clinic_reception.availability v where v.workspace_id = ws and v.provider_id = a.provider_id and v.ends_at > now() + interval '2 hours')
   order by a.created_at desc limit 1;
  if src.provider_id is null then raise exception 'dry-run B1: no recent booking of a doctor with future hours'; end if;
  mins := src.m;
  select gg into g from clinic_reception.availability v, generate_series(v.starts_at, v.ends_at - make_interval(mins => mins), interval '15 minutes') gg
   where v.workspace_id = ws and v.provider_id = src.provider_id and gg > now() + interval '1 hour'
     and not exists (select 1 from clinic_reception.appointments x where x.provider_id = src.provider_id and x.status not in ('cancelled','no_show')
                       and x.starts_at < gg + make_interval(mins => mins) and x.ends_at > gg)
   order by gg limit 1;
  select p.id into pat from clinic_reception.patients p where p.workspace_id = ws
     and not exists (select 1 from clinic_reception.appointments x where x.patient_id = p.id and x.status not in ('cancelled','no_show') and x.starts_at < g + make_interval(mins => mins) and x.ends_at > g)
   order by p.created_at desc limit 1;
  if g is null or pat is null then raise exception 'dry-run B1: no free slot (%) or patient (%)', g, pat; end if;
  set local role authenticated;
  begin
    r := public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('token', gen_random_uuid(), 'booking', jsonb_build_object('patient_id', pat, 'provider_id', src.provider_id,
           'service_id', src.service_id, 'starts_at', g, 'source', 'phone', 'source_evidence', 'patient', 'same_day_ok', true, 'confirm_duplicate', true)));
    c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
  exception when others then c := null; err := sqlerrm; end;
  reset role;
  appt := (r->>'appointment_id')::uuid;
  insert into dry values ('B1 book (one tap)', 'booked, not pending, confirmed by the member',
    coalesce(c->>'state', err) || ' / ' || coalesce((select status || ' pending=' || assistant_pending || ' by_member=' || (assistant_confirmed_by = rec_id) from clinic_reception.appointments where id = appt), 'none'),
    c->>'state' = 'confirmed' and exists (select 1 from clinic_reception.appointments where id = appt and status = 'booked' and not assistant_pending and assistant_confirmed_by = rec_id));

  -- B2 cancel that booking in one tap
  set local role authenticated;
  begin
    r := public.clinic_reception_assistant(ws, 'hold_cancel', jsonb_build_object('appointment_id', appt, 'reason', 'تجربة — dry run'));
    c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
  exception when others then c := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('B2 cancel (one tap)', 'cancelled with the reason', coalesce(c->>'state', err) || ' / ' || coalesce((select status || ' / ' || coalesce(cancel_reason, '') from clinic_reception.appointments where id = appt), 'none'),
    c->>'state' = 'confirmed' and exists (select 1 from clinic_reception.appointments where id = appt and status = 'cancelled' and cancel_reason = 'تجربة — dry run'));

  -- B3 report in one tap (sent to the accounts, nothing approved)
  select a.id into ap from clinic_reception.appointments a join clinic_reception.visits v on v.appointment_id = a.id
   where a.workspace_id = ws and a.status not in ('cancelled', 'no_show')
     and not exists (select 1 from clinic_reception.error_reports x where x.appointment_id = a.id and x.kind = 'other' and x.status in ('open', 'sent'))
   order by v.opened_at desc limit 1;
  if ap is null then raise exception 'dry-run B3: no visit without an open «other» report'; end if;
  set local role authenticated;
  begin
    r := public.clinic_reception_assistant(ws, 'hold_report', jsonb_build_object('appointment_id', ap, 'kind', 'other', 'description', 'تجربة — dry run: الدافع غلط'));
    c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
  exception when others then c := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('B3 report (one tap)', 'one open report by the member, awaiting approval',
    coalesce(c->>'state', err) || ' / awaiting ' || coalesce(c->>'awaiting_approval', '?'),
    (c->>'awaiting_approval')::boolean and exists (select 1 from clinic_reception.error_reports where appointment_id = ap and kind = 'other' and status = 'open' and reported_by = rec_id and description like 'تجربة — dry run%'));

  -- B4 refund in one tap (sent for approval, nothing approved)
  select i.id into inv from clinic_reception.invoices i
   where i.workspace_id = ws and i.kind = 'service' and i.created_at > now() - interval '60 days' and i.created_at < now() - interval '2 minutes'
     and (select coalesce(sum(al.amount), 0) from clinic_reception.allocations al where al.invoice_id = i.id) >= 1
     and not exists (select 1 from clinic_reception.requests x where x.subject_id = i.id and x.kind in ('service_void', 'credit_note') and x.status = 'pending')
   order by i.created_at desc limit 1;
  if inv.id is null then raise exception 'dry-run B4: no paid service case in the last 60 days without a pending request'; end if;
  set local role authenticated;
  begin
    r := public.clinic_reception_assistant(ws, 'hold_refund', jsonb_build_object('invoice_id', inv.id, 'amount', '1', 'paid_at', now() - interval '1 minute', 'paid_by', rec_id,
           'channel', 'pocket', 'reason_kind', 'service', 'reason', 'تجربة — dry run: شكوى من الخدمة', 'fee_policy', 'center'));
    c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
  exception when others then c := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('B4 refund (one tap)', 'one settlement by the member, its request pending (not approved)',
    coalesce(c->>'state', err) || ' / ' || coalesce((select string_agg(s.status || ' req=' || q.status, ', ') from clinic_reception.refund_settlements s join clinic_reception.requests q on q.id = s.request_id where s.token = (r->>'id')::uuid), 'none'),
    (c->>'awaiting_approval')::boolean and exists (select 1 from clinic_reception.refund_settlements s join clinic_reception.requests q on q.id = s.request_id
       where s.token = (r->>'id')::uuid and s.created_by = rec_id and q.status = 'pending'));
end $t$;
select * from dry;
rollback;
