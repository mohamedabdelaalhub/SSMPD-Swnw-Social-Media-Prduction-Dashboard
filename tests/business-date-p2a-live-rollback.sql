-- Live dry-run of 20261214260000_business_date_reports_p2a — ONE transaction ending in ROLLBACK (nothing kept, nothing sent, no money).
-- Runs as postgres. No live person is used: one throwaway auth user + super_admin row is created inside the transaction (rolled back) and
-- the reports that need a signed-in caller are called as that user (set local role authenticated + request.jwt.claims). Ids / doctor key
-- / day are read as postgres first. Expected values come from the system's own functions (business_day, work_day, report_workspaces,
-- is_test) over the same joins as each report: BEFORE the body a report must equal the calendar-date count, AFTER the body the work-day
-- count (so only rows between 00:00 and 04:00 Cairo change day) — except staff productivity payments / collected, which stay on the
-- payment (calendar) day (owner amendment). Read-only checks; the rollback body is run at the end and must restore
-- every text byte-for-byte. Output: one table + «999 all checks» (exactly 17 checks). Counts / days only.
begin;
set local statement_timeout = '240s';
create temp table p2a_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table p2a_ctx(k text primary key, v jsonb) on commit drop;
do $pre$
declare u uuid := gen_random_uuid(); sa uuid; t date := clinic_reception.business_day(now()); cal date := (now() at time zone 'Africa/Cairo')::date;
  f date := clinic_reception.business_day(now()) - 30; e date := clinic_reception.business_day(now()) - 1; dk text; dday date;
  m1 date := (date_trunc('month', clinic_reception.business_day(now())) - interval '1 month')::date; m2 date := date_trunc('month', clinic_reception.business_day(now()))::date;
  out jsonb := '{}'::jsonb; mt jsonb := '{}'::jsonb; mname text;
begin
  insert into auth.users(id) values (u);
  insert into public.admins(user_id, email, name, role) values (u, 'p2a-' || left(u::text, 8) || '@test.invalid', 'TEST p2a', 'super_admin') returning id into sa;
  -- a doctor key + a day with a night (00:00–04:00) appointment in the last 30 days when there is one
  select btrim(pr.doctor_key), (a.starts_at at time zone 'Africa/Cairo')::date into dk, dday
    from clinic_reception.appointments a join public.report_workspaces(null) w on w.workspace_id = a.workspace_id
    join clinic_reception.providers pr on pr.id = a.provider_id
   where nullif(btrim(pr.doctor_key), '') is not null and a.starts_at >= now() - interval '30 days' and a.starts_at < now()
     and a.status <> 'cancelled' and coalesce(a.source, '') <> 'sandbox'
   order by ((a.starts_at at time zone 'Africa/Cairo')::time < time '04:00') desc, a.starts_at desc limit 1;
  for mname in select unnest(array['bookings', 'new_leads', 'lead_attempts']) loop
    mt := mt || jsonb_build_object(mname || ':m1', public.report_metric_actual(mname, m1, null, null, null, null),
                                   mname || ':m2', public.report_metric_actual(mname, m2, null, null, null, null));
  end loop;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  execute 'set local role authenticated';
  out := jsonb_build_object(
    'doctor_d', case when dk is not null then public.report_doctor_day(dday, dk) end,
    'doctor_p', case when dk is not null then public.report_doctor_day(dday - 1, dk) end,
    'doctor_today', public.report_doctor_day(null, coalesce(dk, 'p2a-none')),
    'staff', public.report_staff_productivity(f, e, null),
    'referral', public.report_referral_efficiency(f, e, null),
    'unbilled', public.report_unbilled_services(f, e, null),
    'tva', public.report_targets_vs_actual(null, null),
    'tva_m1', public.report_targets_vs_actual(m1, null),
    'admin', public.report_targets_admin('list', '{}'::jsonb));
  execute 'reset role';
  insert into p2a_ctx values ('sa', to_jsonb(sa)), ('u', to_jsonb(u)), ('t', to_jsonb(t)), ('cal', to_jsonb(cal)), ('f', to_jsonb(f)), ('e', to_jsonb(e)),
    ('dk', to_jsonb(dk)), ('dday', to_jsonb(dday)), ('m1', to_jsonb(m1)), ('m2', to_jsonb(m2)), ('before', out), ('metric', mt),
    ('defs', (select jsonb_object_agg(s, pg_get_functiondef(s::regprocedure)) from unnest(array['public.report_doctor_day(date,text)',
      'public.report_metric_actual(text,date,uuid,uuid,text,text)', 'public.report_targets_vs_actual(date,uuid)', 'public.report_targets_admin(text,jsonb)',
      'public.report_staff_productivity(date,date,uuid)', 'public.report_referral_efficiency(date,date,uuid)', 'public.report_unbilled_services(date,date,uuid)']) s));
