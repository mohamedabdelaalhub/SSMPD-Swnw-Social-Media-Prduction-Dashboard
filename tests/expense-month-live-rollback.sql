-- Live dry-run of 20270101500000_expense_month («عن شهر» / «يتخصم من إيراد شهر») — ONE transaction ending in ROLLBACK: nothing is kept.
-- Actors are THROWAWAY rows (@invalid.test): a maker and a checker (super_admin) and a page_manager. Every amount is compared with the same month read
-- before, so real entries do not matter; only differences are printed. Checks: an old page (no months) · last month · several months · the approver changes the
-- month · salary in its month · depreciation untouched sources · the cash figures do not move · closed month · closing waits · the rollback (verbatim).
begin;
set local statement_timeout = '60s';
create temp table em_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table em_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare mku uuid := gen_random_uuid(); cku uuid := gen_random_uuid(); pgu uuid := gen_random_uuid(); cur date := date_trunc('month', clinic_reception.business_day(now()))::date;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'em-dryrun-' || left(u::text, 8) || '@invalid.test', now(), now() from unnest(array[mku, cku, pgu]) u;
  insert into public.admins(user_id, email, name, role, active) values
    (mku, 'em-dryrun-' || left(mku::text, 8) || '@invalid.test', 'تجربة طالب صرف (rollback)', 'super_admin', true),
    (cku, 'em-dryrun-' || left(cku::text, 8) || '@invalid.test', 'تجربة معتمد صرف (rollback)', 'super_admin', true),
    (pgu, 'em-dryrun-' || left(pgu::text, 8) || '@invalid.test', 'تجربة صفحات (rollback)', 'page_manager', true);
  insert into em_ctx values ('mk', mku), ('ck', cku), ('pg', pgu), ('m0', cur), ('m1', (cur - interval '1 month')::date), ('m2', (cur - interval '2 months')::date), ('n1', (cur + interval '1 month')::date),
    ('post_md5', md5(pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure))),
    ('trg', (select md5(string_agg(tgrelid::regclass::text || tgname || pg_get_triggerdef(oid), '|' order by tgrelid, tgname)) from pg_trigger where not tgisinternal and tgrelid in
       ('clinic_finance.entries'::regclass, 'clinic_finance.requests'::regclass, 'clinic_finance.business_requests'::regclass, 'clinic_finance.periods'::regclass)));
  insert into em_res(chk, ok, detail) values ('00 throwaway maker / checker / page_manager (rolled back)', true, '');
end $pre$;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.expense_months') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.report_gl(uuid)') is null or to_regprocedure('public.report_allowed(text)') is null or to_regprocedure('public.can_see_branch(uuid)') is null
     or to_regprocedure('clinic_reception.business_day(timestamptz)') is null or to_regprocedure('public.hr_payroll_prepare(uuid,date,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_finance_review_request(uuid,boolean,text)') is null or to_regprocedure('public.clinic_finance_business_command(text,jsonb,uuid)') is null
     or not exists (select 1 from pg_trigger where tgrelid = 'clinic_finance.entries'::regclass and tgname = 'ab_stamp_business_date') then
    raise exception 'مكونات الحسابات أو التقارير ناقصة'; end if;
  if exists (select 1 from clinic_finance.accounts where code in ('1144', '2136')) then raise exception 'الحساب 1144 أو 2136 مستخدم — لم يُطبَّق أي شيء'; end if;
end $$;

insert into clinic_finance.accounts(code, name, kind) values ('1144', 'مصروفات مدفوعة مقدمًا', 'asset'), ('2136', 'مصروفات مستحقة', 'liability');
insert into clinic_finance.account_config(code, is_system) values ('1144', true), ('2136', true);

-- what was decided by the approver, or by the HR payroll screen; what the requester chose is in the request itself
create table clinic_finance.expense_month_choices(
  source text not null check (source in ('request', 'business')),
  request_id uuid not null,
  month_for date not null check (extract(day from month_for) = 1),
  month_to date check (extract(day from month_to) = 1 and month_to > month_for),
  month_charge date check (extract(day from month_charge) = 1),
  chosen_by uuid not null references public.admins(id),
  chosen_at timestamptz not null default now(),
  primary key (source, request_id),
  check ((month_to is null) <> (month_charge is null)));
-- one row per month that carries a part of a paid expense outside the month of payment
create table clinic_finance.expense_months(
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references clinic_finance.requests(id),
  month date not null check (extract(day from month) = 1),
  day date not null,
  pay_day date not null,
  amount numeric(14,2) not null check (amount > 0),
  account text not null references clinic_finance.accounts(code),
  created_at timestamptz not null default now(),
  unique (request_id, month),
  check (date_trunc('month', day) = month and date_trunc('month', pay_day) <> month));
alter table clinic_finance.expense_month_choices enable row level security;
alter table clinic_finance.expense_months enable row level security;
revoke all on clinic_finance.expense_month_choices, clinic_finance.expense_months from public, anon, authenticated;

