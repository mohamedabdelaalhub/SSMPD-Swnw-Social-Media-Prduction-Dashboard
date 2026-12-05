-- Live rollback dry-run for 20261201180000_finance_expenses_daily_report.sql («التقرير اليومي من الإيميلين», help 424, rule 9).
-- Run the WHOLE file as postgres on the live server AFTER 20261201170000 and BEFORE this apply. ONE transaction ending with ROLLBACK:
-- no mail is read, no model is called (tests/ec-daily-report-edge.cjs covers that); a fake report row is stored and rolled back.
-- Output: TWO tables (step, ok, detail) — A–D, then E. A step that did not run = false.
--   A) the financial manager, reception and accountant are refused; the browser cannot call the server-only functions.
--   B) the server: forced «due», store, «not due again today», replace (one report per day).
--   C) the owner (super admin): list + settings (off / 7:00); the report notice appears in HIS personal inbox, not in the FM's.
--   D) the personal inbox still returns every notice it returned before (only the report notice added).
--   E) the rollback body restores personal_home_inbox() and drops everything.
do $g$ begin
  if to_regclass('clinic_finance.ec_gmail_accounts') is null then raise exception 'apply 20261201170000 first'; end if;
  if to_regclass('clinic_finance.ec_daily_reports') is not null then raise exception '20261201180000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create function pg_temp.ec_pick(p_role text, p_not uuid default null) returns table(id uuid, user_id uuid) language sql stable as $p$
  -- a real active login with this role (primary OR extra). For a refused role: no financial_manager / super_admin anywhere on the account.
  -- The financial manager picked is not also a super admin; the super admin is a different person than p_not.
  select a.id, a.user_id from public.admins a
   where a.active and a.user_id is not null and a.id is distinct from p_not
     and (a.role = p_role or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = p_role))
     and (p_role in ('financial_manager', 'super_admin') or not (a.role in ('financial_manager', 'super_admin')
          or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('financial_manager', 'super_admin'))))
     and (p_role <> 'financial_manager' or not (a.role = 'super_admin' or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = 'super_admin')))
   order by (a.role = p_role) desc, a.created_at limit 1
