-- Live dry-run for 20261210490000_leads_rpcs_branch.sql (leads per branch, step B1b-1: the 10 definer RPCs of the leads screen). ONE
-- transaction ending in ROLLBACK, run as postgres. Nothing is kept. The migration body is copied verbatim between the markers
-- (tests/leads-rpcs-branch-sql.cjs checks it). Output: ONE table (step, ok, detail) — counts / md5 / error codes only, never names or phones.
-- Real accounts: the first active super_admin («كل الفروع» and Sono picked), the first active general_manager (if any) and a plain reception
-- account (docs/LIVE-TESTS.md snippet). Real data: the newest lead with a booking, the newest live-workspace patient with a lead, the last 30 days.
-- Expected: every ok = true (last row «all checks»): each of the 10 RPCs returns the same md5 (or the same error code) before and after for
-- every account; fixture (a temp Zamzam copy of that lead, created now): the owner with Zamzam picked sees only it (cards, kpis, funnel) and is
-- refused the Sono lead; «كل الفروع» = Sono + 1; reception (Sono) never sees it.
begin;
create temp table lr_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table lr_people(label text, admin_id uuid, user_id uuid, pick uuid) on commit drop;
create temp table lr_args(k text primary key, v text) on commit drop;
create temp table lr_before(label text, fn text, sig text, primary key (label, fn)) on commit drop;
create function pg_temp.lr_as(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims', case when p_user is null then '' else jsonb_build_object('sub', p_user, 'role', 'authenticated')::text end, true),
         set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true) $$;
create function pg_temp.lr_pick(p_admin uuid, p_branch uuid) returns void language plpgsql as $$ begin
  delete from public.admin_active_branch where admin_id = p_admin;
  if p_branch is not null then insert into public.admin_active_branch(admin_id, branch_id) values (p_admin, p_branch); end if; end $$;
create function pg_temp.lr_sig(p_call text) returns text language plpgsql as $$ declare s text; begin
  execute 'select md5((' || p_call || ')::text)' into s; return coalesce(s, 'null');
exception when others then return 'ERR ' || sqlstate; end $$;
create function pg_temp.lr_calls() returns table(fn text, call text) language sql as $$
  select * from (values
    ('leads_dashboard_kpis', format('public.leads_dashboard_kpis(%L::date, %L::date)', (select v from lr_args where k = 'd0'), (select v from lr_args where k = 'd1'))),
    ('lead_card_facts', format('public.lead_card_facts(%L::uuid[])', (select v from lr_args where k = 'ids'))),
    ('lead_booking_funnel', format('public.lead_booking_funnel(%L::date, %L::date)', (select v from lr_args where k = 'd0'), (select v from lr_args where k = 'd1'))),
    ('lead_booking_funnel_by', format('public.lead_booking_funnel_by(%L::date, %L::date, %L)', (select v from lr_args where k = 'd0'), (select v from lr_args where k = 'd1'), 'source')),
    ('lead_revenue_summary', format('public.lead_revenue_summary(%L::date, %L::date, %L)', (select v from lr_args where k = 'd0'), (select v from lr_args where k = 'd1'), 'agent')),
    ('leads_activity_feed', format('public.leads_activity_feed(%L::uuid, %L::date, %L::date, 200)', (select v from lr_args where k = 'agent'), (select v from lr_args where k = 'd0'), (select v from lr_args where k = 'd1'))),
    ('clinic_reception_patient_leads', format('public.clinic_reception_patient_leads(%L::uuid, %L::uuid)', (select v from lr_args where k = 'ws'), (select v from lr_args where k = 'patient'))),
    ('lead_collected', format('public.lead_collected(%L::uuid)', (select v from lr_args where k = 'lead'))),
    ('lead_invoice_rows', format('public.lead_invoice_rows(%L::uuid)', (select v from lr_args where k = 'lead'))),
    ('lead_latest_booking', format('public.lead_latest_booking(%L::uuid)', (select v from lr_args where k = 'lead')))) c(fn, call) $$;