create function clinic_finance.month_label(p date) returns text language sql immutable set search_path = pg_catalog as $$
  select (array['يناير','فبراير','مارس','أبريل','مايو','يونيو','يوليو','أغسطس','سبتمبر','أكتوبر','نوفمبر','ديسمبر'])[extract(month from p)::int] || ' ' || extract(year from p)::int $$;

-- 'YYYY-MM' or 'YYYY-MM-01' → the first day of the month; anything else is refused
create function clinic_finance.month_parse(p text) returns date language plpgsql immutable set search_path = pg_catalog as $$
begin
  p := nullif(btrim(coalesce(p, '')), '');
  if p is null then return null; end if;
  if p !~ '^20\d\d-(0[1-9]|1[0-2])(-01)?$' then raise exception 'الشهر مش مكتوب صح'; end if;
  return (left(p, 7) || '-01')::date;
end $$;

-- the day that carries a month, seen from the day of the operation. Same month: that day itself. null = the month is closed.
create function clinic_finance.charge_day(p_month date, p_day date) returns date language sql stable security definer set search_path = pg_catalog, public as $$
  select case when p_month = date_trunc('month', p_day)::date then p_day
              when d.x <= (select max(closed_through) from clinic_finance.periods) then null else d.x end
    from (select case when p_month < p_day then (p_month + interval '1 month')::date - 1 else p_month end x) d $$;

create function clinic_finance.charge_check(p_for date, p_to date, p_charge date) returns void language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare today date := clinic_reception.business_day(now()); cur date := date_trunc('month', today)::date; m date;
begin
  if p_for is null then raise exception 'اختار المصروف ده عن شهر إيه'; end if;
  if p_for not between cur - interval '12 months' and cur + interval '12 months' then raise exception 'الشهر بعيد. اختار شهر في حدود سنة'; end if;
  if p_to is not null then
    if p_charge is not null then raise exception 'الدفعة اللي لكذا شهر بتتقسم عليهم، فمش هينفع تختار لها شهر واحد'; end if;
    if p_to <= p_for or p_to > p_for + interval '11 months' then raise exception 'راجع الشهور: من شهر لحد شهر بعده، وبحد أقصى 12 شهر'; end if;
  elsif p_charge is null then raise exception 'اختار هيتخصم من إيراد شهر إيه';
  elsif p_charge not between cur - interval '12 months' and cur + interval '12 months' then raise exception 'الشهر بعيد. اختار شهر في حدود سنة'; end if;
  for m in select generate_series(coalesce(p_charge, p_for), coalesce(p_to, p_charge), interval '1 month')::date loop
    if clinic_finance.charge_day(m, today) is null then raise exception 'حسابات % اتقفلت. اختار شهر مفتوح', clinic_finance.month_label(m) using hint = 'month_closed'; end if;
  end loop;
end $$;

-- the months of a request as they stand: the approver's, then the requester's, then its own month (payroll, depreciation, recurring template: explicit = false)
create function clinic_finance.charge_plan(p_source text, p_id uuid, out month_for date, out month_to date, out month_charge date, out explicit boolean)
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare k text; x jsonb;
begin
  explicit := false;
  if p_source = 'request' then select r.kind, r.payload into k, x from clinic_finance.requests r where r.id = p_id; if k is distinct from 'general_expense' then return; end if;
  else select r.kind, r.payload into k, x from clinic_finance.business_requests r where r.id = p_id; if k is null or k not in ('payroll', 'depreciation') then return; end if; end if;
  select c.month_for, c.month_to, c.month_charge, true into month_for, month_to, month_charge, explicit
    from clinic_finance.expense_month_choices c where c.source = p_source and c.request_id = p_id;
  if found then return; end if;
  explicit := coalesce(x->>'month_charge', x->>'month_to', case when p_source = 'request' then x->>'month_for' end, '') <> '' and k <> 'depreciation';
  month_for := clinic_finance.month_parse(coalesce(case when p_source = 'request' then nullif(x->>'month_for', '') end, left(x->>'month', 7)));
  if explicit then month_to := clinic_finance.month_parse(x->>'month_to'); month_charge := clinic_finance.month_parse(x->>'month_charge'); end if;
  if month_to is null then month_charge := coalesce(month_charge, month_for); end if;
end $$;

-- the equal shares; a share of 0 (a few piastres on many months) is left to the last month
create function clinic_finance.charge_shares(p_amount numeric, p_for date, p_to date, p_charge date) returns table(month date, amount numeric)
language sql immutable set search_path = pg_catalog as $$
  select s.m, s.a from (
    select g::date m, case when p_to is null then p_amount when g::date = p_to then p_amount - trunc(p_amount / n.n, 2) * (n.n - 1) else trunc(p_amount / n.n, 2) end a
      from generate_series(coalesce(p_charge, p_for), coalesce(p_to, p_charge), interval '1 month') g,
           (select ((extract(year from p_to) - extract(year from p_for)) * 12 + extract(month from p_to) - extract(month from p_for) + 1)::int n) n) s
   where s.a > 0 order by 1 $$;