end $pre$;
select k, case when k in ('before', 'metric', 'defs') then '…' else v::text end v from p2a_ctx order by k;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.business_date_p2a_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.business_date_saved_defs') is null or to_regprocedure('clinic_finance.work_day(timestamptz,timestamptz)') is null then
    raise exception 'طبّق 20261214240000 (يوم الشغل) الأول'; end if;
  if to_regprocedure('clinic_reception.business_day(timestamptz)') is null or to_regprocedure('public.staff_bd_lo(date)') is null then
    raise exception 'طبّق 20261127340000 (يوم العمل) و20261201200000 (تارجت الموظفين) الأول'; end if;
  if to_regprocedure('public.report_doctor_day(date,text)') is null or to_regprocedure('public.report_metric_actual(text,date,uuid,uuid,text,text)') is null
     or to_regprocedure('public.report_targets_vs_actual(date,uuid)') is null or to_regprocedure('public.report_targets_admin(text,jsonb)') is null
     or to_regprocedure('public.report_staff_productivity(date,date,uuid)') is null or to_regprocedure('public.report_referral_efficiency(date,date,uuid)') is null
     or to_regprocedure('public.report_unbilled_services(date,date,uuid)') is null then
    raise exception 'مركز التقارير غير موجود'; end if;
end $$;

create table clinic_finance.business_date_p2a_saved_defs(sig text primary key, def text not null, patched text, saved_at timestamptz not null default now());
alter table clinic_finance.business_date_p2a_saved_defs enable row level security;
revoke all on clinic_finance.business_date_p2a_saved_defs from public, anon, authenticated;

