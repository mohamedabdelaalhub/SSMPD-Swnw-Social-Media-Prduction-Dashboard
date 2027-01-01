-- live dry-run of supabase/migrations/20270103305000_owner_refusal_approval.sql: everything is undone at the end. Invented people, branch, drawer and amounts only; no real case is
-- touched and no real person is signed in.
begin;
create temp table _r(n int, ok boolean, what text) on commit drop;
-- the books as they were before this run (everything made here carries now()): ledger, journal, every drawer and safe, and the shifts that are open
create function pg_temp.books() returns text language sql as $f$ select concat_ws(' | ',
  (select 'ledger ' || count(*) || ' ' || coalesce(sum(l.debit), 0) || ' ' || coalesce(sum(l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.created_at < now() and not exists (select 1 from public.admins a where a.id = e.created_by and a.email like 'orf-%@invalid.test')),
  (select 'journal ' || count(*) || ' ' || coalesce(sum(l.debit), 0) || ' ' || coalesce(sum(l.credit), 0) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.created_at < now()),
  (select 'drawers ' || coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.created_at < now() and not exists (select 1 from public.admins a where a.id = e.created_by and a.email like 'orf-%@invalid.test') and l.account in (select g.account_code from clinic_finance.registers g)),
  (select 'open shifts ' || count(*) || ' ' || md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.id), '')) from clinic_finance.shifts s where s.status = 'open' and not exists (select 1 from public.admins a where a.id = s.cashier_id and a.email like 'orf-%@invalid.test'))) $f$;
create temp table _books on commit drop as select pg_temp.books() b;
-- every function that the rollback must give back exactly
create temp table _fp on commit drop as select p.oid::regprocedure::text s, md5(pg_get_functiondef(p.oid)) h, (select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x) acl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance', 'public', 'ro_inner') and p.prokind = 'f';
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.case_owner_refusal(uuid)') is not null then raise exception 'سبق تطبيق هذا الملف'; end if;
  if to_regclass('clinic_finance.owner_override') is null or to_regclass('clinic_finance.platform_repairs') is null then raise exception 'طبّق حساب المالك (20261205270000) ورجوع فلوس المنصات (20261224460000) أولًا'; end if;
end $$;