do $p$
declare sa record; rec record; r record; c record; d1 date := (now() at time zone 'Africa/Cairo')::date;
begin
  select xa.id, xa.user_id into sa from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  if sa.id is null then raise exception 'no super_admin to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec.id is null then raise exception 'no plain reception account to test with'; end if;
  insert into lr_people values ('1 owner all branches', sa.id, sa.user_id, null), ('2 owner Sono picked', sa.id, sa.user_id, public.default_branch_id()),
                               ('4 reception', rec.id, rec.user_id, null);
  insert into lr_people select '3 general_manager', xa.id, xa.user_id, null from public.admins xa
   where xa.active and xa.user_id is not null and xa.role = 'general_manager' order by xa.created_at, xa.id limit 1;
  insert into lr_args values ('d0', (d1 - 30)::text), ('d1', d1::text), ('agent', rec.id::text),
    ('ids', (select array_agg(id)::text from (select l.id from public.leads l order by l.created_at desc limit 50) z)),
    ('lead', coalesce((select t.lead_id::text from clinic_reception.attributions t join public.leads l on l.id = t.lead_id order by l.created_at desc limit 1),
                      (select l.id::text from public.leads l order by l.created_at desc limit 1)));
  insert into lr_args select 'ws', p.workspace_id::text from clinic_reception.patients p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
    join public.leads l on l.patient_id = p.patient_id order by l.created_at desc limit 1;
  insert into lr_args select 'patient', p.id::text from clinic_reception.patients p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
    join public.leads l on l.patient_id = p.patient_id order by l.created_at desc limit 1;
  for r in select * from lr_people order by label loop
    perform pg_temp.lr_as(null); if r.label like '%owner%' then perform pg_temp.lr_pick(r.admin_id, r.pick); end if;
    perform pg_temp.lr_as(r.user_id);
    for c in select * from pg_temp.lr_calls() loop insert into lr_before values (r.label, c.fn, pg_temp.lr_sig(c.call)); end loop;
  end loop;
  perform pg_temp.lr_as(null);
end $p$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.leads_rpcs_branch_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.branch_read_ids()') is null or to_regprocedure('public.lead_in_scope(uuid)') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'leads' and column_name = 'branch_id')
    then raise exception 'محتاج 20261210460000_leads_branch الأول'; end if;
end $$;

create table public.leads_rpcs_branch_saved_defs (fn regprocedure primary key, def text not null, saved_at timestamptz not null default now());
alter table public.leads_rpcs_branch_saved_defs enable row level security;
revoke all on public.leads_rpcs_branch_saved_defs from public, anon, authenticated;