-- a request with wrong months is refused when it is sent, not at the approval
create function clinic_finance.charge_request_check() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare p record;
begin
  select * into p from clinic_finance.charge_plan(tg_argv[0], new.id);
  if p.explicit then perform clinic_finance.charge_check(p.month_for, p.month_to, p.month_charge); end if;
  return null;
end $$;
create trigger charge_month_check after insert on clinic_finance.requests for each row when (new.kind = 'general_expense') execute function clinic_finance.charge_request_check('request');
create trigger charge_month_check after insert on clinic_finance.business_requests for each row when (new.kind = 'payroll') execute function clinic_finance.charge_request_check('business');

-- the day of the profit entries: runs after ab_stamp_business_date, only for the sources below
create function clinic_finance.charge_entry_day() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare p record; d date;
begin
  if new.source in ('expense_month', 'expense_month_out') then
    select case new.source when 'expense_month' then x.day else x.pay_day end into strict d from clinic_finance.expense_months x where x.id = new.source_id;
    new.business_date := d; return new;
  end if;
  select * into p from clinic_finance.charge_plan('business', new.source_id);
  if p.month_charge is null then return new; end if;
  d := clinic_finance.charge_day(p.month_charge, new.business_date);
  if d is null and p.explicit then raise exception 'حسابات % اتقفلت. اختار شهر مفتوح', clinic_finance.month_label(p.month_charge) using hint = 'month_closed'; end if;
  new.business_date := coalesce(d, new.business_date);
  return new;
end $$;
create trigger ac_charge_month before insert on clinic_finance.entries for each row
  when (new.source in ('expense_month', 'expense_month_out', 'payroll_gross', 'payroll_attendance_deduction', 'depreciation')) execute function clinic_finance.charge_entry_day();

-- an approved general expense, whatever screen approved it
create function clinic_finance.charge_request_post() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare p record; e clinic_finance.entries%rowtype; acc text; s record; d date; x uuid; v uuid; bridge text;
begin
  select * into p from clinic_finance.charge_plan('request', new.id);
  if p.month_for is null then return null; end if;
  select * into e from clinic_finance.entries where source = 'general_expense' and source_id = new.id;
  if not found then return null; end if;
  select l.account into strict acc from clinic_finance.lines l where l.entry_id = e.id and l.debit > 0;
  for s in select * from clinic_finance.charge_shares(new.amount, p.month_for, p.month_to, p.month_charge) loop
    continue when s.month = date_trunc('month', e.business_date)::date;
    d := clinic_finance.charge_day(s.month, e.business_date);
    if d is null then
      if p.explicit then raise exception 'حسابات % اتقفلت. اختار شهر مفتوح', clinic_finance.month_label(s.month) using hint = 'month_closed'; end if;
      continue;
    end if;
    bridge := case when d < e.business_date then '2136' else '1144' end;
    insert into clinic_finance.expense_months(request_id, month, day, pay_day, amount, account) values (new.id, s.month, d, e.business_date, s.amount, acc) returning id into x;
    insert into clinic_finance.entries(source, source_id, description, branch_id, created_by)
      values ('expense_month_out', x, left('اتحسب على ' || clinic_finance.month_label(s.month) || ': ' || new.reason, 1000), e.branch_id, e.created_by) returning id into v;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (v, bridge, s.amount, 0), (v, acc, 0, s.amount);
    insert into clinic_finance.entries(source, source_id, description, branch_id, created_by)
      values ('expense_month', x, left('مصروف ' || clinic_finance.month_label(s.month) || ' (اتدفع ' || e.business_date || '): ' || new.reason, 1000), e.branch_id, e.created_by) returning id into v;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (v, acc, s.amount, 0), (v, bridge, 0, s.amount);
  end loop;
  return null;
end $$;
create trigger charge_month_post after update of status on clinic_finance.requests for each row
  when (new.kind = 'general_expense' and old.status = 'pending' and new.status = 'approved') execute function clinic_finance.charge_request_post();

create function clinic_finance.charge_blocks_close() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare m date;
begin
  select least(c.month_charge, c.month_for) into m from (
    select p.month_charge, case when p.month_charge is null then p.month_for end month_for from clinic_finance.requests r, clinic_finance.charge_plan('request', r.id) p
     where r.status = 'pending' and r.kind = 'general_expense'
    union all
    select p.month_charge, null from clinic_finance.business_requests r, clinic_finance.charge_plan('business', r.id) p where r.status = 'pending' and r.kind in ('payroll', 'depreciation')) c
   where (least(c.month_charge, c.month_for) + interval '1 month')::date - 1 <= new.closed_through order by 1 limit 1;
  if m is not null then raise exception 'فيه مصروف أو مرتب مستني الاعتماد وهيتخصم من %. اعتمده أو ارفضه قبل الإقفال', clinic_finance.month_label(m); end if;
  if exists (select 1 from clinic_finance.depreciation_batches b where b.status = 'pending' and (b.month + interval '1 month')::date - 1 <= new.closed_through) then
    raise exception 'فيه إهلاك شهر مستني الاعتماد. اعتمده أو ارفضه قبل الإقفال'; end if;
  return new;
