-- LIVE DRY-RUN of 20261218150000_shift_auto_review_zero.sql — everything ROLLS BACK. Self-contained: a throwaway shift on a real idle
-- collection drawer, 1 pound collected and handed mid-shift to a colleague's open shift (received), then a plain close at 0.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.shift_auto_review(uuid,uuid)') is null or to_regprocedure('clinic_finance.shift_auto_review_submit()') is null then
    raise exception 'طبّق 20261218020000 الأول'; end if;
  if to_regclass('clinic_finance.shift_auto_review_zero_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.shift_auto_review_zero_saved(name text primary key, def text not null);
alter table clinic_finance.shift_auto_review_zero_saved enable row level security;
revoke all on clinic_finance.shift_auto_review_zero_saved from public, anon, authenticated;
insert into clinic_finance.shift_auto_review_zero_saved values
  ('shift_auto_review', pg_get_functiondef('clinic_finance.shift_auto_review(uuid,uuid)'::regprocedure)),
  ('shift_auto_review_submit', pg_get_functiondef('clinic_finance.shift_auto_review_submit()'::regprocedure));

create or replace function clinic_finance.shift_auto_review(p_shift uuid, p_actor uuid) returns boolean
language plpgsql security definer set search_path = pg_catalog, public as $$
declare s clinic_finance.shifts%rowtype; custody boolean := false; endat timestamptz; cnt numeric; own numeric; rnote text;
begin
  select * into s from clinic_finance.shifts where id = p_shift for update;
  endat := coalesce(s.ended_at, s.closed_at);
  if not found or s.status <> 'submitted' or endat is null or coalesce(s.is_main, false) or p_actor = s.cashier_id then return false; end if;
  if not exists (select 1 from clinic_finance.registers r where r.id = s.register_id and r.treasury_kind = 'collection') then return false; end if;
  if to_regclass('clinic_finance.platform_custody') is not null then
    execute 'select exists (select 1 from clinic_finance.platform_custody where register_id = $1)' into custody using s.register_id;
    if custody then return false; end if;
  end if;
  if exists (select 1 from clinic_finance.peer_handovers h where h.from_shift = s.id and h.status = 'pending')
     or exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status = 'pending') then return false; end if;
  if p_actor is not null and (exists (select 1 from clinic_finance.peer_handovers h where h.from_shift = s.id and h.status = 'accepted' and h.end_of_shift)
          or exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status = 'approved')) then
    rnote := 'اتقفلت تلقائي بعد الاستلام';
  else
    -- everything left through received handovers: counted 0 and nothing missing
    cnt := coalesce(s.end_counted, s.counted, 0);
    own := round(cnt - s.opening_book - coalesce((select sum(l.debit - l.credit) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
                                   where e.shift_id = s.id and clinic_finance.is_cash_account(l.account) and e.created_at <= endat), 0), 2);
    if cnt <> 0 or own <> 0 then return false; end if;
    rnote := 'اتقفلت تلقائي — الدرج فاضي واتسلّم كله قبل القفل';
  end if;
  update clinic_finance.shifts set status = 'reviewed', review_note = rnote, reviewed_by = p_actor, reviewed_at = now() where id = s.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  values (p_actor, 'shift_reviewed', s.id, jsonb_build_object('difference', coalesce(s.counted, s.end_counted, 0) - clinic_finance.shift_cash(s.id), 'note', rnote, 'auto', true));
  return true;
end $$;
revoke all on function clinic_finance.shift_auto_review(uuid, uuid) from public, anon, authenticated;

create or replace function clinic_finance.shift_auto_review_submit() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare who uuid;
begin
  if new.status = 'submitted' and old.status is distinct from 'submitted' and coalesce(new.ended_at, new.closed_at) is not null then
    select x.who_id into who from (
      select h.decided_by who_id, h.decided_at at_ts from clinic_finance.peer_handovers h where h.from_shift = new.id and h.status = 'accepted'
      union all
      select t.reviewed_by, t.reviewed_at from clinic_finance.treasury_transfers t where t.from_shift = new.id and t.status = 'approved') x
     order by x.at_ts desc nulls last limit 1;
    perform clinic_finance.shift_auto_review(new.id, who);
  end if;
  return null;
end $$;
revoke all on function clinic_finance.shift_auto_review_submit() from public, anon, authenticated;
-- <<< body <<<
do $$ declare rreg uuid; src clinic_finance.registers%rowtype; who uuid; rcv uuid; s uuid; rs uuid; e uuid; h uuid; st text; rb uuid; begin
  select * into src from clinic_finance.registers r where r.treasury_kind = 'collection' and r.assigned_to is not null
     and exists (select 1 from public.admins a where a.id = r.assigned_to and a.active)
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
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 1, 0), (e, '4110', 0, 1);
  insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token)
    values (s, rs, 1, false, 'dry-run', who, gen_random_uuid()) returning id into h;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('treasury_transfer_out', h, 'dry-run out', s, rcv) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1119', 1, 0), (e, '1111', 0, 1);
  update clinic_finance.peer_handovers set status = 'accepted', decided_by = rcv, decided_at = now() where id = h;
  select status into st from clinic_finance.shifts where id = s;
  insert into t_res values ('01 running shift not closed by a mid handover', st = 'open', 'status=' || st);
  update clinic_finance.shifts set closed_at = now(), ended_at = now(), counted = 0, end_counted = 0, status = 'submitted' where id = s;
  select status, reviewed_by into st, rb from clinic_finance.shifts where id = s;
  insert into t_res values ('02 zero close after received handovers closes it, by the receiver', st = 'reviewed' and rb = rcv, 'status=' || st);
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
