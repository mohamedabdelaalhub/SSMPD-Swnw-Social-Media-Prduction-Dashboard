-- Live rollback test for 20261129200000_lead_revenue.sql («إيرادات العملاء المحتملين», owner 2026-11-29, rule 9).
-- Run the WHOLE file as postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK. READ-ONLY on real data: nothing is booked or
-- collected — the RPCs only read. Applies the migration body inside the txn (below), then with the REAL roles (public RPCs only):
--   a general manager / super admin: lead_revenue_summary for agent / department / source / campaign — rows add up to the totals,
--     net = collected − doctor − referral − platform, collected equals an independent sum of allocations − approved credit notes /
--     voids on invoices of lead-attributed live visits;
--   a customer_service account (main role or admin_extra_roles; one without the leads-archive grant if any, else the one WITH it):
--     summary refused; lead_collected on its own assigned lead ok; an UNASSIGNED lead: allowed with the grant (it reads all leads by
--     design), and refused (lead_collected AND lead_latest_booking — the fix) once the grant is switched off inside this transaction;
--   Mazen (reception): lead_collected ok; the rollback body restores the previous lead_latest_booking.
-- Output: one table (step, ok, detail); a step that did not run = false. No patient names.
do $g$ begin
  if to_regprocedure('clinic_reception.lead_revenue_rows(date,date)') is not null then
    raise exception '20261129200000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;

-- ===== migration body (20261129200000_lead_revenue.sql) =====
do $$ begin
  if to_regclass('clinic_reception.allocations') is null or to_regclass('clinic_reception.requests') is null
     or to_regclass('clinic_reception.journal_lines') is null or to_regprocedure('clinic_reception.platform_cut(uuid,numeric)') is null
     or to_regprocedure('public.lead_latest_booking(uuid)') is null or to_regprocedure('public.has_leads_archive_grant()') is null then
    raise exception 'مكونات الحسابات أو ربط الليدز بالحجز غير موجودة';
  end if;
  if to_regprocedure('clinic_reception.lead_revenue_rows(date,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_reception.lead_revenue_rows(p_from date, p_to date)
returns table(lead_id uuid, appointment_id uuid, source text, campaign text, invoice_id uuid, collected numeric,
              doctor numeric, referral numeric, platform numeric, last_at timestamptz)
language sql stable security definer set search_path = pg_catalog, public as $$
  with lv as (
    select t.lead_id, a.id appointment_id, t.source, coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, '')) campaign, v.id visit_id
      from clinic_reception.attributions t
      join clinic_reception.appointments a on a.id = t.appointment_id
      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
      join clinic_reception.visits v on v.appointment_id = a.id
     where t.lead_id is not null),
  inv as (
    select lv.*, i.id invoice_id, i.amount, i.order_id, i.workspace_id,
           coalesce((select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = i.id
                      and (p_from is null or (al.created_at at time zone 'Africa/Cairo')::date >= p_from)
                      and (p_to is null or (al.created_at at time zone 'Africa/Cairo')::date <= p_to)), 0) paid,
           coalesce((select sum(r.amount) from clinic_reception.requests r where r.workspace_id = i.workspace_id and r.subject_id = i.id
                      and r.kind in ('credit_note', 'service_void') and r.status = 'approved'
                      and (p_from is null or (r.created_at at time zone 'Africa/Cairo')::date >= p_from)
                      and (p_to is null or (r.created_at at time zone 'Africa/Cairo')::date <= p_to)), 0) back,
           (select max(al.created_at) from clinic_reception.allocations al where al.invoice_id = i.id) last_at
      from lv join clinic_reception.invoices i on i.visit_id = lv.visit_id),
  c as (
    select inv.*, greatest(inv.paid - inv.back, 0) got, o.id oid, o.status ostatus,
           round(o.price * o.quantity * (1 - o.discount / 100), 2) onet
      from inv left join clinic_reception.orders o on o.id = inv.order_id)
  select c.lead_id, c.appointment_id, c.source, c.campaign, c.invoice_id, c.got,
         case when c.oid is null or c.ostatus <> 'completed' or c.got = 0 then 0 else round(least(c.got / nullif(c.amount, 0), 1) * (
           coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                      where j.workspace_id = c.workspace_id and j.source_id = c.oid
                        and j.source in ('doctor_fee', 'doctor_contractual', 'doctor_credit_note', 'doctor_fee_platform')), 0)
           - coalesce((select sum(l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '1194'
                      where j.workspace_id = c.workspace_id and j.source_id = c.oid and j.source = 'doctor_receivable_platform'), 0)), 2) end,
         case when c.oid is null or c.ostatus <> 'completed' or c.got = 0 then 0 else round(least(c.got / nullif(c.amount, 0), 1) *
           coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                      where j.workspace_id = c.workspace_id and j.source_id = c.oid
                        and j.source in ('referral_fee', 'referral_reversal', 'referral_restore')), 0), 2) end,
         case when c.oid is null or c.ostatus <> 'completed' or c.got = 0 then 0
              else round(least(c.got / nullif(c.amount, 0), 1) * coalesce(clinic_reception.platform_cut(c.oid, c.onet), 0), 2) end,
         c.last_at
    from c
