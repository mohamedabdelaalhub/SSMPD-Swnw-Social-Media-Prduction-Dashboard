-- LIVE DRY-RUN of 20261218160000_handover_available.sql — everything ROLLS BACK (incl. the column adds). Self-contained: a throwaway shift on
-- a real idle collection drawer, 10 collected, a counted mid-shift handover of 9 to a colleague's open shift; failures sort first.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.shift_available(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_peer_handover(text,jsonb,uuid)') is null or to_regprocedure('public.clinic_finance_treasury_command(text,jsonb,uuid)') is null
     or to_regprocedure('clinic_finance.shift_cash(uuid)') is null or to_regclass('clinic_finance.shift_auto_review_zero_saved') is null then
    raise exception 'المكونات المطلوبة مش موجودة (التسليم / الخزينة / القفل التلقائي 20261218150000)'; end if;
end $$;

alter table clinic_finance.peer_handovers add column counts jsonb, add column expected_amount numeric(14,2), add column difference numeric(14,2) not null default 0;
alter table clinic_finance.treasury_transfers add column counts jsonb, add column expected_amount numeric(14,2), add column difference numeric(14,2) not null default 0;

create function clinic_finance.counts_total(p_counts jsonb) returns numeric
language plpgsql immutable set search_path = pg_catalog as $$
declare c record; t numeric := 0;
begin
  if p_counts is null or jsonb_typeof(p_counts) <> 'object' or p_counts = '{}'::jsonb then return null; end if;
  for c in select key, value from jsonb_each_text(p_counts) loop
    if c.key not in ('200', '100', '50', '20', '10', '5', '1', '0.5', '0.25') or c.value is null or c.value !~ '^[0-9]{1,7}$' then
      raise exception 'الفئات أو أعداد الأوراق غير صالحة'; end if;
    t := t + c.key::numeric * c.value::numeric;
  end loop;
  return round(t, 2);
end $$;

create function clinic_finance.shift_in_transit(p_shift uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select sum(h.amount) from clinic_finance.peer_handovers h where h.from_shift = p_shift and h.status = 'pending'), 0)
       + coalesce((select sum(t.amount) from clinic_finance.treasury_transfers t where t.from_shift = p_shift and t.status = 'pending'), 0) $$;

create function clinic_finance.shift_handover_diff(p_shift uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select sum(h.difference) from clinic_finance.peer_handovers h where h.from_shift = p_shift and h.status in ('pending', 'accepted')), 0)
       + coalesce((select sum(t.difference) from clinic_finance.treasury_transfers t where t.from_shift = p_shift and t.status in ('pending', 'approved')), 0) $$;

