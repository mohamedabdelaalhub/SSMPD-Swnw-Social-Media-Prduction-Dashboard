-- «طلب مستني رد ما يوقّفش قفل الوردية» — simple shifts, step 4a (owner 2026-12-23 «موافق، ابدأ بناء الورديات»; approved design: a pending request no
-- longer blocks the close, it is paid from the requester's drawer that is open at approval).
-- NO approval function is rewritten. Every approval that moves drawer cash re-checks that the request's shift is open (clinic_finance.post →
-- check_shift), so after a close it refuses and changes nothing. What is new:
--   1) when a cashier's next drawer shift opens, their still-pending requests on their own CLOSED drawer shifts of the same branch move to it.
--      From then on the unchanged approvals find an open shift, with all their own limits (cash in the drawer, second person, receipts).
--   2) until then, «approve» refuses with a clear sentence instead of «اختر وردية مفتوحة تخصك»; «reject» always works.
--   3) «سلّمت الفلوس» is no longer blocked by those requests. A pending OPENING balance still blocks: it belongs to that shift only.
-- Only while the switch is ON, and only for the reception drawers of hand_in_drawer (never main, branch safe or platform custody).
-- Moved: requests (all kinds except opening), advance_uses, doctor_payouts, supplier_actions, business_requests. Every move is kept in
-- clinic_finance.moved_requests. No amount, status or ledger row changes.
-- Not here: colleague handovers and pre-service money (step 4b). Old close paths keep today's rule.
-- Rollback: supabase/rollbacks/20261223140000_simple_shifts_pending.rollback.sql — live dry-run: tests/simple-shifts-pending-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.moved_requests') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.hand_in_clear(uuid)') is null then raise exception 'طبّق ملف «سلّمت الفلوس» (20261223120000) الأول'; end if;
end $$;

create table clinic_finance.moved_requests (
  id bigint generated always as identity primary key,
  source text not null check (source in ('requests', 'advance_uses', 'doctor_payouts', 'supplier_actions', 'business_requests')),
  request_id uuid not null,
  from_shift uuid not null references clinic_finance.shifts(id),
  to_shift uuid not null references clinic_finance.shifts(id),
  moved_at timestamptz not null default clock_timestamp()
);
create index moved_requests_request on clinic_finance.moved_requests(request_id);
alter table clinic_finance.moved_requests enable row level security;
revoke all on clinic_finance.moved_requests from public, anon, authenticated;
revoke all on sequence clinic_finance.moved_requests_id_seq from public, anon, authenticated;

create function clinic_finance.requests_follow_shift() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare old_ uuid[];
begin
  if new.status <> 'open' or new.is_main or not clinic_finance.simple_shifts_on() or not clinic_finance.hand_in_drawer(new.register_id) then return null; end if;
  select array_agg(s.id) into old_ from clinic_finance.shifts s
   where s.cashier_id = new.cashier_id and s.branch_id = new.branch_id and s.id <> new.id and s.status <> 'open' and clinic_finance.hand_in_drawer(s.register_id);
  if old_ is null then return null; end if;
  with f as (select id, shift_id from clinic_finance.requests where shift_id = any(old_) and status = 'pending' and kind <> 'opening' for update),
       u as (update clinic_finance.requests q set shift_id = new.id from f where q.id = f.id returning q.id)
    insert into clinic_finance.moved_requests(source, request_id, from_shift, to_shift) select 'requests', f.id, f.shift_id, new.id from f join u using (id);
  with f as (select id, shift_id from clinic_finance.advance_uses where shift_id = any(old_) and status = 'pending' for update),
       u as (update clinic_finance.advance_uses q set shift_id = new.id from f where q.id = f.id returning q.id)
    insert into clinic_finance.moved_requests(source, request_id, from_shift, to_shift) select 'advance_uses', f.id, f.shift_id, new.id from f join u using (id);
  with f as (select id, shift_id from clinic_finance.doctor_payouts where shift_id = any(old_) and status = 'pending' for update),
       u as (update clinic_finance.doctor_payouts q set shift_id = new.id from f where q.id = f.id returning q.id)
    insert into clinic_finance.moved_requests(source, request_id, from_shift, to_shift) select 'doctor_payouts', f.id, f.shift_id, new.id from f join u using (id);
  with f as (select id, shift_id from clinic_finance.supplier_actions where shift_id = any(old_) and status = 'pending' for update),
       u as (update clinic_finance.supplier_actions q set shift_id = new.id from f where q.id = f.id returning q.id)
    insert into clinic_finance.moved_requests(source, request_id, from_shift, to_shift) select 'supplier_actions', f.id, f.shift_id, new.id from f join u using (id);
  with f as (select id, (payload->>'shift_id')::uuid shift_id from clinic_finance.business_requests where payload->>'shift_id' = any(old_::text[]) and status = 'pending' for update),
       u as (update clinic_finance.business_requests q set payload = jsonb_set(q.payload, '{shift_id}', to_jsonb(new.id::text)) from f where q.id = f.id returning q.id)
    insert into clinic_finance.moved_requests(source, request_id, from_shift, to_shift) select 'business_requests', f.id, f.shift_id, new.id from f join u using (id);
  return null;
end $$;
revoke all on function clinic_finance.requests_follow_shift() from public, anon, authenticated;
create trigger zz_requests_follow_shift after insert on clinic_finance.shifts for each row execute function clinic_finance.requests_follow_shift();

-- the same check, called first and unchanged in what it refuses; only the sentence for a REVIEWER (p_own = false) is clearer
alter function clinic_finance.check_shift(uuid, boolean) rename to check_shift_before_simple;
create function clinic_finance.check_shift(p_shift uuid, p_own boolean default true) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if not p_own and clinic_finance.simple_shifts_on() and exists (select 1 from clinic_finance.shifts s where s.id = p_shift and s.status <> 'open' and clinic_finance.hand_in_drawer(s.register_id)) then
    raise exception 'وردية صاحب الطلب اتقفلت. الطلب مستني، وهيتنقل لورديته الجاية أول ما تتفتح — اعتمده ساعتها، أو ارفضه دلوقتي' using hint = 'waits_next_shift'; end if;
  perform clinic_finance.check_shift_before_simple(p_shift, p_own);
end $$;
revoke all on function clinic_finance.check_shift(uuid, boolean) from public, anon, authenticated;

create or replace function clinic_finance.hand_in_clear(p_shift uuid) returns void language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from clinic_finance.requests where shift_id = p_shift and status = 'pending' and kind = 'opening') then
    raise exception 'رصيد أول الوردية لسه مستني اعتماد — راجعه الأول' using hint = 'pending'; end if;
  if exists (select 1 from clinic_finance.peer_handovers q where (q.from_shift = p_shift or q.to_shift = p_shift) and q.status = 'pending')
     or exists (select 1 from clinic_finance.treasury_transfers q where q.from_shift = p_shift and q.status = 'pending') then
    raise exception 'فيه تسليم لسه ما اتستلمش على الوردية — خلّصه الأول' using hint = 'in_transit'; end if;
end $$;
revoke all on function clinic_finance.hand_in_clear(uuid) from public, anon, authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
