-- UNDO of docs/ops/2026-12-18-absent-cashier-handover.sql — only while the handover is still PENDING (nothing posted yet): the handover row
-- the op inserted is removed and the shift's end columns get their saved values back (the shift is running again). The op's audit row stays
-- and an undo audit row is added (history is never erased). Once Mariam pressed «استلمت», this refuses: reverse through the normal flow.
begin;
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
commit;
