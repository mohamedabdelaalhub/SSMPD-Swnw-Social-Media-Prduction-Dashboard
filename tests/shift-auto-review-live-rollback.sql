-- LIVE DRY-RUN of 20261218020000_shift_auto_review.sql — everything ROLLS BACK. Run as postgres on the live DB after (or with) 20261218010000.
-- Self-contained: a throwaway ended shift on a real idle collection drawer + a throwaway end-of-shift peer handover to a colleague's open
-- shift that has no pending handover; failures sort first.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.shift_auto_review(uuid,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.peer_handovers') is null or to_regclass('clinic_finance.treasury_transfers') is null
     or to_regprocedure('clinic_finance.shift_cash(uuid)') is null or to_regclass('clinic_finance.audit') is null then
    raise exception 'مكونات التسليم مش موجودة'; end if;
end $$;

create function clinic_finance.shift_auto_review(p_shift uuid, p_actor uuid) returns boolean
language plpgsql security definer set search_path = pg_catalog, public as $$
declare s clinic_finance.shifts%rowtype; custody boolean := false;
begin
  select * into s from clinic_finance.shifts where id = p_shift for update;
  if not found or s.status <> 'submitted' or s.ended_at is null or coalesce(s.is_main, false) or p_actor is null or p_actor = s.cashier_id then
    return false; end if;
  if not exists (select 1 from clinic_finance.registers r where r.id = s.register_id and r.treasury_kind = 'collection') then return false; end if;
  if to_regclass('clinic_finance.platform_custody') is not null then
    execute 'select exists (select 1 from clinic_finance.platform_custody where register_id = $1)' into custody using s.register_id;
    if custody then return false; end if;
  end if;
  if exists (select 1 from clinic_finance.peer_handovers h where h.from_shift = s.id and h.status = 'pending')
     or exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status = 'pending') then return false; end if;
  -- the end of the shift really went somewhere and was received
  if not (exists (select 1 from clinic_finance.peer_handovers h where h.from_shift = s.id and h.status = 'accepted' and h.end_of_shift)
          or exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status = 'approved')) then return false; end if;
  update clinic_finance.shifts set status = 'reviewed', review_note = 'اتقفلت تلقائي بعد الاستلام', reviewed_by = p_actor, reviewed_at = now()
   where id = s.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  values (p_actor, 'shift_reviewed', s.id, jsonb_build_object('difference', s.counted - clinic_finance.shift_cash(s.id), 'note', 'اتقفلت تلقائي بعد الاستلام', 'auto', true));
  return true;
end $$;
revoke all on function clinic_finance.shift_auto_review(uuid, uuid) from public, anon, authenticated;

create function clinic_finance.shift_auto_review_peer() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'accepted' and old.status is distinct from 'accepted' then
    perform clinic_finance.shift_auto_review(new.from_shift, coalesce(new.decided_by, public.my_admin_id()));
  end if;
  return null;
end $$;
revoke all on function clinic_finance.shift_auto_review_peer() from public, anon, authenticated;
create trigger zz_shift_auto_review after update on clinic_finance.peer_handovers
  for each row execute function clinic_finance.shift_auto_review_peer();

create function clinic_finance.shift_auto_review_transfer() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'approved' and old.status is distinct from 'approved' then
    perform clinic_finance.shift_auto_review(new.from_shift, coalesce(new.reviewed_by, public.my_admin_id()));
  end if;
  return null;
end $$;
revoke all on function clinic_finance.shift_auto_review_transfer() from public, anon, authenticated;
create trigger zz_shift_auto_review after update on clinic_finance.treasury_transfers
  for each row execute function clinic_finance.shift_auto_review_transfer();

-- the receipt may be recorded BEFORE the sender shift is marked 'submitted' (same transaction, either order)
create function clinic_finance.shift_auto_review_submit() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare who uuid;
begin
  if new.status = 'submitted' and old.status is distinct from 'submitted' and new.ended_at is not null then
    select x.who_id into who from (
      select h.decided_by who_id, h.decided_at at_ts from clinic_finance.peer_handovers h where h.from_shift = new.id and h.status = 'accepted' and h.end_of_shift
      union all
      select t.reviewed_by, t.reviewed_at from clinic_finance.treasury_transfers t where t.from_shift = new.id and t.status = 'approved') x
     order by x.at_ts desc nulls last limit 1;
    if who is not null then perform clinic_finance.shift_auto_review(new.id, who); end if;
  end if;
  return null;
end $$;
revoke all on function clinic_finance.shift_auto_review_submit() from public, anon, authenticated;
create trigger zz_shift_auto_review after update of status on clinic_finance.shifts
  for each row execute function clinic_finance.shift_auto_review_submit();
-- <<< body <<<
do $$ declare src clinic_finance.registers%rowtype; who uuid; rcv uuid; s uuid; rs uuid; h uuid; st text; rb uuid; begin
  select * into src from clinic_finance.registers r where r.treasury_kind = 'collection' and r.assigned_to is not null
     and exists (select 1 from public.admins a where a.id = r.assigned_to and a.active)
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = r.assigned_to or x.register_id = r.id) and x.status = 'open' and x.ended_at is null and not x.is_main)
     and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = r.id)
   order by r.name limit 1;
  if src.id is null then raise exception 'مفيش خزينة تحصيل مسؤولها فاضي للتجربة'; end if;
  who := src.assigned_to;
  select x.id, x.cashier_id into rs, rcv from clinic_finance.shifts x where x.status = 'open' and x.ended_at is null and not x.is_main and x.cashier_id <> who
     and not exists (select 1 from clinic_finance.peer_handovers p where (p.from_shift = x.id or p.to_shift = x.id) and p.status = 'pending')
   order by x.opened_at desc limit 1;
  if rs is null then raise exception 'مفيش وردية مفتوحة لزميل يستلم في التجربة'; end if;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (src.id, who, gen_random_uuid(), 0) returning id into s;
  update clinic_finance.shifts set ended_at = now(), end_counted = 0 where id = s;
  insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token)
    values (s, rs, 1, true, 'dry-run', who, gen_random_uuid()) returning id into h;
  -- the real order inside «استلمت»: the handover is accepted, then the ended sender shift is submitted
  update clinic_finance.peer_handovers set status = 'accepted', decided_by = rcv, decided_at = now() where id = h;
  select status into st from clinic_finance.shifts where id = s;
  insert into t_res values ('01 not closed before it is submitted', st = 'open', 'status=' || st);
  update clinic_finance.shifts set status = 'submitted' where id = s;
  select status, reviewed_by into st, rb from clinic_finance.shifts where id = s;
  insert into t_res values ('02 receipt + submit closes it, by the receiver', st = 'reviewed' and rb = rcv, 'status=' || st || ' by receiver=' || coalesce((rb = rcv)::text, 'null'));
  insert into t_res values ('03 audited', exists (select 1 from clinic_finance.audit where entity_id = s and action = 'shift_reviewed' and detail->>'auto' = 'true'), '');
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