do $$
declare r record; d text; p text; i int; n int;
begin
  for r in select * from (values
      ('public.report_doctor_day(date,text)',
       array[$a$v_today date := (now() at time zone 'Africa/Cairo')::date;$a$,
             $a$and (a.starts_at at time zone 'Africa/Cairo')::date = v_day$a$],
       array[$b$v_today date := clinic_reception.business_day(now());$b$,
             $b$and a.starts_at >= public.staff_bd_lo(v_day) and a.starts_at < public.staff_bd_lo(v_day + 1)$b$],
       array[1, 1]),
      ('public.report_metric_actual(text,date,uuid,uuid,text,text)',
       array[$a$where (received_at at time zone 'Africa/Cairo')::date between f and t$a$,
             $a$(ap.created_at at time zone 'Africa/Cairo')::date between f and t$a$,
             $a$(a.created_at at time zone 'Africa/Cairo')::date between f and t$a$,
             $a$(la.attempt_date at time zone 'Africa/Cairo')::date between f and t$a$,
             $a$(l.received_at at time zone 'Africa/Cairo')::date between f and t$a$],
       array[$b$where received_at >= public.staff_bd_lo(f) and received_at < public.staff_bd_lo(t + 1)$b$,
             $b$ap.created_at >= public.staff_bd_lo(f) and ap.created_at < public.staff_bd_lo(t + 1)$b$,
             $b$a.created_at >= public.staff_bd_lo(f) and a.created_at < public.staff_bd_lo(t + 1)$b$,
             $b$la.attempt_date >= public.staff_bd_lo(f) and la.attempt_date < public.staff_bd_lo(t + 1)$b$,
             $b$l.received_at >= public.staff_bd_lo(f) and l.received_at < public.staff_bd_lo(t + 1)$b$],
       array[1, 1, 1, 1, 2]),
      ('public.report_targets_vs_actual(date,uuid)',
       array[$a$coalesce(p_month, (now() at time zone 'Africa/Cairo')::date)$a$],
       array[$b$coalesce(p_month, clinic_reception.business_day(now()))$b$],
       array[1]),
      ('public.report_targets_admin(text,jsonb)',
       array[$a$(now() at time zone 'Africa/Cairo')::date$a$],
       array[$b$clinic_reception.business_day(now())$b$],
       array[1]),
      ('public.report_staff_productivity(date,date,uuid)',
       array[$a$where (a.created_at at time zone 'Africa/Cairo')::date between p_from and p_to$a$,
             $a$where (vs.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to$a$,
             $a$where (attempt_date at time zone 'Africa/Cairo')::date between p_from and p_to$a$,
             $a$where (received_at at time zone 'Africa/Cairo')::date between p_from and p_to$a$],
       array[$b$where a.created_at >= public.staff_bd_lo(p_from) and a.created_at < public.staff_bd_lo(p_to + 1)$b$,
             $b$where vs.opened_at >= public.staff_bd_lo(p_from) and vs.opened_at < public.staff_bd_lo(p_to + 1)$b$,
             $b$where attempt_date >= public.staff_bd_lo(p_from) and attempt_date < public.staff_bd_lo(p_to + 1)$b$,
             $b$where received_at >= public.staff_bd_lo(p_from) and received_at < public.staff_bd_lo(p_to + 1)$b$],
       array[1, 1, 1, 1]),
      ('public.report_referral_efficiency(date,date,uuid)',
       array[$a$(o.created_at at time zone 'Africa/Cairo')::date between p_from and p_to$a$],
       array[$b$clinic_finance.work_day(v.opened_at, coalesce(o.completed_at, o.created_at)) between p_from and p_to$b$],
       array[1]),
      ('public.report_unbilled_services(date,date,uuid)',
       array[$a$'age_days', (now() at time zone 'Africa/Cairo')::date - day)$a$],
       array[$b$'age_days', clinic_reception.business_day(now()) - day)$b$],
       array[1])
    ) t(sig, olds, news, counts) loop
    -- calendar dates left on purpose: report_staff_productivity keeps its payments line (payment day)
    d := pg_get_functiondef(r.sig::regprocedure);
    p := d;
    for i in 1 .. array_length(r.olds, 1) loop
      n := (length(p) - length(replace(p, r.olds[i], ''))) / length(r.olds[i]);
      if n <> r.counts[i] then raise exception '% anchor % found % times (expected %, md5 %)', r.sig, i, n, r.counts[i], md5(d); end if;
      p := replace(p, r.olds[i], r.news[i]);
    end loop;
    n := (length(p) - length(replace(p, 'Africa/Cairo'')::date', ''))) / length('Africa/Cairo'')::date');
    if n <> (case when r.sig = 'public.report_staff_productivity(date,date,uuid)' then 1 else 0 end) then
      raise exception '% has % calendar dates left (md5 %)', r.sig, n, md5(d); end if;
    if r.sig = 'public.report_staff_productivity(date,date,uuid)'
       and position($k$where (p.created_at at time zone 'Africa/Cairo')::date between p_from and p_to$k$ in p) = 0 then
      raise exception '% payments line not found (md5 %)', r.sig, md5(d); end if;
    execute p;
    insert into clinic_finance.business_date_p2a_saved_defs(sig, def, patched) values (r.sig, d, pg_get_functiondef(r.sig::regprocedure));
  end loop;
  if (select count(*) from clinic_finance.business_date_p2a_saved_defs) <> 7 then raise exception 'عدد الدوال مش 7'; end if;
