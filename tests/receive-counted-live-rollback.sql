-- LIVE DRY-RUN of 20261218180000_receive_counted.sql — everything ROLLS BACK (incl. the CHECK / column changes). Self-contained: two throwaway
-- shifts on two idle collection drawers; the giver sends 10 counted, the receiver (impersonated) accepts 9 with a note.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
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
-- <<< body <<<
do $$ declare a1 record; a2 record; s uuid; rs uuid; e uuid; h uuid; res jsonb; uid uuid; r clinic_finance.peer_handovers%rowtype; msg text; inbox jsonb; ok2 boolean; begin
  select rg.id reg, rg.assigned_to who into a1 from clinic_finance.registers rg where rg.treasury_kind = 'collection' and rg.assigned_to is not null
     and exists (select 1 from public.admins ad where ad.id = rg.assigned_to and ad.active)
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = rg.assigned_to or x.register_id = rg.id) and x.status = 'open' and x.ended_at is null and not x.is_main)
     and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = rg.id) order by rg.name limit 1;
  select rg.id reg, rg.assigned_to who into a2 from clinic_finance.registers rg where rg.treasury_kind = 'collection' and rg.id <> a1.reg and rg.assigned_to is not null and rg.assigned_to <> a1.who
     and exists (select 1 from public.admins ad where ad.id = rg.assigned_to and ad.active and ad.user_id is not null)
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = rg.assigned_to or x.register_id = rg.id) and x.status = 'open' and x.ended_at is null and not x.is_main)
     and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = rg.id) order by rg.name limit 1;
  if a1.reg is null or a2.reg is null then raise exception 'محتاج خزنتين تحصيل مسؤولينهم فاضيين للتجربة'; end if;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (a1.reg, a1.who, gen_random_uuid(), 0) returning id into s;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (a2.reg, a2.who, gen_random_uuid(), 0) returning id into rs;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect', s, a1.who) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 10, 0), (e, '4110', 0, 10);
  perform set_config('swnw.handover_counts', '{"5":2}', true);
  insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token) values (s, rs, 10, false, 'dry-run', a1.who, gen_random_uuid()) returning id into h;
  perform set_config('swnw.handover_counts', '', true);
  select user_id into uid from public.admins where id = a2.who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
  begin
    execute 'set local role authenticated';
    -- nothing is written to t_res while impersonating the receiver (no privilege on the temp table): results go to variables
    inbox := public.clinic_finance_peer_handover('inbox', '{}'::jsonb, null);
    res := public.clinic_finance_peer_handover('accept', jsonb_build_object('id', h, 'counted', 9), gen_random_uuid());
    execute 'reset role';
  exception when others then get stacked diagnostics msg = message_text; execute 'reset role'; end;
  insert into t_res values ('01 inbox caps + blind receipt (no amount on her row)', inbox is not null and coalesce((inbox->'caps'->>'blind_receipt')::boolean, false)
      and exists (select 1 from jsonb_array_elements(inbox->'incoming') ie where ie->>'id' = h::text)
      and not exists (select 1 from jsonb_array_elements(inbox->'incoming') ie where ie->>'id' = h::text and (ie ? 'amount' or ie ? 'counts')),
    coalesce(msg, inbox::text, 'no inbox'));
  select * into r from clinic_finance.peer_handovers where id = h;
  ok2 := msg is null and r.status = 'accepted' and r.sent_amount = 10 and r.amount = 9 and r.difference = -1;
  insert into t_res values ('02 accept 9 of 10: sent 10, amount 9, difference −1', ok2,
    coalesce(msg || ' | ', '') || r.status || ' ' || coalesce(r.sent_amount::text, '-') || '/' || r.amount || '/' || r.difference);
  -- 03/04 only count when 02 really accepted (they cannot pass trivially)
  insert into t_res values ('03 the receiver did not see the amount or a difference', ok2 and res is not null and not (res ? 'difference') and not (res ? 'amount') and not (res ? 'sent_amount'), coalesce(res::text, 'no answer'));
  insert into t_res values ('04 giver owes nothing more', ok2 and clinic_finance.shift_available(s) = 0, clinic_finance.shift_available(s)::text);
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