end $$;
create trigger charge_month_blocks_close before insert on clinic_finance.periods for each row execute function clinic_finance.charge_blocks_close();

create function public.clinic_finance_charge_month(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; src text := coalesce(p->>'source', 'request'); rid uuid := clinic_finance.try_uuid(p->>'id'); tok uuid := clinic_finance.try_uuid(p->>'token');
  k text; st text; br uuid; who uuid; amt numeric; eff numeric; old record; mf date; mt date; mc date; asked boolean; ok boolean; today date := clinic_reception.business_day(now());
  closed date := (select max(closed_through) from clinic_finance.periods); months jsonb; why text; v uuid; f date; t date;
begin
  if jsonb_typeof(p) is distinct from 'object' then raise exception 'طلب غير صالح'; end if;

  if p_action in ('preview', 'review') then
    me := clinic_finance.require_access('review');
    if src not in ('request', 'business') then raise exception 'طلب غير صالح'; end if;
    if p_action = 'review' then perform clinic_finance.lock_day(); end if;
    if src = 'request' then
      select r.kind, r.status, r.branch_id, r.created_by, r.amount, r.amount into k, st, br, who, amt, eff from clinic_finance.requests r where r.id = rid and r.kind = 'general_expense';
    else
      select r.kind, r.status, r.branch_id, r.created_by, r.amount, r.amount - case when r.kind = 'payroll' then coalesce((r.payload->>'salary_deduction')::numeric, 0) else 0 end
        into k, st, br, who, amt, eff from clinic_finance.business_requests r where r.id = rid and r.kind in ('payroll', 'depreciation');
    end if;
    if k is null then raise exception 'الطلب غير موجود'; end if;
    if not public.can_see_branch(br) then raise exception 'الطلب ده تابع لفرع مش من فروعك' using errcode = '42501'; end if;
    select * into old from clinic_finance.charge_plan(src, rid);
    asked := coalesce(p->>'month_for', p->>'month_to', p->>'month_charge', '') <> '';
    mf := case when asked and src = 'request' then clinic_finance.month_parse(p->>'month_for') else old.month_for end;
    mt := case when asked then clinic_finance.month_parse(p->>'month_to') else old.month_to end;
    mc := case when asked then clinic_finance.month_parse(p->>'month_charge') else old.month_charge end;
    if asked and mt is null then mc := coalesce(mc, mf); end if;
    if asked and src = 'business' and mt is not null then raise exception 'المرتب عن شهر واحد'; end if;
    if asked and k = 'depreciation' then raise exception 'الإهلاك بيتحسب على شهره'; end if;
  end if;

  if p_action = 'preview' then
    -- what the approver reads before deciding: the profit of each charged month in the branch of the request, as in the income report
    if mf is not null and st = 'pending' then
      begin
        perform clinic_finance.charge_check(mf, mt, mc);
      exception when raise_exception then
        get stacked diagnostics why = message_text;
      end;
      if why is null and public.report_allowed('branch_pnl') then
        select jsonb_agg(jsonb_build_object('month', to_char(s.month, 'YYYY-MM'), 'before', round(coalesce(g.net, 0), 2), 'after', round(coalesce(g.net, 0) - s.amount, 2)) order by s.month) into months
          from clinic_finance.charge_shares(eff, mf, mt, mc) s
          left join (select date_trunc('month', day)::date m, sum(credit - debit) net from public.report_gl(br)
                      where in_branch and kind in ('income', 'expense') and day between coalesce(mc, mf) and (coalesce(mt, mc) + interval '1 month')::date - 1 group by 1) g on g.m = s.month;
      end if;
    end if;
    return jsonb_build_object('month_for', to_char(mf, 'YYYY-MM'), 'month_to', to_char(mt, 'YYYY-MM'), 'month_charge', to_char(mc, 'YYYY-MM'), 'kind', k, 'status', st, 'amount', amt,
      'now', to_char(today, 'YYYY-MM'), 'closed', closed, 'mine', who = me, 'problem', why, 'months', months);

  elsif p_action = 'review' then
    if jsonb_typeof(p->'approve') is distinct from 'boolean' then raise exception 'اختار اعتماد أو رفض'; end if;
    ok := (p->>'approve')::boolean;
    if ok and asked and st = 'pending' then
      perform clinic_finance.charge_check(mf, mt, mc);
      if (mf, mt, mc) is distinct from (old.month_for, old.month_to, old.month_charge) or not old.explicit then
        insert into clinic_finance.expense_month_choices(source, request_id, month_for, month_to, month_charge, chosen_by) values (src, rid, mf, mt, mc, me)
          on conflict (source, request_id) do update set month_for = excluded.month_for, month_to = excluded.month_to, month_charge = excluded.month_charge, chosen_by = excluded.chosen_by, chosen_at = now();
      end if;
      if (mf, mt, mc) is distinct from (old.month_for, old.month_to, old.month_charge) then
        insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'expense_month_changed', rid, jsonb_build_object('source', src,
          'from', jsonb_build_object('month_for', old.month_for, 'month_to', old.month_to, 'month_charge', old.month_charge), 'to', jsonb_build_object('month_for', mf, 'month_to', mt, 'month_charge', mc)));
      end if;
    end if;
    if src = 'request' then v := public.clinic_finance_review_request(rid, ok, p->>'note');
    else v := public.clinic_finance_business_command('review', jsonb_build_object('id', rid, 'approve', ok, 'note', p->>'note'), coalesce(tok, gen_random_uuid())); end if;
    return jsonb_build_object('id', v);

  elsif p_action = 'hr_payroll' then
    me := clinic_finance.require_access('create');
    if tok is null then raise exception 'رقم العملية ناقص'; end if;
    mf := clinic_finance.month_parse(left(p->>'month', 7)); mc := coalesce(clinic_finance.month_parse(p->>'month_charge'), mf);
    ok := exists (select 1 from clinic_finance.business_requests where created_by = me and token = tok);
    v := public.hr_payroll_prepare(clinic_finance.try_uuid(p->>'person'), mf, coalesce(p->'payload', '{}'), tok);
    if not ok then
      perform clinic_finance.charge_check(mf, null, mc);
      insert into clinic_finance.expense_month_choices(source, request_id, month_for, month_charge, chosen_by) values ('business', v, mf, mc, me);
    end if;
    return jsonb_build_object('id', v);

  elsif p_action = 'report' then
    -- two lines under the expenses of the income report: what was approved in another month and sits in this period, and the other way round
    perform public.report_require('branch_pnl');
    f := (p->>'from')::date; t := (p->>'to')::date; perform public.report_check_period(f, t);
    br := clinic_finance.try_uuid(p->>'branch');
    return (with g as (
        select g.day, clinic_reception.business_day(e.created_at) done, sum(g.debit - g.credit) a
          from public.report_gl(br) g join clinic_finance.entries e on e.id = g.entry_id
         where g.in_branch and g.kind = 'expense' and e.source in ('expense_month', 'payroll_gross', 'payroll_attendance_deduction', 'depreciation') group by 1, 2)
      select jsonb_build_object(
        'in', coalesce((select jsonb_agg(jsonb_build_object('month', m, 'amount', a) order by m) from (select to_char(done, 'YYYY-MM') m, sum(a) a from g
                 where day between f and t and done not between f and t group by 1) x where a <> 0), '[]'),
        'out', coalesce((select jsonb_agg(jsonb_build_object('month', m, 'amount', a) order by m) from (select to_char(day, 'YYYY-MM') m, sum(a) a from g
                 where done between f and t and day not between f and t group by 1) x where a <> 0), '[]')));
  end if;
  raise exception 'إجراء غير معروف';
