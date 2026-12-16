-- Live dry-run for 20261210530000_reports_leads_branch.sql (leads per branch, step B1b-3: the leads parts of 4 reports-center reports follow
-- the report's own «الفرع» filter). ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept. The migration body is copied verbatim
-- between the markers (tests/reports-leads-branch-sql.cjs checks it). Output: ONE table (step, ok, detail) — counts / md5 / error codes only.
-- Real accounts: the first active super_admin and the first active general_manager (if any). Period: the last 30 days; daily flash: today.
-- Expected: every ok = true (last row «all checks»): each report returns the same md5 (or error code) before and after with «كل الفروع» and with
-- Sono picked in the report; with Zamzam picked the leads parts are 0 (no Zamzam lead yet) and the ad spend 0; fixture (a temp Zamzam copy of
-- the newest lead, received now): Zamzam = 1 new lead in the flash and the response report, «كل الفروع» = before + 1, Sono unchanged.
begin;
create temp table rl_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table rl_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table rl_before(label text, call text, sig text, primary key (label, call)) on commit drop;
create function pg_temp.rl_as(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims', case when p_user is null then '' else jsonb_build_object('sub', p_user, 'role', 'authenticated')::text end, true),
         set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true) $$;
create function pg_temp.rl_sig(p_call text) returns text language plpgsql as $$ declare s text; begin
  execute 'select md5((' || p_call || ')::text)' into s; return coalesce(s, 'null');
exception when others then return 'ERR ' || sqlstate; end $$;
create function pg_temp.rl_val(p_call text, p_path text[]) returns text language plpgsql as $$ declare s jsonb; begin
  execute 'select (' || p_call || ')' into s; return s #>> p_path;
exception when others then return 'ERR ' || sqlstate; end $$;
create function pg_temp.rl_calls(p_branch uuid) returns table(call text) language sql as $$
  select * from (values
    (format('public.report_daily_flash(%L::date, %L::uuid)', (now() at time zone 'Africa/Cairo')::date, p_branch)),
    (format('public.report_lead_response(%L::date, %L::date, %L::uuid)', (now() at time zone 'Africa/Cairo')::date - 30, (now() at time zone 'Africa/Cairo')::date, p_branch)),
    (format('public.report_staff_productivity(%L::date, %L::date, %L::uuid)', (now() at time zone 'Africa/Cairo')::date - 30, (now() at time zone 'Africa/Cairo')::date, p_branch)),
    (format('public.report_ad_funnel(%L::date, %L::date, %L::uuid)', (now() at time zone 'Africa/Cairo')::date - 30, (now() at time zone 'Africa/Cairo')::date, p_branch))) c(call) $$;
do $p$
declare r record; c record;
begin
  insert into rl_people select '1 owner', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  if not found then raise exception 'no super_admin to test with'; end if;
  insert into rl_people select '2 general_manager', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'general_manager' order by xa.created_at, xa.id limit 1;
  for r in select * from rl_people order by label loop
    perform pg_temp.rl_as(r.user_id);
    for c in select * from pg_temp.rl_calls(null) union all select * from pg_temp.rl_calls(public.default_branch_id()) loop
      insert into rl_before values (r.label, c.call, pg_temp.rl_sig(c.call));
    end loop;
  end loop;
  perform pg_temp.rl_as(null);
end $p$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.reports_leads_branch_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'leads' and column_name = 'branch_id')
    then raise exception 'محتاج 20261210460000_leads_branch الأول'; end if;
end $$;

create table public.reports_leads_branch_saved_defs (fn regprocedure primary key, def text not null, saved_at timestamptz not null default now());
alter table public.reports_leads_branch_saved_defs enable row level security;
revoke all on public.reports_leads_branch_saved_defs from public, anon, authenticated;

