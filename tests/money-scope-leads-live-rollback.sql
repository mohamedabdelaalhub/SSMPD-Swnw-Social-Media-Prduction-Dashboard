-- Live dry-run for 20261201140000_money_scope_leads.sql («فصل الأرقام المالية» PR1). ONE transaction ending in ROLLBACK, run as
-- postgres. Nothing is kept. The migration body is copied verbatim between the markers (tests/money-scope-leads-sql.cjs checks it).
-- Real accounts, real leads:
--   «CS» = an account with customer_service (primary or extra — live it is page_manager + extra customer_service) and no finance /
--   reception role at all.
--   L_COL = the latest lead with collected money (lead_revenue_rows), L_INV = the latest lead with uploaded lead_invoices — both are
--   assigned to «CS» INSIDE this transaction (fixture, rolled back).
--   one active account per role (primary or extra) WITHOUT an extra finance role: reception, general_manager, super_admin,
--   financial_manager, accountant; + the archive-grant holder(s) without a finance role; + up to 3 accounts holding an EXTRA
--   finance role (checked separately: money_scope must be "all" for them).
-- BEFORE vs AFTER, as each account:
--   money_scope (after only), lead_collected(L_COL), lead_invoice_rows(L_INV) (after only), direct count + sum(amount) of
--   lead_invoices, lead_revenue_summary(agent) fingerprint.
-- Expected: CS loses «collected» / «last_collected_at» (visits equal), loses direct invoice rows, gets lead_invoice_rows without
-- amount; the archive grant without a finance role: same; reception / GM / super: identical answers before and after;
-- accountant / FM: lead_revenue_summary refused before, answered after with the same fingerprint as GM; CS / reception still refused.
begin;
savepoint ms_guard;
select set_config('ms_live.in_txn', 'yes', true);
create temp table ms_res(n serial, step text, who text, expected text, actual text, ok boolean);
create temp table ms_calls(phase text, who text, call text, status text, val jsonb);
create temp table ms_people(label text, admin_id uuid, user_id uuid);
do $p$
declare l_col uuid; l_inv uuid; cs uuid; r record;
  fin text[] := array['super_admin', 'general_manager', 'financial_manager', 'accountant'];
begin
  if current_setting('ms_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  -- a plain customer-service account (no extra finance role) for the fixture
  -- live: nobody has customer_service as the PRIMARY role; the real customer-service employee is page_manager + an extra
  -- customer_service role. Take any account with customer_service (primary or extra) and NO finance / reception role at all.
  select a.id into cs from public.admins a
   where a.active and a.user_id is not null
     and (a.role = 'customer_service' or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = 'customer_service'))
     and a.role <> all(fin || array['reception'])
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin || array['reception']))
   order by (a.role = 'customer_service') desc, a.created_at limit 1;
  -- fixture (rolled back): the most recent lead with collected money and the most recent lead with uploaded invoices are assigned to
  -- that CS account inside this transaction (no CS-assigned collected lead exists live yet)
  select x.lead_id into l_col from clinic_reception.lead_revenue_rows(null, null) x where x.collected > 0 group by x.lead_id order by max(x.last_at) desc limit 1;
  select i.lead_id into l_inv from public.lead_invoices i order by i.uploaded_at desc limit 1;
  if cs is not null then update public.leads set assigned_to = cs where id in (l_col, l_inv); end if;
  perform set_config('ms_live.l_col', coalesce(l_col::text, ''), true);
  perform set_config('ms_live.l_inv', coalesce(l_inv::text, ''), true);
  if cs is not null then insert into ms_people select 'CS (fixture assignee)', a.id, a.user_id from public.admins a where a.id = cs; end if;
  -- one account per role, WITHOUT any extra finance role (an extra finance role is checked separately below)
  for r in select unnest(array['reception', 'general_manager', 'super_admin', 'financial_manager', 'accountant']) role loop
    insert into ms_people select r.role, a.id, a.user_id from public.admins a
     where a.active and a.user_id is not null and (a.role = r.role or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = r.role))
       and (r.role = any(fin) or not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin)))
     order by (a.role = r.role) desc, a.created_at limit 1;
  end loop;
  insert into ms_people select 'archive grant, ' || a.role, a.id, a.user_id from public.admins a
   where a.active and a.user_id is not null and a.has_leads_archive_access and a.role <> all(fin || array['reception'])
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin));
  insert into ms_people select 'extra finance role (' || a.role || ' + ' || x.role || ')', a.id, a.user_id from public.admin_extra_roles x join public.admins a on a.id = x.admin_id
   where a.active and a.user_id is not null and x.role = any(fin) and a.role <> all(fin) limit 3;
  insert into ms_res(step, who, expected, actual, ok) values
    ('fixture CS account', coalesce(cs::text, 'none'), 'a plain customer-service account', coalesce(cs::text, 'none'), cs is not null),
    ('fixture L_COL', coalesce(l_col::text, 'none'), 'a lead with collected money (assigned to the CS account in this transaction)', coalesce(l_col::text, 'none'), l_col is not null),
    ('fixture L_INV', coalesce(l_inv::text, 'none'), 'a lead with uploaded invoices (none is acceptable)', coalesce(l_inv::text, 'none'), true);