end $$;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare c jsonb := (select jsonb_object_agg(k, v) from p2a_ctx); b jsonb; a jsonb; mt jsonb := '{}'::jsonb;
  u uuid := (c->>'u')::uuid; t date := (c->>'t')::date; cal date := (c->>'cal')::date; f date := (c->>'f')::date; e date := (c->>'e')::date;
  dk text := c->>'dk'; dday date := (c->>'dday')::date; m1 date := (c->>'m1')::date; m2 date := (c->>'m2')::date;
  x1 numeric; x2 numeric; y1 numeric; y2 numeric; z1 numeric; z2 numeric; ok boolean; det text; rr record; mname text; mo date; me date;
begin
  b := c->'before';
  -- 01 saved texts
  insert into p2a_res(chk, ok, detail) select '01 7 old texts saved (= the texts before the body) and the patched texts recorded',
    count(*) = 7 and bool_and(sd.def = c->'defs'->>sd.sig and sd.patched = pg_get_functiondef(sd.sig::regprocedure)), count(*) || ' saved'
    from clinic_finance.business_date_p2a_saved_defs sd;
  -- 02 … 08 each function: the new text is there, the calendar-date text is gone
  for rr in select * from (values
      ('02 report_doctor_day', 'public.report_doctor_day(date,text)', 'a.starts_at >= public.staff_bd_lo(v_day)', $o$(a.starts_at at time zone 'Africa/Cairo')::date = v_day$o$),
      ('03 report_metric_actual', 'public.report_metric_actual(text,date,uuid,uuid,text,text)', 'a.created_at >= public.staff_bd_lo(f)', $o$(l.received_at at time zone 'Africa/Cairo')::date$o$),
      ('04 report_targets_vs_actual', 'public.report_targets_vs_actual(date,uuid)', 'coalesce(p_month, clinic_reception.business_day(now()))', $o$(now() at time zone 'Africa/Cairo')::date$o$),
      ('05 report_targets_admin', 'public.report_targets_admin(text,jsonb)', 'clinic_reception.business_day(now())', $o$(now() at time zone 'Africa/Cairo')::date$o$),
      ('06 report_staff_productivity (payments stay on the payment day)', 'public.report_staff_productivity(date,date,uuid)', 'where vs.opened_at >= public.staff_bd_lo(p_from)', $o$(vs.opened_at at time zone 'Africa/Cairo')::date$o$),
      ('07 report_referral_efficiency', 'public.report_referral_efficiency(date,date,uuid)', 'clinic_finance.work_day(v.opened_at, coalesce(o.completed_at, o.created_at)) between p_from and p_to', $o$(o.created_at at time zone 'Africa/Cairo')::date$o$),
      ('08 report_unbilled_services', 'public.report_unbilled_services(date,date,uuid)', $n$'age_days', clinic_reception.business_day(now()) - day)$n$, $o$(now() at time zone 'Africa/Cairo')::date$o$)
    ) v(chk, sig, nw, ol) loop
    det := pg_get_functiondef(rr.sig::regprocedure);
    insert into p2a_res(chk, ok, detail) values (rr.chk || ' on the work day (new text in, calendar text out)',
      position(rr.nw in det) > 0 and position(rr.ol in det) = 0
      and (length(det) - length(replace(det, $o$Africa/Cairo')::date$o$, ''))) / length($o$Africa/Cairo')::date$o$)
          = case when rr.sig = 'public.report_staff_productivity(date,date,uuid)' then 1 else 0 end
      and (rr.sig <> 'public.report_staff_productivity(date,date,uuid)' or position($o$where (p.created_at at time zone 'Africa/Cairo')::date between p_from and p_to$o$ in det) > 0),
      'md5 ' || md5(det));
  end loop;

  -- the reports after the body, as the same throwaway super admin
  for mname in select unnest(array['bookings', 'new_leads', 'lead_attempts']) loop
    mt := mt || jsonb_build_object(mname || ':m1', public.report_metric_actual(mname, m1, null, null, null, null),
                                   mname || ':m2', public.report_metric_actual(mname, m2, null, null, null, null));
  end loop;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  execute 'set local role authenticated';
  a := jsonb_build_object(
    'doctor_d', case when dk is not null then public.report_doctor_day(dday, dk) end,
    'doctor_p', case when dk is not null then public.report_doctor_day(dday - 1, dk) end,
    'doctor_today', public.report_doctor_day(null, coalesce(dk, 'p2a-none')),
    'staff', public.report_staff_productivity(f, e, null),
    'referral', public.report_referral_efficiency(f, e, null),
    'unbilled', public.report_unbilled_services(f, e, null),
    'tva', public.report_targets_vs_actual(null, null),
    'tva_m1', public.report_targets_vs_actual(m1, null),
    'admin', public.report_targets_admin('list', '{}'::jsonb));
  execute 'reset role';

  -- 09 doctor_day «today»
  insert into p2a_res(chk, ok, detail) values ('09 doctor_day today: before = Cairo calendar date, after = business_day(now())',
    (b->'doctor_today'->>'day')::date = cal and (a->'doctor_today'->>'day')::date = t, (b->'doctor_today'->>'day') || ' → ' || (a->'doctor_today'->>'day'));
  -- 10 doctor_day rows of the picked day and the day before (same joins as the report)
  if dk is null then
    insert into p2a_res(chk, ok, detail) values ('10 doctor_day rows: calendar before / work day after', true, 'no doctor appointment in the last 30 days — nothing to compare');
  else
    select count(*) filter (where (ap.starts_at at time zone 'Africa/Cairo')::date = dday), count(*) filter (where (ap.starts_at at time zone 'Africa/Cairo')::date = dday - 1),
           count(*) filter (where clinic_reception.business_day(ap.starts_at) = dday), count(*) filter (where clinic_reception.business_day(ap.starts_at) = dday - 1)
      into x1, x2, y1, y2
      from clinic_reception.appointments ap join public.report_workspaces(null) w on w.workspace_id = ap.workspace_id
      join clinic_reception.providers pr on pr.id = ap.provider_id join clinic_reception.patients pt on pt.id = ap.patient_id
      join clinic_reception.services s on s.id = ap.service_id left join clinic_reception.visits vs on vs.appointment_id = ap.id
     where pr.doctor_key = dk and ap.starts_at >= now() - interval '40 days' and ap.status <> 'cancelled' and coalesce(ap.source, '') <> 'sandbox';
    insert into p2a_res(chk, ok, detail) values ('10 doctor_day rows: calendar before / work day after',
      (b->'doctor_d'->'totals'->>'patients')::numeric = x1 and (b->'doctor_p'->'totals'->>'patients')::numeric = x2
      and (a->'doctor_d'->'totals'->>'patients')::numeric = y1 and (a->'doctor_p'->'totals'->>'patients')::numeric = y2,
      dday || ': ' || x1 || ' → ' || y1 || ', ' || (dday - 1) || ': ' || x2 || ' → ' || y2);
  end if;
  -- 11 report_metric_actual (bookings / new leads / lead attempts) for the last and the current month
  ok := true; det := '';
  for mname, mo in select n, m from unnest(array['bookings', 'new_leads', 'lead_attempts']) n cross join unnest(array[m1, m2]) m loop
    me := (mo + interval '1 month')::date - 1;
    if mname = 'bookings' then
      select count(*) filter (where (ap.created_at at time zone 'Africa/Cairo')::date between mo and me), count(*) filter (where clinic_reception.business_day(ap.created_at) between mo and me)
        into x1, y1 from clinic_reception.appointments ap join public.report_workspaces(null) w on w.workspace_id = ap.workspace_id
       where coalesce(ap.source, '') <> 'sandbox' and ap.created_at >= (mo - 2)::timestamptz and ap.created_at < (me + 3)::timestamptz;
    elsif mname = 'new_leads' then
      select count(*) filter (where (ld.received_at at time zone 'Africa/Cairo')::date between mo and me), count(*) filter (where clinic_reception.business_day(ld.received_at) between mo and me)
        into x1, y1 from public.leads ld where ld.received_at >= (mo - 2)::timestamptz and ld.received_at < (me + 3)::timestamptz;
    else
      select count(*) filter (where (la.attempt_date at time zone 'Africa/Cairo')::date between mo and me), count(*) filter (where clinic_reception.business_day(la.attempt_date) between mo and me)
        into x1, y1 from public.lead_attempts la where la.attempt_date >= (mo - 2)::timestamptz and la.attempt_date < (me + 3)::timestamptz;
    end if;
    z1 := (c->'metric'->>(mname || case when mo = m1 then ':m1' else ':m2' end))::numeric; z2 := (mt->>(mname || case when mo = m1 then ':m1' else ':m2' end))::numeric;
    ok := ok and z1 = x1 and z2 = y1; det := det || mname || ' ' || to_char(mo, 'YYYY-MM') || ': ' || z1 || ' → ' || z2 || '; ';
  end loop;
  insert into p2a_res(chk, ok, detail) values ('11 report_metric_actual: calendar month before / work-day month after', ok, det);
  -- 12 targets vs actual
  insert into p2a_res(chk, ok, detail) values ('12 report_targets_vs_actual: default month of business_day(now()); same target rows',
    (b->'tva'->>'month')::date = date_trunc('month', cal)::date and (a->'tva'->>'month')::date = date_trunc('month', t)::date
    and jsonb_array_length(b->'tva_m1'->'rows') = jsonb_array_length(a->'tva_m1'->'rows') and (b->'tva_m1'->>'pending') = (a->'tva_m1'->>'pending')
    and coalesce((select jsonb_agg(r0 - 'actual' - 'achievement' order by r0::text) from jsonb_array_elements(b->'tva_m1'->'rows') r0), '[]')
        = coalesce((select jsonb_agg(r1 - 'actual' - 'achievement' order by r1::text) from jsonb_array_elements(a->'tva_m1'->'rows') r1), '[]'),
    (b->'tva'->>'month') || ' → ' || (a->'tva'->>'month') || ', ' || jsonb_array_length(a->'tva_m1'->'rows') || ' rows in ' || to_char(m1, 'YYYY-MM'));
  -- 13 targets admin
  insert into p2a_res(chk, ok, detail) values ('13 report_targets_admin list: default month of business_day(now()); same targets',
    (b->'admin'->>'month')::date = date_trunc('month', cal)::date and (a->'admin'->>'month')::date = date_trunc('month', t)::date
    and (date_trunc('month', cal) <> date_trunc('month', t) or (b->'admin'->'targets') = (a->'admin'->'targets')),
    (b->'admin'->>'month') || ' → ' || (a->'admin'->>'month') || ', ' || jsonb_array_length(a->'admin'->'targets') || ' targets');
  -- 14 staff productivity totals (the same joins: live workspaces, not sandbox, a non-test admin)
  select jsonb_build_object(
    'bookings', (select jsonb_build_array(count(*) filter (where (ap.created_at at time zone 'Africa/Cairo')::date between f and e), count(*) filter (where clinic_reception.business_day(ap.created_at) between f and e))
                   from clinic_reception.appointments ap join public.report_workspaces(null) w on w.workspace_id = ap.workspace_id
                   join public.admins ad on ad.id = ap.created_by and not clinic_finance.is_test('admin', ad.id::text)
                  where coalesce(ap.source, '') <> 'sandbox' and ap.created_at >= (f - 2)::timestamptz and ap.created_at < (e + 3)::timestamptz),
    'visits_opened', (select jsonb_build_array(count(*) filter (where (vs.opened_at at time zone 'Africa/Cairo')::date between f and e), count(*) filter (where clinic_reception.business_day(vs.opened_at) between f and e))
                   from clinic_reception.visits vs join public.report_workspaces(null) w on w.workspace_id = vs.workspace_id
                   join public.admins ad on ad.id = vs.opened_by and not clinic_finance.is_test('admin', ad.id::text)
                  where vs.opened_at >= (f - 2)::timestamptz and vs.opened_at < (e + 3)::timestamptz),
    'payments', (select jsonb_build_array(count(*) filter (where (py.created_at at time zone 'Africa/Cairo')::date between f and e), count(*) filter (where clinic_reception.business_day(py.created_at) between f and e))
                   from clinic_reception.payments py join public.report_workspaces(null) w on w.workspace_id = py.workspace_id
                   join public.admins ad on ad.id = py.created_by and not clinic_finance.is_test('admin', ad.id::text)
                  where py.created_at >= (f - 2)::timestamptz and py.created_at < (e + 3)::timestamptz),
    'collected', (select jsonb_build_array(coalesce(sum(py.amount) filter (where (py.created_at at time zone 'Africa/Cairo')::date between f and e), 0), coalesce(sum(py.amount) filter (where clinic_reception.business_day(py.created_at) between f and e), 0))
                   from clinic_reception.payments py join public.report_workspaces(null) w on w.workspace_id = py.workspace_id
                   join public.admins ad on ad.id = py.created_by and not clinic_finance.is_test('admin', ad.id::text)
                  where py.created_at >= (f - 2)::timestamptz and py.created_at < (e + 3)::timestamptz),
    'lead_attempts', (select jsonb_build_array(count(*) filter (where (la.attempt_date at time zone 'Africa/Cairo')::date between f and e), count(*) filter (where clinic_reception.business_day(la.attempt_date) between f and e))
                   from public.lead_attempts la join public.admins ad on ad.id = la.employee_id and not clinic_finance.is_test('admin', ad.id::text)
                  where la.attempt_date >= (f - 2)::timestamptz and la.attempt_date < (e + 3)::timestamptz),
    'leads_assigned', (select jsonb_build_array(count(*) filter (where (ld.received_at at time zone 'Africa/Cairo')::date between f and e), count(*) filter (where clinic_reception.business_day(ld.received_at) between f and e))
                   from public.leads ld join public.admins ad on ad.id = ld.assigned_to and not clinic_finance.is_test('admin', ad.id::text)
                  where ld.received_at >= (f - 2)::timestamptz and ld.received_at < (e + 3)::timestamptz)) into mt;
  ok := true; det := '';
  for mname in select jsonb_object_keys(mt) loop
    -- payments / collected stay on the payment (calendar) day; the rest moves to the work day
    ok := ok and (b->'staff'->'totals'->>mname)::numeric = (mt->mname->>0)::numeric
             and (a->'staff'->'totals'->>mname)::numeric = (mt->mname->>(case when mname in ('payments', 'collected') then 0 else 1 end))::numeric;
    det := det || mname || ' ' || (b->'staff'->'totals'->>mname) || ' → ' || (a->'staff'->'totals'->>mname) || '; ';
  end loop;
  insert into p2a_res(chk, ok, detail) values ('14 report_staff_productivity totals (last 30 days): calendar before / work day after; payments + collected stay on the payment day', ok, det);
  -- 15 referral efficiency (orders on clinic_finance.work_day(visit opened, done))
  select count(*) filter (where (o.created_at at time zone 'Africa/Cairo')::date between f and e),
         count(*) filter (where clinic_finance.work_day(v.opened_at, coalesce(o.completed_at, o.created_at)) between f and e),
         coalesce(sum(round(o.price * o.quantity * (1 - o.discount / 100), 2)) filter (where o.status = 'completed' and (o.created_at at time zone 'Africa/Cairo')::date between f and e), 0),
         coalesce(sum(round(o.price * o.quantity * (1 - o.discount / 100), 2)) filter (where o.status = 'completed' and clinic_finance.work_day(v.opened_at, coalesce(o.completed_at, o.created_at)) between f and e), 0)
    into x1, y1, x2, y2
    from clinic_reception.order_ext ox join clinic_reception.orders o on o.id = ox.order_id
    join public.report_workspaces(null) w on w.workspace_id = o.workspace_id join clinic_reception.visits v on v.id = o.visit_id
    join clinic_reception.services s on s.id = o.service_id join clinic_reception.providers pr on pr.id = o.provider_id
   where nullif(btrim(ox.referring_doctor_key), '') is not null and o.created_at >= (f - 12)::timestamptz and o.created_at < (e + 12)::timestamptz;
  insert into p2a_res(chk, ok, detail) values ('15 report_referral_efficiency: calendar before / work_day after (referred + revenue)',
    (b->'referral'->'totals'->>'referred')::numeric = x1 and (a->'referral'->'totals'->>'referred')::numeric = y1
    and (b->'referral'->'totals'->>'revenue')::numeric = x2 and (a->'referral'->'totals'->>'revenue')::numeric = y2,
    'referred ' || x1 || ' → ' || y1 || ', revenue ' || x2 || ' → ' || y2);
  -- 16 unbilled services: same rows, age counted from today's work day
  insert into p2a_res(chk, ok, detail) values ('16 report_unbilled_services: same rows and totals; age_days = business_day(now()) − day',
    (b->'unbilled'->'totals') = (a->'unbilled'->'totals') and jsonb_array_length(b->'unbilled'->'rows') = jsonb_array_length(a->'unbilled'->'rows')
    and not exists (select 1 from jsonb_array_elements(a->'unbilled'->'rows') r2 where (r2->>'age_days')::int <> t - (r2->>'day')::date)
    and not exists (select 1 from jsonb_array_elements(b->'unbilled'->'rows') r3 where (r3->>'age_days')::int <> cal - (r3->>'day')::date),
    jsonb_array_length(a->'unbilled'->'rows') || ' rows');
end $post$;

-- >>> rollback >>>
set local lock_timeout = '5s';

do $$
declare r record;
begin
  if to_regclass('clinic_finance.business_date_p2a_saved_defs') is null then raise exception 'الملف 20261214260000 مش متطبّق'; end if;
  for r in select sig, patched from clinic_finance.business_date_p2a_saved_defs order by sig loop
    if pg_get_functiondef(r.sig::regprocedure) is distinct from r.patched then
      raise exception 'الدالة % اتغيّرت بعد 20261214260000 (ملف أحدث عدّلها) — ارجع الملف ده الأول', r.sig; end if;
  end loop;
  for r in select sig, def from clinic_finance.business_date_p2a_saved_defs order by sig loop
    execute r.def;
  end loop;
end $$;

drop table clinic_finance.business_date_p2a_saved_defs;

notify pgrst, 'reload schema';
-- <<< rollback <<<

do $rb$
declare c jsonb := (select v from p2a_ctx where k = 'defs'); n int;
begin
  select count(*) into n from jsonb_each_text(c) d where pg_get_functiondef(d.key::regprocedure) <> d.value;
  insert into p2a_res(chk, ok, detail) values ('17 the rollback restores all 7 texts byte-for-byte and drops the saved table',
    n = 0 and (select count(*) from jsonb_each_text(c)) = 7 and to_regclass('clinic_finance.business_date_p2a_saved_defs') is null, n || ' different');
end $rb$;

select n, chk, ok, detail from p2a_res order by n;
select '999 all checks' chk, count(*) = 17 and bool_and(ok) ok, count(*) || ' checks, ' || count(*) filter (where not ok) || ' failed' detail from p2a_res;
rollback;