do $$
declare r record; f regprocedure; d text; n int;
begin
  create temp table rlb_patch(seq serial, fn text, a text, b text) on commit drop;
  insert into rlb_patch(fn, a, b) values
  ('public.report_daily_flash(date,uuid)', $q$(select count(*) from public.leads l where (l.received_at at time zone 'Africa/Cairo')::date = d)$q$, $q$(select count(*) from public.leads l where (l.received_at at time zone 'Africa/Cairo')::date = d and (p_branch is null or l.branch_id = p_branch))$q$),
  ('public.report_lead_response(date,date,uuid)', $q$from public.leads l where (l.received_at at time zone 'Africa/Cairo')::date between p_from and p_to)$q$, $q$from public.leads l where (l.received_at at time zone 'Africa/Cairo')::date between p_from and p_to and (p_branch is null or l.branch_id = p_branch))$q$),
  ('public.report_staff_productivity(date,date,uuid)', $q$from public.lead_attempts where (attempt_date at time zone 'Africa/Cairo')::date between p_from and p_to group by employee_id$q$, $q$from public.lead_attempts where (attempt_date at time zone 'Africa/Cairo')::date between p_from and p_to and (p_branch is null or exists (select 1 from public.leads lx where lx.id = public.lead_attempts.lead_id and lx.branch_id = p_branch)) group by employee_id$q$),
  ('public.report_staff_productivity(date,date,uuid)', $q$from public.leads where (received_at at time zone 'Africa/Cairo')::date between p_from and p_to group by assigned_to$q$, $q$from public.leads where (received_at at time zone 'Africa/Cairo')::date between p_from and p_to and (p_branch is null or branch_id = p_branch) group by assigned_to$q$),
  ('public.report_ad_funnel(date,date,uuid)', $q$from public.meta_ads_daily where day between p_from and p_to group by$q$, $q$from public.meta_ads_daily where day between p_from and p_to and (p_branch is null or p_branch = public.default_branch_id()) group by$q$);
  for f in select distinct p.fn::regprocedure from rlb_patch p loop
    insert into public.reports_leads_branch_saved_defs(fn, def) values (f, pg_get_functiondef(f));
  end loop;
  for f in select fn from public.reports_leads_branch_saved_defs loop
    d := pg_get_functiondef(f);
    for r in select * from rlb_patch p where p.fn::regprocedure = f order by p.seq loop
      n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
      if n <> 1 then raise exception 'نقطة التعديل رقم % في % اتغيرت (لقيتها % مرة) — راجع', r.seq, f, n; end if;
      d := replace(d, r.a, r.b);
    end loop;
    execute d;
  end loop;
  if (select count(*) from public.reports_leads_branch_saved_defs) <> 4 then raise exception 'عدد الدوال مش 4'; end if;
end $$;
-- <<< body <<<
do $t$
declare r record; c record; s text; zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; d1 date := (now() at time zone 'Africa/Cairo')::date;
begin
  for r in select * from rl_people order by label loop
    perform pg_temp.rl_as(r.user_id);
    for c in select b.call, b.sig from rl_before b where b.label = r.label loop
      s := pg_temp.rl_sig(c.call);
      insert into rl_res(step, ok, detail) values (r.label || ': ' || split_part(c.call, '(', 1) || case when c.call like '%NULL%' then ' «كل الفروع»' else ' Sono' end || ' unchanged',
        s = c.sig, case when s like 'ERR%' then s else 'md5 ' || left(s, 8) end);
    end loop;
  end loop;
  select * into r from rl_people where label = '1 owner'; perform pg_temp.rl_as(r.user_id);
  insert into rl_res(step, ok, detail) values
    ('Zamzam in the report: daily flash leads_new = 0', pg_temp.rl_val(format('public.report_daily_flash(%L::date, %L::uuid)', d1, zm), '{leads_new}') = '0', pg_temp.rl_val(format('public.report_daily_flash(%L::date, %L::uuid)', d1, zm), '{leads_new}')),
    ('Zamzam in the report: lead response leads = 0', pg_temp.rl_val(format('public.report_lead_response(%L::date, %L::date, %L::uuid)', d1 - 30, d1, zm), '{totals,leads}') = '0', pg_temp.rl_val(format('public.report_lead_response(%L::date, %L::date, %L::uuid)', d1 - 30, d1, zm), '{totals,leads}')),
    ('Zamzam in the report: staff productivity lead attempts + assigned = 0',
      pg_temp.rl_val(format('public.report_staff_productivity(%L::date, %L::date, %L::uuid)', d1 - 30, d1, zm), '{totals,lead_attempts}') = '0'
      and pg_temp.rl_val(format('public.report_staff_productivity(%L::date, %L::date, %L::uuid)', d1 - 30, d1, zm), '{totals,leads_assigned}') = '0',
      pg_temp.rl_val(format('public.report_staff_productivity(%L::date, %L::date, %L::uuid)', d1 - 30, d1, zm), '{totals,lead_attempts}')),
    ('Zamzam in the report: ad funnel spend = 0 (Sono pages)', pg_temp.rl_val(format('public.report_ad_funnel(%L::date, %L::date, %L::uuid)', d1 - 30, d1, zm), '{totals,spend}') = '0', pg_temp.rl_val(format('public.report_ad_funnel(%L::date, %L::date, %L::uuid)', d1 - 30, d1, zm), '{totals,spend}'));
  perform pg_temp.rl_as(null);
  insert into rl_res(step, ok, detail) values ('4 bodies patched + saved', (select count(*) from public.reports_leads_branch_saved_defs) = 4, (select count(*) from public.reports_leads_branch_saved_defs)::text);