end
$p$;

create or replace function pg_temp.ms_probe(p_phase text) returns void language plpgsql as $probe$
declare p record; c text; v jsonb; st text; n bigint; s numeric;
  calls text[] := array['money_scope', 'lead_collected', 'lead_invoice_rows', 'direct lead_invoices', 'lead_revenue_summary'];
  l_col uuid := nullif(current_setting('ms_live.l_col', true), '')::uuid; l_inv uuid := nullif(current_setting('ms_live.l_inv', true), '')::uuid;
begin
  for p in select * from ms_people loop
    foreach c in array calls loop
      st := 'ok'; v := null;
      if c in ('money_scope', 'lead_invoice_rows') and p_phase = 'before' then continue; end if;
      if c = 'lead_invoice_rows' and l_inv is null then continue; end if;
      begin
        perform set_config('request.jwt.claim.sub', p.user_id::text, true);
        perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        if c = 'money_scope' then execute 'select to_jsonb(public.money_scope())' into v;
        elsif c = 'lead_collected' then v := public.lead_collected(l_col);
        elsif c = 'lead_invoice_rows' then execute 'select public.lead_invoice_rows($1)' into v using l_inv;
        elsif c = 'direct lead_invoices' then select count(*), coalesce(sum(amount), 0) into n, s from public.lead_invoices; v := jsonb_build_object('rows', n, 'sum', s);
        else v := jsonb_build_object('md5', md5(public.lead_revenue_summary(null, null, 'agent')::text)); end if;
        execute 'reset role';
      exception when others then st := 'error ' || sqlstate; v := to_jsonb(left(sqlerrm, 100));
      end;
      execute 'reset role';
      insert into ms_calls values (p_phase, p.label, c, st, v);
    end loop;
  end loop;
end
$probe$;
select pg_temp.ms_probe('before');
-- >>> body >>>

do $$ begin
  if to_regprocedure('clinic_reception.lead_supply_rows(date,date)') is null or to_regprocedure('public.lead_collected(uuid)') is null then
    raise exception 'طبّق صافي الليدز بعد المستلزمات والإعلانات (20261201120000) أولًا';
  end if;
  if to_regprocedure('public.money_scope()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- ---------- money scope ----------
create function public.money_scope() returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select case
    when public.my_admin_id() is null then 'none'
    when public.has_role('super_admin') or public.has_role('general_manager')
      or public.has_role('financial_manager') or public.has_role('accountant') then 'all'
    when public.has_role('reception') then 'reception'
    else 'none' end;
$$;
revoke all on function public.money_scope() from public, anon;
grant execute on function public.money_scope() to authenticated, service_role;
comment on function public.money_scope() is 'فصل الأرقام المالية (2026-12-01): all = super/GM/FM/accountant, reception = reception, none = everyone else (counts only)';

-- ---------- 1) lead_collected ----------
create or replace function public.lead_collected(p_lead uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); l public.leads%rowtype; v jsonb;
begin
  if me is null or not public.can_access_leads() then raise exception 'لا توجد صلاحية' using errcode = '42501'; end if;
  select * into l from public.leads where id = p_lead;
  if not found or not (public.is_super() or public.has_role('general_manager') or public.has_role('reception')
                       or (public.has_role('customer_service') and coalesce(l.assigned_to = me, false)) or public.has_leads_archive_grant()) then
    raise exception 'الليد ده مش متاح لحسابك' using errcode = '42501';
  end if;
  select jsonb_build_object('collected', coalesce(round(sum(r.collected), 2), 0),
           'visits', count(distinct r.appointment_id) filter (where r.collected > 0),
           'last_collected_at', to_char(max(r.last_at) filter (where r.collected > 0) at time zone 'Africa/Cairo', 'YYYY-MM-DD'))
    into v from clinic_reception.lead_revenue_rows(null, null) r where r.lead_id = p_lead;
  -- فصل الأرقام المالية: no amount (and no payment date) for a role outside the money scopes — the visit count stays
  if public.money_scope() = 'none' then v := jsonb_build_object('visits', v -> 'visits', 'money_hidden', true); end if;
  return v;
