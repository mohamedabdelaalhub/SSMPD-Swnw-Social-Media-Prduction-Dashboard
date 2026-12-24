-- «سوّيها» for «الفلوس اتسلمت في وردية حد تاني» on a shift that was already handed over (the feature of 20261217600000, owner 2026-12-17).
-- That file calls clinic_finance.cross_shift_collect_settle(request) when it is installed; it never was, so «سوّيها» could only refuse.
-- What it does, for ONE request the shift's own cashier confirmed: the cash she handed over above her receipts was this patient's money, so
--   Dr the drawer of HER shift / Cr 1122 for the request's amount, on her finance shift, plus the receipt and its allocation on the visit.
-- Her drawer's book, short by the unrecorded receipt, comes back up. No other shift, no safe and no income account moves. The entries carry
-- the day they are posted, not the day of the shift.
-- Refused (nothing written): not an accounts reviewer, or the presser / the cashier herself; a request that is not «confirmed_closed»; a
-- shift still open; no surplus case on it; the case has a settlement waiting or approved, or is a carried duplicate; an amount above what is
-- left of the surplus (the case less what was tied to it before, and never past the drawer's own book); a visit that does not owe it yet
-- (the service not done, or a package visit); a second press.
-- The cashier's «أيوه» alone still posts nothing: it goes to the accounts, who press «سوّيها».
-- NOTE — a new posting exemption for ended shifts: clinic_finance.ended_shift_entry_guard refuses entries on an ended shift except
-- hand-overs, case settlements and approved employee debts. This adds one more, and only for the journal rows this function has just written
-- for a settlement of that same shift (clinic_finance.cross_shift_ok). The case itself is not decided here.
-- Rollback: supabase/rollbacks/20261223237000_cross_shift_settle.rollback.sql — live dry-run: tests/cross-shift-settle-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.cross_shift_settlements') is not null or to_regprocedure('clinic_finance.cross_shift_collect_settle(uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.cross_shift_collects') is null or to_regprocedure('clinic_reception.cross_shift_accounts()') is null
     or to_regprocedure('clinic_finance.case_settle_amount(uuid)') is null or to_regprocedure('clinic_finance.ended_shift_entry_guard()') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'cash_cases' and column_name = 'carried_duplicate') then
    raise exception 'طبّق «الفلوس اتسلمت في وردية حد تاني» وتسوية فروق الخزن الأول'; end if;
end $$;

-- one row per request: the second press stops here, and the surplus already used is counted from here
create table clinic_finance.cross_shift_settlements(
  request_id uuid primary key references clinic_reception.cross_shift_collects(id),
  case_id uuid not null references clinic_finance.cash_cases(id),
  shift_id uuid not null references clinic_finance.shifts(id),
  payment_id uuid references clinic_reception.payments(id),
  amount numeric(14,2) not null check (amount > 0),
  actor_id uuid not null references public.admins(id),
  created_at timestamptz not null default now());
create index cross_shift_settlements_case on clinic_finance.cross_shift_settlements(case_id);
alter table clinic_finance.cross_shift_settlements enable row level security;
revoke all on clinic_finance.cross_shift_settlements from public, anon, authenticated;
create table clinic_finance.cross_shift_settle_saved_defs(name text primary key, def text not null);
alter table clinic_finance.cross_shift_settle_saved_defs enable row level security;
revoke all on clinic_finance.cross_shift_settle_saved_defs from public, anon, authenticated;

-- the ONLY door through the ended-shift guard for this feature: a journal row of this settlement, not mirrored yet, on the settled shift
create function clinic_finance.cross_shift_ok(p_source text, p_journal uuid, p_shift uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select p_source in ('reception_invoice_payment', 'reception_invoice_payment_multi') and exists (
    select 1 from clinic_reception.journal j join clinic_finance.cross_shift_settlements x on x.request_id::text = j.dimensions->>'cross_shift_request'
     where j.id = p_journal and j.finance_entry_id is null and 'reception_' || j.source = p_source
       and x.shift_id = p_shift and x.payment_id::text = j.dimensions->>'payment_id')
$$;
revoke all on function clinic_finance.cross_shift_ok(text, uuid, uuid) from public, anon, authenticated;

do $$
declare d text := pg_get_functiondef('clinic_finance.ended_shift_entry_guard()'::regprocedure);
  a constant text := $a$new.source not in('treasury_transfer_out','treasury_binding','cash_case_settlement')$a$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في ended_shift_entry_guard مش موجودة مرة واحدة (md5 %)', md5(d); end if;
  insert into clinic_finance.cross_shift_settle_saved_defs values ('ended_shift_entry_guard', d);
  execute replace(d, a, a || ' and not clinic_finance.cross_shift_ok(new.source,new.source_id,new.shift_id)');
end $$;

create function clinic_finance.cross_shift_collect_settle(p_request uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r clinic_reception.cross_shift_collects%rowtype; rs clinic_reception.shifts%rowtype;
  fs clinic_finance.shifts%rowtype; k clinic_finance.cash_cases%rowtype; i clinic_reception.invoices%rowtype;
  room numeric; owed numeric; rest numeric; part numeric; n int; pay uuid; al uuid; j uuid; e uuid; src text; ids uuid[] := '{}';
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  if not (me in (select clinic_reception.cross_shift_accounts()) or public.has_role('super_admin') or public.has_role('general_manager')) then
    raise exception 'التسوية على وردية اتسلّمت للحسابات بس' using errcode = '42501'; end if;
  perform clinic_finance.lock_day();
  select * into r from clinic_reception.cross_shift_collects where id = p_request for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  if me in (r.presser_id, r.target_cashier_id) then raise exception 'التسوية لازم من شخص غير اللي قدّم الطلب وغير صاحبة الوردية' using errcode = '42501'; end if;
  if exists (select 1 from clinic_finance.cross_shift_settlements where request_id = r.id) then raise exception 'الطلب ده اتسوّى قبل كده'; end if;
  if r.status <> 'confirmed_closed' then raise exception 'التسوية بعد ما صاحبة الوردية تقول «أيوه استلمتها» بس'; end if;
  if not exists (select 1 from clinic_reception.workspaces where id = r.workspace_id and mode = 'live') then raise exception 'التسوية للشغل الفعلي بس'; end if;
  select * into rs from clinic_reception.shifts where id = r.target_shift_id and workspace_id = r.workspace_id;
  select * into fs from clinic_finance.shifts where id = rs.finance_shift_id;
  if fs.id is null then raise exception 'الوردية مش مربوطة بخزينة'; end if;
  if rs.status = 'open' or fs.status = 'open' then raise exception 'الوردية لسه ما اتقفلتش — استنى استلام فلوسها الأول'; end if;

  select * into k from clinic_finance.cash_cases where shift_id = fs.id for update;
  if k.id is null or k.difference <= 0 then raise exception 'الوردية دي مفيهاش زيادة تتسوّى منها'; end if;
  if k.carried_duplicate or k.settle_status in ('pending', 'approved') then raise exception 'زيادة الوردية دي عليها تسوية بالفعل — راجعها الأول'; end if;
  room := greatest(0, least(k.difference - coalesce((select sum(x.amount) from clinic_finance.cross_shift_settlements x where x.case_id = k.id), 0),
                            coalesce(clinic_finance.case_settle_amount(k.id), 0)));
  if r.amount > room then raise exception 'المبلغ % ج أكبر من اللي فاضل من زيادة الوردية (% ج)', r.amount, round(room, 2); end if;

  -- the visit must owe it on real invoices (locked before any money row)
  perform 1 from clinic_reception.invoices where visit_id = r.visit_id and workspace_id = r.workspace_id order by id for update;
  select coalesce(sum(z.due), 0), count(*) into owed, n from (select clinic_reception.due(v.id) due from clinic_reception.invoices v
    where v.visit_id = r.visit_id and v.workspace_id = r.workspace_id and v.package_id is null) z where z.due > 0;
  if r.amount > owed then raise exception 'المطلوب على فواتير الزيارة % ج بس — نفّذ الخدمة الأول وبعدين سوّي', round(owed, 2); end if;

  insert into clinic_reception.payments(workspace_id, patient_id, method, shift_id, amount, reference, created_by, note)
    values (r.workspace_id, r.patient_id, 'cash', rs.id, r.amount, 'وردية-' || left(r.id::text, 8), r.target_cashier_id,
            'اتحصلت في وردية اتسلّمت — سوّتها الحسابات') returning id into pay;
  insert into clinic_finance.cross_shift_settlements(request_id, case_id, shift_id, payment_id, amount, actor_id) values (r.id, k.id, fs.id, pay, r.amount, me);
  rest := r.amount;
  for i in select v.* from clinic_reception.invoices v where v.visit_id = r.visit_id and v.workspace_id = r.workspace_id and v.package_id is null
            order by v.created_at, v.id loop
    exit when rest <= 0;
    part := least(rest, clinic_reception.due(i.id));
    continue when part <= 0;
    insert into clinic_reception.allocations(workspace_id, invoice_id, payment_id, source, amount) values (r.workspace_id, i.id, pay, 'payment', part) returning id into al;
    -- the same two sources the normal collect uses, so receipts, statements and reports read it as a collection
    src := case when n = 1 then 'invoice_payment' else 'invoice_payment_multi' end;
    insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions, actor_id)
      values (r.workspace_id, src, case when n = 1 then pay else al end, 'تحصيل اتسلّم في وردية سابقة', jsonb_build_object('patient_id', i.patient_id, 'payment_id', pay,
        'invoice_id', i.id, 'shift_id', rs.id, 'register_id', rs.register_id, 'cross_shift_request', r.id, 'cash_case', k.id), me) returning id into j;
    insert into clinic_reception.journal_lines values (j, '1111', part, 0), (j, '1122', 0, part);
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
      values ('reception_' || src, j, 'تحصيل اتسلّم في وردية سابقة', fs.id, me) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit)
      values (e, clinic_reception.account('1111'), part, 0), (e, clinic_reception.account('1122'), 0, part);
    update clinic_reception.journal set finance_entry_id = e where id = j;
    ids := ids || e; rest := rest - part;
  end loop;
  if rest <> 0 then raise exception 'المبلغ ما اتوزعش على فواتير الزيارة'; end if;

  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cross_shift_settled', k.id,
    jsonb_build_object('request_id', r.id, 'shift_id', fs.id, 'payment_id', pay, 'entries', to_jsonb(ids), 'amount', r.amount, 'surplus_left', room - r.amount));
  return jsonb_build_object('case_id', k.id, 'payment_id', pay, 'receipt_no', (select receipt_no from clinic_reception.payments where id = pay),
    'entries', to_jsonb(ids), 'amount', r.amount, 'surplus_left', room - r.amount);
end $$;
revoke all on function clinic_finance.cross_shift_collect_settle(uuid) from public, anon, authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