create function public.lead_row_in_scope(p_lead uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select s.ids is null or case when p_lead is null then public.default_branch_id() = any(s.ids)
                               else exists (select 1 from public.leads l where l.id = p_lead and l.branch_id = any(s.ids)) end
    from (select public.branch_read_ids() ids) s $$;
revoke all on function public.lead_row_in_scope(uuid) from public, anon;
grant execute on function public.lead_row_in_scope(uuid) to authenticated;

do $$
declare r record; f regprocedure; d text; n int;
begin
  create temp table lrb_patch(seq serial, fn text, a text, b text) on commit drop;
  insert into lrb_patch(fn, a, b) values
  ('public.clinic_reception_patient_leads(uuid,uuid)', $q$where public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('reception') or public.has_role('customer_service') and l.assigned_to=me);$q$, $q$where ((select public.branch_read_ids()) is null or l.branch_id = any((select public.branch_read_ids())::uuid[])) and (public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('reception') or public.has_role('customer_service') and l.assigned_to=me));$q$),
  ('public.lead_booking_funnel(date,date)', $q$where (l.created_at at time zone 'Africa/Cairo')::date between p_from and p_to) x$q$, $q$where (l.created_at at time zone 'Africa/Cairo')::date between p_from and p_to and ((select public.branch_read_ids()) is null or l.branch_id = any((select public.branch_read_ids())::uuid[]))) x$q$),
  ('public.lead_booking_funnel_by(date,date,text)', $q$where (l.created_at at time zone 'Africa/Cairo')::date between p_from and p_to) x$q$, $q$where (l.created_at at time zone 'Africa/Cairo')::date between p_from and p_to and ((select public.branch_read_ids()) is null or l.branch_id = any((select public.branch_read_ids())::uuid[]))) x$q$),
  ('public.lead_card_facts(uuid[])', $q$from public.leads x where x.id = any(p_ids) and (wide or x.assigned_to = me)),$q$, $q$from public.leads x where x.id = any(p_ids) and (wide or x.assigned_to = me) and ((select public.branch_read_ids()) is null or x.branch_id = any((select public.branch_read_ids())::uuid[]))),$q$),
  ('public.lead_collected(uuid)', $q$select * into l from public.leads where id = p_lead;$q$, $q$select * into l from public.leads where id = p_lead and public.lead_in_scope(p_lead);$q$),
  ('public.lead_invoice_rows(uuid)', $q$select * into l from public.leads where id = p_lead;$q$, $q$select * into l from public.leads where id = p_lead and public.lead_in_scope(p_lead);$q$),
  ('public.lead_latest_booking(uuid)', $q$select * into l from public.leads where id = p_lead;$q$, $q$select * into l from public.leads where id = p_lead and public.lead_in_scope(p_lead);$q$),
  ('public.lead_revenue_summary(date,date,text)', $q$with r as (select * from clinic_reception.lead_revenue_rows(p_from, p_to)),$q$, $q$with r as (select * from clinic_reception.lead_revenue_rows(p_from, p_to) z where public.lead_row_in_scope(z.lead_id)),$q$),
  ('public.lead_revenue_summary(date,date,text)', $q$s as (select * from clinic_reception.lead_supply_rows(p_from, p_to)),$q$, $q$s as (select * from clinic_reception.lead_supply_rows(p_from, p_to) z where public.lead_row_in_scope(z.lead_id)),$q$),
  ('public.lead_revenue_summary(date,date,text)', $q$ad as (select * from clinic_reception.lead_ad_rows(p_from, p_to)),$q$, $q$ad as (select * from clinic_reception.lead_ad_rows(p_from, p_to) z where public.lead_row_in_scope(z.lead_id)),$q$),
  ('public.lead_revenue_summary(date,date,text)', $q$where t.lead_id is not null and clinic_reception.lead_sourced(t.appointment_id)$q$, $q$where t.lead_id is not null and clinic_reception.lead_sourced(t.appointment_id) and public.lead_row_in_scope(t.lead_id)$q$),
  ('public.leads_activity_feed(uuid,date,date,integer)', $q$x where x.admin_id is not distinct from p_admin order by$q$, $q$x where x.admin_id is not distinct from p_admin and public.lead_row_in_scope(x.lead_id) order by$q$),
  ('public.leads_dashboard_kpis(date,date)', $q$where l.created_at >= t0 and l.created_at < t1),$q$, $q$where l.created_at >= t0 and l.created_at < t1 and ((select public.branch_read_ids()) is null or l.branch_id = any((select public.branch_read_ids())::uuid[]))),$q$),
  ('public.leads_dashboard_kpis(date,date)', $q$from public.leads l where l.current_status = any(closed_set)),$q$, $q$from public.leads l where l.current_status = any(closed_set) and ((select public.branch_read_ids()) is null or l.branch_id = any((select public.branch_read_ids())::uuid[]))),$q$),
  ('public.leads_dashboard_kpis(date,date)', $q$where public.lead_counts_booked(l.id)),$q$, $q$where public.lead_counts_booked(l.id) and ((select public.branch_read_ids()) is null or l.branch_id = any((select public.branch_read_ids())::uuid[]))),$q$),
  ('public.leads_dashboard_kpis(date,date)', $q$where i.uploaded_at >= t0 and i.uploaded_at < t1)$q$, $q$where i.uploaded_at >= t0 and i.uploaded_at < t1 and ((select public.branch_read_ids()) is null or ld.branch_id = any((select public.branch_read_ids())::uuid[])))$q$);
  for f in select distinct p.fn::regprocedure from lrb_patch p loop
    insert into public.leads_rpcs_branch_saved_defs(fn, def) values (f, pg_get_functiondef(f));
  end loop;
  for f in select fn from public.leads_rpcs_branch_saved_defs loop
    d := pg_get_functiondef(f);
    for r in select * from lrb_patch p where p.fn::regprocedure = f order by p.seq loop
      n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
      if n <> 1 then raise exception 'نقطة التعديل رقم % في % اتغيرت (لقيتها % مرة) — راجع', r.seq, f, n; end if;
      d := replace(d, r.a, r.b);
    end loop;
    execute d;
  end loop;
  if (select count(*) from public.leads_rpcs_branch_saved_defs) <> 10 then raise exception 'عدد الدوال مش 10'; end if;