end $$;

revoke all on function clinic_finance.month_label(date) from public, anon, authenticated;
revoke all on function clinic_finance.month_parse(text) from public, anon, authenticated;
revoke all on function clinic_finance.charge_day(date, date) from public, anon, authenticated;
revoke all on function clinic_finance.charge_check(date, date, date) from public, anon, authenticated;
revoke all on function clinic_finance.charge_plan(text, uuid) from public, anon, authenticated;
revoke all on function clinic_finance.charge_shares(numeric, date, date, date) from public, anon, authenticated;
revoke all on function clinic_finance.charge_request_check() from public, anon, authenticated;
revoke all on function clinic_finance.charge_entry_day() from public, anon, authenticated;
revoke all on function clinic_finance.charge_request_post() from public, anon, authenticated;
revoke all on function clinic_finance.charge_blocks_close() from public, anon, authenticated;
revoke all on function public.clinic_finance_charge_month(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_charge_month(text, jsonb) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
create function pg_temp.em_as(p_key text) returns void language plpgsql as $f$
declare u text := (select vv from em_ctx where kk = p_key);
begin perform set_config('request.jwt.claim.sub', u, true); perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true); end $f$;
create function pg_temp.em_net(p_key text) returns numeric language plpgsql as $f$
declare m date := (select vv::date from em_ctx where kk = p_key);
begin perform pg_temp.em_as('ck'); return (public.report_branch_pnl(m, (m + interval '1 month')::date - 1, null)#>>'{totals,net}')::numeric; end $f$;
create function pg_temp.em_cash() returns text language sql as $f$
  select coalesce(sum(l.debit - l.credit), 0)::text || '/' || count(*)::text from clinic_finance.lines l where l.account in ('1111', '1112') or l.account in (select code from clinic_finance.cash_accounts) $f$;
create function pg_temp.em_ask(p_amount numeric, p jsonb) returns uuid language plpgsql as $f$
begin perform pg_temp.em_as('mk');
  return public.clinic_finance_request(jsonb_build_object('kind', 'general_expense', 'category', 'rent', 'method', 'bank', 'amount', p_amount, 'reason', 'إيجار تجربة (rollback)', 'evidence', 'EM-DRY') || p, gen_random_uuid()); end $f$;
create function pg_temp.em_call(p_key text, p_action text, p jsonb) returns jsonb language plpgsql as $f$
begin perform pg_temp.em_as(p_key); return public.clinic_finance_charge_month(p_action, p); end $f$;
create function pg_temp.em_err(p_sql text) returns text language plpgsql as $f$
begin execute p_sql; return null; exception when others then return sqlerrm; end $f$;
do $chk$
declare m0 text := (select left(vv, 7) from em_ctx where kk = 'm0'); m1 text := (select left(vv, 7) from em_ctx where kk = 'm1'); m2 text := (select left(vv, 7) from em_ctx where kk = 'm2'); n1 text := (select left(vv, 7) from em_ctx where kk = 'n1');
  a numeric; b numeric; c numeric; d numeric; k0 text; r uuid; v jsonb; er text; con uuid; last1 date := (select vv::date - 1 from em_ctx where kk = 'm0'); cnt int;
begin
  -- an old page: no months, everything as before
  a := pg_temp.em_net('m0'); r := pg_temp.em_ask(101, '{}'); perform pg_temp.em_as('ck'); perform public.clinic_finance_review_request(r, true, 'تجربة');
  insert into em_res(chk, ok, detail) values ('01 no months = the month of the approval, one entry', pg_temp.em_net('m0') = a - 101 and not exists (select 1 from clinic_finance.expense_months where request_id = r), '');
  -- last month, approved on the old review button
  a := pg_temp.em_net('m0'); b := pg_temp.em_net('m1'); k0 := pg_temp.em_cash();
  r := pg_temp.em_ask(202, jsonb_build_object('month_for', m1, 'month_charge', m1)); perform pg_temp.em_as('ck'); perform public.clinic_finance_review_request(r, true, 'تجربة');
  insert into em_res(chk, ok, detail) values ('02 last month carries it, this month does not', pg_temp.em_net('m1') = b - 202 and pg_temp.em_net('m0') = a, '');
  insert into em_res(chk, ok, detail) values ('03 the money is on its real day, once', (select count(*) = 1 and bool_and(e.business_date = clinic_reception.business_day(now()))
    from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where l.account = '1112' and (e.source_id = r or e.source_id in (select id from clinic_finance.expense_months where request_id = r)))
    and split_part(pg_temp.em_cash(), '/', 2)::int = split_part(k0, '/', 2)::int + 1, '');
  insert into em_res(chk, ok, detail) select '04 accrued at the end of last month, 0 today', sum(l.credit - l.debit) filter (where e.business_date <= last1) = 202 and sum(l.credit - l.debit) = 0, ''
    from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where l.account = '2136';
  -- for last month, from the revenue of this one
  a := pg_temp.em_net('m0'); b := pg_temp.em_net('m1'); r := pg_temp.em_ask(303, jsonb_build_object('month_for', m1, 'month_charge', m0)); v := pg_temp.em_call('ck', 'preview', jsonb_build_object('id', r));
  insert into em_res(chk, ok, detail) values ('05 preview: the month, its profit before and after', v->>'month_for' = m1 and v->>'month_charge' = m0 and (v#>>'{months,0,before}')::numeric - (v#>>'{months,0,after}')::numeric = 303 and v->>'problem' is null, '');
  perform pg_temp.em_call('ck', 'review', jsonb_build_object('id', r, 'approve', true, 'note', 'تجربة'));
  insert into em_res(chk, ok, detail) values ('06 for last month, charged to this one', pg_temp.em_net('m0') = a - 303 and pg_temp.em_net('m1') = b, '');
  -- three months, piastres on the last one
  a := pg_temp.em_net('m0'); b := pg_temp.em_net('m1'); c := pg_temp.em_net('n1'); r := pg_temp.em_ask(100, jsonb_build_object('month_for', m1, 'month_to', n1));
  perform pg_temp.em_call('ck', 'review', jsonb_build_object('id', r, 'approve', true, 'note', 'تجربة'));
  insert into em_res(chk, ok, detail) values ('07 one payment for three months', pg_temp.em_net('m1') = b - 33.33 and pg_temp.em_net('m0') = a - 33.33 and pg_temp.em_net('n1') = c - 33.34, '');
  -- the approver changes the month
  a := pg_temp.em_net('m1'); b := pg_temp.em_net('m2'); r := pg_temp.em_ask(404, jsonb_build_object('month_for', m1, 'month_charge', m1));
  perform pg_temp.em_call('ck', 'review', jsonb_build_object('id', r, 'approve', true, 'note', 'تجربة', 'month_for', m1, 'month_charge', m2));
  insert into em_res(chk, ok, detail) values ('08 the approver changed it, and it is in the log', pg_temp.em_net('m2') = b - 404 and pg_temp.em_net('m1') = a and (select count(*) from clinic_finance.audit where action = 'expense_month_changed' and entity_id = r) = 1, '');
  r := pg_temp.em_ask(10, jsonb_build_object('month_for', m1)); er := pg_temp.em_err(format($q$select pg_temp.em_call('mk', 'review', '{"id":"%s","approve":true,"note":"تجربة","month_for":"%s","month_charge":"%s"}')$q$, r, m1, m2));
  insert into em_res(chk, ok, detail) values ('09 never your own request, and nothing is left behind', er like '%طلبك بنفسك%' and not exists (select 1 from clinic_finance.expense_month_choices where request_id = r), er);
  er := pg_temp.em_err(format($q$select pg_temp.em_call('pg', 'preview', '{"id":"%s"}')$q$, r)); insert into em_res(chk, ok, detail) values ('10 page_manager refused', er is not null, er);
  -- closing waits for the request above
  begin insert into clinic_finance.periods(closed_through, created_by) values (last1, (select id from public.admins where user_id = (select vv::uuid from em_ctx where kk = 'ck'))); raise exception 'not blocked'; exception when others then er := sqlerrm; end;
  insert into em_res(chk, ok, detail) values ('11 a waiting expense of the month stops its closing', er like '%مستني الاعتماد%', er);
  perform pg_temp.em_call('ck', 'review', jsonb_build_object('id', r, 'approve', false, 'note', 'تجربة رفض'));
  -- wrong months
  foreach er in array array['{"month_charge":"' || m1 || '"}', '{"month_for":"2026-13"}', '{"month_for":"2020-01"}', '{"month_for":"' || m1 || '","month_to":"' || m1 || '"}', '{"month_for":"' || m1 || '","month_to":"' || n1 || '","month_charge":"' || m1 || '"}'] loop
    insert into em_res(chk, ok, detail) values ('12 refused when sent: ' || er, pg_temp.em_err(format('select pg_temp.em_ask(5, %L)', er)) is not null, '');
  end loop;
  -- a salary: its own month without a choice, another month when chosen; the deduction from attendance goes with it, the tax stays today
  perform pg_temp.em_as('mk'); con := public.clinic_finance_business_command('request', jsonb_build_object('kind', 'employment', 'subject', 'EM-DRY-1', 'reference', 'EM-DRY-C', 'note', 'تجربة', 'employee_name', 'تجربة (rollback)', 'base', 1000, 'from', m2 || '-01', 'to', n1 || '-01'), gen_random_uuid());
  perform pg_temp.em_as('ck'); perform public.clinic_finance_business_command('review', jsonb_build_object('id', con, 'approve', true, 'note', 'تجربة'), gen_random_uuid());
  a := pg_temp.em_net('m0'); b := pg_temp.em_net('m1'); c := pg_temp.em_net('m2');
  perform pg_temp.em_as('mk'); r := public.clinic_finance_business_command('request', jsonb_build_object('kind', 'payroll', 'subject', 'EM-DRY-1', 'contract_id', con, 'month', m1 || '-01', 'salary_deduction', 50, 'tax', 20, 'reference', 'EM-DRY-P1', 'note', 'تجربة'), gen_random_uuid());
  perform pg_temp.em_as('ck'); perform public.clinic_finance_business_command('review', jsonb_build_object('id', r, 'approve', true, 'note', 'تجربة'), gen_random_uuid());
  insert into em_res(chk, ok, detail) values ('13 a salary goes to its own month', pg_temp.em_net('m1') = b - 950 and pg_temp.em_net('m0') = a and (select business_date from clinic_finance.entries where source = 'payroll_tax' and source_id = r) = clinic_reception.business_day(now()), '');
  perform pg_temp.em_as('mk'); r := public.clinic_finance_business_command('request', jsonb_build_object('kind', 'payroll', 'subject', 'EM-DRY-1', 'contract_id', con, 'month', m2 || '-01', 'month_charge', m0, 'reference', 'EM-DRY-P2', 'note', 'تجربة'), gen_random_uuid());
  perform pg_temp.em_call('ck', 'review', jsonb_build_object('source', 'business', 'id', r, 'approve', true, 'note', 'تجربة', 'token', gen_random_uuid()));
  insert into em_res(chk, ok, detail) values ('14 a salary charged to another month', pg_temp.em_net('m0') = a - 1000 and pg_temp.em_net('m2') = c, '');
  v := pg_temp.em_call('ck', 'report', jsonb_build_object('from', m1 || '-01', 'to', last1));
  insert into em_res(chk, ok, detail) values ('15 the report says what came from another month', exists (select 1 from jsonb_array_elements(v->'in') x where x->>'month' = m0 and (x->>'amount')::numeric >= 202 + 33.33 + 950), '');
  insert into em_res(chk, ok, detail) select '16 every new entry is balanced and in the branch of the payment', count(*) = 0, '' from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
    where e.source in ('expense_month', 'expense_month_out') group by e.id, e.branch_id, e.source_id having sum(l.debit) <> sum(l.credit) or e.branch_id <> (select q.branch_id from clinic_finance.requests q join clinic_finance.expense_months m on m.request_id = q.id where m.id = e.source_id)) x;
  insert into em_res(chk, ok, detail) select '17 the new tables: RLS on, no grants, write wall', bool_and(c2.relrowsecurity and not has_table_privilege('authenticated', c2.oid, 'select') and (to_regprocedure('public.ro_wall_attach()') is null or exists (select 1 from pg_trigger t where t.tgrelid = c2.oid and t.tgname = '_ro_wall'))), ''
    from pg_class c2 where c2.oid in ('clinic_finance.expense_months'::regclass, 'clinic_finance.expense_month_choices'::regclass);
  -- a closed month (only when nothing real waits in it)
  begin
    insert into clinic_finance.periods(closed_through, created_by) values (last1, (select id from public.admins where user_id = (select vv::uuid from em_ctx where kk = 'ck')));
    er := pg_temp.em_err(format('select pg_temp.em_ask(5, %L)', jsonb_build_object('month_for', m1))); insert into em_res(chk, ok, detail) values ('18 a closed month is refused', er like '%اتقفلت%', er);
  exception when others then insert into em_res(chk, ok, detail) values ('18 a closed month is refused (real requests wait in that month, so it could not be closed here)', sqlerrm like '%مستني الاعتماد%', sqlerrm); end;
  er := pg_temp.em_err($rbq$-- >>> rollback >>>
do $$ begin
  if to_regclass('clinic_finance.expense_months') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.expense_months) or exists (select 1 from clinic_finance.expense_month_choices) or exists (select 1 from clinic_finance.lines where account in ('1144', '2136')) then
    raise exception 'فيه مصروف اتحسب على شهر تاني — الرجوع ممنوع'; end if;
end $$;
drop function public.clinic_finance_charge_month(text, jsonb);
drop trigger charge_month_blocks_close on clinic_finance.periods;
drop trigger charge_month_post on clinic_finance.requests;
drop trigger charge_month_check on clinic_finance.requests;
drop trigger charge_month_check on clinic_finance.business_requests;
drop trigger ac_charge_month on clinic_finance.entries;
drop function clinic_finance.charge_blocks_close(), clinic_finance.charge_request_post(), clinic_finance.charge_entry_day(), clinic_finance.charge_request_check(),
  clinic_finance.charge_shares(numeric, date, date, date), clinic_finance.charge_plan(text, uuid), clinic_finance.charge_check(date, date, date), clinic_finance.charge_day(date, date),
  clinic_finance.month_parse(text), clinic_finance.month_label(date);
drop table clinic_finance.expense_months;
drop table clinic_finance.expense_month_choices;
delete from clinic_finance.account_config where code in ('1144', '2136');
delete from clinic_finance.accounts where code in ('1144', '2136');
$rbq$); insert into em_res(chk, ok, detail) values ('19 rollback refused while an expense sits in another month', er like '%الرجوع ممنوع%', er);
  delete from clinic_finance.lines where entry_id in (select id from clinic_finance.entries where source in ('expense_month', 'expense_month_out')); delete from clinic_finance.entries where source in ('expense_month', 'expense_month_out');
  delete from clinic_finance.expense_months; delete from clinic_finance.expense_month_choices;
  execute $rbq$-- >>> rollback >>>
do $$ begin
  if to_regclass('clinic_finance.expense_months') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.expense_months) or exists (select 1 from clinic_finance.expense_month_choices) or exists (select 1 from clinic_finance.lines where account in ('1144', '2136')) then
    raise exception 'فيه مصروف اتحسب على شهر تاني — الرجوع ممنوع'; end if;