end $t$;
-- Fixture: a temp Zamzam copy of the newest lead, received now (unique columns re-drawn).
do $f$
declare zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; d1 date := (now() at time zone 'Africa/Cairo')::date; sl uuid; zl uuid := gen_random_uuid();
  j jsonb; cols text; u record; ow record; all0 int; sono0 text; fl text; lr text; all1 int;
begin
  select * into ow from rl_people where label = '1 owner';
  perform pg_temp.rl_as(ow.user_id);
  all0 := pg_temp.rl_val(format('public.report_daily_flash(%L::date, null::uuid)', d1), '{leads_new}')::int;
  sono0 := pg_temp.rl_sig(format('public.report_lead_response(%L::date, %L::date, %L::uuid)', d1 - 30, d1, public.default_branch_id()));
  perform pg_temp.rl_as(null);
  select l.id into sl from public.leads l order by l.created_at desc limit 1;
  select to_jsonb(l) || jsonb_build_object('id', zl, 'branch_id', zm, 'created_at', now(), 'received_at', now()) into j from public.leads l where l.id = sl;
  for u in select distinct a.attname, format_type(a.atttypid, a.atttypmod) typ from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey)
            where i.indrelid = 'public.leads'::regclass and i.indisunique and a.attname not in ('id') loop
    j := j || jsonb_build_object(u.attname, case when u.typ = 'uuid' then to_jsonb(gen_random_uuid()) when u.typ in ('text', 'character varying') then to_jsonb('b1b-' || md5(random()::text)) else 'null'::jsonb end);
  end loop;
  select string_agg(quote_ident(a.attname), ', ' order by a.attnum) into cols from pg_attribute a
   where a.attrelid = 'public.leads'::regclass and a.attnum > 0 and not a.attisdropped and a.attgenerated = '' and a.attidentity = '';
  execute format('insert into public.leads(%s) select %s from jsonb_populate_record(null::public.leads, $1)', cols, cols) using j;
  perform pg_temp.rl_as(ow.user_id);
  fl := pg_temp.rl_val(format('public.report_daily_flash(%L::date, %L::uuid)', d1, zm), '{leads_new}');
  insert into rl_res(step, ok, detail) values ('fixture: Zamzam in the report — daily flash leads_new = 1', fl = '1', fl);
  lr := pg_temp.rl_val(format('public.report_lead_response(%L::date, %L::date, %L::uuid)', d1, d1, zm), '{totals,leads}');
  insert into rl_res(step, ok, detail) values ('fixture: Zamzam in the report — lead response leads = 1', lr = '1', lr);
  all1 := pg_temp.rl_val(format('public.report_daily_flash(%L::date, null::uuid)', d1), '{leads_new}')::int;
  insert into rl_res(step, ok, detail) values ('fixture: «كل الفروع» — daily flash leads_new = before + 1', all1 = all0 + 1, all0 || ' → ' || all1);
  insert into rl_res(step, ok, detail) values ('fixture: Sono in the report — lead response unchanged',
    pg_temp.rl_sig(format('public.report_lead_response(%L::date, %L::date, %L::uuid)', d1 - 30, d1, public.default_branch_id())) = sono0, 'md5 ' || left(sono0, 8));
  perform pg_temp.rl_as(null);
end $f$;
select n, step, ok, left(detail, 200) detail from rl_res
union all select 999, 'all checks', bool_and(ok), count(*) || ' checks' from rl_res
order by 1;
rollback;