end $$;
-- <<< body <<<
do $t$
declare r record; c record; s text;
begin
  for r in select * from lr_people order by label loop
    perform pg_temp.lr_as(null); if r.label like '%owner%' then perform pg_temp.lr_pick(r.admin_id, r.pick); end if;
    perform pg_temp.lr_as(r.user_id);
    for c in select * from pg_temp.lr_calls() loop
      s := pg_temp.lr_sig(c.call);
      insert into lr_res(step, ok, detail) select r.label || ': ' || c.fn || ' unchanged', s = b.sig, case when s like 'ERR%' then s else 'md5 ' || left(s, 8) end
        from lr_before b where b.label = r.label and b.fn = c.fn;
    end loop;
  end loop;
  perform pg_temp.lr_as(null);
  insert into lr_res(step, ok, detail) values ('10 bodies patched + saved',
    (select count(*) from public.leads_rpcs_branch_saved_defs) = 10
    and (select bool_and(pg_get_functiondef(fn) ~ '(branch_read_ids|lead_in_scope|lead_row_in_scope)') from public.leads_rpcs_branch_saved_defs),
    (select count(*) from public.leads_rpcs_branch_saved_defs)::text);
end $t$;
-- Fixture: a temp Zamzam copy of the test lead, created now (unique columns re-drawn), so the Zamzam side is proved on a row that surely exists.
do $f$
declare zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; sa record; rec record; sl uuid; zl uuid := gen_random_uuid(); j jsonb; cols text; u record;
  d1 date := (now() at time zone 'Africa/Cairo')::date; jv jsonb; n_all int; n_sono int; n_zm int; e text;
