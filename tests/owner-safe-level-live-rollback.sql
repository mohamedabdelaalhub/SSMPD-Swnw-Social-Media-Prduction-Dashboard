-- LIVE dry-run of 20261224190000_owner_safe_level — everything ROLLS BACK. As postgres. No names, no amounts printed.
-- A throwaway owner login and a throwaway finance manager (@invalid.test) on the real main safe: every surplus that is there is reversed, 1 of a
-- written-off shortage is named «bank», the rest of it is put back, and the safe is levelled to the result + 1. No real figure is written here. If the safe has no open shift, one is opened for the test.
-- ONLY AFTER CLOSING: it holds the finance day lock until its rollback (the last row prints the seconds).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.fh(o oid) returns text language sql as $f$   -- the body and who may run it
  select md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(a.grantee::text || a.privilege_type, ',' order by a.grantee::text, a.privilege_type) from aclexplode(p.proacl) a), '') from pg_proc p where p.oid = o $f$;
create temp table _before on commit drop as select p.oid, pg_temp.fh(p.oid) h, p.oid::regprocedure::text sig
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_finance', 'clinic_reception', 'public', 'ro_inner') and p.prokind = 'f' and p.proname !~ '^ro_';
create temp table _seen on commit drop as select (select count(*) from pg_class c where c.relnamespace = 'clinic_finance'::regnamespace) rels;
create function pg_temp.rpc(p_who uuid, p_action text, p jsonb, p_token uuid default gen_random_uuid()) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin v := public.clinic_finance_owner_safe_level(p_action, p, p_token);
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;

