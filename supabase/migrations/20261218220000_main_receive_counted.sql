-- P4 of the cashier-flow build plan (owner-approved 2026-12-18): the MAIN custodian confirms what HE counted on a handover to the main
-- treasury — «استلمت» (equal), «استلمت مبلغًا مختلفًا» or «استلمت 0» — the same rule as P2 (20261218180000) for the intermediate. «ارفض» on
-- handovers to the main is hidden in the screen by the owner's order (P6); the server path stays.
--   * 'transfer_review' {id, approve:true, counted, note?}. The row keeps sent_amount, becomes amount = counted, and (counted − sent) is
--     added to the handover's difference (20261218160000) — the GIVER's shortage / surplus on THAT handover. Both ledger sides end at
--     what really arrived:
--       END-of-shift handover: the giver's end_counted and the row's amount become the count BEFORE the existing approval, which then
--         posts it and opens the giver's case from it (its own-difference rule). «استلمت 0» there posts nothing (ledger lines are never
--         0): the approval's own decision (status, reviewer, main shift, giver submitted, case) is written by hand, same checks.
--       MID-shift handover: the existing approval posts what was SENT (all its checks unchanged), then a correction pair for the
--         difference on the same two shifts ('treasury_transfer_out' / 'treasury_transfer_in', source_id = the row's receipt_diff_id).
--     A note is optional (blind). counted 0 = «استلمت 0».
--   * BLIND RECEIPT for the receiver (owner 2026-12-18 «استلام أعمى لكل مستلم»): the main custodian is also a finance reviewer, so the
--     reviewer rule of blind_mask does not hide anything from him — here the amount is stripped by WHO RECEIVES: the holder of the target
--     main shift. Stripped: the counted answer, the «تسليمات مستنية استلامك» rows of clinic_finance_main_custody('status') for the holder,
--     and the handover rows of clinic_review_inbox() whose main shift he holds. caps {accept_counted, blind_receipt} on main custody
--     status, main count status and the review inbox.
--   * T4 / T5: clinic_finance.has_pending_shift also counts pending cash vouchers and pending CASH platform / month-end settlements, so a
--     main count, a custody change or a shift end can no longer orphan them (their approval needs the same open shift).
-- Wrappers by rename (bodies untouched): public.clinic_finance_treasury_command → clinic_finance.treasury_command_before_receipt,
-- public.clinic_finance_main_custody → clinic_finance.main_custody_before_receipt, public.clinic_finance_main_count_status →
-- clinic_finance.main_count_status_before_receipt, public.clinic_review_inbox → clinic_finance.review_inbox_before_receipt.
-- Saved: treasury_transfers_amount_check (now amount ≥ 0), has_pending_shift. Nothing removed.
-- Rollback: supabase/rollbacks/20261218220000_main_receive_counted.rollback.sql — live dry-run: tests/main-receive-counted-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.treasury_command_before_receipt(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.shift_available(uuid)') is null or to_regprocedure('clinic_finance.peer_handover_before_receipt(text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_finance_treasury_command(text,jsonb,uuid)') is null or to_regprocedure('public.clinic_finance_main_custody(text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_finance_main_count_status()') is null or to_regprocedure('public.clinic_review_inbox()') is null
     or to_regprocedure('clinic_finance.has_pending_shift(uuid)') is null or to_regclass('clinic_finance.cash_vouchers') is null
     or to_regclass('clinic_finance.month_end_settlements') is null then
    raise exception 'طبّق 20261218180000 (الاستلام بالعدّ) والمكونات المطلوبة الأول'; end if;
end $$;

create table clinic_finance.main_receive_saved(name text primary key, def text not null);
alter table clinic_finance.main_receive_saved enable row level security;
revoke all on clinic_finance.main_receive_saved from public, anon, authenticated;
do $$ declare d text; begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_finance.treasury_transfers'::regclass and conname = 'treasury_transfers_amount_check';
  if d is null then raise exception 'قيد مبلغ تسليم الرئيسية مش موجود'; end if;
  insert into clinic_finance.main_receive_saved values ('treasury_transfers_amount_check', d),
    ('has_pending_shift', pg_get_functiondef('clinic_finance.has_pending_shift(uuid)'::regprocedure));
  alter table clinic_finance.treasury_transfers drop constraint treasury_transfers_amount_check;
  alter table clinic_finance.treasury_transfers add constraint treasury_transfers_amount_check check (amount >= 0);
end $$;
alter table clinic_finance.treasury_transfers add column sent_amount numeric(14,2), add column receiver_note text check (receiver_note is null or length(receiver_note) <= 500),
  add column receipt_diff_id uuid;   -- source_id of the correction pair (entries are unique per source + source_id)

-- T4 / T5: pending cash vouchers and cash month-end settlements hold the shift too
do $$
declare d text := pg_get_functiondef('clinic_finance.has_pending_shift(uuid)'::regprocedure);
  a constant text := $a$where payload->>'shift_id'=p_shift::text and status='pending')$a$;
  b constant text := $b$where payload->>'shift_id'=p_shift::text and status='pending') or exists(select 1 from clinic_finance.cash_vouchers where shift_id=p_shift and status='pending') or exists(select 1 from clinic_finance.month_end_settlements where shift_id=p_shift and status='pending' and method='cash')$b$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في has_pending_shift اتغيّرت (md5 %)', md5(d); end if;
  execute replace(d, a, b);
end $$;

-- the receiver holds the open main shift of the transfer's register
create function clinic_finance.main_receiver_shift(p_transfer uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select s.id from clinic_finance.treasury_transfers t join clinic_finance.shifts s on s.register_id = t.to_register
   where t.id = p_transfer and s.status = 'open' and s.cashier_id = public.my_admin_id() order by s.opened_at desc limit 1 $$;
revoke all on function clinic_finance.main_receiver_shift(uuid) from public, anon, authenticated;

alter function public.clinic_finance_treasury_command(text, jsonb, uuid) rename to treasury_command_before_receipt;
alter function public.treasury_command_before_receipt(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.treasury_command_before_receipt(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_treasury_command(p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); t clinic_finance.treasury_transfers%rowtype; sh clinic_finance.shifts%rowtype; cnt numeric; delta numeric := 0;
  tgt uuid; v jsonb; p jsonb := p_payload; rnote text; eid uuid; counted boolean := false; ending boolean := false; did uuid := gen_random_uuid();
begin
  if p_action = 'transfer_review' and jsonb_typeof(p) = 'object' and p->>'approve' = 'true' and nullif(p->>'counted', '') is not null then
    counted := true;
    select * into t from clinic_finance.treasury_transfers where id = nullif(p->>'id', '')::uuid for update;
    if found and t.status = 'pending' then
      cnt := round((p->>'counted')::numeric, 2);
      if cnt is null or cnt < 0 or cnt::text in ('NaN', 'Infinity') then raise exception 'اكتب المبلغ اللي عدّيته صح'; end if;
      tgt := clinic_finance.main_receiver_shift(t.id);
      if tgt is null then raise exception 'افتح وردية الخزينة الرئيسية باسمك قبل الاستلام' using hint = 'open_main_shift'; end if;
      rnote := nullif(btrim(coalesce(p->>'note', '')), '');
      -- blind receipt: he never saw the sent amount, so no reason can be demanded (the base still wants a note)
      if length(coalesce(rnote, '')) < 3 then p := p || jsonb_build_object('note', 'استلمت في الخزينة الرئيسية بالعدّ'); end if;
      delta := round(cnt - t.amount, 2);
      select * into sh from clinic_finance.shifts where id = t.from_shift for update;
      ending := sh.ended_at is not null and sh.status = 'open' and sh.end_counted = t.amount;
      if delta <> 0 then
        update clinic_finance.treasury_transfers set sent_amount = coalesce(sent_amount, amount), receiver_note = left(rnote, 500),
               difference = coalesce(difference, 0) + delta where id = t.id;
        insert into clinic_finance.audit(actor, action, entity_id, detail)
          values (me, 'treasury_transfer_received_different', t.id, jsonb_build_object('sent', t.amount, 'counted', cnt, 'note', rnote, 'end_of_shift', ending));
        if ending then
          -- END of shift: what arrived IS the giver's count — the existing approval then posts it and opens his case from it
          update clinic_finance.shifts set end_counted = cnt where id = sh.id;
          update clinic_finance.treasury_transfers set amount = cnt where id = t.id;
          if cnt = 0 then
            -- «استلمت 0» at the end: nothing to post (ledger lines are never 0) — the same decision the approval writes, by hand
            perform clinic_finance.require_access('review'); perform clinic_finance.lock_day();
            if t.created_by = me then raise exception 'طلب التسليم يحتاج مراجعًا آخر ولم يراجع سابقًا'; end if;
            update clinic_finance.treasury_transfers set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = p->>'note', to_shift = tgt
             where id = t.id returning * into t;
            update clinic_finance.shifts set status = 'submitted', closed_at = now(), counted = 0, denominations = '{"1":0}',
                   close_event_no = (select coalesce(max(event_no), 0) from clinic_finance.entries) where id = sh.id and status = 'open';
            if sh.end_expected is distinct from 0 then
              insert into clinic_finance.cash_cases(shift_id, difference) values (sh.id, 0 - coalesce(sh.end_expected, 0)) on conflict (shift_id) do nothing; end if;
            insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'treasury_transfer_received_zero', t.id, jsonb_build_object('sent', t.sent_amount));
            return to_jsonb(t) - 'amount' - 'counts' - 'sent_amount' - 'difference' - 'expected_amount';
          end if;
        end if;
      end if;
    end if;
    p := p - 'counted';
  end if;
  v := clinic_finance.treasury_command_before_receipt(p_action, p, p_token);
  if counted and delta <> 0 and not ending then
    -- mid-shift: the approval posted what was SENT; a correction pair moves both sides to what arrived
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
      values ('treasury_transfer_out', did, 'فرق استلام تسليم ' || t.reference, t.from_shift, me) returning id into eid;
    if delta > 0 then insert into clinic_finance.lines(entry_id, account, debit, credit) values (eid, '1119', delta, 0), (eid, '1111', 0, delta);
    else insert into clinic_finance.lines(entry_id, account, debit, credit) values (eid, '1111', -delta, 0), (eid, '1119', 0, -delta); end if;
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
      values ('treasury_transfer_in', did, 'فرق استلام تسليم ' || t.reference, tgt, me) returning id into eid;
    if delta > 0 then insert into clinic_finance.lines(entry_id, account, debit, credit) values (eid, '1111', delta, 0), (eid, '1119', 0, delta);
    else insert into clinic_finance.lines(entry_id, account, debit, credit) values (eid, '1119', -delta, 0), (eid, '1111', 0, -delta); end if;
    update clinic_finance.treasury_transfers set amount = cnt, receipt_diff_id = did where id = t.id;
  end if;
  if counted and jsonb_typeof(v) = 'object' then   -- nothing about the sent amount or a difference for the one who counted
    v := v - 'amount' - 'counts' - 'sent_amount' - 'difference' - 'expected_amount';
  end if;
  return v;
end $$;
revoke all on function public.clinic_finance_treasury_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_treasury_command(text, jsonb, uuid) to authenticated;

-- «تسليمات مستنية استلامك»: the holder counts without the amount
alter function public.clinic_finance_main_custody(text, jsonb, uuid) rename to main_custody_before_receipt;
alter function public.main_custody_before_receipt(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.main_custody_before_receipt(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_main_custody(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb := clinic_finance.main_custody_before_receipt(p_action, p, p_token);
begin
  if p_action = 'status' and jsonb_typeof(v) = 'object' then
    v := v || jsonb_build_object('caps', jsonb_build_object('accept_counted', true, 'blind_receipt', true));
    if coalesce((v->'holder'->>'mine')::boolean, false) and jsonb_typeof(v->'pending') = 'array' then
      v := jsonb_set(v, '{pending}', coalesce((select jsonb_agg(e - 'amount' order by o) from jsonb_array_elements(v->'pending') with ordinality x(e, o)), '[]'::jsonb));
    end if;
  end if;
  return v;
end $$;
revoke all on function public.clinic_finance_main_custody(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_main_custody(text, jsonb, uuid) to authenticated;

alter function public.clinic_finance_main_count_status() rename to main_count_status_before_receipt;
alter function public.main_count_status_before_receipt() set schema clinic_finance;
revoke all on function clinic_finance.main_count_status_before_receipt() from public, anon, authenticated;
create function public.clinic_finance_main_count_status() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb := clinic_finance.main_count_status_before_receipt();
begin
  if jsonb_typeof(v) = 'object' then v := v || jsonb_build_object('caps', jsonb_build_object('accept_counted', true, 'blind_receipt', true)); end if;
  return v;
end $$;
revoke all on function public.clinic_finance_main_count_status() from public, anon;
grant execute on function public.clinic_finance_main_count_status() to authenticated;

-- «للمراجعة النهاردة»: a handover row whose main shift I hold loses its amount
alter function public.clinic_review_inbox() rename to review_inbox_before_receipt;
alter function public.review_inbox_before_receipt() set schema clinic_finance;
revoke all on function clinic_finance.review_inbox_before_receipt() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb := clinic_finance.review_inbox_before_receipt();
begin
  if jsonb_typeof(v) = 'object' and jsonb_typeof(v->'handovers') = 'array' then
    v := jsonb_set(v, '{handovers}', coalesce((select jsonb_agg(case when clinic_finance.main_receiver_shift(nullif(e->>'id', '')::uuid) is not null
             then e - 'amount' || jsonb_build_object('blind_receipt', true) else e end order by o)
           from jsonb_array_elements(v->'handovers') with ordinality x(e, o)), '[]'::jsonb));
    v := v || jsonb_build_object('handover_caps', jsonb_build_object('accept_counted', true, 'blind_receipt', true));
  end if;
  return v;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
commit;