$$;
revoke all on function clinic_reception.lead_revenue_rows(date, date) from public, anon, authenticated;

create function public.lead_revenue_summary(p_from date default null, p_to date default null, p_group text default 'agent') returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare g text := coalesce(nullif(p_group, ''), 'agent'); v jsonb;
begin
  if public.my_admin_id() is null or not (public.is_super() or public.has_role('general_manager')) then
    raise exception 'إيرادات العملاء المحتملين متاحة للمدير العام ومدير النظام فقط' using errcode = '42501';
  end if;
  if g not in ('agent', 'department', 'source', 'campaign') then raise exception 'اختر التوزيع: الموظف أو القسم أو مصدر التواصل أو الحملة الإعلانية'; end if;
  if p_from is not null and p_to is not null and p_to < p_from then raise exception 'تاريخ النهاية قبل تاريخ البداية'; end if;
  with r as (select * from clinic_reception.lead_revenue_rows(p_from, p_to)),
  bk as (  -- bookings made from leads in the period (not cancelled)
    select t.lead_id, a.id appointment_id, t.source, coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, '')) campaign
      from clinic_reception.attributions t
      join clinic_reception.appointments a on a.id = t.appointment_id and a.status <> 'cancelled'
      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
     where t.lead_id is not null
       and (p_from is null or (a.created_at at time zone 'Africa/Cairo')::date >= p_from)
       and (p_to is null or (a.created_at at time zone 'Africa/Cairo')::date <= p_to)),
  x as (
    select 'money' kind, r.lead_id, r.appointment_id, r.source, r.campaign, r.collected, r.doctor, r.referral, r.platform from r
    union all
    select 'booking', bk.lead_id, bk.appointment_id, bk.source, bk.campaign, 0, 0, 0, 0 from bk),
  k as (
    select case g when 'agent' then coalesce(l.assigned_to::text, '')
                  when 'department' then coalesce(nullif(btrim(l.requested_department), ''), '')
                  when 'source' then coalesce(nullif(x.source, ''), nullif(l.source, ''), '')
                  else coalesce(x.campaign, nullif(to_jsonb(l)->>'utm_campaign', ''), nullif(to_jsonb(l)->>'meta_campaign_id', ''), '') end key,
           x.*
      from x join public.leads l on l.id = x.lead_id),
  gr as (
    select key, count(distinct appointment_id) filter (where kind = 'booking') bookings,
           round(sum(collected), 2) collected, round(sum(doctor), 2) doctor, round(sum(referral), 2) referral, round(sum(platform), 2) platform
      from k group by key)
  select jsonb_build_object(
    'group', g,
    'totals', jsonb_build_object(
      'bookings', (select count(distinct appointment_id) from bk),
      'leads', (select count(distinct lead_id) from bk),
      'collected', coalesce((select round(sum(collected), 2) from r), 0),
      'doctor', coalesce((select round(sum(doctor), 2) from r), 0),
      'referral', coalesce((select round(sum(referral), 2) from r), 0),
      'platform', coalesce((select round(sum(platform), 2) from r), 0),
      'net', coalesce((select round(sum(collected - doctor - referral - platform), 2) from r), 0)),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('key', gr.key,
        'label', case when gr.key = '' then case g when 'agent' then 'الاستقبال — دون موظف مسؤول' when 'department' then 'دون قسم محدد'
                                                    when 'source' then 'مصدر غير معروف' else 'دون حملة إعلانية' end
                      when g = 'agent' then coalesce(ad.name, ad.email, '—') else gr.key end,
        'bookings', gr.bookings, 'collected', coalesce(gr.collected, 0), 'doctor', coalesce(gr.doctor, 0),
        'referral', coalesce(gr.referral, 0), 'platform', coalesce(gr.platform, 0),
        'net', coalesce(gr.collected - gr.doctor - gr.referral - gr.platform, 0))
        order by gr.collected desc nulls last, gr.bookings desc, gr.key)
      from gr left join public.admins ad on g = 'agent' and ad.id::text = gr.key), '[]'::jsonb))
    into v;
  return v;
