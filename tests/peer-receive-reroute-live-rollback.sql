-- LIVE DRY-RUN of 20261218300000_peer_receive_reroute.sql (F4 option A) — run the WHOLE file; everything ROLLS BACK.
-- Self-contained: throwaway shifts (copies of a real one, branch_id copied — live has no default) on two real collection registers that
-- have no open shift right now, inserted with replica triggers off; registers themselves are not touched. Giver A (open shift, 300 cash) hands 100 / 100 / 100 to receiver B.
--   01 body applied · 02 fixture · 03 B's target shift has ENDED, she has a new open shift on the same register → «استلمت» moves it there,
--   posts it there, audit row · 04 no open shift on that register → refused (peer_target_ended), nothing moved · 05 an OPEN target is
--   received as before (no reroute) · 06 A cannot receive B's handover · 07 rollback body restores the old function.
-- The receiver's old shift is ENDED but still 'open' (the real state: peer_pending_guard keeps its status while a handover to it waits).
-- Calls run as B / A (claims + role authenticated); results are collected in variables and written after «reset role».
do $g$ begin
  if to_regprocedure('clinic_finance.peer_handover_before_reroute(text,jsonb,uuid)') is not null then raise exception '20261218300000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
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
-- <<< body <<<

do $t$
declare a_id uuid; a_u uuid; b_id uuid; b_u uuid; ssrc clinic_finance.shifts%rowtype;
  rg_a uuid; rg_b uuid; gs uuid := gen_random_uuid(); old_t uuid := gen_random_uuid(); new_t uuid := gen_random_uuid();
  h1 uuid := gen_random_uuid(); h2 uuid := gen_random_uuid(); h3 uuid := gen_random_uuid(); eid uuid := gen_random_uuid();
  err text; hint text; e3 text; e4 text; h4 text; e5 text; e6 text; ok3 boolean; ok4 boolean; ok5 boolean;
