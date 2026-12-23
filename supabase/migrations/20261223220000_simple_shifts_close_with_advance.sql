-- Simple shifts, step 9 (owner 2026-12-23, answer «أ»): the 04:00 close no longer waits for pre-service cash. The shift closes and that cash stays on the cashier's name.
-- Pre-service cash («تحصيل قبل إجراء الخدمة», 20261214180000) is in no drawer and no ledger account, so closing moves nothing: the pending holds are not touched.
--   1. pre_service_shift_guard()  lets go of ONE case: the automatic close (the 04:00 job, or the same close at the person's next payment). Every other close is still refused
--      while the cash is in hand: «سلّمت الفلوس», today's close, ending a shift. The reception copy of a shift now follows a finance shift that has ALREADY closed: the copy is
--      synced later, in somebody else's transaction, so refusing there would stop the reception screen for everyone.
--   2. pre_service_holds_convert()  only while simple shifts are ON: when the holder has no open shift, theirs opens by itself (as at a payment) and the receipt goes on it.
--      Before, a visit that ended after 04:00 said «افتح ورديتك». If it can't open (no drawer), the answer is still that sentence and the cash stays pending.
--   3. clinic_finance_hand_in('state')  adds advance {amount, count, carried}: the caller's OWN pre-service cash, so the late count says what not to count. null when there is none.
--   4. clinic_finance_money_holders('list')  adds advances [{name, amount, count, at}]: that cash after its shift closed, by name. Outside the total and never «late»:
--      it does not go to the branch safe, it goes back to the patient or becomes a receipt.
-- No count, no difference, no ledger entry, no job. The switch stays as it is. An opening balance waiting for approval still keeps a shift open.
-- Each live body is patched at one anchor found exactly once, otherwise nothing is applied; the old bodies are kept in clinic_finance.advance_saved_defs.
-- Rollback: supabase/rollbacks/20261223220000_simple_shifts_close_with_advance.rollback.sql — live dry-run: tests/simple-shifts-advance-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.advance_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.simple_shift_auto_close(uuid)') is null or to_regprocedure('public.clinic_finance_money_holders(text,jsonb)') is null then
    raise exception 'طبّق ملفات الورديات البسيطة (20261223170000 و20261223180000) الأول'; end if;
  if to_regprocedure('clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)') is null or to_regprocedure('clinic_reception.pre_service_shift_guard()') is null then
    raise exception 'طبّق كاش قبل الخدمة (20261214180000) الأول'; end if;
end $$;

create table clinic_finance.advance_saved_defs (sig text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.advance_saved_defs enable row level security;
revoke all on clinic_finance.advance_saved_defs from public, anon, authenticated;

-- pending pre-service cash whose shift has closed: it is on a name, not on a shift
create function clinic_finance.advance_carried() returns table(hold_id uuid, holder uuid, amount numeric, branch_id uuid, closed_at timestamptz)
language sql stable security definer set search_path = pg_catalog, public as $$
  select h.id, h.holder_id, h.amount, coalesce(h.branch_id, f.branch_id), coalesce(f.closed_at, f.ended_at)
    from clinic_reception.pre_service_holds h join clinic_reception.shifts r on r.id = h.holder_shift_id join clinic_finance.shifts f on f.id = r.finance_shift_id
   where h.status = 'pending' and f.status <> 'open'
$$;
revoke all on function clinic_finance.advance_carried() from public, anon, authenticated;

create function clinic_finance.advance_mine(p_admin uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when count(*) > 0 then jsonb_build_object('amount', sum(h.amount), 'count', count(*),
           'carried', coalesce((select sum(c.amount) from clinic_finance.advance_carried() c where c.holder = p_admin), 0)) end
    from clinic_reception.pre_service_holds h where h.holder_id = p_admin and h.status = 'pending'
$$;
revoke all on function clinic_finance.advance_mine(uuid) from public, anon, authenticated;

create function clinic_finance.advance_list() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('name', clinic_finance.hand_in_name(g.holder), 'amount', g.amt, 'count', g.n, 'at', g.at) order by g.at, g.holder), '[]'::jsonb)
    from (select c.holder, sum(c.amount) amt, count(*) n, min(c.closed_at) at from clinic_finance.advance_carried() c
           where clinic_finance.branch_visible(c.branch_id) group by c.holder) g
$$;
revoke all on function clinic_finance.advance_list() from public, anon, authenticated;

-- the holder's own shift, opened if needed, with its reception copy. An empty row when it can't open: the caller then answers as before
create function clinic_reception.advance_shift(p_workspace uuid) returns clinic_reception.shifts
language plpgsql security definer set search_path = pg_catalog, public as $$
declare s clinic_reception.shifts%rowtype; f uuid;
begin
  f := (public.clinic_finance_shift_ensure(gen_random_uuid())->>'shift_id')::uuid;
  perform clinic_reception.sync_native_links(p_workspace);
  select * into s from clinic_reception.shifts where workspace_id = p_workspace and finance_shift_id = f and status = 'open';
  return s;
exception when lock_not_available or deadlock_detected or query_canceled then raise;
  when others then return null;
end $$;
revoke all on function clinic_reception.advance_shift(uuid) from public, anon, authenticated;

do $$
declare x record; d text; n int;
begin
  for x in select * from (values
    ('clinic_reception.pre_service_shift_guard()',
     $a$  if v_n > 0 then
$a$,
     $b$  -- 20261223220000: the automatic close leaves this cash on the person's name; the reception copy follows a finance shift that already closed
  if v_n > 0 and tg_table_schema = 'clinic_finance' and current_setting('clinic_finance.auto_close_shift', true) = to_jsonb(new)->>'id' then return new; end if;
  if v_n > 0 and tg_table_schema = 'clinic_reception' and exists (select 1 from clinic_finance.shifts f where f.id::text = to_jsonb(new)->>'finance_shift_id' and f.status <> 'open') then return new; end if;
  if v_n > 0 then
$b$),
    ('clinic_finance.simple_shift_auto_close(uuid)',
     $a$    update clinic_finance.shifts set status = 'submitted', ended_at = at_,$a$,
     $b$    perform set_config('clinic_finance.auto_close_shift', s.id::text, true);   -- 20261223220000: pre-service cash stays on the person's name
    update clinic_finance.shifts set status = 'submitted', ended_at = at_,$b$),
    ('clinic_finance.simple_shift_auto_close(uuid)',
     $a$    insert into clinic_finance.audit(actor, action, entity_id, detail) values (s.cashier_id, 'shift_auto_closed', s.id, jsonb_build_object('auto', true,$a$,
     $b$    perform set_config('clinic_finance.auto_close_shift', '', true);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (s.cashier_id, 'shift_auto_closed', s.id, jsonb_build_object('advance', clinic_reception.holds_of(s.cashier_id), 'auto', true,$b$),
    ('clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)',
     $a$    if v_sh.id is null then return jsonb_build_object('converted', 0, 'held', v_sum, 'reason', 'no_shift',$a$,
     $b$    -- 20261223220000: after the automatic close the holder's next shift opens by itself, as at a payment
    if clinic_finance.simple_shifts_on() and (v_sh.id is null or exists (select 1 from clinic_finance.shifts f where f.id = v_sh.finance_shift_id and (f.status <> 'open' or f.ended_at is not null))) then
      v_sh := clinic_reception.advance_shift(p_workspace); end if;
    if v_sh.id is null then return jsonb_build_object('converted', 0, 'held', v_sum, 'reason', 'no_shift',$b$),
    ('public.clinic_finance_hand_in(text,jsonb,uuid)',
     $a$    v := v || jsonb_build_object('uncounted',$a$,
     $b$    v := v || jsonb_build_object('advance', clinic_finance.advance_mine(me), 'uncounted',$b$),
    ('public.clinic_finance_money_holders(text,jsonb)',
     $a$      'differences', (select count(*) from clinic_finance.cash_cases k$a$,
     $b$      'advances', clinic_finance.advance_list(),
      'differences', (select count(*) from clinic_finance.cash_cases k$b$)) t(sig, a, b)
  loop
    d := pg_get_functiondef(x.sig::regprocedure);
    n := (length(d) - length(replace(d, x.a, ''))) / length(x.a);
    if n <> 1 then raise exception 'anchor for % found % times: the live body changed, nothing applied', x.sig, n; end if;
    insert into clinic_finance.advance_saved_defs(sig, def) values (x.sig, d) on conflict (sig) do nothing;
    execute replace(d, x.a, x.b);
  end loop;
end $$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