begin
  select admin_id, user_id into sa from lr_people where label = '1 owner all branches';
  select admin_id, user_id into rec from lr_people where label = '4 reception';
  sl := (select v from lr_args where k = 'lead')::uuid;
  perform pg_temp.lr_as(null);
  select to_jsonb(l) || jsonb_build_object('id', zl, 'branch_id', zm, 'created_at', now(), 'received_at', now()) into j from public.leads l where l.id = sl;
  for u in select distinct a.attname, format_type(a.atttypid, a.atttypmod) typ from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey)
            where i.indrelid = 'public.leads'::regclass and i.indisunique and a.attname not in ('id') loop
    j := j || jsonb_build_object(u.attname, case when u.typ = 'uuid' then to_jsonb(gen_random_uuid()) when u.typ in ('text', 'character varying') then to_jsonb('b1b-' || md5(random()::text)) else 'null'::jsonb end);
  end loop;
  select string_agg(quote_ident(a.attname), ', ' order by a.attnum) into cols from pg_attribute a
   where a.attrelid = 'public.leads'::regclass and a.attnum > 0 and not a.attisdropped and a.attgenerated = '' and a.attidentity = '';
  execute format('insert into public.leads(%s) select %s from jsonb_populate_record(null::public.leads, $1)', cols, cols) using j;
  -- owner: «كل الفروع» / Sono / Zamzam
  perform pg_temp.lr_pick(sa.admin_id, null); perform pg_temp.lr_as(sa.user_id);
  jv := public.lead_card_facts(array[sl, zl]);
  insert into lr_res(step, ok, detail) values ('fixture: owner «كل الفروع» — cards show the Sono AND the Zamzam lead',
    (select count(*) from jsonb_array_elements(jv) x where (x->>'id')::uuid in (sl, zl)) = 2, jsonb_array_length(jv)::text);
  n_all := (select coalesce(sum(value::int), 0) from jsonb_each_text(public.leads_dashboard_kpis(d1, d1)->'by_status'));
  perform pg_temp.lr_as(null); perform pg_temp.lr_pick(sa.admin_id, public.default_branch_id()); perform pg_temp.lr_as(sa.user_id);
  n_sono := (select coalesce(sum(value::int), 0) from jsonb_each_text(public.leads_dashboard_kpis(d1, d1)->'by_status'));
  jv := public.lead_card_facts(array[sl, zl]);
  insert into lr_res(step, ok, detail) values ('fixture: owner with Sono picked — cards: Sono lead only',
    jsonb_array_length(jv) = 1 and (jv->0->>'id')::uuid = sl, jsonb_array_length(jv)::text);
  perform pg_temp.lr_as(null); perform pg_temp.lr_pick(sa.admin_id, zm); perform pg_temp.lr_as(sa.user_id);
  n_zm := (select coalesce(sum(value::int), 0) from jsonb_each_text(public.leads_dashboard_kpis(d1, d1)->'by_status'));
  insert into lr_res(step, ok, detail) values ('fixture: kpis today — Zamzam = 1, «كل الفروع» = Sono + 1', n_zm = 1 and n_all = n_sono + 1, n_all || ' / ' || n_sono || ' / ' || n_zm);
  jv := public.lead_card_facts(array[sl, zl]);
  insert into lr_res(step, ok, detail) values ('fixture: owner with Zamzam picked — cards: Zamzam lead only',
    jsonb_array_length(jv) = 1 and (jv->0->>'id')::uuid = zl, jsonb_array_length(jv)::text);
  jv := public.lead_booking_funnel(d1, d1);
  insert into lr_res(step, ok, detail) values ('fixture: owner with Zamzam picked — funnel today counts 1 lead',
    (select coalesce(sum((x->>'leads')::int), 0) from jsonb_array_elements(jv) x) = 1, (select coalesce(sum((x->>'leads')::int), 0) from jsonb_array_elements(jv) x)::text);
  e := pg_temp.lr_sig(format('public.lead_invoice_rows(%L::uuid)', sl));
  insert into lr_res(step, ok, detail) values ('fixture: owner with Zamzam picked — the Sono lead is refused (42501)', e = 'ERR 42501', e);
  e := pg_temp.lr_sig(format('public.lead_latest_booking(%L::uuid)', zl));
  insert into lr_res(step, ok, detail) values ('fixture: owner with Zamzam picked — the Zamzam lead opens', e not like 'ERR%', left(e, 12));
  -- reception (Sono)
  perform pg_temp.lr_as(rec.user_id);
  jv := public.lead_card_facts(array[sl, zl]);
  insert into lr_res(step, ok, detail) values ('fixture: reception (Sono) — cards never show the Zamzam lead',
    not exists (select 1 from jsonb_array_elements(jv) x where (x->>'id')::uuid = zl), jsonb_array_length(jv)::text);
  e := pg_temp.lr_sig(format('public.lead_collected(%L::uuid)', zl));
  insert into lr_res(step, ok, detail) values ('fixture: reception (Sono) — the Zamzam lead is refused (42501)', e = 'ERR 42501', e);
  perform pg_temp.lr_as(null); perform pg_temp.lr_pick(sa.admin_id, null);
end $f$;
select n, step, ok, left(detail, 200) detail from lr_res
union all select 999, 'all checks', bool_and(ok), count(*) || ' checks' from lr_res
order by 1;
rollback;