create function clinic_finance.shift_available(p_shift uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select round(clinic_finance.shift_cash(p_shift) - clinic_finance.shift_in_transit(p_shift) + clinic_finance.shift_handover_diff(p_shift), 2) $$;
revoke all on function clinic_finance.shift_in_transit(uuid) from public, anon, authenticated;
revoke all on function clinic_finance.shift_handover_diff(uuid) from public, anon, authenticated;
revoke all on function clinic_finance.shift_available(uuid) from public, anon, authenticated;
-- blind count (owner 2026-12-18 «سيب العدّ الأعمى زي ما هو»): the expected / available figures are for finance reviewers only; a cashier
-- or a receiver never reads them before their own count is in. Reviewers read them through this RPC.
create function public.clinic_finance_shift_available(p_shift uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if not clinic_finance.allowed('review') then raise exception 'للمراجعين بس — العدّ أعمى' using errcode = '42501'; end if;
  return jsonb_build_object('shift_id', p_shift, 'available', clinic_finance.shift_available(p_shift), 'in_transit', clinic_finance.shift_in_transit(p_shift),
                            'handover_difference', clinic_finance.shift_handover_diff(p_shift));
end $$;
revoke all on function public.clinic_finance_shift_available(uuid) from public, anon;
grant execute on function public.clinic_finance_shift_available(uuid) to authenticated;

-- strips the blind figures (expected_amount / difference / available) from any RPC answer for a non-reviewer, at any depth
create function clinic_finance.blind_mask(p jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare k text; v jsonb; out jsonb;
begin
  if p is null or clinic_finance.allowed('review') then return p; end if;
  if jsonb_typeof(p) = 'object' then
    out := '{}'::jsonb;
    for k, v in select * from jsonb_each(p) loop
      if k not in ('expected_amount', 'difference', 'available', 'handover_difference', 'expected') then out := out || jsonb_build_object(k, clinic_finance.blind_mask(v)); end if;
    end loop;
    return out;
  elsif jsonb_typeof(p) = 'array' then
    return coalesce((select jsonb_agg(clinic_finance.blind_mask(e) order by o) from jsonb_array_elements(p) with ordinality x(e, o)), '[]'::jsonb);
  end if;
  return p;
end $$;
revoke all on function clinic_finance.blind_mask(jsonb) from public, anon, authenticated;

-- every new handover row: expected / difference; a typed amount may not hand cash that is already in transit
create function clinic_finance.handover_expected() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare avail numeric; c jsonb := nullif(current_setting('swnw.handover_counts', true), '')::jsonb;
begin
  if new.counts is null and c is not null then new.counts := c; end if;
  avail := clinic_finance.shift_available(new.from_shift);
  if new.counts is not null then
    new.expected_amount := greatest(avail, 0);
    new.difference := round(new.amount - greatest(avail, 0), 2);
  else
    if new.amount > avail + 0.001 then
      raise exception 'المبلغ ده أكبر من اللي في الدرج — فيه تسليم في الطريق لسه ما اتستلمش' using hint = 'in_transit';
    end if;
    new.expected_amount := new.amount;
    new.difference := 0;
  end if;
  return new;
end $$;
revoke all on function clinic_finance.handover_expected() from public, anon, authenticated;
create trigger aa_handover_expected before insert on clinic_finance.peer_handovers for each row execute function clinic_finance.handover_expected();
create trigger aa_handover_expected before insert on clinic_finance.treasury_transfers for each row execute function clinic_finance.handover_expected();

-- the public RPCs accept counts on a MID-shift handover too (the end-of-shift path already required them)
alter function public.clinic_finance_peer_handover(text, jsonb, uuid) rename to peer_handover_before_counts;
alter function public.peer_handover_before_counts(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.peer_handover_before_counts(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_peer_handover(p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb; tot numeric; p jsonb := p_payload;
begin
  if p_action = 'request' and jsonb_typeof(p) = 'object' and p ? 'counts' then
    tot := clinic_finance.counts_total(p->'counts');
    if not coalesce((p->>'end_shift')::boolean, false) and tot is not null then p := p || jsonb_build_object('amount', tot); end if;
    perform set_config('swnw.handover_counts', (p->'counts')::text, true);
  end if;
  v := clinic_finance.peer_handover_before_counts(p_action, p, p_token);
  perform set_config('swnw.handover_counts', '', true);
  return clinic_finance.blind_mask(v);
end $$;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;

alter function public.clinic_finance_treasury_command(text, jsonb, uuid) rename to treasury_command_before_counts;
alter function public.treasury_command_before_counts(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.treasury_command_before_counts(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_treasury_command(p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb; tot numeric; p jsonb := p_payload;
begin
  if p_action in ('transfer_request', 'end_shift') and jsonb_typeof(p) = 'object' and p ? 'counts' then
    tot := clinic_finance.counts_total(p->'counts');
    if p_action = 'transfer_request' and tot is not null then p := p || jsonb_build_object('amount', tot); end if;
    perform set_config('swnw.handover_counts', (p->'counts')::text, true);
  end if;
  v := clinic_finance.treasury_command_before_counts(p_action, p, p_token);
  perform set_config('swnw.handover_counts', '', true);
  return clinic_finance.blind_mask(v);
end $$;
revoke all on function public.clinic_finance_treasury_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_treasury_command(text, jsonb, uuid) to authenticated;

-- «أقفل الوردية» when nothing is left: ends + submits with count 0; the auto-review closes it when its own difference is 0
create function public.clinic_finance_end_empty(p_shift uuid, p_note text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); s clinic_finance.shifts%rowtype; avail numeric; own numeric; npend int; hp record; amt numeric;
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  select * into s from clinic_finance.shifts where id = p_shift for update;
  if not found or s.cashier_id <> me then raise exception 'دي مش ورديتك' using errcode = '42501'; end if;
  if s.status <> 'open' or s.ended_at is not null then raise exception 'الوردية مش شغالة'; end if;
  if coalesce(s.is_main, false) or not exists (select 1 from clinic_finance.registers r where r.id = s.register_id and r.treasury_kind = 'collection') then
    raise exception 'ده لدرج التحصيل بس'; end if;
  if to_regprocedure('clinic_finance.platform_share_out(uuid)') is not null then perform clinic_finance.platform_share_out(p_shift); end if;
  avail := clinic_finance.shift_available(p_shift);
  if abs(avail) >= 0.01 then
    raise exception 'الدرج لسه فيه فلوس — اعدّها وسلّمها بـ«سلّم» الأول' using hint = 'close_with_cash'; end if;
  select count(*) into npend from (select h.id from clinic_finance.peer_handovers h where h.from_shift = p_shift and h.status = 'pending'
                                    union all select t.id from clinic_finance.treasury_transfers t where t.from_shift = p_shift and t.status = 'pending') x;
  if npend > 1 then
    raise exception 'فيه أكتر من تسليم في الطريق — «أقفل» بيتعمل على آخر تسليم لوحده' using hint = 'in_transit'; end if;
  if npend = 1 then
    -- (A, main chat 10): the just-sent handover becomes the END handover — the shift stops collecting now and closes on its receipt
    select h.id, h.amount into hp from clinic_finance.peer_handovers h where h.from_shift = p_shift and h.status = 'pending';
    if hp.id is not null then
      update clinic_finance.peer_handovers set end_of_shift = true where id = hp.id;
      amt := hp.amount;
    else
      select t.amount into amt from clinic_finance.treasury_transfers t where t.from_shift = p_shift and t.status = 'pending';
    end if;
    update clinic_finance.shifts set ended_at = now(), end_counted = amt, end_expected = clinic_finance.shift_cash(p_shift),
           note = left(coalesce(p_note, s.note, ''), 1000) where id = p_shift;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'shift_end_on_handover', p_shift, jsonb_build_object('handover_amount', amt));
    return clinic_finance.blind_mask(jsonb_build_object('id', p_shift, 'status', 'open', 'ended', true, 'closes_on_receipt', true, 'handover_difference', clinic_finance.shift_handover_diff(p_shift)));
  end if;
  update clinic_finance.shifts set ended_at = now(), end_counted = 0, end_expected = clinic_finance.shift_cash(p_shift), counted = 0,
         closed_at = now(), note = left(coalesce(p_note, s.note, ''), 1000), status = 'submitted'
   where id = p_shift;
  own := clinic_finance.shift_cash(p_shift);   -- count 0 − what the book still holds = the shift's own difference (sum of its handover differences)
  if round(own, 2) <> 0 then insert into clinic_finance.cash_cases(shift_id, difference) values (p_shift, -own) on conflict (shift_id) do nothing; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'shift_end_empty', p_shift, jsonb_build_object('handover_difference', clinic_finance.shift_handover_diff(p_shift)));
  select * into s from clinic_finance.shifts where id = p_shift;
  return clinic_finance.blind_mask(jsonb_build_object('id', s.id, 'status', s.status, 'handover_difference', clinic_finance.shift_handover_diff(p_shift)));
end $$;
create function clinic_finance.end_on_transfer_receipt() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare s clinic_finance.shifts%rowtype; own numeric;
begin
  if new.status = 'approved' and old.status is distinct from 'approved' then
    select * into s from clinic_finance.shifts where id = new.from_shift for update;
    if found and s.status = 'open' and s.ended_at is not null and not coalesce(s.is_main, false)
       and exists (select 1 from clinic_finance.audit a where a.entity_id = s.id and a.action = 'shift_end_on_handover')
       and not exists (select 1 from clinic_finance.peer_handovers h where h.from_shift = s.id and h.status = 'pending')
       and not exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status = 'pending') then
      own := round(coalesce(s.end_counted, 0) - s.opening_book - coalesce((select sum(l.debit - l.credit) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
                     where e.shift_id = s.id and clinic_finance.is_cash_account(l.account) and e.created_at <= s.ended_at), 0), 2);
      if own <> 0 then insert into clinic_finance.cash_cases(shift_id, difference) values (s.id, own) on conflict (shift_id) do nothing; end if;
      update clinic_finance.shifts set counted = 0, closed_at = coalesce(closed_at, now()), status = 'submitted' where id = s.id;
    end if;
  end if;
  return null;
end $$;
revoke all on function clinic_finance.end_on_transfer_receipt() from public, anon, authenticated;
create trigger zy_end_on_transfer_receipt after update on clinic_finance.treasury_transfers for each row execute function clinic_finance.end_on_transfer_receipt();

revoke all on function public.clinic_finance_end_empty(uuid, text) from public, anon;
grant execute on function public.clinic_finance_end_empty(uuid, text) to authenticated;
-- <<< body <<<
do $$ declare rreg uuid; src clinic_finance.registers%rowtype; who uuid; rcv uuid; s uuid; rs uuid; e uuid; h uuid; a numeric; d numeric;
  r3 uuid; c3 uuid; s3 uuid; mreg uuid; t3 uuid; uid uuid; res jsonb; st text; msg text; begin
  select * into src from clinic_finance.registers r where r.treasury_kind = 'collection' and r.assigned_to is not null
     and exists (select 1 from public.admins ad where ad.id = r.assigned_to and ad.active)
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = r.assigned_to or x.register_id = r.id) and x.status = 'open' and x.ended_at is null and not x.is_main)
     and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = r.id)
   order by r.name limit 1;
  if src.id is null then raise exception 'مفيش خزينة تحصيل مسؤولها فاضي للتجربة'; end if;
  who := src.assigned_to;
  -- the receiver: a throwaway shift on a SECOND idle collection drawer (all shifts may be closed — self-contained)
  select r.assigned_to, r.id into rcv, rreg from clinic_finance.registers r where r.treasury_kind = 'collection' and r.id <> src.id
     and r.assigned_to is not null and r.assigned_to <> who and exists (select 1 from public.admins ad where ad.id = r.assigned_to and ad.active)
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = r.assigned_to or x.register_id = r.id) and x.status = 'open' and x.ended_at is null and not x.is_main)
     and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = r.id)
   order by r.name limit 1;
  if rcv is null then raise exception 'مفيش خزينة تحصيل تانية مسؤولها فاضي للتجربة'; end if;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (rreg, rcv, gen_random_uuid(), 0) returning id into rs;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (src.id, who, gen_random_uuid(), 0) returning id into s;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect', s, who) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 10, 0), (e, '4110', 0, 10);
  insert into t_res values ('01 available = cash before any handover', clinic_finance.shift_available(s) = 10, clinic_finance.shift_available(s)::text);
  perform set_config('swnw.handover_counts', '{"5":1,"1":4}', true);
  insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token) values (s, rs, 9, false, 'dry-run', who, gen_random_uuid()) returning id, expected_amount, difference into h, a, d;
  perform set_config('swnw.handover_counts', '', true);
  insert into t_res values ('02 counted handover: expected 10, difference −1', a = 10 and d = -1, a || ' / ' || d);
  insert into t_res values ('03 available 0 right after sending', clinic_finance.shift_available(s) = 0, clinic_finance.shift_available(s)::text);
  begin
    insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token) values (s, rs, 5, false, 'dry-run', who, gen_random_uuid());
    insert into t_res values ('04 typed amount over the drawer refused', false, 'inserted');
  exception when others then insert into t_res values ('04 typed amount over the drawer refused', sqlerrm like '%في الطريق%', sqlerrm); end;
  -- 05: two handovers in transit → «أقفل» refused (only the last one alone can become the end): 2 more collected, a typed 2 sent
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect 2', s, who) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 2, 0), (e, '4110', 0, 2);
  insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token) values (s, rs, 2, false, 'dry-run 2', who, gen_random_uuid());
  select user_id into uid from public.admins where id = who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
  begin
    execute 'set local role authenticated';
    res := public.clinic_finance_end_empty(s, 'dry-run');
    execute 'reset role';
    insert into t_res values ('05 two in transit → «أقفل» refused', false, res::text);
  exception when others then
    get stacked diagnostics msg = message_text; execute 'reset role';
    insert into t_res values ('05 two in transit → «أقفل» refused', msg like '%أكتر من تسليم%', msg);
  end;
  -- 06: a counted MAIN transfer + «أقفل» right after sending + the approval → the shift closes by itself
  select r.id, r.assigned_to into r3, c3 from clinic_finance.registers r where r.treasury_kind = 'collection' and r.id not in (src.id, rreg)
     and r.assigned_to is not null and r.assigned_to not in (who, rcv) and exists (select 1 from public.admins ad where ad.id = r.assigned_to and ad.active and ad.user_id is not null)
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = r.assigned_to or x.register_id = r.id) and x.status = 'open' and x.ended_at is null and not x.is_main)
     and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = r.id)
   order by r.name limit 1;
  select id into mreg from clinic_finance.registers where treasury_kind = 'main' order by name limit 1;
  if r3 is null or mreg is null then
    insert into t_res values ('06 main transfer + «أقفل» + approval', false, 'مفيش خزينة تحصيل تالتة فاضية أو خزينة رئيسية');
  else
    insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (r3, c3, gen_random_uuid(), 0) returning id into s3;
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect 5', s3, c3) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 5, 0), (e, '4110', 0, 5);
    perform set_config('swnw.handover_counts', '{"5":1}', true);
    insert into clinic_finance.treasury_transfers(from_shift, to_register, amount, reference, reason, created_by)
      values (s3, mreg, 5, 'DRY-' || left(gen_random_uuid()::text, 8), 'dry-run', c3) returning id, expected_amount, difference into t3, a, d;
    perform set_config('swnw.handover_counts', '', true);
    select user_id into uid from public.admins where id = c3;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', uid::text, true);
    begin
      execute 'set local role authenticated';
      res := public.clinic_finance_end_empty(s3, 'dry-run');
      execute 'reset role';
    exception when others then get stacked diagnostics msg = message_text; execute 'reset role'; res := jsonb_build_object('error', msg); end;
    select status into st from clinic_finance.shifts where id = s3;
    insert into t_res values ('06a «أقفل» right after a counted main transfer: stopped, closes on receipt',
      coalesce((res->>'closes_on_receipt')::boolean, false) and st = 'open' and (select ended_at is not null and end_counted = 5 from clinic_finance.shifts where id = s3),
      res::text || ' expected ' || a || ' diff ' || d);
    -- the approval (as the base posts it: out on the drawer shift, then the status) — no main shift needed for this check
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('treasury_transfer_out', t3, 'dry-run out', s3, c3) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1119', 5, 0), (e, '1111', 0, 5);
    update clinic_finance.treasury_transfers set status = 'approved', reviewed_by = rcv, reviewed_at = now(), review_note = 'dry-run' where id = t3;
    select status into st from clinic_finance.shifts where id = s3;
    insert into t_res values ('06b after the approval the shift is closed', st = 'reviewed', 'status=' || st);
  end if;
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