-- the owner by ACCOUNT (the one row the owner's contract approvals already use), never by role: other people are super_admin too
create function clinic_finance.is_owner_account(p_admin uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.owner_override o join public.admins a on a.id = o.admin_id where o.admin_id = p_admin and a.active and a.role = 'super_admin')
$$;
revoke all on function clinic_finance.is_owner_account(uuid) from public, anon, authenticated;

-- his last refusal of a settlement of this case, from the audit: it counts whatever happened since (asked again, reopened, another method)
create function clinic_finance.case_owner_refusal(p_case uuid) returns table(at timestamptz, note text) language sql stable security definer set search_path = pg_catalog, public as $$
  select u.created_at, u.detail->>'note' from clinic_finance.audit u join clinic_finance.owner_override o on o.admin_id = u.actor
   where u.entity_id = p_case and u.action = 'cash_case_settle_review' and u.detail->>'settle_status' = 'rejected' order by u.created_at desc limit 1
$$;
revoke all on function clinic_finance.case_owner_refusal(uuid) from public, anon, authenticated;

create function clinic_finance.case_owner_refusal_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare q record; owner_ boolean := clinic_finance.is_owner_account(coalesce(public.my_admin_id(), new.updated_by));
begin
  select * into q from clinic_finance.case_owner_refusal(new.id);
  if not found then return new; end if;
  if new.settle_status = 'approved' and not owner_ then
    raise exception 'رفض المالك تسوية هذا الفرق يوم % — الموافقة عليها له وحده. يمكنك رفضها أو تركها له', to_char(q.at at time zone 'Africa/Cairo', 'YYYY-MM-DD') using errcode = '42501', hint = 'owner_only'; end if;
  if new.settle_status = 'pending' and owner_ then
    raise exception 'سبق أن رفضت تسوية هذا الفرق — يطلبها شخص آخر، وتعتمدها أنت' using hint = 'owner_asks'; end if;
  return new;
end $$;
revoke all on function clinic_finance.case_owner_refusal_guard() from public, anon, authenticated;
create trigger owner_refusal_guard before update of settle_status on clinic_finance.cash_cases for each row
  when (new.settle_status in ('pending', 'approved') and new.settle_status is distinct from old.settle_status) execute function clinic_finance.case_owner_refusal_guard();

-- the accounts' list says it too, so no button is shown that would be refused
do $$ declare f constant regprocedure := 'public.clinic_finance_case_settle(text,jsonb,uuid)'; d text := pg_get_functiondef(f); a constant text := $a$'settle_by_name', (select$a$; n int;
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في clinic_finance_case_settle موجودة % مرة: تغيّرت النسخة الحية (md5 %)', n, md5(d); end if;
  execute replace(d, a, $b$'owner_refused', (select jsonb_build_object('at', w.at, 'note', w.note, 'me', clinic_finance.is_owner_account(me)) from clinic_finance.case_owner_refusal(x.id) w), $b$ || a);
end $$;

-- «للمراجعة اليوم»: the rows of such a case say who may approve
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_owner_refusal;
revoke all on function clinic_finance.review_inbox_before_owner_refusal() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := clinic_finance.review_inbox_before_owner_refusal(); z jsonb; own boolean := clinic_finance.is_owner_account(public.my_admin_id());
begin
  if jsonb_typeof(r->'requests') is distinct from 'array' then return r; end if;
  select jsonb_agg(case when w.at is null then e else e || jsonb_build_object('owner_refused', jsonb_build_object('at', w.at, 'note', w.note, 'me', own))
             || case when e->>'source' = 'cash_case_settle' and not own then jsonb_build_object('approve_blocked', 'سبق أن رفضها المالك — الموافقة له وحده') else '{}'::jsonb end end order by o)
    into z from jsonb_array_elements(r->'requests') with ordinality t(e, o)
    left join lateral (select q.* from clinic_finance.case_owner_refusal(case when e->>'source' in ('cash_case', 'cash_case_settle') then (e->>'id')::uuid end) q) w on true;
  return jsonb_set(r, '{requests}', coalesce(z, '[]'::jsonb));
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

create temp table _w(k text primary key, id uuid not null default gen_random_uuid(), u uuid not null default gen_random_uuid()) on commit drop;
insert into _w(k) values ('cashier'), ('cashier2'), ('asker'), ('keeper'), ('holder'), ('owner'), ('admin2'), ('other');
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'orf-' || left(u::text, 8) || '@invalid.test', now(), now() from _w;
insert into public.admins(id, user_id, email, name, role, active) select id, u, 'orf-' || left(u::text, 8) || '@invalid.test', case k when 'cashier' then 'كاشير تجربة أول' when 'cashier2' then 'كاشير تجربة ثان' when 'asker' then 'طالب تجربة تسوية' when 'keeper' then 'أمين تجربة خزينة' when 'holder' then 'حائز تجربة عهدة' when 'owner' then 'مالك تجربة تسوية' when 'admin2' then 'مدير تجربة عام' else 'مراجع تجربة تسوية' end,
  case when k in ('owner', 'admin2') then 'super_admin' when k like 'cashier%' then 'reception' else 'financial_manager' end, true from _w;
insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update) select id, 'accounting', true, true, true from _w where k in ('asker', 'keeper', 'holder', 'other');
create function pg_temp.w(p text) returns uuid language sql as $f$ select id from _w where k = p $f$;
create function pg_temp.call(p_who text, p_action text, p jsonb, p_token uuid default null) returns jsonb language plpgsql as $f$
declare s text; v jsonb; m text; hh text; home text := current_user; begin
  select u::text into s from _w where k = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', s, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', s, true), set_config('role', 'authenticated', true);
  begin
    if p_action = 'inbox' then v := public.clinic_review_inbox();
    elsif p_action = 'reopen' then v := public.clinic_finance_case_reopen((p->>'id')::uuid, p->>'note');
    elsif p_action = 'list' then v := public.clinic_finance_case_settle('list', '{}', null);
    elsif p_action = 'decide' then v := to_jsonb(public.clinic_finance_case_decide((p->>'id')::uuid, 'center', p->>'note', null, p_token));
    elsif p_action = 'settle_request' then v := public.clinic_finance_case_settle('request', p, p_token);
    elsif p_action = 'settle_review' then v := public.clinic_finance_case_settle('review', p, p_token);
    elsif p_action = 'receive' then v := public.clinic_finance_platform_custody('receive', p, p_token);
    else v := public.clinic_finance_platform_repair(p_action, p, p_token); end if;
  exception when others then get stacked diagnostics m = message_text, hh = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', hh); end;
  perform set_config('role', home, true), set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create function pg_temp.bal(p_account text) returns numeric language sql as $f$ select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = p_account $f$;
create function pg_temp.post(p_source text, p_shift uuid, p_by uuid, p_at timestamptz, p_debit text, p_credit text, p_amount numeric, p_id uuid default gen_random_uuid()) returns void language plpgsql as $f$
declare e uuid; begin
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by, created_at) values (p_source, p_id, 'تجربة (rollback)', p_shift, p_by, p_at) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, p_debit, p_amount, 0), (e, p_credit, 0, p_amount);
end $f$;

insert into clinic_finance.owner_override(admin_id, scope, reason) values (pg_temp.w('owner'), 'contracts', 'تجربة (rollback)');