begin
  insert into _r(step, ok, detail) values ('01 body applied',
    to_regprocedure('clinic_finance.peer_handover_before_reroute(text,jsonb,uuid)') is not null
    and has_function_privilege('authenticated', 'public.clinic_finance_peer_handover(text,jsonb,uuid)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_finance.peer_handover_before_reroute(text,jsonb,uuid)', 'execute'), 'wrapper + grants');
  -- two active admins with a login and NO open collection shift (the live unique indexes allow one open, not-ended shift per cashier)
  select a.id, a.user_id into a_id, a_u from public.admins a where a.active and a.user_id is not null
     and not exists (select 1 from clinic_finance.shifts s where s.cashier_id = a.id and s.status = 'open') order by a.created_at limit 1;
  select a.id, a.user_id into b_id, b_u from public.admins a where a.active and a.user_id is not null and a.id is distinct from a_id
     and not exists (select 1 from clinic_finance.shifts s where s.cashier_id = a.id and s.status = 'open') order by a.created_at limit 1;
  -- two collection registers (they had a drawer shift before) with no open, not-ended shift now (the live per-register unique index)
  select x.register_id into rg_a from (select distinct s.register_id from clinic_finance.shifts s where not s.is_main) x
   where not exists (select 1 from clinic_finance.shifts o where o.register_id = x.register_id and o.status = 'open' and o.ended_at is null) order by x.register_id limit 1;
  select x.register_id into rg_b from (select distinct s.register_id from clinic_finance.shifts s where not s.is_main) x
   where x.register_id is distinct from rg_a
     and not exists (select 1 from clinic_finance.shifts o where o.register_id = x.register_id and o.status = 'open' and o.ended_at is null) order by x.register_id limit 1;
  select s.* into ssrc from clinic_finance.shifts s where not s.is_main order by s.opened_at desc limit 1;
  if a_id is null or b_id is null or rg_a is null or rg_b is null then
    insert into _r(step, ok, detail) values ('02 fixture', false, 'missing: ' || concat_ws(', ', case when a_id is null or b_id is null then 'two admins with a login and no open shift' end,
      case when rg_a is null or rg_b is null then 'two collection registers with no open shift' end)); return; end if;
  begin
    execute 'set local session_replication_role = replica';
    insert into clinic_finance.shifts select (jsonb_populate_record(null::clinic_finance.shifts, to_jsonb(ssrc) || jsonb_build_object('id', gs, 'register_id', rg_a, 'cashier_id', a_id,
      'status', 'open', 'ended_at', null, 'closed_at', null, 'end_counted', null, 'end_expected', null, 'end_counts', null, 'counted', null, 'denominations', null, 'close_event_no', null, 'reviewed_by', null, 'reviewed_at', null, 'opened_at', now() - interval '3 hours', 'token', gen_random_uuid()))).*;
    insert into clinic_finance.shifts select (jsonb_populate_record(null::clinic_finance.shifts, to_jsonb(ssrc) || jsonb_build_object('id', old_t, 'register_id', rg_b, 'cashier_id', b_id,
      'status', 'open', 'ended_at', now() - interval '1 hour', 'closed_at', null, 'opened_at', now() - interval '9 hours', 'token', gen_random_uuid()))).*;
    insert into clinic_finance.shifts select (jsonb_populate_record(null::clinic_finance.shifts, to_jsonb(ssrc) || jsonb_build_object('id', new_t, 'register_id', rg_b, 'cashier_id', b_id,
      'status', 'open', 'ended_at', null, 'closed_at', null, 'end_counted', null, 'end_expected', null, 'end_counts', null, 'counted', null, 'denominations', null, 'close_event_no', null, 'reviewed_by', null, 'reviewed_at', null, 'opened_at', now() - interval '10 minutes', 'token', gen_random_uuid()))).*;
    insert into clinic_finance.entries(id, source, source_id, description, shift_id, created_by, branch_id) values (eid, 'dryrun', eid, 'dry-run', gs, a_id, ssrc.branch_id);
    insert into clinic_finance.lines(entry_id, account, debit, credit, branch_id) values (eid, '1111', 300, 0, ssrc.branch_id);
    insert into clinic_finance.peer_handovers(id, from_shift, to_shift, amount, end_of_shift, created_by, token, counts)
      values (h1, gs, old_t, 100, false, a_id, gen_random_uuid(), '{"100":1}'), (h2, gs, old_t, 100, false, a_id, gen_random_uuid(), '{"100":1}'),
             (h3, gs, new_t, 100, false, a_id, gen_random_uuid(), '{"100":1}');
    execute 'set local session_replication_role = origin';
  exception when others then
    execute 'set local session_replication_role = origin';
    insert into _r(step, ok, detail) values ('02 fixture', false, left(sqlerrm, 300)); return;
  end;
  insert into _r(step, ok, detail) values ('02 fixture: giver shift (300 cash) + receiver ended shift + new open shift, 3 handovers of 100', true, null);

  -- 03 B receives h1 whose target ended → moved to her new open shift
  perform set_config('request.jwt.claims', jsonb_build_object('sub', b_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', b_u::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_peer_handover('accept', jsonb_build_object('id', h1, 'counted', 100), gen_random_uuid()); e3 := null;
  exception when others then e3 := sqlerrm; end;
  execute 'reset role';
  ok3 := e3 is null and exists (select 1 from clinic_finance.peer_handovers where id = h1 and status = 'accepted' and to_shift = new_t)
     and exists (select 1 from clinic_finance.entries where source = 'treasury_peer_in' and source_id = h1 and shift_id = new_t)
     and exists (select 1 from clinic_finance.audit where action = 'peer_handover_rerouted' and entity_id = h1 and detail->>'new_shift' = new_t::text);
  insert into _r(step, ok, detail) values ('03 ended target → received in her open shift on the same register, posted there, audited', ok3, coalesce(e3, 'ok'));
  if not ok3 then return; end if;

  -- 04 her new shift ended too (no open shift on that register) → refused, nothing moved
  update clinic_finance.shifts set ended_at = now() where id = new_t;
  execute 'set local role authenticated';
  begin perform public.clinic_finance_peer_handover('accept', jsonb_build_object('id', h2, 'counted', 100), gen_random_uuid()); e4 := null;
  exception when others then get stacked diagnostics e4 = message_text, h4 = pg_exception_hint; end;
  execute 'reset role';
  ok4 := h4 = 'peer_target_ended' and exists (select 1 from clinic_finance.peer_handovers where id = h2 and status = 'pending' and to_shift = old_t)
     and not exists (select 1 from clinic_finance.audit where action = 'peer_handover_rerouted' and entity_id = h2);
  insert into _r(step, ok, detail) values ('04 no open shift on that register → refused (peer_target_ended), nothing moved', ok4, coalesce(e4, 'no error'));
  update clinic_finance.shifts set ended_at = null where id = new_t;

  -- 05 an OPEN target is received exactly as before
  execute 'set local role authenticated';
  begin perform public.clinic_finance_peer_handover('accept', jsonb_build_object('id', h3, 'counted', 100), gen_random_uuid()); e5 := null;
  exception when others then e5 := sqlerrm; end;
  execute 'reset role';
  ok5 := e5 is null and exists (select 1 from clinic_finance.peer_handovers where id = h3 and status = 'accepted' and to_shift = new_t)
     and not exists (select 1 from clinic_finance.audit where action = 'peer_handover_rerouted' and entity_id = h3);
  insert into _r(step, ok, detail) values ('05 open target → received as before, no reroute', ok5, coalesce(e5, 'ok'));

  -- 06 the giver cannot receive (or reroute) B's handover
  perform set_config('request.jwt.claims', jsonb_build_object('sub', a_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', a_u::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_peer_handover('accept', jsonb_build_object('id', h2, 'counted', 100), gen_random_uuid()); e6 := null;
  exception when others then e6 := sqlerrm; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('06 someone else cannot receive it', e6 is not null
    and exists (select 1 from clinic_finance.peer_handovers where id = h2 and status = 'pending' and to_shift = old_t), coalesce(e6, 'no error'));
end $t$;

-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.clinic_finance_peer_handover(text, jsonb, uuid);
alter function clinic_finance.peer_handover_before_reroute(text, jsonb, uuid) set schema public;
alter function public.peer_handover_before_reroute(text, jsonb, uuid) rename to clinic_finance_peer_handover;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '07 rollback body restores the old function',
  to_regprocedure('clinic_finance.peer_handover_before_reroute(text,jsonb,uuid)') is null
  and has_function_privilege('authenticated', 'public.clinic_finance_peer_handover(text,jsonb,uuid)', 'execute'), null;
select step, ok, detail from _r order by n;
rollback;