end $$;
revoke all on function public.lead_collected(uuid) from public, anon;
grant execute on function public.lead_collected(uuid) to authenticated;

-- ---------- 2) lead_invoices ----------
drop policy if exists "lead_invoices select" on public.lead_invoices;
create policy "lead_invoices select" on public.lead_invoices
  for select using (public.is_super() or public.has_role('general_manager') or public.has_role('reception'));
drop policy if exists "leads archive grant select" on public.lead_invoices;
create policy "leads archive grant select" on public.lead_invoices
  for select to authenticated using (public.has_leads_archive_grant() and public.money_scope() <> 'none');

create function public.lead_invoice_rows(p_lead uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); l public.leads%rowtype; show_amount boolean;
begin
  if me is null or not (public.can_access_leads() or public.has_leads_archive_grant()) then raise exception 'لا توجد صلاحية' using errcode = '42501'; end if;
  select * into l from public.leads where id = p_lead;
  -- same visibility the old "lead_invoices select" policy + the archive grant gave
  if not found or not (public.is_super() or public.has_role('general_manager') or public.has_role('reception')
                       or (public.has_role('customer_service') and coalesce(l.assigned_to = me, false)) or public.has_leads_archive_grant()) then
    raise exception 'الليد ده مش متاح لحسابك' using errcode = '42501';
  end if;
  show_amount := public.money_scope() <> 'none';
  return coalesce((select jsonb_agg(case when show_amount then to_jsonb(i) else to_jsonb(i) - 'amount' end order by i.uploaded_at desc)
                     from public.lead_invoices i where i.lead_id = p_lead), '[]'::jsonb);
end $$;
revoke all on function public.lead_invoice_rows(uuid) from public, anon;
grant execute on function public.lead_invoice_rows(uuid) to authenticated;