$p$;
grant select, insert on _r to authenticated, service_role; grant usage on sequence _r_n_seq to authenticated, service_role;
create temp table _before(admin uuid, n int) on commit drop;
grant select, insert on _before to authenticated;
-- the owner's and the FM's inbox BEFORE (to prove nothing is lost)
do $b$ declare r record; begin
  for r in select id, user_id from public.admins where active and user_id is not null and role in ('super_admin', 'financial_manager') loop
    perform set_config('request.jwt.claim.sub', r.user_id::text, true); perform set_config('request.jwt.claims', json_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.role', 'authenticated', true); execute 'set local role authenticated';
    begin insert into _before values (r.id, jsonb_array_length(public.personal_home_inbox()->'notices')); exception when others then null; end;
    execute 'reset role';
  end loop;
end $b$;

-- ===== migration body (20261201180000_finance_expenses_daily_report.sql, without begin / commit) =====

do $$ begin
  if to_regclass('clinic_finance.ec_gmail_accounts') is null then raise exception 'طبّق 20261201170000 الأول'; end if;
  if to_regclass('clinic_finance.ec_daily_reports') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table clinic_finance.ec_settings add column report_enabled boolean not null default true,
  add column report_hour int not null default 9 check (report_hour between 0 and 23);

create table clinic_finance.ec_daily_reports (
  id uuid primary key default gen_random_uuid(),
  report_day date not null unique,
  generated_at timestamptz not null default now(),
  mail_count int not null default 0, item_count int not null default 0,
  summary text not null default '' check (length(summary) <= 2000),
  sections jsonb not null default '[]'::jsonb check (jsonb_typeof(sections) = 'array'),
  model text, error text);
alter table clinic_finance.ec_daily_reports enable row level security;
revoke all on clinic_finance.ec_daily_reports from public, anon, authenticated;

-- server: is today's report due now (Cairo local hour) — and which mails were already recorded
create function public.ec_report_due(p_force boolean default false) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare st clinic_finance.ec_settings%rowtype; today date := (now() at time zone 'Africa/Cairo')::date; h int := extract(hour from now() at time zone 'Africa/Cairo');
begin
  if not clinic_finance.ec_service() then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  select * into st from clinic_finance.ec_settings where id;
  return jsonb_build_object('day', today,
    'due', p_force or (st.report_enabled and h >= st.report_hour and not exists (select 1 from clinic_finance.ec_daily_reports where report_day = today)),
    'recorded', (select coalesce(jsonb_agg(m.message_id), '[]'::jsonb) from clinic_finance.ec_email_messages m
                 where m.created_at > now() - interval '3 days' and cardinality(m.source_row_ids) > 0));
end $$;

-- server: store (or replace, for «اعمل تقرير النهارده دلوقتي») today's report
create function public.ec_report_store(p jsonb) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare rid uuid; n int;
begin
  if not clinic_finance.ec_service() then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  select coalesce(sum(jsonb_array_length(coalesce(s->'items', '[]'::jsonb))), 0) into n from jsonb_array_elements(coalesce(p->'sections', '[]'::jsonb)) s;
  insert into clinic_finance.ec_daily_reports(report_day, generated_at, mail_count, item_count, summary, sections, model, error)
    values ((p->>'day')::date, now(), coalesce((p->>'mail_count')::int, 0), n, left(coalesce(p->>'summary', ''), 2000), coalesce(p->'sections', '[]'::jsonb), p->>'model', nullif(p->>'error', ''))
    on conflict (report_day) do update set generated_at = now(), mail_count = excluded.mail_count, item_count = excluded.item_count, summary = excluded.summary,
      sections = excluded.sections, model = excluded.model, error = excluded.error
    returning id into rid;
  return rid;
end $$;
revoke all on function public.ec_report_due(boolean), public.ec_report_store(jsonb) from public, anon, authenticated;
grant execute on function public.ec_report_due(boolean), public.ec_report_store(jsonb) to service_role;

-- the screen (super admin / owner only)
create function public.clinic_finance_expenses_reports(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); h int; st clinic_finance.ec_settings%rowtype;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if not public.has_role('super_admin') then raise exception 'التقرير اليومي للمالك (السوبر أدمن) بس' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  if p_action = 'list' then
    select * into st from clinic_finance.ec_settings where id;
    return jsonb_build_object('enabled', st.report_enabled, 'hour', st.report_hour,
      'linked', (select count(*) from clinic_finance.ec_gmail_accounts where status in ('linked', 'error')),
      'reports', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'day', r.report_day, 'at', r.generated_at, 'mails', r.mail_count, 'items', r.item_count,
          'summary', r.summary, 'error', r.error) order by r.report_day desc), '[]'::jsonb) from (select * from clinic_finance.ec_daily_reports order by report_day desc limit 90) r));
  elsif p_action = 'get' then
    return (select to_jsonb(r) from clinic_finance.ec_daily_reports r where r.id = nullif(p->>'id', '')::uuid);
  elsif p_action = 'settings' then
    begin h := nullif(p->>'hour', '')::int; exception when others then raise exception 'الساعة غير صالحة'; end;
    if h is not null and (h < 0 or h > 23) then raise exception 'الساعة من 0 لـ 23'; end if;
    update clinic_finance.ec_settings set report_enabled = coalesce((p->>'enabled')::boolean, report_enabled), report_hour = coalesce(h, report_hour),
      updated_by = me, updated_at = now() where id returning * into st;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_report_settings', me, jsonb_build_object('enabled', st.report_enabled, 'hour', st.report_hour));
    return jsonb_build_object('enabled', st.report_enabled, 'hour', st.report_hour);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_expenses_reports(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_expenses_reports(text, jsonb) to authenticated;

-- the owner's personal inbox: one notice per report of the last 7 days (super admin only), merged like the shift notices
create function clinic_finance.ec_report_notices() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.has_role('super_admin') then (select coalesce(jsonb_agg(jsonb_build_object(
      'key', 'ec_daily:' || r.id, 'type', 'ec_daily_report', 'id', r.id, 'at', r.generated_at, 'native_read', false,
      'message', '📬 التقرير اليومي من الإيميلين (' || to_char(r.report_day, 'DD/MM') || ') — ' || r.item_count || ' بند' ||
                 case when r.error is not null then ' — فيه مشكلة في القراية' else '' end,
      'read', exists (select 1 from public.personal_notice_reads x where x.admin_id = public.my_admin_id() and x.notice_key = 'ec_daily:' || r.id))
      order by r.generated_at desc), '[]'::jsonb)
    from clinic_finance.ec_daily_reports r where r.generated_at > now() - interval '7 days') else '[]'::jsonb end
$$;
create function clinic_finance.ec_inbox_merge(base jsonb) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare extra jsonb; all_rows jsonb; unread integer;
begin
  begin extra := clinic_finance.ec_report_notices(); exception when others then return base; end;
  if base is null or jsonb_typeof(base->'notices') <> 'array' or jsonb_array_length(extra) = 0 then return base; end if;
  with all_notices as (select value n from jsonb_array_elements(base->'notices') union all select value from jsonb_array_elements(extra)),
  latest as (select n from all_notices order by (n->>'at')::timestamptz desc limit 80)
  select coalesce(jsonb_agg(n order by (n->>'at')::timestamptz desc), '[]'), count(*) filter (where not coalesce((n->>'read')::boolean, false)) into all_rows, unread from latest;
  return base || jsonb_build_object('notices', all_rows, 'unread', unread,
    'limited', coalesce((base->>'limited')::boolean, false) or jsonb_array_length(base->'notices') + jsonb_array_length(extra) > 80);
end $$;
revoke all on function clinic_finance.ec_report_notices(), clinic_finance.ec_inbox_merge(jsonb) from public, anon, authenticated;
do $$ begin
  if to_regprocedure('public.personal_home_inbox()') is null then raise notice 'personal home inbox not installed: no report notice'; return; end if;
  alter function public.personal_home_inbox() rename to home_inbox_before_ec_report;
  alter function public.home_inbox_before_ec_report() set schema clinic_finance;
  execute $f$create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
    'select clinic_finance.ec_inbox_merge(clinic_finance.home_inbox_before_ec_report())'$f$;
  revoke all on function public.personal_home_inbox(), clinic_finance.home_inbox_before_ec_report() from public, anon, authenticated;
  grant execute on function public.personal_home_inbox() to authenticated;
end $$;


savepoint before_steps;
do $t$
declare fm uuid; fmu uuid; sa uuid; sau uuid; rcu uuid; acu uuid; e text; r text; ok boolean; ok2 boolean; x jsonb; d date := (now() at time zone 'Africa/Cairo')::date;
  rid uuid; nb int; na int; fn_ int;
begin
  select p.id, p.user_id into fm, fmu from pg_temp.ec_pick('financial_manager') p;
  select p.id, p.user_id into sa, sau from pg_temp.ec_pick('super_admin', fm) p;
  select p.user_id into rcu from pg_temp.ec_pick('reception') p;
  select p.user_id into acu from pg_temp.ec_pick('accountant') p;
  -- no accountant login without a finance role on the server: borrow an active non-finance, non-reception account and make it an
  -- accountant inside this transaction only (rolled back with everything else), like tests/money-scope-contracts-flags-live-rollback.sql
  if acu is null then
    select a.user_id, a.role into acu, r from public.admins a
     where a.active and a.user_id is not null
       and a.role not in ('super_admin', 'general_manager', 'financial_manager', 'accountant', 'reception')
       and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id
                        and x.role in ('super_admin', 'general_manager', 'financial_manager', 'accountant', 'reception'))
     order by a.created_at limit 1;
    if acu is null then raise exception 'no active account to borrow as an accountant fixture'; end if;
    -- guard_admin_changes() lets only a super admin change a role: act as the first active primary super admin for this one update
    perform set_config('request.jwt.claim.sub', (select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1)::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', (select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1), 'role', 'authenticated')::text, true);
    update public.admins set role = 'accountant' where user_id = acu;
    perform set_config('request.jwt.claim.sub', '', true); perform set_config('request.jwt.claims', '', true);
    insert into _r(step, ok, detail) values ('fixture accountant', true, r || ' -> accountant (in this transaction only; no real accountant without a finance role)');
  end if;
  if fmu is null or sau is null then raise exception 'missing a real financial manager / super admin with a login'; end if;
  foreach r in array array['financial_manager', 'reception', 'accountant'] loop
    e := case r when 'financial_manager' then fmu::text when 'reception' then rcu::text else acu::text end;
    if e is null then insert into _r(step, ok, detail) values ('A ' || r, false, 'no active ' || r || ' login without a finance role'); continue; end if;
    perform set_config('request.jwt.claim.sub', e, true); perform set_config('request.jwt.claims', json_build_object('sub', e, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.role', 'authenticated', true); execute 'set local role authenticated';
    ok := false; begin perform public.clinic_finance_expenses_reports('list'); exception when insufficient_privilege then ok := true; end;
    ok2 := false; begin perform public.ec_report_due(true); exception when others then ok2 := sqlerrm like '%permission denied%' or sqlstate = '42501'; end;
    execute 'reset role';
    insert into _r(step, ok, detail) values ('A ' || r || ' refused', ok and ok2, 'owner only; server functions not callable');
  end loop;

  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true); perform set_config('request.jwt.claim.role', 'service_role', true);
  execute 'set local role service_role';
  x := public.ec_report_due(true);
  ok := (x->>'due')::boolean and (x->>'day')::date = d;
  rid := public.ec_report_store(jsonb_build_object('day', d, 'mail_count', 3, 'summary', 'DRYRUN تقرير تجربة', 'model', 'claude-haiku-5-5', 'sections',
    jsonb_build_array(jsonb_build_object('key', 'money', 'title', 'فواتير', 'items', jsonb_build_array(jsonb_build_object('title', 'DRYRUN', 'detail', 'x', 'due_date', '', 'recorded', false, 'link', 'https://mail.google.com/dryrun'))))));
  x := public.ec_report_due(false);
  ok2 := not (x->>'due')::boolean;
  perform public.ec_report_store(jsonb_build_object('day', d, 'mail_count', 4, 'summary', 'DRYRUN تاني', 'sections', '[]'::jsonb));
  execute 'reset role';
  insert into _r(step, ok, detail) values ('B server', ok and ok2 and (select count(*) = 1 and max(mail_count) = 4 from clinic_finance.ec_daily_reports where report_day = d),
    'forced due, stored, not due again today, replaced (one per day)');

  perform set_config('request.jwt.claims', json_build_object('sub', sau, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', sau::text, true); execute 'set local role authenticated';
  x := public.clinic_finance_expenses_reports('list');
  ok := jsonb_array_length(x->'reports') >= 1;
  x := public.clinic_finance_expenses_reports('settings', '{"enabled":false,"hour":7}');
  ok := ok and x->>'enabled' = 'false' and (x->>'hour')::int = 7;
  x := public.personal_home_inbox();
  na := jsonb_array_length(x->'notices');
  ok2 := exists (select 1 from jsonb_array_elements(x->'notices') n where n->>'type' = 'ec_daily_report');
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', fmu, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fmu::text, true); execute 'set local role authenticated';
  x := public.personal_home_inbox();
  fn_ := jsonb_array_length(x->'notices');
  execute 'reset role';
  insert into _r(step, ok, detail) values ('C owner only', ok and ok2 and not exists (select 1 from jsonb_array_elements(x->'notices') n where n->>'type' = 'ec_daily_report'),
    'SA: list + settings + notice in his inbox; FM inbox has no report notice');
  select n into nb from _before where admin = sa;
  insert into _r(step, ok, detail) values ('D inbox kept', nb is null or (na >= least(nb + 1, 80) and fn_ >= coalesce((select n from _before where admin = fm), 0)),
    'owner notices before ' || coalesce(nb::text, '?') || ' → after ' || na || '; FM before ' || coalesce((select n from _before where admin = fm)::text, '?') || ' → after ' || fn_);
end $t$;
select step, ok, detail from _r order by n;   -- table 1

-- E) undo the steps, then the rollback body (without begin / commit)
rollback to savepoint before_steps;
do $$ begin
  if to_regclass('clinic_finance.ec_daily_reports') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.ec_daily_reports) then raise exception 'فيه تقارير يومية اتعملت — الرجوع محتاج قرار المالك'; end if;
end $$;
do $$ begin
  if to_regprocedure('clinic_finance.home_inbox_before_ec_report()') is not null then
    drop function public.personal_home_inbox();
    alter function clinic_finance.home_inbox_before_ec_report() set schema public;
    alter function public.home_inbox_before_ec_report() rename to personal_home_inbox;
    revoke all on function public.personal_home_inbox() from public, anon;
    grant execute on function public.personal_home_inbox() to authenticated;
  end if;
end $$;
drop function clinic_finance.ec_inbox_merge(jsonb), clinic_finance.ec_report_notices();
drop function public.clinic_finance_expenses_reports(text, jsonb), public.ec_report_store(jsonb), public.ec_report_due(boolean);
drop table clinic_finance.ec_daily_reports;
alter table clinic_finance.ec_settings drop column report_hour, drop column report_enabled;

select 'E rollback body' step, to_regclass('clinic_finance.ec_daily_reports') is null and to_regprocedure('clinic_finance.home_inbox_before_ec_report()') is null
  and to_regprocedure('public.personal_home_inbox()') is not null ok, 'personal_home_inbox restored, report pieces gone' detail;   -- table 2
rollback;
