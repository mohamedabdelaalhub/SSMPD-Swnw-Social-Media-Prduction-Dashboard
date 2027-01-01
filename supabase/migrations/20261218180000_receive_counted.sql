-- P2 of the cashier-flow build plan (owner-approved 2026-12-18): the receiver of a colleague / intermediate handover confirms what SHE
-- counted — «استلمت» (equal), «استلمت مبلغًا مختلفًا» (different, with a note) or «استلمت 0» (nothing, with a note). The «ارفض» button is
-- hidden by the owner's order (P6), the server path stays.
--   * inbox incoming rows also carry to_register_id and to_intermediate (true for the intermediate «خزنة مريم»).
--   * BLIND RECEIPT (owner 2026-12-18, «موافق»): the receiver counts WITHOUT seeing the sent amount — her inbox rows carry no amount /
--     counts / sent_amount and her accept answer tells her nothing about a difference. caps {accept_counted, blind_receipt}.
--   * 'accept' {id, counted, note?}: counted ≠ the sent amount → recorded silently for finance review: the handover keeps sent_amount (what
--     the giver sent) and becomes amount = counted (both ledger sides move by what really arrived); the difference (counted − sent) is added
--     to the handover's difference (20261218160000) — the GIVER's shortage / surplus on THAT handover, rolled into the giver shift's single
--     cash case (end of shift: the giver's end_counted becomes the received count, so the existing end-of-shift accept opens the case).
--     A note is optional (she cannot know it differs).
--   * counted 0 also on a mid-shift handover (amount 0 was allowed only at the end): the amount CHECK becomes amount ≥ 0 (saved).
-- Wrapper by rename (body untouched): public.clinic_finance_peer_handover → clinic_finance.peer_handover_before_receipt.
-- Rollback: supabase/rollbacks/20261218180000_receive_counted.rollback.sql — live dry-run: tests/receive-counted-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.shift_available(uuid)') is null or to_regprocedure('clinic_finance.blind_mask(jsonb)') is null then
    raise exception 'طبّق 20261218160000 (العدّ على كل تسليم) الأول'; end if;
  if to_regprocedure('clinic_finance.peer_handover_before_receipt(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.receive_counted_saved(name text primary key, def text not null);
alter table clinic_finance.receive_counted_saved enable row level security;
revoke all on clinic_finance.receive_counted_saved from public, anon, authenticated;
do $$ declare d text; begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_finance.peer_handovers'::regclass and conname = 'peer_handovers_amount_check';
  if d is null then raise exception 'قيد مبلغ التسليم مش موجود'; end if;
  insert into clinic_finance.receive_counted_saved values ('peer_handovers_amount_check', d);
  alter table clinic_finance.peer_handovers drop constraint peer_handovers_amount_check;
  alter table clinic_finance.peer_handovers add constraint peer_handovers_amount_check check (amount >= 0);
end $$;
alter table clinic_finance.peer_handovers add column sent_amount numeric(14,2), add column receiver_note text check (receiver_note is null or length(receiver_note) <= 500);

alter function public.clinic_finance_peer_handover(text, jsonb, uuid) rename to peer_handover_before_receipt;
alter function public.peer_handover_before_receipt(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.peer_handover_before_receipt(text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_finance_peer_handover(p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); h clinic_finance.peer_handovers%rowtype; cnt numeric; rnote text; v jsonb; recv uuid;
begin
  if p_action = 'accept' and jsonb_typeof(p_payload) = 'object' and nullif(p_payload->>'counted', '') is not null then
    select * into h from clinic_finance.peer_handovers where id = nullif(p_payload->>'id', '')::uuid for update;
    if found and h.status = 'pending' then
      cnt := round((p_payload->>'counted')::numeric, 2);
      if cnt is null or cnt < 0 or cnt::text in ('NaN', 'Infinity') then raise exception 'اكتب المبلغ اللي عدّيته صح'; end if;
      if cnt <> h.amount then
        select cashier_id into recv from clinic_finance.shifts where id = h.to_shift;
        if recv is distinct from me then raise exception 'التسليم ده مش ليك' using errcode = '42501', hint = 'not_yours'; end if;
        -- blind receipt (owner 2026-12-18): the receiver never saw the sent amount, so no note can be demanded — recorded silently
        rnote := nullif(btrim(coalesce(p_payload->>'note', '')), '');
        update clinic_finance.peer_handovers
           set sent_amount = coalesce(sent_amount, amount), amount = cnt, receiver_note = left(rnote, 500),
               difference = coalesce(difference, 0) + (cnt - amount)
         where id = h.id;
        if h.end_of_shift then update clinic_finance.shifts set end_counted = cnt where id = h.from_shift; end if;
        insert into clinic_finance.audit(actor, action, entity_id, detail)
        values (me, 'peer_handover_received_different', h.id, jsonb_build_object('sent', h.amount, 'counted', cnt, 'note', rnote));
      end if;
    end if;
  end if;
  v := clinic_finance.peer_handover_before_receipt(p_action, p_payload, p_token);
  if p_action = 'inbox' and jsonb_typeof(v) = 'object' then
    v := v || jsonb_build_object('caps', jsonb_build_object('accept_counted', true, 'blind_receipt', true));
    if jsonb_typeof(v->'incoming') = 'array' then   -- the screens tell the intermediate («خزنة مريم») rows apart
      v := jsonb_set(v, '{incoming}', coalesce((select jsonb_agg(e || jsonb_build_object(
             'to_register_id', (select s2.register_id from clinic_finance.shifts s2 where s2.id = nullif(e->>'to_shift', '')::uuid),
             'to_intermediate', exists (select 1 from clinic_finance.shifts s2 join clinic_finance.intermediate_registers ir on ir.register_id = s2.register_id and ir.active
                                         where s2.id = nullif(e->>'to_shift', '')::uuid)) order by o)
             from jsonb_array_elements(v->'incoming') with ordinality x(e, o)), '[]'::jsonb));
    end if;
    if not clinic_finance.allowed('review') and jsonb_typeof(v->'incoming') = 'array' then   -- the receiver counts without the sent amount
      v := jsonb_set(v, '{incoming}', coalesce((select jsonb_agg(e - 'amount' - 'counts' - 'sent_amount' order by o) from jsonb_array_elements(v->'incoming') with ordinality x(e, o)), '[]'::jsonb));
    end if;
  end if;
  if p_action = 'accept' and jsonb_typeof(v) = 'object' and not clinic_finance.allowed('review') then
    select cashier_id into recv from clinic_finance.shifts where id = nullif(v->>'to_shift', '')::uuid;
    if recv = me then v := v - 'amount' - 'counts' - 'sent_amount'; end if;   -- and nothing about a difference afterwards either
  end if;
  return clinic_finance.blind_mask(v);
end $$;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;
commit;
