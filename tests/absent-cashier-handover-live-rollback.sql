-- LIVE DRY-RUN of docs/ops/2026-12-18-absent-cashier-handover.sql (+ its undo) — run the WHOLE file; everything ROLLS BACK.
--   01 before: 22bced36 open, not ended, cash 600 · 02 after the op: shift ended (still open), ONE pending end-of-shift handover of 600 to
--   Mariam's shift (cashier of f3ed3dfc), expected 600 / difference 0, created_by + audit actor = the owner, no ledger line written ·
--   03 a second run refuses · 04 the undo restores the shift, removes the handover, adds the undo audit row.
do $g$ begin
  if to_regclass('clinic_finance.ops_absent_handover_20261218') is not null then raise exception 'the op already ran — this dry-run is for before'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create temp table _b on commit drop as
  select s.id, s.status, s.ended_at, clinic_finance.shift_cash(s.id) cash, (select count(*) from clinic_finance.lines) n_lines,
         (select cashier_id from clinic_finance.shifts where id::text like 'f3ed3dfc%') mariam
    from clinic_finance.shifts s where s.id::text like '22bced36%';
insert into _r(step, ok, detail) select '01 before: open, not ended, cash 600', status = 'open' and ended_at is null and cash = 600,
  'status=' || status || ' ended=' || (ended_at is not null) || ' cash=' || cash from _b;
-- >>> op >>>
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
-- <<< op <<<
insert into _r(step, ok, detail)
select '02 after: ended, one pending handover 600 → Mariam, expected 600 / diff 0, owner actor, no ledger line',
  s.status = 'open' and s.ended_at is not null and s.end_counted = 600
  and (select count(*) from clinic_finance.peer_handovers x where x.from_shift = s.id and x.status = 'pending') = 1
  and p.amount = 600 and p.end_of_shift and t.cashier_id = b.mariam and (to_jsonb(p)->>'expected_amount')::numeric = 600 and (to_jsonb(p)->>'difference')::numeric = 0
  and p.created_by = o.actor and exists (select 1 from public.admins a where a.id = o.actor and a.role = 'super_admin')
  and exists (select 1 from clinic_finance.audit au where au.entity_id = p.id and au.action = 'peer_handover_request' and au.actor = o.actor and (au.detail->>'by_ops')::boolean)
  and (select count(*) from clinic_finance.lines) = b.n_lines,
  'to ' || left(p.to_shift::text, 8) || ' (intermediate=' || exists (select 1 from clinic_finance.intermediate_registers ir where ir.register_id = t.register_id and ir.active) || ') expected='
    || coalesce(to_jsonb(p)->>'expected_amount', '-') || ' diff=' || coalesce(to_jsonb(p)->>'difference', '-') || ' lines +' || ((select count(*) from clinic_finance.lines) - b.n_lines)
  from _b b join clinic_finance.shifts s on s.id = b.id join clinic_finance.ops_absent_handover_20261218 o on o.shift_id = s.id
  join clinic_finance.peer_handovers p on p.id = o.handover_id join clinic_finance.shifts t on t.id = p.to_shift;
do $t$ declare e text; begin
  begin execute $Q$do $op$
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
end $op$;$Q$; exception when others then e := sqlerrm; end;
  insert into _r(step, ok, detail) values ('03 second run refuses', e is not null, coalesce(e, 'ran twice!'));
end $t$;
-- >>> undo >>>
set local lock_timeout = '5s';
do $u$
declare o clinic_finance.ops_absent_handover_20261218%rowtype;
begin
  select * into o from clinic_finance.ops_absent_handover_20261218;
  if not found then raise exception 'العملية مش متعملة'; end if;
  if not exists (select 1 from clinic_finance.peer_handovers where id = o.handover_id and status = 'pending') then
    raise exception 'التسليم مش معلّق تاني (اتستلم أو اترفض) — التراجع من هنا مش مسموح'; end if;
  delete from clinic_finance.peer_handovers where id = o.handover_id and status = 'pending';
  update clinic_finance.shifts set ended_at = o.old_ended_at, end_counted = o.old_end_counted, end_expected = o.old_end_expected,
         end_counts = o.old_end_counts where id = o.shift_id;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  values (o.actor, 'peer_handover_ops_undo', o.handover_id, jsonb_build_object('shift', o.shift_id, 'to_shift', o.to_shift));
  delete from clinic_finance.ops_absent_handover_20261218;
end $u$;
-- <<< undo <<<
insert into _r(step, ok, detail)
select '04 undo: shift running again, handover gone, undo audit row',
  s.status = 'open' and s.ended_at is null and s.end_counted is null and clinic_finance.shift_cash(s.id) = 600
  and not exists (select 1 from clinic_finance.peer_handovers x where x.from_shift = s.id and x.status = 'pending')
  and exists (select 1 from clinic_finance.audit au where au.action = 'peer_handover_ops_undo')
  and (select count(*) from clinic_finance.lines) = b.n_lines,
  'ended=' || (s.ended_at is not null) || ' cash=' || clinic_finance.shift_cash(s.id)
  from _b b join clinic_finance.shifts s on s.id = b.id;
select step, ok, detail from _r order by n;
rollback;
