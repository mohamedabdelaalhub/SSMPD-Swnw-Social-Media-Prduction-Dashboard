-- LIVE DRY-RUN of 20261218220000_main_receive_counted.sql — everything ROLLS BACK. Self-contained: a throwaway shift on an IDLE collection
-- drawer collects 20 and sends 10 and 3 to its main treasury; the holder of the open main shift (or, if none is open, an FM in a throwaway
-- main shift) receives by count: 9 of 10 and 0 of 3. Only claims are set (never the role), so every result is written by the owner.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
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
-- <<< body <<<
do $$ declare g record; hold record; mreg uuid; sm uuid; s uuid; e uuid; t1 uuid; t3 uuid; msg text; msg3 text; ib jsonb; res jsonb; res3 jsonb;
  r clinic_finance.treasury_transfers%rowtype; r3 clinic_finance.treasury_transfers%rowtype; ok2 boolean := false; c0 numeric; pk text; hp boolean;
begin
  select rg.id reg, rg.assigned_to who, rg.parent_register_id par into g from clinic_finance.registers rg where rg.treasury_kind = 'collection' and rg.assigned_to is not null
     and rg.parent_register_id is not null and exists (select 1 from public.admins ad where ad.id = rg.assigned_to and ad.active)
     and not exists (select 1 from clinic_finance.intermediate_registers ir where ir.register_id = rg.id)
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = rg.assigned_to or x.register_id = rg.id) and x.status = 'open' and not x.is_main)
     and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = rg.id) order by rg.name limit 1;
  if g.reg is null then raise exception 'محتاج خزنة تحصيل فاضية للتجربة'; end if;
  mreg := g.par;
  select x.id, x.cashier_id, ad.user_id into hold from clinic_finance.shifts x join public.admins ad on ad.id = x.cashier_id
   where x.register_id = mreg and x.status = 'open' and x.is_main order by x.opened_at desc limit 1;
  if hold.id is null then
    select null::uuid id, ad.id cashier_id, ad.user_id into hold from public.admins ad where ad.active and ad.role = 'financial_manager' and ad.user_id is not null and ad.id <> g.who
     order by ad.created_at limit 1;
    if hold.cashier_id is null then raise exception 'مفيش مدير مالي للتجربة'; end if;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', hold.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', hold.user_id::text, true);
    insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (mreg, hold.cashier_id, gen_random_uuid(), 0) returning id into sm;
  else sm := hold.id; end if;
  if hold.user_id is null then raise exception 'ماسك الرئيسية مالوش حساب دخول'; end if;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (g.reg, g.who, gen_random_uuid(), 0) returning id into s;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect', s, g.who) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 20, 0), (e, '4110', 0, 20);
  insert into clinic_finance.treasury_transfers(from_shift, to_register, amount, reference, reason, created_by)
    values (s, mreg, 10, 'DRY-' || gen_random_uuid(), 'dry-run', g.who) returning id into t1;
  insert into clinic_finance.treasury_transfers(from_shift, to_register, amount, reference, reason, created_by)
    values (s, mreg, 3, 'DRY-' || gen_random_uuid(), 'dry-run', g.who) returning id into t3;
  c0 := clinic_finance.shift_cash(sm);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', hold.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', hold.user_id::text, true);
  begin ib := public.clinic_review_inbox(); exception when others then get stacked diagnostics msg = message_text; end;
  insert into t_res values ('01 inbox: the receiver''s handover row has no amount', ib is not null
      and exists (select 1 from jsonb_array_elements(ib->'handovers') h where h->>'id' = t1::text)
      and not exists (select 1 from jsonb_array_elements(ib->'handovers') h where h->>'id' = t1::text and h ? 'amount'), coalesce(msg, left(ib->>'handovers', 300), 'no inbox'));
  msg := null;
  begin res := public.clinic_finance_treasury_command('transfer_review', jsonb_build_object('id', t1, 'approve', true, 'counted', 9), gen_random_uuid());
  exception when others then get stacked diagnostics msg = message_text; end;
  select * into r from clinic_finance.treasury_transfers where id = t1;
  ok2 := msg is null and r.status = 'approved' and r.amount = 9 and r.sent_amount = 10 and r.difference = -1;
  insert into t_res values ('02 counted 9 of 10: approved, amount 9, sent 10, difference −1', ok2,
    coalesce(msg || ' | ', '') || r.status || ' ' || r.amount || '/' || coalesce(r.sent_amount::text, '-') || '/' || r.difference);
  insert into t_res values ('03 the answer tells the receiver nothing', ok2 and res is not null and not (res ? 'amount') and not (res ? 'difference') and not (res ? 'sent_amount'), coalesce(res::text, 'no answer'));
  begin res3 := public.clinic_finance_treasury_command('transfer_review', jsonb_build_object('id', t3, 'approve', true, 'counted', 0), gen_random_uuid());
  exception when others then get stacked diagnostics msg3 = message_text; end;
  select * into r3 from clinic_finance.treasury_transfers where id = t3;
  insert into t_res values ('04 «استلمت 0» on 3: approved, amount 0, difference −3', ok2 and msg3 is null and r3.status = 'approved' and r3.amount = 0 and r3.difference = -3,
    coalesce(msg3 || ' | ', '') || r3.status || ' ' || r3.amount || '/' || r3.difference);
  insert into t_res values ('05 the main got 9, the giver has nothing left to hand', ok2 and msg3 is null and clinic_finance.shift_cash(sm) - c0 = 9 and clinic_finance.shift_available(s) = 7 - 0,
    (clinic_finance.shift_cash(sm) - c0)::text || ' / available ' || clinic_finance.shift_available(s));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  -- 06 a pending CASH platform settlement holds the main shift (T4/T5)
  select key into pk from clinic_finance.month_end_parties order by key limit 1;
  insert into clinic_finance.month_end_settlements(party, month, amount, method, shift_id, reference, created_by, token)
    values (pk, date_trunc('month', current_date)::date, 1, 'cash', sm, 'dry-run', hold.cashier_id, gen_random_uuid());
  hp := clinic_finance.has_pending_shift(sm);
  insert into t_res values ('06 a pending cash settlement holds the main shift', hp, coalesce(hp::text, 'null'));
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