do $t$
declare br uuid := gen_random_uuid(); m uuid := gen_random_uuid(); d uuid := gen_random_uuid(); a text[] := '{}'; code text; i int; s uuid[] := array[gen_random_uuid(), gen_random_uuid()]; c uuid[] := '{}'; x uuid;
  t0 timestamptz := now() - interval '3 days'; v jsonb; y jsonb; z jsonb; n0 bigint;
  ask constant jsonb := '{"kind": "surplus_income", "note": "تجربة"}'; yes constant jsonb := '{"approve": true, "note": "تجربة"}'; no_ constant jsonb := '{"approve": false, "note": "مش مقتنع"}';
begin
  insert into public.inventory_branches(id, name) values (br, 'ORF ' || br);
  insert into public.admin_active_branch(admin_id, branch_id) select id, br from _w on conflict (admin_id) do update set branch_id = excluded.branch_id;
  for i in 1..2 loop
    code := 'ORF' || i || left(replace(gen_random_uuid()::text, '-', ''), 6); a := a || code;
    insert into clinic_finance.accounts(code, name, kind) values (code, 'ORF dry-run (rollback) ' || i, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (code, false, true);
  end loop;
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, branch_id) values (m, 'ORF main ' || m, 0, pg_temp.w('owner'), 'main', a[1], br);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id) values (d, 'ORF drawer ' || m, 0, pg_temp.w('owner'), 'collection', a[2], pg_temp.w('cashier'), m, br);
  -- two shifts of one drawer, 20 and then 30 more than their book, handed over in full
  for i in 1..2 loop
    insert into clinic_finance.shifts(id, register_id, cashier_id, token, opened_at, status, opening_book, branch_id) values (s[i], d, pg_temp.w('cashier'), gen_random_uuid(), t0 + i * interval '1 day', 'open', 0, br);
    perform pg_temp.post('manual', s[i], pg_temp.w('owner'), t0 + i * interval '1 day', a[2], '4119', 100);
    update clinic_finance.shifts set status = 'reviewed', closed_at = t0 + i * interval '1 day' + interval '1 hour', counted = 110 + i * 10 where id = s[i];
    insert into clinic_finance.cash_cases(shift_id, difference, status, decision, decision_note, updated_by) values (s[i], 10 + i * 10, 'decided', 'no_employee_charge', 'تجربة', pg_temp.w('other')) returning id into x; c := c || x;
    perform pg_temp.post('treasury_transfer_out', s[i], pg_temp.w('owner'), t0 + i * interval '1 day' + interval '1 hour', '1119', a[2], 110 + i * 10);
  end loop;
  select count(*) into n0 from clinic_finance.entries;

  v := pg_temp.call('asker', 'settle_request', ask || jsonb_build_object('id', c[1]), gen_random_uuid());
  y := pg_temp.call('owner', 'settle_review', no_ || jsonb_build_object('id', c[1]), gen_random_uuid());
  insert into _r values (1, v->>'settle_status' = 'pending' and y->>'settle_status' = 'rejected', 'asked, and the owner refuses it ' || coalesce(v->>'error', '') || coalesce(y->>'error', ''));
  v := pg_temp.call('owner', 'settle_request', ask || jsonb_build_object('id', c[1]), gen_random_uuid());
  insert into _r values (2, v->>'hint' = 'owner_asks', 'he cannot ask for it himself (the one who asks never approves): ' || coalesce(v->>'error', '-'));
  v := pg_temp.call('asker', 'settle_request', ask || jsonb_build_object('id', c[1]), gen_random_uuid());
  y := pg_temp.call('other', 'settle_review', yes || jsonb_build_object('id', c[1]), gen_random_uuid());
  z := pg_temp.call('admin2', 'settle_review', yes || jsonb_build_object('id', c[1]), gen_random_uuid());
  insert into _r values (3, v->>'settle_status' = 'pending' and y->>'hint' = 'owner_only' and z->>'hint' = 'owner_only' and (select count(*) from clinic_finance.entries) = n0
    and (select settle_status = 'pending' and settle_entry_id is null from clinic_finance.cash_cases where id = c[1]),
    'asked again: neither a finance manager nor another super_admin can approve it, nothing posted: ' || coalesce(y->>'error', '-'));
  v := pg_temp.call('other', 'inbox', '{}'); y := pg_temp.call('owner', 'inbox', '{}');
  select e into v from jsonb_array_elements(v->'requests') e where e->>'source' = 'cash_case_settle' and e->>'id' = c[1]::text;
  select e into y from jsonb_array_elements(y->'requests') e where e->>'source' = 'cash_case_settle' and e->>'id' = c[1]::text;
  insert into _r values (4, v->>'approve_blocked' like 'سبق أن رفضها المالك%' and v#>>'{owner_refused,note}' = 'مش مقتنع' and y is not null and y->>'approve_blocked' is null and y#>>'{owner_refused,me}' = 'true',
    'the inbox tells the others, and leaves the button to him');
  v := pg_temp.call('other', 'list', '{}');
  select e into y from jsonb_array_elements(v) e where e->>'id' = c[1]::text; select e into z from jsonb_array_elements(v) e where e->>'id' = c[2]::text;
  insert into _r values (5, y#>>'{owner_refused,me}' = 'false' and z->>'owner_refused' is null, 'so does «فروق الخزينة», for this case only');
  v := pg_temp.call('other', 'settle_review', no_ || jsonb_build_object('id', c[1]), gen_random_uuid());
  insert into _r values (6, v->>'settle_status' = 'rejected', 'any reviewer may still refuse it ' || coalesce(v->>'error', ''));
  v := pg_temp.call('other', 'reopen', jsonb_build_object('id', c[1], 'note', 'تجربة'));
  update clinic_finance.cash_cases set status = 'decided', decision = 'no_employee_charge', decision_note = 'تجربة' where id = c[1];
  y := pg_temp.call('asker', 'settle_request', ask || jsonb_build_object('id', c[1]), gen_random_uuid());
  z := pg_temp.call('other', 'settle_review', yes || jsonb_build_object('id', c[1]), gen_random_uuid());
  insert into _r values (7, not v ? 'error' and y->>'settle_status' = 'pending' and z->>'hint' = 'owner_only', 'reopening the case does not go around it ' || coalesce(v->>'error', '') || coalesce(y->>'error', ''));
  v := pg_temp.call('owner', 'settle_review', yes || jsonb_build_object('id', c[1]), gen_random_uuid());
  insert into _r values (8, v->>'settle_status' = 'approved' and (select count(*) from clinic_finance.entries) = n0 + 1, 'he approves it: posted once ' || coalesce(v->>'error', ''));
  -- a case he never refused, and a refusal by somebody else
  v := pg_temp.call('asker', 'settle_request', ask || jsonb_build_object('id', c[2]), gen_random_uuid()); y := pg_temp.call('admin2', 'settle_review', no_ || jsonb_build_object('id', c[2]), gen_random_uuid());
  z := pg_temp.call('asker', 'settle_request', ask || jsonb_build_object('id', c[2]), gen_random_uuid()); v := pg_temp.call('other', 'settle_review', yes || jsonb_build_object('id', c[2]), gen_random_uuid());
  insert into _r values (9, y->>'settle_status' = 'rejected' and v->>'settle_status' = 'approved', 'refused by somebody else (a super_admin too): two people as before ' || coalesce(z->>'error', '') || coalesce(v->>'error', ''));
exception when others then insert into _r values (90, false, 'stopped: ' || sqlerrm);
end $t$;

delete from clinic_finance.owner_override where admin_id = pg_temp.w('owner');
-- >>> rollback >>>
do $$ begin if to_regprocedure('clinic_finance.review_inbox_before_owner_refusal()') is null then raise exception 'غير مطبّق'; end if; end $$;
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_owner_refusal() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $$ declare d text := pg_get_functiondef('public.clinic_finance_case_settle(text,jsonb,uuid)'::regprocedure);
  b constant text := $b$'owner_refused', (select jsonb_build_object('at', w.at, 'note', w.note, 'me', clinic_finance.is_owner_account(me)) from clinic_finance.case_owner_refusal(x.id) w), $b$;
begin
  if (length(d) - length(replace(d, b, ''))) / length(b) <> 1 then raise exception 'الإضافة في clinic_finance_case_settle غير موجودة مرة واحدة (md5 %)', md5(d); end if;
  execute replace(d, b, '');
end $$;
drop trigger owner_refusal_guard on clinic_finance.cash_cases;
drop function clinic_finance.case_owner_refusal_guard();
drop function clinic_finance.case_owner_refusal(uuid);
drop function clinic_finance.is_owner_account(uuid);
-- <<< rollback <<<
insert into _r select 10, count(*) = 0, 'the rollback gives every function and grant back exactly: ' || coalesce(string_agg(coalesce(f.s, q.s), ', '), '-')
  from _fp f full join (select p.oid::regprocedure::text s, md5(pg_get_functiondef(p.oid)) h, (select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x) acl
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance', 'public', 'ro_inner') and p.prokind = 'f') q on q.s = f.s
 where (f.h, f.acl) is distinct from (q.h, q.acl);
insert into _r select 11, pg_temp.books() = b, 'what was in the books before is untouched: ledger, journal, drawers and safes, open shifts: ' || b || ' -> ' || pg_temp.books() from _books;
insert into _r select 99, count(*) = 11 and bool_and(ok is true), 'all rows' from _r;
select n, ok, what from _r order by n;
rollback;