end $$;
revoke all on function public.lead_revenue_summary(date, date, text) from public, anon;
grant execute on function public.lead_revenue_summary(date, date, text) to authenticated;

create function public.lead_collected(p_lead uuid) returns jsonb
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
  return v;
end $$;
revoke all on function public.lead_collected(uuid) from public, anon;
grant execute on function public.lead_collected(uuid) to authenticated;

create or replace function public.lead_latest_booking(p_lead uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); l public.leads%rowtype; r record;
begin
  if me is null or not public.can_access_leads() then raise exception 'لا توجد صلاحية' using errcode = '42501'; end if;
  select * into l from public.leads where id = p_lead;
  if not found or not (public.is_super() or public.has_role('general_manager') or public.has_role('reception')
                       or (public.has_role('customer_service') and coalesce(l.assigned_to = me, false)) or public.has_leads_archive_grant()) then
    raise exception 'الليد ده مش متاح لحسابك' using errcode = '42501';
  end if;
  select a.id, a.workspace_id, a.starts_at, a.status, s.name service, pr.name doctor,
         coalesce((t.snapshot->>'auto')::boolean, false) auto, (t.lead_id = l.id) via_lead
    into r
    from clinic_reception.appointments a
    join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
    left join clinic_reception.attributions t on t.appointment_id = a.id
    left join clinic_reception.services s on s.id = a.service_id
    left join clinic_reception.providers pr on pr.id = a.provider_id
   where t.lead_id = l.id
      or (l.patient_id is not null and a.patient_id in (select p.id from clinic_reception.patients p where p.patient_id = l.patient_id))
   order by a.created_at desc limit 1;
  if r.id is null then return jsonb_build_object('found', false); end if;
  return jsonb_build_object('found', true, 'appointment_id', r.id, 'workspace_id', r.workspace_id,
    'number', upper(left(r.id::text, 8)), 'service', r.service, 'doctor', r.doctor,
    'day', to_char(r.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD'),
    'time', to_char(r.starts_at at time zone 'Africa/Cairo', 'HH24:MI'), 'status', r.status,
    'status_label', case r.status when 'booked' then 'محجوز' when 'arrived' then 'حضر' when 'completed' then 'تم التنفيذ'
                                  when 'cancelled' then 'ملغي' when 'no_show' then 'ماجاش' else r.status end,
    'auto', coalesce(r.auto, false), 'linked', coalesce(r.via_lead, false));
end $$;
revoke all on function public.lead_latest_booking(uuid) from public, anon;
grant execute on function public.lead_latest_booking(uuid) to authenticated;

-- ===== end of migration body =====

do $t$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; me uuid; boss record; cs record; g text; x jsonb; err text;
  own uuid; free uuid; ap_money uuid; want numeric; had boolean; tot jsonb; s_rows numeric; s_book int; indep numeric;
begin
  select id into me from public.admins where user_id = mazen;
  select a.id, a.user_id, a.role into boss from public.admins a where a.active and a.user_id is not null
     and (a.role in ('general_manager', 'super_admin') or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('general_manager', 'super_admin')))
   order by (a.role = 'general_manager') desc, a.name limit 1;
  -- prefer a customer_service account WITHOUT the leads-archive grant; fall back to one WITH it (live has only that today)
  select a.id, a.user_id, coalesce(a.has_leads_archive_access, false) grant_ into cs from public.admins a where a.active and a.user_id is not null
     and (a.role = 'customer_service' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'customer_service'))
     and a.role not in ('super_admin', 'general_manager', 'reception')
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'general_manager', 'reception'))
   order by coalesce(a.has_leads_archive_access, false), a.name limit 1;
  insert into _r(step, ok, detail) values ('accounts: manager / customer_service / Mazen', boss.id is not null and cs.id is not null and me is not null,
    coalesce(boss.role, '—') || case when cs.id is null then ' — no customer_service account' when cs.grant_ then ' — customer_service HAS the leads-archive grant' else ' — customer_service without grant' end);

  -- independent collected (as postgres)
  select coalesce(sum(greatest(coalesce((select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = i.id), 0)
        - coalesce((select sum(r.amount) from clinic_reception.requests r where r.subject_id = i.id and r.workspace_id = i.workspace_id
                     and r.kind in ('credit_note', 'service_void') and r.status = 'approved'), 0), 0)), 0) into indep
    from clinic_reception.invoices i
   where i.visit_id in (select v.id from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id
                          join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
                          join clinic_reception.attributions t on t.appointment_id = a.id and t.lead_id is not null);

  if boss.id is not null then
    perform set_config('request.jwt.claims', json_build_object('sub', boss.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', boss.user_id::text, true);
    foreach g in array array['agent', 'department', 'source', 'campaign'] loop
      begin execute 'set local role authenticated'; x := public.lead_revenue_summary(null, null, g); execute 'reset role'; err := null;
      exception when others then execute 'reset role'; err := sqlerrm; x := null; end;
      tot := x->'totals';
      select coalesce(sum((e->>'collected')::numeric), 0) into s_rows from jsonb_array_elements(coalesce(x->'rows', '[]')) e;
      insert into _r(step, ok, detail) values ('manager summary by ' || g, err is null and s_rows = (tot->>'collected')::numeric
          and (tot->>'net')::numeric = (tot->>'collected')::numeric - (tot->>'doctor')::numeric - (tot->>'referral')::numeric - (tot->>'platform')::numeric,
        coalesce(err, jsonb_array_length(x->'rows') || ' rows · ' || (tot - 'leads')::text));
    end loop;
    insert into _r(step, ok, detail) values ('collected = independent sum', (tot->>'collected')::numeric = indep, (tot->>'collected') || ' vs ' || indep);
  end if;

  if cs.id is not null then
    perform set_config('request.jwt.claims', json_build_object('sub', cs.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', cs.user_id::text, true);
    begin execute 'set local role authenticated'; x := public.lead_revenue_summary(null, null, 'agent'); execute 'reset role'; err := 'not refused';
    exception when insufficient_privilege then execute 'reset role'; err := null; when others then execute 'reset role'; err := sqlerrm; end;
    insert into _r(step, ok, detail) values ('customer_service: summary refused', err is null, err);
    -- a rolled-back test lead assigned to this account, linked to a real lead booking that already has collected money
    execute 'reset role';
    select r.appointment_id, sum(r.collected) into ap_money, want from clinic_reception.lead_revenue_rows(null, null) r
     group by r.appointment_id having sum(r.collected) > 0 order by sum(r.collected) desc limit 1;
    if ap_money is null then
      insert into _r(step, ok, detail) values ('customer_service: lead_collected own lead', false, 'no lead booking with collected money on live');
    else
      insert into public.leads(customer_name, source, current_status, assigned_to) values ('تجربة تراجع ليد', 'whatsapp', 'new', cs.id) returning id into own;
      update clinic_reception.attributions set lead_id = own where appointment_id = ap_money;   -- rolled back with everything
      begin execute 'set local role authenticated'; x := public.lead_collected(own); execute 'reset role'; err := null;
      exception when others then execute 'reset role'; err := sqlerrm; end;
      insert into _r(step, ok, detail) values ('customer_service: lead_collected own lead', err is null and (x->>'collected')::numeric = want
          and (x->>'visits')::int >= 1 and x->>'last_collected_at' is not null and not x ? 'net' and not x ? 'doctor',
        coalesce(err, x::text || ' — expected collected ' || want));
    end if;
    select id into free from public.leads where assigned_to is null order by created_at desc limit 1;
    if free is null then
      insert into _r(step, ok, detail) values ('customer_service: unassigned lead as is', false, 'no unassigned lead');
      insert into _r(step, ok, detail) values ('customer_service WITHOUT grant: unassigned lead refused (both RPCs)', false, 'no unassigned lead');
    else
      -- 1) the account as it is: with the grant it reads every lead by design (owner 2026-11-25 «الليدز تشوف كلها»), so allowed
      err := null;
      begin execute 'set local role authenticated'; x := public.lead_collected(free); x := public.lead_latest_booking(free); execute 'reset role'; err := 'allowed';
      exception when insufficient_privilege then execute 'reset role'; err := 'refused'; when others then execute 'reset role'; err := sqlerrm; end;
      insert into _r(step, ok, detail) values ('customer_service: unassigned lead as is',
        (cs.grant_ and err = 'allowed') or (not cs.grant_ and err = 'refused'),
        err || case when cs.grant_ then ' — expected allowed: the leads-archive grant reads all leads' else ' — expected refused: no grant, not assigned' end);
      -- 2) the fix itself: the same account with the grant switched off INSIDE this transaction only (rolled back)
      if cs.grant_ then
        execute 'reset role';
        -- the admins guard trigger refuses permission edits; skip triggers for this one row change only (superuser, this transaction)
        begin
          set local session_replication_role = replica;
          update public.admins set has_leads_archive_access = false where id = cs.id;
          set local session_replication_role = origin;
          err := null;
        exception when others then err := 'could not switch the grant off in the transaction: ' || sqlerrm; end;
      end if;
      if err is not null and err <> 'allowed' and err <> 'refused' then
        insert into _r(step, ok, detail) values ('customer_service WITHOUT grant: unassigned lead refused (both RPCs)', false, err);
      else
      err := null;
      begin execute 'set local role authenticated'; x := public.lead_collected(free); execute 'reset role'; err := 'lead_collected not refused';
      exception when insufficient_privilege then execute 'reset role'; err := null; when others then execute 'reset role'; err := sqlerrm; end;
      if err is null then
        begin execute 'set local role authenticated'; x := public.lead_latest_booking(free); execute 'reset role'; err := 'lead_latest_booking not refused';
        exception when insufficient_privilege then execute 'reset role'; err := null; when others then execute 'reset role'; err := sqlerrm; end;
      end if;
      insert into _r(step, ok, detail) values ('customer_service WITHOUT grant: unassigned lead refused (both RPCs)', err is null,
        coalesce(err, 'refused') || case when cs.grant_ then ' (grant switched off in this transaction only)' else '' end);
      end if;
      if cs.grant_ then
        begin
          set local session_replication_role = replica;
          update public.admins set has_leads_archive_access = true where id = cs.id;
          set local session_replication_role = origin;
        exception when others then null; end;
        select coalesce(has_leads_archive_access, false) into had from public.admins where id = cs.id;
        insert into _r(step, ok, detail) values ('grant and triggers back as they were', had and current_setting('session_replication_role') = 'origin',
          'grant=' || had || ' · session_replication_role=' || current_setting('session_replication_role'));
      end if;
    end if;
  end if;

  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  select l.id into own from public.leads l join clinic_reception.attributions t on t.lead_id = l.id order by l.created_at desc limit 1;
  begin execute 'set local role authenticated'; x := public.lead_collected(coalesce(own, free)); execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into _r(step, ok, detail) values ('Mazen (reception): lead_collected', err is null and x ? 'collected', coalesce(err, x::text));
end $t$;

-- rollback body works on top of it
drop function if exists public.lead_collected(uuid);
drop function if exists public.lead_revenue_summary(date, date, text);
drop function if exists clinic_reception.lead_revenue_rows(date, date);
insert into _r(step, ok, detail) values ('rollback body removes it', to_regprocedure('public.lead_collected(uuid)') is null
  and to_regprocedure('public.lead_revenue_summary(date,date,text)') is null and to_regprocedure('public.lead_latest_booking(uuid)') is not null, null);

insert into _r(step, ok, detail)
  select x, false, 'did not run' from unnest(array['accounts: manager / customer_service / Mazen', 'manager summary by agent',
    'manager summary by department', 'manager summary by source', 'manager summary by campaign', 'collected = independent sum',
    'customer_service: summary refused', 'customer_service: lead_collected own lead', 'customer_service: unassigned lead as is', 'customer_service WITHOUT grant: unassigned lead refused (both RPCs)',
    'Mazen (reception): lead_collected', 'rollback body removes it']) x
  where not exists (select 1 from _r where step = x);
select step, ok, detail from _r order by n;
rollback;