end $$;
drop function public.clinic_finance_charge_month(text, jsonb);
drop trigger charge_month_blocks_close on clinic_finance.periods;
drop trigger charge_month_post on clinic_finance.requests;
drop trigger charge_month_check on clinic_finance.requests;
drop trigger charge_month_check on clinic_finance.business_requests;
drop trigger ac_charge_month on clinic_finance.entries;
drop function clinic_finance.charge_blocks_close(), clinic_finance.charge_request_post(), clinic_finance.charge_entry_day(), clinic_finance.charge_request_check(),
  clinic_finance.charge_shares(numeric, date, date, date), clinic_finance.charge_plan(text, uuid), clinic_finance.charge_check(date, date, date), clinic_finance.charge_day(date, date),
  clinic_finance.month_parse(text), clinic_finance.month_label(date);
drop table clinic_finance.expense_months;
drop table clinic_finance.expense_month_choices;
delete from clinic_finance.account_config where code in ('1144', '2136');
delete from clinic_finance.accounts where code in ('1144', '2136');
$rbq$;
  insert into em_res(chk, ok, detail) values ('20 rollback leaves the tables and triggers as they were', to_regclass('clinic_finance.expense_months') is null and to_regprocedure('public.clinic_finance_charge_month(text,jsonb)') is null
    and not exists (select 1 from clinic_finance.accounts where code in ('1144', '2136')) and md5(pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure)) = (select vv from em_ctx where kk = 'post_md5')
    and (select md5(string_agg(tgrelid::regclass::text || tgname || pg_get_triggerdef(oid), '|' order by tgrelid, tgname)) from pg_trigger where not tgisinternal and tgrelid in
       ('clinic_finance.entries'::regclass, 'clinic_finance.requests'::regclass, 'clinic_finance.business_requests'::regclass, 'clinic_finance.periods'::regclass)) = (select vv from em_ctx where kk = 'trg'), '');
end $chk$;
insert into em_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)), count(*) || ' checks' from em_res;
select n, chk, ok, detail from em_res order by n;
rollback;
