-- F4 option A (finance audit 2026-12-18; Main 10 order, owner decision pending on the result): a colleague handover whose RECEIVING shift
-- has ended before she pressed «استلمت» could never be received (the base needs to_shift open: 20261118160000:146) — only rejected.
-- Now on 'accept' (any count, blind receipt kept): if the target shift has ended and the caller is its cashier, the handover moves to
-- her current OPEN, not-ended shift on the SAME register, with an audit row 'peer_handover_rerouted' {old_shift, new_shift}; then the
-- existing receipt runs unchanged (posting, counted / difference, end-of-shift close of the giver). No open shift there → a clear refusal
-- (hint peer_target_ended). Nothing else changes: reject / cancel / request / inbox, other people's handovers, open targets.
-- Wrapper by rename: public.clinic_finance_peer_handover → clinic_finance.peer_handover_before_reroute (still called). No data touched.
-- Rollback: supabase/rollbacks/20261218300000_peer_receive_reroute.rollback.sql — live dry-run: tests/peer-receive-reroute-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.peer_handover_before_reroute(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_peer_handover(text,jsonb,uuid)') is null or to_regclass('clinic_finance.peer_handovers') is null then
    raise exception 'طبّق تسليم الزميل (20261118160000) الأول'; end if;
end $$;

alter function public.clinic_finance_peer_handover(text, jsonb, uuid) rename to peer_handover_before_reroute;
alter function public.peer_handover_before_reroute(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.peer_handover_before_reroute(text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_finance_peer_handover(p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); h clinic_finance.peer_handovers%rowtype; t clinic_finance.shifts%rowtype; n uuid; rg text;
begin
  if p_action = 'accept' and jsonb_typeof(p_payload) = 'object' then
    select * into h from clinic_finance.peer_handovers where id = nullif(p_payload->>'id', '')::uuid for update;
    if found and h.status = 'pending' then
      select * into t from clinic_finance.shifts where id = h.to_shift for update;
      if t.cashier_id = me and (t.status <> 'open' or t.ended_at is not null) then
        select s.id into n from clinic_finance.shifts s
         where s.register_id = t.register_id and s.cashier_id = me and s.status = 'open' and s.ended_at is null and s.id <> h.from_shift
         order by s.opened_at desc limit 1;
        if n is null then
          select r.name into rg from clinic_finance.registers r where r.id = t.register_id;
          raise exception 'ورديتك اللي اتبعت لها التسليم اتقفلت — افتح وردية جديدة على «%» واستلم فيها', coalesce(rg, 'نفس الخزنة')
            using hint = 'peer_target_ended';
        end if;
        update clinic_finance.peer_handovers set to_shift = n where id = h.id;
        insert into clinic_finance.audit(actor, action, entity_id, detail)
        values (me, 'peer_handover_rerouted', h.id, jsonb_build_object('old_shift', t.id, 'new_shift', n, 'register', t.register_id));
      end if;
    end if;
  end if;
  return clinic_finance.peer_handover_before_reroute(p_action, p_payload, p_token);
end $$;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;
commit;
