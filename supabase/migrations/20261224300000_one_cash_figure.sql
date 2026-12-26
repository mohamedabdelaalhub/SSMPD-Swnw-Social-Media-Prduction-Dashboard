-- One cash figure per drawer (readiness report item 1; steps 2 and 3 of the approved one-account design, docs/CASH-ONE-BOOK.md). Needs 20261224120000.
-- Before: three answers to «how much can leave this drawer». cash_limit = the smaller of the book and the last count, over all shifts of the drawer, and money on its
--   way was not subtracted; shift_available subtracted it; several spends looked at shift_cash alone. So a drawer could show 0 with cash in it, more than it holds, or
--   go below zero (cash changed to card after the cash was already handed over).
-- Now: clinic_finance.drawer_now(shift).amount = the cash book - money on its way + differences counted at hand-overs. shift_available is that figure, cash_limit is that
--   figure and never below 0. post(), event_post() and every spend, refund, payout, hand-over and screen that asked one of the three reads it.
--   * money sent and not yet received or refused cannot be spent, refunded, or changed to card. The message says what to do.
--   * a hand-over is not counted twice: the callers that subtracted it themselves no longer do, and receiving one is refused only if it is no longer covered.
--   * one exception, for a safe that carries its cash from shift to shift (the main safe, the intermediate one): while its last count is below its book and
--     that difference is still open, the limit stays the counted cash plus what moved since. Money that was counted as not there cannot be spent. The figure
--     itself stays the book, nothing is hidden, and the refusal says both. A recount or the settlement of the difference ends it.
--   * shift_cash stays: it is the book of the shift, used for counting and closing.
-- No entry, count, case, limit setting or right is touched. Nothing is posted.
-- Rollback: supabase/rollbacks/20261224300000_one_cash_figure.rollback.sql - live dry-run: tests/one-cash-figure-live-rollback.sql
begin;
set local lock_timeout = '5s';

