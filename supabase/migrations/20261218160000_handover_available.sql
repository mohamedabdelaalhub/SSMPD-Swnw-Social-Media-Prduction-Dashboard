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
--   * public.clinic_finance_end_empty(shift): «أقفل الوردية» when nothing is left (available 0) and nothing is pending — to anyone, also after
--     handing everything to a colleague. Ends + submits the shift with count 0; a cash case opens only if its own difference ≠ 0; the
--     auto-review of 20261218150000 closes it when there is none.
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
revoke all on function clinic_finance.shift_available(uuid) from public, anon;
grant execute on function clinic_finance.shift_available(uuid) to authenticated;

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
      raise exception 'المبلغ (%) أكبر من اللي في الدرج دلوقتي (%) — فيه % ج في الطريق لسه ما اتستلمتش', new.amount, greatest(avail, 0), clinic_finance.shift_in_transit(new.from_shift)
        using hint = 'in_transit';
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
  return v;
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
  return v;
end $$;
revoke all on function public.clinic_finance_treasury_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_treasury_command(text, jsonb, uuid) to authenticated;

-- «أقفل الوردية» when nothing is left: ends + submits with count 0; the auto-review closes it when its own difference is 0
create function public.clinic_finance_end_empty(p_shift uuid, p_note text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); s clinic_finance.shifts%rowtype; avail numeric; own numeric;
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  select * into s from clinic_finance.shifts where id = p_shift for update;
  if not found or s.cashier_id <> me then raise exception 'دي مش ورديتك' using errcode = '42501'; end if;
  if s.status <> 'open' or s.ended_at is not null then raise exception 'الوردية مش شغالة'; end if;
  if coalesce(s.is_main, false) or not exists (select 1 from clinic_finance.registers r where r.id = s.register_id and r.treasury_kind = 'collection') then
    raise exception 'ده لدرج التحصيل بس'; end if;
  if to_regprocedure('clinic_finance.platform_share_out(uuid)') is not null then perform clinic_finance.platform_share_out(p_shift); end if;
  if clinic_finance.shift_in_transit(p_shift) > 0 then
    raise exception 'فيه تسليم في الطريق لسه ما اتستلمش — استنى «استلمت» وبعدين اقفل' using hint = 'in_transit'; end if;
  avail := clinic_finance.shift_available(p_shift);
  if abs(avail) >= 0.01 then
    raise exception 'في الدرج % ج — سلّمها بـ«سلّم» الأول', avail using hint = 'close_with_cash'; end if;
  update clinic_finance.shifts set ended_at = now(), end_counted = 0, end_expected = clinic_finance.shift_cash(p_shift), counted = 0,
         closed_at = now(), note = left(coalesce(p_note, s.note, ''), 1000), status = 'submitted'
   where id = p_shift;
  own := clinic_finance.shift_cash(p_shift);   -- count 0 − what the book still holds = the shift's own difference (sum of its handover differences)
  if round(own, 2) <> 0 then insert into clinic_finance.cash_cases(shift_id, difference) values (p_shift, -own) on conflict (shift_id) do nothing; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'shift_end_empty', p_shift, jsonb_build_object('handover_difference', clinic_finance.shift_handover_diff(p_shift)));
  select * into s from clinic_finance.shifts where id = p_shift;
  return jsonb_build_object('id', s.id, 'status', s.status, 'handover_difference', clinic_finance.shift_handover_diff(p_shift));
end $$;
revoke all on function public.clinic_finance_end_empty(uuid, text) from public, anon;
grant execute on function public.clinic_finance_end_empty(uuid, text) to authenticated;
commit;