-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.safe_levels') is not null or to_regprocedure('public.clinic_finance_owner_safe_level(text,jsonb,uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.shift_available(uuid)') is null or to_regprocedure('clinic_finance.branch_visible(uuid)') is null
     or to_regclass('clinic_finance.cash_cases') is null or to_regclass('clinic_finance.cross_shift_settlements') is null
     or not exists (select 1 from clinic_finance.accounts where code = '4119') or not exists (select 1 from clinic_finance.accounts where code = '5227') then
    raise exception 'مكونات الخزينة وفروقها غير موجودة'; end if;
end $$;

create table clinic_finance.safe_levels(
  id uuid primary key default gen_random_uuid(),
  register_id uuid not null references clinic_finance.registers(id),
  shift_id uuid not null references clinic_finance.shifts(id),
  book_before numeric(14,2) not null,
  brought_back numeric(14,2) not null,
  counted numeric(14,2) not null check (counted >= 0),
  difference numeric(14,2) not null,
  entry_id uuid references clinic_finance.entries(id),
  reason text not null,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  token uuid not null,
  unique (created_by, token));
create table clinic_finance.safe_level_moves(
  id uuid primary key,
  case_id uuid not null references clinic_finance.cash_cases(id),
  level_id uuid not null references clinic_finance.safe_levels(id),
  entry_id uuid not null references clinic_finance.entries(id),
  account text not null,   -- '4119' for a reversed surplus, 'safe', or the account the money went to
  amount numeric(14,2) not null check (amount > 0),
  business_date date not null,
  note text);
create index safe_level_moves_case on clinic_finance.safe_level_moves(case_id);
alter table clinic_finance.safe_levels enable row level security;
alter table clinic_finance.safe_level_moves enable row level security;
revoke all on clinic_finance.safe_levels from public, anon, authenticated;
revoke all on clinic_finance.safe_level_moves from public, anon, authenticated;

-- the settled differences that are still open on this safe: how much was settled, and what is left of it to reverse / name
create function clinic_finance.safe_level_cases(p_register uuid)
returns table(case_id uuid, amount numeric, open_amount numeric, kind text, place text, happened_at timestamptz, settled_at timestamptz, note text)
language sql stable security definer set search_path = pg_catalog, public as $$
  select k.id, a.v, a.v - m.v, k.settle_kind, g.name, coalesce(s.ended_at, s.closed_at, s.opened_at), k.settle_reviewed_at, k.settle_note
    from clinic_finance.cash_cases k
    join clinic_finance.shifts s on s.id = k.shift_id
    join clinic_finance.registers g on g.id = s.register_id
    join clinic_finance.registers safe on safe.id = p_register and safe.branch_id = g.branch_id
    cross join lateral (select coalesce(sum(l.debit), 0) v from clinic_finance.lines l where l.entry_id = k.settle_entry_id
                          and (k.settle_kind <> 'shortage_expense' or l.account = '5227')) a
    cross join lateral (select coalesce(sum(x.amount), 0) v from clinic_finance.safe_level_moves x where x.case_id = k.id) m
   where k.settle_status = 'approved' and k.settle_entry_id is not null and a.v > m.v
     and (k.settle_kind = 'surplus_income' or (k.settle_kind = 'shortage_expense' and g.id = safe.id))
     and not exists (select 1 from clinic_finance.cross_shift_settlements x where x.case_id = k.id)
     and not exists (select 1 from clinic_finance.entries e where e.source = 'manual_reversal' and e.source_id = k.settle_entry_id)
$$;
revoke all on function clinic_finance.safe_level_cases(uuid) from public, anon, authenticated;

-- where written-off money may be said to have gone: a bank account (1112 and under it), an expense, or a partner's current account (331x)
create function clinic_finance.safe_level_account_ok(p_code text) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  with recursive up(code, n) as (select p_code, 0 union all select c.parent_code, up.n + 1 from up join clinic_finance.account_config c on c.code = up.code where c.parent_code is not null and up.n < 12)
  select exists (select 1 from clinic_finance.accounts a where a.code = p_code and a.code <> '5227' and not clinic_finance.is_cash_account(a.code)
      and (a.kind = 'expense' or (a.kind = 'equity' and a.code like '331%') or exists (select 1 from up where up.code = '1112')))
    and not exists (select 1 from clinic_finance.account_config c where c.code = p_code and (not c.is_postable or not c.active or c.archived))
$$;
revoke all on function clinic_finance.safe_level_account_ok(text) from public, anon, authenticated;

create function public.clinic_finance_owner_safe_level(p_action text, p_payload jsonb default '{}', p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); p jsonb := coalesce(p_payload, '{}'); prev clinic_finance.safe_levels%rowtype; sh clinic_finance.shifts%rowtype;
  safe clinic_finance.registers%rowtype; ids uuid[]; names jsonb; real_cash numeric; book numeric; back numeric := 0; named_sum numeric; nameless numeric; day date; left_over numeric; found_n int; why text;
  lev uuid := gen_random_uuid(); ent uuid; one record; made int := 0; move_id uuid;
  today date := (now() at time zone 'Africa/Cairo')::date; shut date := coalesce((select max(z.closed_through) from clinic_finance.periods z), '0001-01-01'::date);
begin
  if me is null or not public.has_role('super_admin') then raise exception 'تظبيط الخزينة لصاحب المركز بس' using errcode = '42501'; end if;
  if p_action is null or p_action not in ('status', 'preview', 'apply') then raise exception 'إجراء غير معروف'; end if;

  if p_action = 'status' then
    return jsonb_build_object('safes', coalesce((select jsonb_agg(jsonb_build_object('register_id', g.id, 'name', g.name, 'shift_id', o.id,
        'book', case when o.id is not null then clinic_finance.shift_available(o.id) end,
        'on_its_way_out', case when o.id is not null then clinic_finance.shift_in_transit(o.id) end,
        'cases', coalesce((select jsonb_agg(jsonb_build_object('id', c.case_id, 'amount', c.amount, 'open', c.open_amount, 'kind', c.kind, 'place', c.place, 'at', c.happened_at,
                    'settled_at', c.settled_at, 'note', c.note) order by c.happened_at desc) from clinic_finance.safe_level_cases(g.id) c), '[]'::jsonb),
        'last', (select jsonb_build_object('at', z.created_at, 'counted', z.counted, 'difference', z.difference, 'reason', z.reason)
                   from clinic_finance.safe_levels z where z.register_id = g.id order by z.created_at desc limit 1)) order by g.name)
      from clinic_finance.registers g
      left join lateral (select s.id from clinic_finance.shifts s where s.register_id = g.id and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1) o on true
     where g.treasury_kind = 'main' and clinic_finance.branch_visible(g.branch_id)), '[]'::jsonb));
  end if;

  if p_action = 'apply' then
    if p_token is null then raise exception 'ناقص مفتاح العملية'; end if;
    perform clinic_finance.lock_day();
    select * into prev from clinic_finance.safe_levels z where z.created_by = me and z.token = p_token;
    if found then
      if prev.shift_id::text is distinct from p->>'shift_id' or prev.counted::text is distinct from (case when p->>'counted' ~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then round((p->>'counted')::numeric, 2)::text end) then
        raise exception 'مفتاح العملية مستخدم في تظبيط تاني'; end if;
      return jsonb_build_object('id', prev.id, 'book', prev.book_before, 'brought_back', prev.brought_back, 'counted', prev.counted, 'difference', prev.difference, 'replayed', true);
    end if;
  end if;
  if coalesce(p->>'counted', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then raise exception 'اكتب الفلوس اللي في الخزينة فعلاً' using hint = 'counted'; end if;
  real_cash := round((p->>'counted')::numeric, 2);
  if p_action = 'apply' then select * into sh from clinic_finance.shifts s where s.id::text = p->>'shift_id' for update;
  else select * into sh from clinic_finance.shifts s where s.id::text = p->>'shift_id'; end if;
  if sh.id is null then raise exception 'الخزينة مش موجودة'; end if;
  select * into safe from clinic_finance.registers g where g.id = sh.register_id;
  if safe.treasury_kind is distinct from 'main' or not clinic_finance.branch_visible(safe.branch_id) then raise exception 'التظبيط للخزينة الرئيسية بس' using errcode = '42501'; end if;
  if sh.status <> 'open' or sh.ended_at is not null then raise exception 'وردية الخزينة الرئيسية اتقفلت — افتحها وابدأ من الأول' using hint = 'moved'; end if;
  if jsonb_typeof(coalesce(p->'reverse', '[]'::jsonb)) <> 'array' or jsonb_typeof(coalesce(p->'named', '[]'::jsonb)) <> 'array' then raise exception 'قايمة الفروق مش صحيحة'; end if;
  names := coalesce(p->'named', '[]'::jsonb);
  select coalesce(array_agg(distinct t.v::uuid), '{}') into ids from jsonb_array_elements_text(coalesce(p->'reverse', '[]'::jsonb)) t(v);
  if p_action = 'apply' then perform 1 from clinic_finance.cash_cases k where k.id = any(ids) or k.id::text in (select x->>'case_id' from jsonb_array_elements(names) x) order by k.id for update; end if;
  select coalesce(-sum(c.open_amount), 0), count(*) into back, found_n from clinic_finance.safe_level_cases(safe.id) c where c.case_id = any(ids) and c.kind = 'surplus_income';
  if found_n <> cardinality(ids) then raise exception 'فيه زيادة في القايمة مش ممكن تترجع (اترجعت قبل كده، أو اتاخد منها تحصيل مريض، أو مش بتاعة الخزينة دي)' using hint = 'moved'; end if;
  for one in select x.v from jsonb_array_elements(names) x(v) loop
    if coalesce(one.v->>'amount', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' or (one.v->>'amount')::numeric = 0 then raise exception 'اكتب مبلغ كل سطر من العجز' using hint = 'named'; end if;
    if one.v->>'to' is distinct from 'safe' then
      if not coalesce(clinic_finance.safe_level_account_ok(one.v->>'to'), false) then raise exception 'اختار الفلوس راحت فين: البنك، أو بند مصروف، أو حساب شريك' using hint = 'named'; end if;
      if length(btrim(coalesce(one.v->>'note', ''))) not between 3 and 300 then raise exception 'اكتب بيان لكل سطر من العجز' using hint = 'named'; end if;
      if coalesce(one.v->>'date', '') !~ '^20[0-9]{2}-[0-9]{2}-[0-9]{2}$' then raise exception 'اختار تاريخ كل سطر من العجز' using hint = 'named'; end if;
      day := (one.v->>'date')::date;
      if day > today or day <= shut then raise exception 'التاريخ لازم يكون لحد النهاردة وفي فترة مش مقفولة' using hint = 'named'; end if;
    end if;
  end loop;
  -- never above what is still open of each write-off
  if exists (select 1 from (select x->>'case_id' cid, sum((x->>'amount')::numeric) v from jsonb_array_elements(names) x group by 1) q
      left join clinic_finance.safe_level_cases(safe.id) c on c.case_id::text = q.cid and c.kind = 'shortage_expense' where c.case_id is null or q.v > c.open_amount) then
    raise exception 'المبلغ أكبر من العجز اللي فاضل، أو العجز ده مش بتاع الخزينة دي' using hint = 'named'; end if;
  select coalesce(sum((x->>'amount')::numeric), 0), back + coalesce(sum((x->>'amount')::numeric) filter (where x->>'to' = 'safe'), 0) into named_sum, back from jsonb_array_elements(names) x;
  select coalesce(sum(c.open_amount), 0) - named_sum into nameless from clinic_finance.safe_level_cases(safe.id) c where c.kind = 'shortage_expense';
  book := clinic_finance.shift_available(sh.id);
  left_over := real_cash - (book + back);
  if p_action = 'preview' then
    return jsonb_build_object('book', book, 'brought_back', back, 'after', book + back, 'counted', real_cash, 'difference', left_over, 'named', named_sum, 'shortage_without_name', nameless);
  end if;

  why := btrim(coalesce(p->>'reason', ''));
  if length(why) not between 5 and 500 then raise exception 'اكتب السبب (5 حروف على الأقل)' using hint = 'reason'; end if;
  if coalesce(p->>'shown_difference', '') !~ '^-?[0-9]{1,11}(\.[0-9]{1,2})?$' or (p->>'shown_difference')::numeric <> left_over then
    raise exception 'فيه حركة حصلت على الخزينة بعد ما الرقم ظهرلك — راجع الرقم الجديد' using hint = 'moved'; end if;
  if left_over = 0 and found_n = 0 and jsonb_array_length(names) = 0 then raise exception 'الخزينة مظبوطة، مفيش حاجة تتسجل'; end if;
  insert into clinic_finance.safe_levels(id, register_id, shift_id, book_before, brought_back, counted, difference, reason, created_by, token)
    values (lev, safe.id, sh.id, book, back, real_cash, left_over, why, me, p_token);
  for one in select c.* from clinic_finance.safe_level_cases(safe.id) c where c.case_id = any(ids) order by c.case_id loop
    move_id := gen_random_uuid();
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
      values ('safe_level_reversal', move_id, 'رجوع زيادة اتسجلت إيراد بخطأ من السيستم — ' || one.place, sh.id, me) returning id into ent;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (ent, '4119', one.open_amount, 0), (ent, '1111', 0, one.open_amount);
    insert into clinic_finance.safe_level_moves(id, case_id, level_id, entry_id, account, amount, business_date) values (move_id, one.case_id, lev, ent, '4119', one.open_amount, today);
    made := made + 1;
  end loop;
  for one in select (x.v->>'case_id')::uuid case_id, x.v->>'to' dest, (x.v->>'amount')::numeric amt, case when x.v->>'to' = 'safe' then today else (x.v->>'date')::date end d, btrim(coalesce(x.v->>'note', '')) txt
      from jsonb_array_elements(names) with ordinality x(v, o) order by x.o loop
    move_id := gen_random_uuid();
    insert into clinic_finance.entries(source, source_id, description, shift_id, business_date, branch_id, created_by)
      values ('safe_level_named', move_id, case when one.dest = 'safe' then 'جزء من العجز طلع موجود في الخزينة' else 'عجز اتسجل بخطأ من السيستم — ' || one.txt end,
              case when one.dest = 'safe' then sh.id end, one.d, safe.branch_id, me) returning id into ent;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (ent, case when one.dest = 'safe' then '1111' else one.dest end, one.amt, 0), (ent, '5227', 0, one.amt);
    insert into clinic_finance.safe_level_moves(id, case_id, level_id, entry_id, account, amount, business_date, note) values (move_id, one.case_id, lev, ent, one.dest, one.amt, one.d, nullif(one.txt, ''));
    made := made + 1;
  end loop;
  if left_over <> 0 then
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
      values ('safe_level', lev, 'تظبيط الخزينة الرئيسية على الرقم الفعلي — ' || safe.name, sh.id, me) returning id into ent;
    insert into clinic_finance.lines(entry_id, account, debit, credit)
      values (ent, case when left_over > 0 then '1111' else '5227' end, abs(left_over), 0), (ent, case when left_over > 0 then '4119' else '1111' end, 0, abs(left_over));
    update clinic_finance.safe_levels set entry_id = ent where id = lev;
  end if;
  if clinic_finance.shift_available(sh.id) <> real_cash then raise exception 'الخزينة ما اتظبطتش على الرقم — مفيش حاجة اتسجلت'; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'safe_levelled', lev,
    jsonb_build_object('shift_id', sh.id, 'book', book, 'brought_back', back, 'counted', real_cash, 'difference', left_over, 'reversed', to_jsonb(ids), 'named', names, 'reason', why));
  return jsonb_build_object('id', lev, 'book', book, 'brought_back', back, 'counted', real_cash, 'difference', left_over, 'posted', made, 'shortage_without_name', nameless);
end $$;
revoke all on function public.clinic_finance_owner_safe_level(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_owner_safe_level(text, jsonb, uuid) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

insert into _r(step, ok, detail) select '1 no existing function changed', count(*) = 0, string_agg(b.sig, ', ')
  from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h;

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; br uuid; main uuid; who uuid[] := '{}'; u uuid; g uuid; i int; sid uuid; opened boolean := false;
  st jsonb; one jsonb; v jsonb; w jsonb; x jsonb; y jsonb; z jsonb; ids jsonb; names jsonb; good jsonb; bank0 numeric; bank1 numeric; tok uuid := gen_random_uuid(); back numeric; book numeric; n int; m int; k int; q int;
  loss0 numeric; gain0 numeric; loss1 numeric; gain1 numeric; loss_back numeric; gain_back numeric;
begin
begin
  select r.id, r.branch_id into main, br from clinic_finance.registers r
    where r.treasury_kind = 'main' and r.branch_id = (select clinic_finance.ws_branch(ws.id) from clinic_reception.workspaces ws where ws.mode = 'live' order by ws.created_at limit 1) order by r.created_at limit 1;
  for i in 1..2 loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'osl-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'osl-' || left(u::text, 8) || '@invalid.test', 'تجربة تظبيط ' || i || ' (rollback)', (array['super_admin', 'financial_manager'])[i], true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (g, br) on conflict (admin_id) do update set branch_id = excluded.branch_id;
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (who[2], 'accounting', true, true, true, true) on conflict do nothing;
  at := 'safe shift';
  select s.id into sid from clinic_finance.shifts s where s.register_id = main and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;
  if sid is null then
    select user_id into u from public.admins where id = who[1];   -- the safe only opens for the person who is signed in
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u::text, true);
    insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (main, who[1], gen_random_uuid(), clinic_finance.treasury_balance(main)) returning id into sid; opened := true;
    perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  end if;
  at := 'status';
  st := pg_temp.rpc(who[1], 'status', '{}');
  select e into one from jsonb_array_elements(st->'safes') e where e->>'register_id' = main::text;
  select coalesce(jsonb_agg(c->>'id') filter (where c->>'kind' = 'surplus_income'), '[]'), count(*), coalesce(sum((c->>'open')::numeric) filter (where c->>'kind' = 'shortage_expense'), 0),
      coalesce(sum((c->>'open')::numeric) filter (where c->>'kind' = 'surplus_income'), 0)
    into ids, n, loss_back, gain_back from jsonb_array_elements(coalesce(one->'cases', '[]')) c;
  -- each shortage in two parts: 1 to the bank account, the rest back to the safe (test only)
  select coalesce(jsonb_agg(y.v), '[]'), count(*) into names, k from jsonb_array_elements(coalesce(one->'cases', '[]')) c cross join lateral (values
      (jsonb_build_object('case_id', c->>'id', 'to', '1112', 'amount', '1', 'date', (now() at time zone 'Africa/Cairo')::date, 'note', 'تجربة تتلغي')),
      (jsonb_build_object('case_id', c->>'id', 'to', 'safe', 'amount', ((c->>'open')::numeric - 1)::text))) y(v)
    where c->>'kind' = 'shortage_expense' and (c->>'open')::numeric > 1;
  back := loss_back - k / 2 - gain_back;
  book := (one->>'book')::numeric;
  res := res || jsonb_build_array(jsonb_build_array('2 the owner sees the safe, its open shift and the settled differences', one->>'shift_id' = sid::text and book = clinic_finance.shift_available(sid),
    concat_ws(' ', st->>'error', n, 'differences', case when opened then '(shift opened for the test)' end)));
  good := jsonb_build_object('shift_id', sid, 'counted', (book + back + 1)::text, 'reverse', ids, 'named', names, 'reason', 'تجربة تتلغي', 'shown_difference', '1');
  at := 'refusals';
  select count(*) into m from clinic_finance.entries;
  v := pg_temp.rpc(who[2], 'status', '{}'); w := pg_temp.rpc(who[2], 'apply', good); x := pg_temp.rpc(who[1], 'apply', good || '{"shown_difference":"2"}');
  y := pg_temp.rpc(who[1], 'apply', good || '{"counted":""}'); z := pg_temp.rpc(who[1], 'preview', good);
  select count(*) into k from clinic_finance.entries;
  res := res || jsonb_build_array(jsonb_build_array('3 the finance manager is refused; a moved number and an empty one are refused; the preview writes nothing', v ? 'error' and w ? 'error' and x->>'hint' = 'moved'
    and y->>'hint' = 'counted' and (z->>'difference')::numeric = 1 and k = m, concat_ws(' / ', v->>'error', w->>'error', x->>'error', y->>'error', z->>'error')));
  at := 'apply';
  select coalesce(sum(l.debit - l.credit) filter (where l.account = '5227'), 0), coalesce(sum(l.credit - l.debit) filter (where l.account = '4119'), 0), coalesce(sum(l.debit - l.credit) filter (where l.account = '1112'), 0) into loss0, gain0, bank0 from clinic_finance.lines l;
  v := pg_temp.rpc(who[1], 'apply', good, tok);
  select coalesce(sum(l.debit - l.credit) filter (where l.account = '5227'), 0), coalesce(sum(l.credit - l.debit) filter (where l.account = '4119'), 0), coalesce(sum(l.debit - l.credit) filter (where l.account = '1112'), 0) into loss1, gain1, bank1 from clinic_finance.lines l;
  res := res || jsonb_build_array(jsonb_build_array('4 one press: the safe''s book is the figure', not v ? 'error' and (v->>'posted')::int = jsonb_array_length(ids) + jsonb_array_length(names) and (v->>'shortage_without_name')::numeric = 0 and clinic_finance.shift_available(sid) = book + back + 1, v->>'error'));
  res := res || jsonb_build_array(jsonb_build_array('5 shortage expense, surplus income and bank moved by exactly what was named (+1)', loss0 - loss1 = loss_back and gain1 - gain0 = 1 - gain_back and bank1 - bank0 = jsonb_array_length(names) / 2, null));
  select count(*) into q from clinic_finance.entries e where e.created_by = who[1] and e.shift_id is distinct from sid and exists (select 1 from clinic_finance.lines l where l.entry_id = e.id and clinic_finance.is_cash_account(l.account));
  select count(*) into m from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.created_by = who[1] group by 1 having sum(l.debit) <> sum(l.credit)) b;
  res := res || jsonb_build_array(jsonb_build_array('6 every entry balances; every cash line sits on the open shift', q = 0 and m = 0, null));
  at := 'again';
  select count(*) into m from clinic_finance.entries;
  w := pg_temp.rpc(who[1], 'apply', good, tok); x := case when n > 0 then pg_temp.rpc(who[1], 'apply', good) else '{"error":"-"}' end;
  select count(*) into k from clinic_finance.entries;
  res := res || jsonb_build_array(jsonb_build_array('7 a second press gives the same answer, and a difference is used once', coalesce((w->>'replayed')::boolean, false) and x ? 'error' and k = m, concat_ws(' / ', w->>'error', x->>'error')));
  at := 'clean';
  delete from clinic_finance.safe_level_moves; delete from clinic_finance.safe_levels;
  res := res || jsonb_build_array(jsonb_build_array('8 time', true, 'took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s'));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select e.x->>0, coalesce((e.x->>1)::boolean, false), e.x->>2 from jsonb_array_elements(res) with ordinality e(x, o) order by o;
end $$;

-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.safe_levels') is null then raise exception 'الملف مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.safe_levels) then raise exception 'فيه تظبيط اتسجل — الرجوع ممنوع'; end if;
end $$;
drop function public.clinic_finance_owner_safe_level(text, jsonb, uuid);
drop function clinic_finance.safe_level_cases(uuid);
drop function clinic_finance.safe_level_account_ok(text);
drop table clinic_finance.safe_level_moves;
drop table clinic_finance.safe_levels;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '9 the rollback file leaves nothing behind',
  not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h)
  and to_regclass('clinic_finance.safe_levels') is null and (select rels from _seen) = (select count(*) from pg_class c where c.relnamespace = 'clinic_finance'::regnamespace), null;
select step, ok, detail from _r order by n;
rollback;
