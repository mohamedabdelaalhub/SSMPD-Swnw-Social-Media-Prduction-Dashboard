-- Live rollback test for 20261201210000_staff_targets_amount_percent.sql («التارجت يبقى بالنسبة بس», owner 2026-12-01, rule 9).
-- Run the WHOLE file as postgres, AFTER 20261201200000 and BEFORE this apply. ONE transaction, ends with ROLLBACK — nothing kept.
-- Real accounts (login = admins.user_id, main or extra role): the owner sets this month's amount targets (approved at once);
--   nursing + customer service: staff_targets_my returns NO money figure for the amount metric (no actual / target / expected /
--   gap keys), only percent_only + achievement (%) + expected_pct; the count metric is unchanged; the incentive amounts stay;
--   reception: the amount metric still has actual + target (collection is its job);
--   the board (owner) still has the amounts; the rollback body returns the amounts to nursing again.
-- Output: one table (step, ok, detail).
do $g$ begin
  if to_regprocedure('public.staff_targets_my(text,date)') is null then raise exception 'apply 20261201200000 first'; end if;
  if exists (select 1 from public.staff_targets_saved_defs where sig = 'amount_percent:public.staff_targets_my(text,date)') then
    raise exception '20261201210000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;

-- ===== migration body (20261201210000_staff_targets_amount_percent.sql) =====
do $$ begin
  if to_regprocedure('public.staff_targets_my(text,date)') is null then raise exception 'طبّق التارجت والالتزام (20261201200000) أولًا'; end if;
  if exists (select 1 from public.staff_targets_saved_defs where sig = 'amount_percent:public.staff_targets_my(text,date)') then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into public.staff_targets_saved_defs(sig, def)
values ('amount_percent:public.staff_targets_my(text,date)', pg_get_functiondef('public.staff_targets_my(text,date)'::regprocedure));

do $$ declare def text := pg_get_functiondef('public.staff_targets_my(text,date)'::regprocedure);
  a text := $a$  return jsonb_build_object('period', coalesce(p_period, 'month'), 'from', f, 'to', t, 'month', m0, 'dept', v_dept,$a$;
  b text := $b$  -- nursing / customer service: the amount target as a percentage only — the money figures never leave the server
  if v_dept in ('nursing', 'customer_service') then
    select coalesce(jsonb_agg(case when x.m->>'unit' = 'money' then
             (x.m - 'actual' - 'target' - 'expected' - 'gap') || jsonb_build_object('percent_only', true,
               'expected_pct', case when (x.m->>'target')::numeric > 0 and x.m->>'expected' is not null
                                    then round(100 * (x.m->>'expected')::numeric / (x.m->>'target')::numeric) end)
           else x.m end order by x.i), '[]'::jsonb)
      into out_metrics from jsonb_array_elements(out_metrics) with ordinality x(m, i);
  end if;
  return jsonb_build_object('period', coalesce(p_period, 'month'), 'from', f, 'to', t, 'month', m0, 'dept', v_dept,$b$;
begin
  if (length(def) - length(replace(def, a, ''))) <> length(a) then raise exception 'staff_targets_my اتغيرت على السيرفر — المقطع مش موجود مرة واحدة'; end if;
  execute replace(def, a, b);
end $$;
-- ===== end of migration body =====
insert into _r(step, ok, detail) values ('0 migration body applied', exists (select 1 from public.staff_targets_saved_defs where sig = 'amount_percent:public.staff_targets_my(text,date)'), null);

create function pg_temp.as_call(p_admin uuid, p_sql text) returns text language plpgsql as $f$
declare r text; u uuid := (select a.user_id from public.admins a where a.id = p_admin);
begin
  if p_admin is null or u is null then return 'ERR: no such account (with a login) on live'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  begin
    execute 'set local role authenticated';
    execute p_sql into r;
    execute 'reset role';
    return coalesce(r, 'null');
  exception when others then
    execute 'reset role';
    return 'ERR: ' || sqlerrm;
  end;
end $f$;

create table public._st_people(k text primary key, admin_id uuid, person_id uuid);
do $p$ begin
  insert into public._st_people values ('owner', (select id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and user_id is not null), null);
  -- one real employee per department (main or extra role), with a login, without manager / HR rights; an HR person record preferred
  insert into public._st_people
  select d, x.id, x.person_id from unnest(array['reception', 'nursing', 'customer_service']) d
   cross join lateral (select a.id, pp.id person_id from public.admins a left join clinic_people.people pp on pp.admin_id = a.id and pp.status <> 'ended' and pp.kind <> 'doctor'
                        where a.active and a.user_id is not null and public.staff_target_dept(a.id) = d and not a.has_hr_access
                          and a.role not in ('super_admin', 'general_manager', 'financial_manager')
                          and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'general_manager', 'financial_manager'))
                          and not exists (select 1 from public.report_target_approvers x where x.admin_id = a.id)
                        order by (pp.id is not null) desc, (a.role = d) desc, a.name limit 1) x;
end $p$;
create function pg_temp.who(p_k text) returns uuid language sql as $f$ select admin_id from public._st_people where k = p_k $f$;
insert into _r(step, ok, detail) select '0 real accounts (owner, reception, nursing, customer service)', count(admin_id) = 4,
  string_agg(k || '=' || coalesce(left(admin_id::text, 8), 'none'), ' ') from public._st_people;

