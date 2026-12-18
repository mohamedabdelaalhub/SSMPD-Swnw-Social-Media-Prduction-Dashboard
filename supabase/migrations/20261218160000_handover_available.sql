-- «كمّل الوردية» — a count and a difference on every handover, one total per shift (owner 2026-12-18 via main chat 10: «كل تسليم يتحسب
-- فرقه لوحده … ويبقوا ظاهرين مع بعض وليهم اجمالي واحد»; design approved by main chat 10 «design OK — go»).
--   * clinic_finance.shift_available(s) = shift_cash(s) − cash in transit (pending peer handovers + pending main transfers FROM s)
--                                         + Σ difference of its non-rejected / non-cancelled handovers.
--     Right after a full-drawer handover is SENT it is 0; after «استلمت» still 0; after «رفض» the amount is back. «في درجك الآن» = this.
--   * peer_handovers / treasury_transfers get counts (denominations), expected_amount, difference. A handover sent WITH counts is a full
--     drawer count: expected = shift_available at send, difference = counted − expected (shortage < 0). A typed partial amount (no counts)
--     has expected = amount, difference 0, and may not exceed shift_available (cash already in transit cannot be handed twice).
--     The public RPCs accept `counts` on a mid-shift handover too (amount := the counted total); the end-of-shift path already took counts.
--   * one cash case per shift, as today: at the end its amount is the shift's own difference (count − own lines), which equals Σ handover
--     differences + the end piece — «فروق الخزينة» keeps one row per shift; the handovers (with their own differences) list under it.
--   * public.clinic_finance_end_empty(shift): «أقفل الوردية» when nothing is left (available 0) — to anyone, also after handing
--     everything to a colleague. Nothing pending → ends + submits at 0 now (a cash case only if its own difference ≠ 0; the auto-review
--     of 20261218150000 closes it otherwise). ONE handover just sent and still pending (the «أقفل / كمّل» popup, main chat 10 option A)
--     → that handover becomes the END handover: the shift stops collecting now, end_counted = its amount, and it closes on its receipt
--     (peer: the existing end-of-shift accept submits it; main: a small trigger submits it on approval). A «رفض» reopens it as today.
-- Wrappers by rename (bodies untouched): public.clinic_finance_peer_handover → clinic_finance.peer_handover_before_counts,
-- public.clinic_finance_treasury_command → clinic_finance.treasury_command_before_counts. Nothing removed.
-- Rollback: supabase/rollbacks/20261218160000_handover_available.rollback.sql — live dry-run: tests/handover-available-live-rollback.sql
begin;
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
commit;
