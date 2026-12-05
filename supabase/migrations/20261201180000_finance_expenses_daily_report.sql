-- «مصروفات ومطالبات» PR4 — «التقرير اليومي من الإيميلين» (owner via main chat 7, 2026-12-01: «وافق على التقرير اليومي من الإيميلين،
-- الساعة 9 الصبح»). Help 424.
--   * Every day at the owner's hour (default 9:00 Cairo — checked hourly by ec-sync in Cairo local time, so summer time is handled), the
--     server reads the mails of the LAST 24 HOURS in the two linked mailboxes (PR3's link, no other access): sender, subject, date, the
--     snippet + at most ~1500 characters, no attachments, never Spam / Promotions / Social. Claude writes an Egyptian-Arabic report:
--     money (invoices, charges, claims, due dates) · needs a reply / decision · account alerts (Meta / Google: verification, rejected ad,
--     failed payment) · anything urgent or odd. Mails already recorded in «مصروفات ومطالبات» are only marked «اتسجلت».
--   * PRIVACY: the mails themselves are NOT stored — only the report (its lines and a Gmail link per line). Read only (no reply / delete /
--     send). The super admin (owner) ONLY — not the financial manager (the personal mailbox is inside).
--   * Delivery: a notice in the owner's personal inbox (public.personal_home_inbox, merged like the shift notices) + «التقارير اليومية»
--     inside «مصروفات ومطالبات» with the archive. «وقّف التقرير» + the hour are settings (super admin).
-- Requires 20261201170000. Rollback: supabase/rollbacks/20261201180000_finance_expenses_daily_report.rollback.sql
begin;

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

commit;