do $t$ declare x text; j jsonb; m jsonb; mo text := to_char(date_trunc('month', clinic_reception.business_day(now())), 'YYYY-MM-DD'); k text; begin
  foreach k in array array['reception_collected:reception', 'nursing_revenue:nursing', 'cs_revenue:customer_service', 'nursing_services:nursing'] loop
    x := pg_temp.as_call(pg_temp.who('owner'), format($$select (public.report_targets_admin('set', '{"metric":"%s","role":"%s","target":50000,"month":"%s"}'))->>'month'$$,
         split_part(k, ':', 1), split_part(k, ':', 2), mo));
    insert into _r(step, ok, detail) values ('1 owner sets ' || k || ' (approved)', x not like 'ERR%', x);
  end loop;
  insert into public.staff_target_incentives(dept, tier, amount, status, proposed_by, approved_by, approved_at)
  values ('nursing', 100, 400, 'approved', pg_temp.who('owner'), pg_temp.who('owner'), now());
  foreach k in array array['nursing', 'customer_service'] loop
    x := pg_temp.as_call(pg_temp.who(k), $$select public.staff_targets_my('month')::text$$);
    if x like 'ERR%' then insert into _r(step, ok, detail) values ('2 ' || k || ' card', false, x); continue; end if;
    j := x::jsonb;
    select e into m from jsonb_array_elements(j->'metrics') e where e->>'unit' = 'money';
    insert into _r(step, ok, detail) values ('2 ' || k || ': amount = percentage only (no actual / target / expected / gap from the server)',
      m is not null and not (m ? 'actual') and not (m ? 'target') and not (m ? 'expected') and not (m ? 'gap') and (m->>'percent_only')::boolean
      and m ? 'achievement' and m ? 'state', m::text);
    select e into m from jsonb_array_elements(j->'metrics') e where e->>'unit' = 'count';
    insert into _r(step, ok, detail) values ('2 ' || k || ': the count metric keeps its numbers', m ? 'actual' and not (m ? 'percent_only'), left(m::text, 160));
    foreach x in array array['quarter', 'year'] loop
      j := pg_temp.as_call(pg_temp.who(k), format($$select public.staff_targets_my(%L)::text$$, x))::jsonb;
      insert into _r(step, ok, detail) select '2 ' || k || ' ' || x || ': no money figure', not exists (select 1 from jsonb_array_elements(j->'metrics') e
        where e->>'unit' = 'money' and (e ? 'actual' or e ? 'target' or e ? 'expected' or e ? 'gap')), null;
    end loop;
  end loop;
  x := pg_temp.as_call(pg_temp.who('nursing'), $$select (public.staff_targets_my('month')->'incentives')::text$$);
  insert into _r(step, ok, detail) values ('2 nursing: the incentive amount stays visible to its owner', x like '%"amount": 400%', x);
  x := pg_temp.as_call(pg_temp.who('reception'), $$select public.staff_targets_my('month')::text$$);
  select e into m from jsonb_array_elements(x::jsonb->'metrics') e where e->>'unit' = 'money';
  insert into _r(step, ok, detail) values ('3 reception: the amount stays in money (actual + target)', m ? 'actual' and m ? 'target' and not (m ? 'percent_only'), left(m::text, 200));
  x := pg_temp.as_call(pg_temp.who('owner'), $$select (public.staff_targets_board()->'people')::text$$);
  insert into _r(step, ok, detail) values ('3 board (owner): amounts unchanged', x like '%"amount"%' and x not like 'ERR%', left(x, 160));
end $t$;
drop table public._st_people;

-- ===== rollback body (supabase/rollbacks/20261201210000_staff_targets_amount_percent.rollback.sql) =====
do $$ declare d text; begin
  select def into d from public.staff_targets_saved_defs where sig = 'amount_percent:public.staff_targets_my(text,date)';
  if d is null then raise exception 'الملف ده مش متطبّق'; end if;
  execute d;
  delete from public.staff_targets_saved_defs where sig = 'amount_percent:public.staff_targets_my(text,date)';
end $$;
-- ===== end of rollback body =====
insert into _r(step, ok, detail) values ('4 rollback body: staff_targets_my restored (no percent_only code)',
  pg_get_functiondef('public.staff_targets_my(text,date)'::regprocedure) not like '%percent_only%'
  and not exists (select 1 from public.staff_targets_saved_defs where sig = 'amount_percent:public.staff_targets_my(text,date)'), null);
insert into _r(step, ok, detail)
  select x, false, 'did not run' from unnest(array['0 migration body applied', '0 real accounts (owner, reception, nursing, customer service)',
    '2 nursing: amount = percentage only (no actual / target / expected / gap from the server)',
    '2 customer_service: amount = percentage only (no actual / target / expected / gap from the server)',
    '3 reception: the amount stays in money (actual + target)', '4 rollback body: staff_targets_my restored (no percent_only code)']) x
  where not exists (select 1 from _r where step = x);
select step, ok, detail from _r order by n;
rollback;
