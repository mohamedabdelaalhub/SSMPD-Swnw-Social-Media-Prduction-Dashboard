-- P3 of the cashier-flow build plan (owner-approved 2026-12-18, docs/audits/2026-12-18-cashier-flow-build-plan.md; audit T1 / T10 / T11):
-- the intermediate treasury («خزنة مريم») can never promise the same cash twice.
--   * clinic_finance.intermediate_pending(shift [, except]) = Σ cash of the PENDING payout requests filed on that intermediate shift:
--     doctor payouts (cash, gross − withheld), requests (expense / deposit / general_expense cash / refund of a cash payment),
--     supplier payments (cash), platform settlements (cash, payable party), partner withdrawals (cash), cash-funded assets.
--   * clinic_finance.intermediate_available(shift) = shift_available(shift) − intermediate_pending(shift)   («المتاح للصرف»).
--   * It is enforced at every step, by triggers (no function body rewritten):
--       filing   — a new PENDING cash payout row on an intermediate shift may not exceed intermediate_available;
--       approval — any cash credit line on an intermediate shift may not exceed shift_available − the OTHER pending requests
--                  (handover legs 'treasury_transfer_out' are reserved when the handover is sent; cash-case settlements correct the book);
--       «سلّم للرئيسية» / to a colleague — a typed amount may not exceed intermediate_available; a COUNTED (whole-drawer) handover and
--                  ending the shift are refused while payout requests are still pending (they would be orphaned — audit item 10).
--   * public.clinic_finance_intermediate('status'): shift.cash becomes «المتاح للصرف» (floored 0; was the register-level cash_limit, T1/T9)
--     and the shift carries pending_payouts, in_transit_out, incoming_count; reviewers / approvers also get in_drawer, available, incoming_amount
--     (blind receipt: the holder never sees the amount sent to her).
--   * intermediate_week 'cash' (the Wednesday reminder and the week card) = Σ shift_available of the open, not-ended shifts (was Σ cash_limit
--     of every 'open' shift, which doubled while an ended shift waited for receipt — T10); 'available' and 'pending_payouts' are added.
-- Wrapper by rename (body untouched): public.clinic_finance_intermediate → clinic_finance.intermediate_before_available.
-- One anchor patch (saved): clinic_finance.intermediate_week. Nothing removed.
-- Rollback: supabase/rollbacks/20261218210000_intermediate_available.rollback.sql — live dry-run: tests/intermediate-available-live-rollback.sql
-- grant-decision: clinic_finance.intermediate_pending (revoked in the multi-function «revoke all on function …» list below)
-- grant-decision: clinic_finance.intermediate_available (revoked in the multi-function «revoke all on function …» list below)
-- grant-decision: clinic_finance.intermediate_reserve_request (revoked in the multi-function «revoke all on function …» list below)
-- grant-decision: clinic_finance.intermediate_reserve_line (revoked in the multi-function «revoke all on function …» list below)
-- grant-decision: clinic_finance.intermediate_reserve_handover (revoked in the multi-function «revoke all on function …» list below)
-- grant-decision: clinic_finance.intermediate_end_guard (revoked in the multi-function «revoke all on function …» list below)
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.intermediate_available(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.shift_available(uuid)') is null or to_regprocedure('clinic_finance.shift_in_transit(uuid)') is null
     or to_regprocedure('clinic_finance.intermediate_register_of(uuid)') is null or to_regprocedure('clinic_finance.intermediate_approver()') is null
     or to_regprocedure('clinic_finance.intermediate_week(uuid,date,date)') is null or to_regprocedure('public.clinic_finance_intermediate(text,jsonb,uuid)') is null
     or to_regclass('clinic_finance.month_end_settlements') is null or to_regclass('clinic_finance.month_end_parties') is null
     or to_regclass('clinic_finance.partner_moves') is null or to_regclass('clinic_finance.asset_classifications') is null then
    raise exception 'المكونات المطلوبة مش موجودة (المتاح في الدرج 20261218160000 / الخزينة الوسيطة / حسابات آخر الشهر / الشركاء / الأصول)'; end if;
end $$;

create table clinic_finance.intermediate_available_saved(name text primary key, def text not null);
alter table clinic_finance.intermediate_available_saved enable row level security;
revoke all on clinic_finance.intermediate_available_saved from public, anon, authenticated;
insert into clinic_finance.intermediate_available_saved values
  ('intermediate_week', pg_get_functiondef('clinic_finance.intermediate_week(uuid,date,date)'::regprocedure));

-- the cash a pending row would take out of its shift (null = not a cash payout)
create function clinic_finance.intermediate_out(p_table text, r jsonb) returns numeric
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  case p_table
    when 'doctor_payouts' then
      if r->>'method' = 'cash' then return (r->>'gross')::numeric - coalesce((r->>'withheld')::numeric, 0); end if;
    when 'requests' then
      if r->>'kind' in ('expense', 'deposit')
         or (r->>'kind' = 'general_expense' and r->'payload'->>'method' = 'cash')
         or (r->>'kind' = 'refund' and exists (select 1 from clinic_finance.payments p where p.id = nullif(r->>'payment_id', '')::uuid and p.method = 'cash')) then
        return (r->>'amount')::numeric; end if;
    when 'supplier_actions' then
      if r->>'kind' = 'supplier_payment' and r->>'method' = 'cash' then return (r->>'amount')::numeric; end if;
    when 'month_end_settlements' then
      if r->>'method' = 'cash' and coalesce((select pt.direction from clinic_finance.month_end_parties pt where pt.key = r->>'party'), 'payable') = 'payable' then
        return (r->>'amount')::numeric; end if;
    when 'partner_moves' then
      if r->>'kind' = 'withdrawal' and r->>'method' = 'cash' then return (r->>'amount')::numeric; end if;
    when 'asset_classifications' then
      if r->>'funding' = 'cash' then return (r->>'cost')::numeric; end if;
    else null;
  end case;
  return null;
end $$;

create function clinic_finance.intermediate_pending(p_shift uuid, p_except uuid default null) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select round(coalesce(sum(x.a), 0), 2) from (
    select clinic_finance.intermediate_out('doctor_payouts', to_jsonb(q)) a from clinic_finance.doctor_payouts q
     where q.shift_id = p_shift and q.status = 'pending' and q.id is distinct from p_except
    union all
    select clinic_finance.intermediate_out('requests', to_jsonb(r)) from clinic_finance.requests r
     where r.shift_id = p_shift and r.status = 'pending' and r.id is distinct from p_except
    union all
    select clinic_finance.intermediate_out('supplier_actions', to_jsonb(sa)) from clinic_finance.supplier_actions sa
     where sa.shift_id = p_shift and sa.status = 'pending' and sa.id is distinct from p_except
    union all
    select clinic_finance.intermediate_out('month_end_settlements', to_jsonb(st)) from clinic_finance.month_end_settlements st
     where st.shift_id = p_shift and st.status = 'pending' and st.id is distinct from p_except
    union all
    select clinic_finance.intermediate_out('partner_moves', to_jsonb(pm)) from clinic_finance.partner_moves pm
     where pm.shift_id = p_shift and pm.status = 'pending' and pm.id is distinct from p_except
    union all
    select clinic_finance.intermediate_out('asset_classifications', to_jsonb(ac)) from clinic_finance.asset_classifications ac
     where ac.shift_id = p_shift and ac.status = 'pending' and ac.id is distinct from p_except) x $$;

create function clinic_finance.intermediate_available(p_shift uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select round(clinic_finance.shift_available(p_shift) - clinic_finance.intermediate_pending(p_shift), 2) $$;

-- filing: a new pending cash payout on an intermediate shift reserves its amount
create function clinic_finance.intermediate_reserve_request() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare amt numeric;
begin
  if new.shift_id is null or new.status is distinct from 'pending' or clinic_finance.intermediate_register_of(new.shift_id) is null then return new; end if;
  amt := clinic_finance.intermediate_out(tg_table_name, to_jsonb(new));
  if amt is not null and amt > clinic_finance.intermediate_available(new.shift_id) + 0.001 then
    raise exception 'المبلغ أكبر من المتاح للصرف في الخزينة الوسيطة — فيه طلبات صرف تانية مستنية أو فلوس في الطريق' using hint = 'intermediate_available';
  end if;
  return new;
end $$;
create trigger zz_intermediate_reserve before insert on clinic_finance.doctor_payouts for each row execute function clinic_finance.intermediate_reserve_request();
create trigger zz_intermediate_reserve before insert on clinic_finance.requests for each row execute function clinic_finance.intermediate_reserve_request();
create trigger zz_intermediate_reserve before insert on clinic_finance.supplier_actions for each row execute function clinic_finance.intermediate_reserve_request();
create trigger zz_intermediate_reserve before insert on clinic_finance.month_end_settlements for each row execute function clinic_finance.intermediate_reserve_request();
create trigger zz_intermediate_reserve before insert on clinic_finance.partner_moves for each row execute function clinic_finance.intermediate_reserve_request();
create trigger zz_intermediate_reserve before insert on clinic_finance.asset_classifications for each row execute function clinic_finance.intermediate_reserve_request();

-- approval (and any other cash out): never into the cash the OTHER pending requests hold
create function clinic_finance.intermediate_reserve_line() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare e clinic_finance.entries%rowtype;
begin
  if coalesce(new.credit, 0) <= 0 or not clinic_finance.is_cash_account(new.account) then return new; end if;
  select * into e from clinic_finance.entries where id = new.entry_id;
  if e.shift_id is null or e.source in ('treasury_transfer_out', 'cash_case_settlement')
     or clinic_finance.intermediate_register_of(e.shift_id) is null then return new; end if;
  if new.credit > clinic_finance.shift_available(e.shift_id) - clinic_finance.intermediate_pending(e.shift_id, e.source_id) + 0.001 then
    raise exception 'الكاش المتاح للصرف في الخزينة الوسيطة أقل من المبلغ — فيه طلبات صرف تانية مستنية أو فلوس في الطريق' using hint = 'intermediate_available';
  end if;
  return new;
end $$;
create trigger zz_intermediate_reserve before insert on clinic_finance.lines for each row execute function clinic_finance.intermediate_reserve_line();

-- «سلّم للرئيسية» / to a colleague from the intermediate shift
create function clinic_finance.intermediate_reserve_handover() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if clinic_finance.intermediate_register_of(new.from_shift) is null then return new; end if;
  if new.counts is null then
    if new.amount > clinic_finance.intermediate_available(new.from_shift) + 0.001 then
      raise exception 'المبلغ أكبر من المتاح للتسليم — جزء من الكاش محجوز لطلبات صرف مستنية' using hint = 'intermediate_available'; end if;
  elsif clinic_finance.intermediate_pending(new.from_shift) > 0 then
    raise exception 'فيه طلبات صرف مستنية على الخزينة دي — تتعتمد أو تترفض الأول، أو سلّم مبلغ (جزء) بس' using hint = 'pending_payouts';
  end if;
  return new;
end $$;
create trigger ab_intermediate_reserve before insert on clinic_finance.peer_handovers for each row execute function clinic_finance.intermediate_reserve_handover();
create trigger ab_intermediate_reserve before insert on clinic_finance.treasury_transfers for each row execute function clinic_finance.intermediate_reserve_handover();

-- ending / closing the intermediate shift while payout requests still wait on it would orphan them
create function clinic_finance.intermediate_end_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if ((old.ended_at is null and new.ended_at is not null) or (old.status = 'open' and new.status <> 'open'))
     and clinic_finance.intermediate_register_of(new.id) is not null and clinic_finance.intermediate_pending(new.id) > 0 then
    raise exception 'فيه طلبات صرف مستنية على الخزينة دي — لازم تتعتمد أو تترفض قبل قفل الوردية' using hint = 'pending_payouts';
  end if;
  return new;
end $$;
create trigger zz_intermediate_end_guard before update on clinic_finance.shifts for each row execute function clinic_finance.intermediate_end_guard();

revoke all on function clinic_finance.intermediate_out(text, jsonb), clinic_finance.intermediate_pending(uuid, uuid), clinic_finance.intermediate_available(uuid),
  clinic_finance.intermediate_reserve_request(), clinic_finance.intermediate_reserve_line(), clinic_finance.intermediate_reserve_handover(),
  clinic_finance.intermediate_end_guard() from public, anon, authenticated;

-- the week card / Wednesday reminder: one figure per register, no doubling while an ended shift waits (T10)
do $$
declare d text := pg_get_functiondef('clinic_finance.intermediate_week(uuid,date,date)'::regprocedure);
  a constant text := $a$'cash', (select coalesce(sum(clinic_finance.cash_limit(s.id)), 0) from clinic_finance.shifts s where s.register_id = p_register and s.status = 'open'),$a$;
  b constant text := $b$'cash', (select coalesce(sum(clinic_finance.shift_available(s.id)), 0) from clinic_finance.shifts s where s.register_id = p_register and s.status = 'open' and s.ended_at is null and not s.is_main),
    'available', (select coalesce(sum(clinic_finance.intermediate_available(s.id)), 0) from clinic_finance.shifts s where s.register_id = p_register and s.status = 'open' and s.ended_at is null and not s.is_main),
    'pending_payouts', (select coalesce(sum(clinic_finance.intermediate_pending(s.id)), 0) from clinic_finance.shifts s where s.register_id = p_register and s.status = 'open'),$b$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في intermediate_week اتغيّرت (md5 %)', md5(d); end if;
  execute replace(d, a, b);
end $$;

-- the status: «المتاح للصرف» + what holds the rest
alter function public.clinic_finance_intermediate(text, jsonb, uuid) rename to intermediate_before_available;
alter function public.intermediate_before_available(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.intermediate_before_available(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_intermediate(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb; sid uuid; extra jsonb; rv boolean;
begin
  v := clinic_finance.intermediate_before_available(p_action, p, p_token);
  if p_action = 'status' and jsonb_typeof(v->'shift') = 'object' then
    sid := (v->'shift'->>'id')::uuid;
    rv := clinic_finance.allowed('review') or clinic_finance.intermediate_approver();
    extra := jsonb_build_object(
      'cash', greatest(clinic_finance.intermediate_available(sid), 0),
      'pending_payouts', clinic_finance.intermediate_pending(sid),
      'in_transit_out', clinic_finance.shift_in_transit(sid),
      'incoming_count', (select count(*) from clinic_finance.peer_handovers h where h.to_shift = sid and h.status = 'pending'));
    if rv then
      extra := extra || jsonb_build_object(
        'in_drawer', clinic_finance.shift_available(sid),
        'available', clinic_finance.intermediate_available(sid),
        'incoming_amount', (select coalesce(sum(h.amount), 0) from clinic_finance.peer_handovers h where h.to_shift = sid and h.status = 'pending'));
    end if;
    v := jsonb_set(v, '{shift}', (v->'shift') || extra);
  end if;
  return v;
end $$;
revoke all on function public.clinic_finance_intermediate(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_intermediate(text, jsonb, uuid) to authenticated;
commit;
