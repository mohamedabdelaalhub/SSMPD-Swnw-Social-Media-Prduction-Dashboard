-- OPS (data op; run only after the owner's words in the main chat) — owner 2026-12-18: «زينة مشيت خالص من المكان ومحتاجين نسلّم خزينة
-- زينة وأنا وقفت حسابها ومش عايز أرجّعها». Receiver: «مريم» (the cashier of shift f3ed3dfc), counted 600 (owner).
-- No path in the app hands over a collection shift without its own cashier's session, so this op does ONLY the step her session would do —
-- «سلّم الكل وأنهي الوردية» to a colleague (the end-of-shift branch of clinic_finance_peer_handover 'request') — and nothing else:
--   * shift 22bced36: ended_at = now(), end_counted = 600, end_counts = {"1":600}, end_expected = shift_cash (status stays 'open');
--   * ONE pending peer handover, end_of_shift, 600, to Mariam's open not-ended shift: her INTERMEDIATE shift if one is open when this runs,
--     else her open shift f3ed3dfc. The existing trigger fills expected (= shift_available) and difference (= 600 − expected);
--   * created_by / audit actor = the owner's super_admin account (never the departed cashier); note «تسليم عهدة موظفة غادرت — بأمر المالك 2026-12-18».
-- NOTHING is posted to the ledger here. Mariam then presses «استلمت» in «تسليمات بانتظارك» with HER OWN login (decided_by = her): the
-- existing accept posts 1119/1111 on both shifts, closes 22bced36 and opens a cash case only if her count differs.
-- STOPS (changes nothing) if: the shift is not open / already ended; it has a pending handover / transfer / pending requests / pre-service
-- holds; the shift cash is not 600; Mariam has no open, not-ended shift; the target's cashier is not the cashier of f3ed3dfc; the owner's
-- super_admin account is not exactly one. Second run refuses. Undo: docs/ops/2026-12-18-absent-cashier-handover-undo.sql.
-- Live dry-run: tests/absent-cashier-handover-live-rollback.sql.
begin;
set local lock_timeout = '5s';
create table if not exists clinic_finance.ops_absent_handover_20261218(id boolean primary key default true check (id), shift_id uuid not null,
  old_ended_at timestamptz, old_end_counted numeric, old_end_expected numeric, old_end_counts jsonb, handover_id uuid, to_shift uuid,
  actor uuid not null, saved_at timestamptz not null default now());
alter table clinic_finance.ops_absent_handover_20261218 enable row level security;
revoke all on clinic_finance.ops_absent_handover_20261218 from public, anon, authenticated;
do $op$
declare s clinic_finance.shifts%rowtype; mariam uuid; tgt clinic_finance.shifts%rowtype; owner_id uuid; n int; cash numeric; h uuid;
  amt constant numeric := 600; cnt constant jsonb := '{"1": 600}';
  note constant text := 'تسليم عهدة موظفة غادرت — بأمر المالك 2026-12-18';
begin
  if exists (select 1 from clinic_finance.ops_absent_handover_20261218) then raise exception 'العملية اتعملت قبل كده'; end if;
  select count(*) into n from clinic_finance.shifts where id::text like '22bced36%';
  if n <> 1 then raise exception 'وردية زينة مش لاقيها بالظبط (%)', n; end if;
  select * into s from clinic_finance.shifts where id::text like '22bced36%' for update;
  if s.status <> 'open' or s.ended_at is not null or coalesce(s.is_main, false) then raise exception 'وردية زينة مش مفتوحة / خلصت قبل كده'; end if;
  if exists (select 1 from clinic_finance.peer_handovers where from_shift = s.id and status = 'pending')
     or exists (select 1 from clinic_finance.treasury_transfers where from_shift = s.id and status = 'pending') then raise exception 'فيه تسليم معلّق من الوردية'; end if;
  if clinic_finance.has_pending_shift(s.id) then raise exception 'فيه طلبات معلقة على الوردية'; end if;
  if to_regclass('clinic_reception.pre_service_holds') is not null then
    execute 'select count(*) from clinic_reception.pre_service_holds where holder_id = $1 and status = ''pending''' into n using s.cashier_id;
    if n > 0 then raise exception 'فيه فلوس قبل الخدمة معلقة عليها (%)', n; end if;
  end if;
  cash := clinic_finance.shift_cash(s.id);
  if cash <> amt or clinic_finance.shift_available(s.id) <> amt then raise exception 'رصيد الوردية مش 600 (الدفتر % / المتاح %)', cash, clinic_finance.shift_available(s.id); end if;
  -- the receiver: the cashier of f3ed3dfc
  select count(*) into n from clinic_finance.shifts where id::text like 'f3ed3dfc%';
  if n <> 1 then raise exception 'وردية مريم f3ed3dfc مش لاقيها بالظبط (%)', n; end if;
  select cashier_id into mariam from clinic_finance.shifts where id::text like 'f3ed3dfc%';
  select x.* into tgt from clinic_finance.shifts x join clinic_finance.intermediate_registers ir on ir.register_id = x.register_id and ir.active
   where x.cashier_id = mariam and x.status = 'open' and x.ended_at is null and not coalesce(x.is_main, false) order by x.opened_at desc limit 1;
  if tgt.id is null then
    select x.* into tgt from clinic_finance.shifts x where x.id::text like 'f3ed3dfc%' and x.status = 'open' and x.ended_at is null and not coalesce(x.is_main, false);
  end if;
  if tgt.id is null then raise exception 'مريم مفيش لها وردية مفتوحة دلوقتي — افتحي وردية الأول'; end if;
  if tgt.cashier_id is distinct from mariam or tgt.id = s.id then raise exception 'وردية الاستلام مش باسم مريم'; end if;
  -- the owner's account (actor)
  select count(*) into n from public.admins a where a.active and a.role = 'super_admin' and a.name like '%محمد عبدالعال%';
  if n <> 1 then raise exception 'حساب المالك مش واحد بالظبط (%)', n; end if;
  select a.id into owner_id from public.admins a where a.active and a.role = 'super_admin' and a.name like '%محمد عبدالعال%';
  -- save, end, hand over (same columns the RPC's end-of-shift branch writes)
  insert into clinic_finance.ops_absent_handover_20261218(shift_id, old_ended_at, old_end_counted, old_end_expected, old_end_counts, to_shift, actor)
  values (s.id, s.ended_at, s.end_counted, s.end_expected, to_jsonb(s)->'end_counts', tgt.id, owner_id);
  update clinic_finance.shifts set ended_at = now(), end_counted = amt, end_expected = cash, end_counts = cnt where id = s.id;
  perform set_config('swnw.handover_counts', cnt::text, true);
  insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token)
  values (s.id, tgt.id, amt, true, note, owner_id, gen_random_uuid()) returning id into h;
  perform set_config('swnw.handover_counts', '', true);
  update clinic_finance.ops_absent_handover_20261218 set handover_id = h;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  values (owner_id, 'peer_handover_request', h, clinic_finance.peer_json((select p from clinic_finance.peer_handovers p where p.id = h))
          || jsonb_build_object('by_ops', true, 'reason', note, 'departed_cashier', s.cashier_id));
end $op$;
-- result
select left(o.shift_id::text, 8) shift, left(o.to_shift::text, 8) to_shift, p.amount, p.status, p.end_of_shift, to_jsonb(p)->'expected_amount' expected,
       to_jsonb(p)->'difference' difference, s.ended_at is not null ended, s.status
  from clinic_finance.ops_absent_handover_20261218 o join clinic_finance.peer_handovers p on p.id = o.handover_id join clinic_finance.shifts s on s.id = o.shift_id;
commit;