-- >>> body >>>
do $$ begin
  if to_regprocedure('clinic_finance.drawer_now(uuid)') is null then raise exception 'طبّق 20261224120000 (الحساب الواحد — الخطوة الأولى) الأول'; end if;
  if to_regclass('clinic_finance.one_figure_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- every body this file changes, exactly as it was: the rollback puts them back
create table clinic_finance.one_figure_saved_defs (sig text primary key, def text not null);
alter table clinic_finance.one_figure_saved_defs enable row level security;
revoke all on clinic_finance.one_figure_saved_defs from public, anon, authenticated;
insert into clinic_finance.one_figure_saved_defs(sig, def)
  select x, pg_get_functiondef(x::regprocedure) from unnest(array['clinic_finance.cash_limit(uuid)', 'clinic_finance.shift_available(uuid)']) x;

-- the one figure. Below zero it shows as below zero in shift_available; nobody can spend from it.
create or replace function clinic_finance.shift_available(p_shift uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$ select (clinic_finance.drawer_now(p_shift)).amount $$;
-- the body of today under another name: the last count of the place plus what moved since, never above its book
do $$ declare d text := pg_get_functiondef('clinic_finance.cash_limit(uuid)'::regprocedure); begin
  if (length(d) - length(replace(d, 'clinic_finance.cash_limit(', ''))) / length('clinic_finance.cash_limit(') <> 1 then raise exception 'cash_limit changed (md5 %): nothing applied', md5(d); end if;
  execute replace(d, 'clinic_finance.cash_limit(', 'clinic_finance.cash_limit_counted('); end $$;
revoke all on function clinic_finance.cash_limit_counted(uuid) from public, anon, authenticated;
create or replace function clinic_finance.cash_limit(p_shift uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, coalesce((select case when clinic_finance.carries_cash(s.register_id)
           then least(clinic_finance.shift_available(s.id), clinic_finance.cash_limit_counted(s.id) - n.on_its_way + n.differences) else clinic_finance.shift_available(s.id) end
    from clinic_finance.shifts s cross join lateral clinic_finance.drawer_now(s.id) n where s.id = p_shift), 0)) $$;
-- both keep the rights they have (create or replace)
-- grant-decision: clinic_finance.shift_available
-- grant-decision: clinic_finance.cash_limit

-- receiving a hand-over that already left the figure: refused only when what was promised is no longer covered.
-- While a hand-over to the main safe is being received, its row still has the amount that was SENT and already has the difference the receiver counted (the
-- correction pair comes after the approval), so what the receiver added to
-- it is not taken off a second time here (amount - expected_amount = the sender's own difference: that one stays). A hand-over to a colleague has the counted amount and
-- the difference together, and the two make the sent amount: it stays as it is. Only this test changes; the figure and the limit do not.
create function clinic_finance.promised_is_there(p_shift uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(clinic_finance.shift_available(p_shift), -1)
       - coalesce((select sum(t.difference - (t.amount - coalesce(t.expected_amount, t.amount))) from clinic_finance.treasury_transfers t where t.from_shift = p_shift and t.status = 'pending'), 0) >= 0 $$;
revoke all on function clinic_finance.promised_is_there(uuid) from public, anon, authenticated;

create function clinic_finance.in_transit_text() returns text
language sql immutable set search_path = pg_catalog, public as $$
  select ' فيه تسليم من الدرج ده لسه ما اتستلمش، وفلوسه مش محسوبة في المتاح. ألغِ التسليم أو استنى استلامه أو رفضه، وبعدها كمّل.'::text $$;
revoke all on function clinic_finance.in_transit_text() from public, anon, authenticated;

do $one$
-- A later file may rename a body and put a wrapper in front of it, so the name below is where the body was when this was written. The body is found
-- by its text: the one function of the same family (same stem in its name, same arguments) that holds all the anchors. None or two = nothing applied.
declare r record; f regprocedure; d text; n int; hits regprocedure[]; stem text; args text;
begin
  for r in select v.*, array_agg(v.a) over (partition by v.sig) anchors from (values
    ('clinic_finance.cash_short_text(uuid,numeric)', 1, $a$declare r clinic_finance.registers%rowtype; av numeric; book numeric; counted_at timestamptz;$a$, $b$declare r clinic_finance.registers%rowtype; av numeric; book numeric; counted_at timestamptz; way numeric := clinic_finance.shift_in_transit(p_shift);$b$),
    ('clinic_finance.cash_short_text(uuid,numeric)', 2, $a$return 'الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا'; end if;$a$, $b$return 'الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا' || case when way > 0 then clinic_finance.in_transit_text() else '' end; end if;$b$),
    ('clinic_finance.cash_short_text(uuid,numeric)', 3, $a$case when av < book and counted_at is not null then$a$, $b$case when way > 0 then clinic_finance.in_transit_text() else '' end
    || case when av < book - way and counted_at is not null and clinic_finance.carries_cash(r.id) then$b$),
    ('clinic_finance.cash_check()', 1, $a$o.f_limit is distinct from greatest(0, o.amount)$a$, $b$(o.f_limit > greatest(0, o.amount) or (o.f_limit < greatest(0, o.amount) and not o.keeps))$b$),
    ('clinic_reception.event_post(uuid,text,uuid,text,text,text,numeric,jsonb)', 1, $a$if p_credit='1111' and p_amount>clinic_finance.cash_limit(sh.finance_shift_id) then raise exception 'الكاش الفعلي لا يكفي؛ لا يسمح برصيد سالب';end if;$a$, $b$if p_credit='1111' and p_amount>clinic_finance.cash_limit(sh.finance_shift_id) then
   if clinic_finance.shift_in_transit(sh.finance_shift_id)>0 then raise exception 'الكاش الفعلي لا يكفي؛ لا يسمح برصيد سالب.%',clinic_finance.in_transit_text() using hint='in_transit';end if;
   raise exception 'الكاش الفعلي لا يكفي؛ لا يسمح برصيد سالب';end if;$b$),
    ('clinic_finance.handover_command_base(text,jsonb,uuid)', 1, $a$ select coalesce(sum(x.amount),0) into reserved from clinic_finance.treasury_transfers x where x.from_shift=s.id and x.status='pending';
$a$, $b$$b$),
    ('clinic_finance.handover_command_base(text,jsonb,uuid)', 2, $a$amount+reserved>clinic_finance.cash_limit(s.id)$a$, $b$amount>clinic_finance.cash_limit(s.id)$b$),
    ('clinic_finance.handover_command_base(text,jsonb,uuid)', 3, $a$(s.ended_at is null and t.amount>clinic_finance.cash_limit(s.id))$a$, $b$(s.ended_at is null and not clinic_finance.promised_is_there(s.id))$b$),
    ('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)', 1, $a$    select coalesce(sum(amount), 0) into reserved from clinic_finance.peer_handovers where from_shift = s.id and status = 'pending';
    return jsonb_build_object('shift',$a$, $b$    return jsonb_build_object('shift',$b$),
    ('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)', 2, $a$'cash', clinic_finance.shift_cash(s.id), 'available', greatest(0, clinic_finance.cash_limit(s.id) - reserved)),$a$, $b$'cash', clinic_finance.cash_limit(s.id), 'available', clinic_finance.cash_limit(s.id)),$b$),
    ('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)', 3, $a$      select coalesce(sum(amount), 0) into reserved from clinic_finance.peer_handovers where from_shift = s.id and status = 'pending';
      if amt is null$a$, $b$      if amt is null$b$),
    ('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)', 4, $a$if amt + reserved > clinic_finance.cash_limit(s.id) then raise exception 'المبلغ أكبر من الكاش اللي في ورديتك (المتاح %)', greatest(0, clinic_finance.cash_limit(s.id) - reserved); end if;$a$, $b$if amt > clinic_finance.cash_limit(s.id) then raise exception 'المبلغ أكبر من الكاش اللي في ورديتك (المتاح %)', clinic_finance.cash_limit(s.id); end if;$b$),
    ('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)', 5, $a$if not h.end_of_shift and h.amount > clinic_finance.cash_limit(s.id) then$a$, $b$if not h.end_of_shift and not clinic_finance.promised_is_there(s.id) then$b$),
    ('public.clinic_reception_doctor_payout(text,jsonb,uuid)', 1, $a$least(clinic_finance.shift_cash(q.shift_id), clinic_finance.cash_limit(q.shift_id)) - clinic_finance.shift_in_transit(q.shift_id)$a$, $b$clinic_finance.cash_limit(q.shift_id)$b$),
    ('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)', 1, $a$if clinic_finance.shift_cash(q.shift_id) >= q.gross - q.withheld then$a$, $b$if clinic_finance.cash_limit(q.shift_id) >= q.gross - q.withheld then$b$),
    ('clinic_finance.desk_payout_json(clinic_finance.doctor_payouts)', 1, $a$when clinic_finance.shift_cash(q.shift_id) >= q.gross - q.withheld then 'shift'$a$, $b$when clinic_finance.cash_limit(q.shift_id) >= q.gross - q.withheld then 'shift'$b$),
    ('clinic_finance.float_doctor_pay(uuid)', 1, $a$clinic_finance.shift_cash(q.shift_id), bal$a$, $b$clinic_finance.cash_limit(q.shift_id), bal$b$),
    ('clinic_finance.review_request_base(uuid,boolean,text)', 1, $a$if cc='1111' and clinic_finance.shift_cash(r.shift_id)<r.amount then raise exception 'رصيد الخزينة لا يكفي للصرف';end if;$a$, $b$if cc='1111' and clinic_finance.cash_limit(r.shift_id)<r.amount then raise exception 'رصيد الخزينة لا يكفي للصرف';end if;$b$),
    ('public.clinic_finance_spend_approval(text,jsonb)', 1, $a$cash := clinic_finance.shift_cash(sh.id);$a$, $b$cash := clinic_finance.cash_limit(sh.id);$b$),
    ('clinic_finance.shift_expense_before_transport(text,jsonb)', 1, $a$'cash', clinic_finance.shift_cash(sh.id), 'items'$a$, $b$'cash', clinic_finance.cash_limit(sh.id), 'items'$b$),
    ('clinic_finance.shift_expense_before_transport(text,jsonb)', 2, $a$cash := clinic_finance.shift_cash(sh.id) - clinic_finance.shift_expense_pending(sh.id);$a$, $b$cash := clinic_finance.cash_limit(sh.id) - clinic_finance.shift_expense_pending(sh.id);$b$),
    ('public.clinic_finance_drawer_float(text,jsonb,uuid)', 1, $a$'register', r.name, 'cash', clinic_finance.shift_cash(s.id),$a$, $b$'register', r.name, 'cash', clinic_finance.cash_limit(s.id),$b$),
    ('public.clinic_finance_drawer_float(text,jsonb,uuid)', 2, $a$'cashier', a.name, 'cash', clinic_finance.shift_cash(s.id))$a$, $b$'cashier', a.name, 'cash', clinic_finance.cash_limit(s.id))$b$),
    ('public.clinic_finance_drawer_float(text,jsonb,uuid)', 3, $a$if clinic_finance.shift_cash(sh) >= amt then$a$, $b$if clinic_finance.cash_limit(sh) >= amt then$b$),
    ('public.clinic_finance_drawer_float(text,jsonb,uuid)', 4, $a$if clinic_finance.shift_cash(src) < amt then raise exception 'كاش الوردية (% جنيه) أقل من مبلغ التعويض', clinic_finance.shift_cash(src); end if;$a$, $b$if clinic_finance.cash_limit(src) < amt then raise exception 'كاش الوردية (% جنيه) أقل من مبلغ التعويض', clinic_finance.cash_limit(src); end if;$b$),
    ('public.clinic_finance_open_drawers()', 1, $a$'cash', clinic_finance.shift_cash(x.id),$a$, $b$'cash', clinic_finance.cash_limit(x.id),$b$),
    ('clinic_reception.shift_guard_state()', 1, $a$clinic_finance.shift_cash(sh.id) as expected$a$, $b$clinic_finance.cash_limit(sh.id) as expected$b$),
    ('clinic_reception.shift_watch_before_handover_ask()', 1, $a$clinic_finance.shift_cash(sh.id) as expected$a$, $b$clinic_finance.cash_limit(sh.id) as expected$b$),
    ('public.clinic_reception_handover_ask(uuid)', 1, $a$clinic_finance.shift_cash(sh.id) as expected$a$, $b$clinic_finance.cash_limit(sh.id) as expected$b$)
  ) v(sig, step, a, b) order by sig, step loop
    if r.step = 1 then
      if f is not null then execute d; end if;
      stem := regexp_replace(split_part(split_part(r.sig, '(', 1), '.', 2), '(_before_.*|_pre_main|_base)$', '');
      args := replace(rtrim(split_part(r.sig, '(', 2), ')'), 'clinic_finance.', '');
      select array_agg(p.oid::regprocedure order by p.oid) into hits from pg_proc p join pg_namespace s on s.oid = p.pronamespace
       where s.nspname in ('clinic_finance', 'clinic_reception', 'public', 'ro_inner') and p.prokind = 'f' and position(stem in p.proname) > 0
         and replace(replace(oidvectortypes(p.proargtypes), ', ', ','), 'clinic_finance.', '') = args
         and (select bool_and(position(x in p.prosrc) > 0) from unnest(r.anchors) x);
      if coalesce(cardinality(hits), 0) <> 1 then
        raise exception 'the body of % was found % times by its text (%; md5 under its own name %): nothing applied', r.sig, coalesce(cardinality(hits), 0), hits,
          (select md5(pg_get_functiondef(o)) from to_regprocedure(r.sig) o where o is not null);
      end if;
      f := hits[1]; d := pg_get_functiondef(f);
      insert into clinic_finance.one_figure_saved_defs(sig, def) values (f::text, d);
    end if;
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'anchor % of % found % times (md5 %): the live body changed, nothing applied', r.step, r.sig, n, md5(d); end if;
    d := replace(d, r.a, r.b);
  end loop;
  execute d;
end $one$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<

commit;