-- ---------- 3) lead_revenue_summary: money scope 'all' (adds financial manager + accountant) ----------
create or replace function public.lead_revenue_summary(p_from date default null, p_to date default null, p_group text default 'agent') returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare g text := coalesce(nullif(p_group, ''), 'agent'); v jsonb;
begin
  if public.money_scope() <> 'all' then
    raise exception 'إيرادات العملاء المحتملين متاحة للإدارة والحسابات فقط' using errcode = '42501';
  end if;
  if g not in ('agent', 'department', 'source', 'campaign') then raise exception 'اختر التوزيع: الموظف أو القسم أو مصدر التواصل أو الحملة الإعلانية'; end if;
  if p_from is not null and p_to is not null and p_to < p_from then raise exception 'تاريخ النهاية قبل تاريخ البداية'; end if;
  with r as (select * from clinic_reception.lead_revenue_rows(p_from, p_to)),
  s as (select * from clinic_reception.lead_supply_rows(p_from, p_to)),
  ad as (select * from clinic_reception.lead_ad_rows(p_from, p_to)),
  bk as (  -- bookings made from leads in the period (not cancelled)
    select t.lead_id, a.id appointment_id, t.source, coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, '')) campaign
      from clinic_reception.attributions t
      join clinic_reception.appointments a on a.id = t.appointment_id and a.status <> 'cancelled'
      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
     where t.lead_id is not null
       and (p_from is null or (a.created_at at time zone 'Africa/Cairo')::date >= p_from)
       and (p_to is null or (a.created_at at time zone 'Africa/Cairo')::date <= p_to)),
  x as (
    select 'money' kind, r.lead_id, r.appointment_id, r.source, r.campaign, r.collected, r.doctor, r.referral, r.platform, 0::numeric supplies, 0::numeric ads from r
    union all
    select 'booking', bk.lead_id, bk.appointment_id, bk.source, bk.campaign, 0, 0, 0, 0, 0, 0 from bk
    union all
    select 'supply', s.lead_id, s.appointment_id, s.source, s.campaign, 0, 0, 0, 0, s.supplies, 0 from s
    union all
    select 'ad', ad.lead_id, null, null, ad.campaign, 0, 0, 0, 0, 0, ad.ads from ad),
  k as (
    select case
             when x.kind = 'ad' and x.lead_id is null then case g when 'campaign' then coalesce(x.campaign, '~ads') else '~ads' end
             when g = 'agent' then coalesce(case when x.kind = 'ad' then
                    (select clinic_reception.lead_booking_agent(a.id) from clinic_reception.attributions t join clinic_reception.appointments a on a.id = t.appointment_id
                      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live' where t.lead_id = x.lead_id order by a.created_at desc limit 1)
                  else clinic_reception.lead_booking_agent(x.appointment_id) end::text, l.assigned_to::text, '')
             when g = 'department' then coalesce(nullif(btrim(l.requested_department), ''), '')
             when g = 'source' then coalesce(case when x.kind = 'ad' then nullif(l.source, '') else coalesce(nullif(x.source, ''), nullif(l.source, '')) end, '')
             else coalesce(case when x.kind = 'ad' then x.campaign else clinic_reception.lead_meta_campaign(l.id) end,
                           x.campaign, nullif(to_jsonb(l)->>'utm_campaign', ''), nullif(to_jsonb(l)->>'meta_campaign_id', ''), '') end key,
           x.*
      from x left join public.leads l on l.id = x.lead_id),
  gr as (
    select key, count(distinct appointment_id) filter (where kind = 'booking') bookings,
           round(sum(collected), 2) collected, round(sum(doctor), 2) doctor, round(sum(referral), 2) referral, round(sum(platform), 2) platform,
           round(sum(supplies), 2) supplies, round(sum(ads), 2) ads
      from k group by key),
  tot as (
    select coalesce((select round(sum(collected), 2) from r), 0) collected, coalesce((select round(sum(doctor), 2) from r), 0) doctor,
           coalesce((select round(sum(referral), 2) from r), 0) referral, coalesce((select round(sum(platform), 2) from r), 0) platform,
           coalesce((select round(sum(supplies), 2) from s), 0) supplies, coalesce((select round(sum(ads), 2) from ad), 0) ads)
  select jsonb_build_object(
    'group', g,
    'totals', (select jsonb_build_object(
      'bookings', (select count(distinct appointment_id) from bk),
      'leads', (select count(distinct lead_id) from bk),
      'collected', tot.collected, 'doctor', tot.doctor, 'referral', tot.referral, 'platform', tot.platform,
      'supplies', tot.supplies, 'ads', tot.ads,
      'net', tot.collected - tot.doctor - tot.referral - tot.platform - tot.supplies - tot.ads) from tot),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('key', gr.key,
        'label', case when gr.key = '~ads' then case g when 'campaign' then 'حملات غير معروفة' else 'إعلانات حملات دون عملاء في الفترة' end
                      when gr.key = '' then case g when 'agent' then 'دون موظف مسؤول' when 'department' then 'دون قسم محدد'
                                                    when 'source' then 'مصدر غير معروف' else 'دون حملة إعلانية' end
                      when g = 'agent' then coalesce(ad.name, ad.email, '—')
                      when g = 'campaign' then coalesce((select max(d.campaign_name) from public.meta_ads_daily d where d.campaign_id = gr.key), gr.key)
                      else gr.key end,
        'bookings', gr.bookings, 'collected', coalesce(gr.collected, 0), 'doctor', coalesce(gr.doctor, 0),
        'referral', coalesce(gr.referral, 0), 'platform', coalesce(gr.platform, 0),
        'supplies', coalesce(gr.supplies, 0), 'ads', coalesce(gr.ads, 0),
        'net', coalesce(gr.collected, 0) - coalesce(gr.doctor, 0) - coalesce(gr.referral, 0) - coalesce(gr.platform, 0) - coalesce(gr.supplies, 0) - coalesce(gr.ads, 0))
        order by gr.collected desc nulls last, gr.bookings desc, gr.ads desc, gr.key)
      from gr left join public.admins ad on g = 'agent' and ad.id::text = gr.key), '[]'::jsonb))
    into v;
  return v;
end $$;
revoke all on function public.lead_revenue_summary(date, date, text) from public, anon;
grant execute on function public.lead_revenue_summary(date, date, text) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.ms_probe('after');
-- the checks
insert into ms_res(step, who, expected, actual, ok)
select a.call, a.who, e.expected, a.status || ' ' || coalesce(a.val::text, ''), e.ok
  from ms_calls a left join ms_calls b on b.who = a.who and b.call = a.call and b.phase = 'before'
  cross join lateral (select
    case
      when a.call = 'money_scope' then
        case when a.who like 'CS%' or a.who like 'archive grant%' then '"none"' when a.who = 'reception' then '"reception"' else '"all"' end
      when a.call = 'lead_collected' and (a.who like 'CS%' or a.who like 'archive grant%') then 'visits only, money_hidden (visits = before)'
      when a.call = 'lead_collected' then 'identical to before'
      when a.call = 'lead_invoice_rows' and (a.who like 'CS%' or a.who like 'archive grant%') then 'rows without amount (or refused when the lead is not theirs)'
      when a.call = 'lead_invoice_rows' and a.who in ('reception', 'general_manager', 'super_admin') then 'rows with amount'
      when a.call = 'lead_invoice_rows' then 'whatever (FM / accountant have no leads module)'
      when a.call = 'direct lead_invoices' and (a.who like 'CS%' or a.who like 'archive grant%') then '0 rows'
      when a.call = 'direct lead_invoices' then 'identical to before'
      when a.call = 'lead_revenue_summary' and (a.who in ('financial_manager', 'accountant') or a.who like 'extra finance role%') then 'ok (was refused unless GM/super)'
      when a.call = 'lead_revenue_summary' and a.who in ('general_manager', 'super_admin') then 'identical to before'
      when a.call = 'lead_revenue_summary' then 'refused 42501' end as expected,
    case
      when a.call = 'money_scope' then a.val = (case when a.who like 'CS%' or a.who like 'archive grant%' then '"none"' when a.who = 'reception' then '"reception"' else '"all"' end)::jsonb
      when a.call = 'lead_collected' and (a.who like 'CS%' or a.who like 'archive grant%') then
        a.status = b.status and (a.status <> 'ok' or (a.val ? 'money_hidden' and not a.val ? 'collected' and not a.val ? 'last_collected_at' and a.val -> 'visits' = b.val -> 'visits'))
      when a.call = 'lead_collected' then a.status = b.status and a.val = b.val
      when a.call = 'lead_invoice_rows' and (a.who like 'CS%' or a.who like 'archive grant%') then
        a.status <> 'ok' or not exists (select 1 from jsonb_array_elements(a.val) e where e ? 'amount')
      when a.call = 'lead_invoice_rows' and a.who in ('reception', 'general_manager', 'super_admin') then
        a.status = 'ok' and not exists (select 1 from jsonb_array_elements(a.val) e where not e ? 'amount')
      when a.call = 'lead_invoice_rows' then true
      when a.call = 'direct lead_invoices' and (a.who like 'CS%' or a.who like 'archive grant%') then a.status = 'ok' and (a.val ->> 'rows')::int = 0
      when a.call = 'direct lead_invoices' then a.status = b.status and a.val = b.val
      when a.call = 'lead_revenue_summary' and (a.who in ('financial_manager', 'accountant') or a.who like 'extra finance role%') then
        a.status = 'ok' and a.val = (select g.val from ms_calls g where g.phase = 'after' and g.who = 'general_manager' and g.call = 'lead_revenue_summary')
      when a.call = 'lead_revenue_summary' and a.who in ('general_manager', 'super_admin') then a.status = b.status and a.val = b.val
      when a.call = 'lead_revenue_summary' then a.status = 'error 42501' end as ok) e
 where a.phase = 'after';
insert into ms_res(step, who, expected, actual, ok)
select 'before (for the record)', who || ' / ' || call, '-', status || ' ' || left(coalesce(val::text, ''), 120), true from ms_calls where phase = 'before';
insert into ms_res(step, who, expected, actual, ok)
select 'VERDICT', count(*) || ' checks', 'all ok', count(*) filter (where not coalesce(ok, false)) || ' failed', bool_and(coalesce(ok, false)) from ms_res;
select n, step, who, expected, actual, ok from ms_res order by coalesce(ok, false), n;
rollback;
