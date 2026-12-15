-- READ-ONLY impact report before correcting EMP-000014's HR start date 2026-09-12 → 2026-12-09 (owner 2026-12-15 «٩ ديسمبر»;
-- the import swapped day and month). Nothing is written; the file ends in ROLLBACK.
-- It lists everything already recorded for her BEFORE 2026-12-09, so we know what the wrong date touched:
--   * every clinic_people table with a person_id column (attendance, requests/leave, pay rules, shifts, overrides, credits, …);
--   * every clinic_reception / clinic_finance row created by her dashboard login (shifts as cashier, payments, …) before 9 Dec;
--   * HR audit rows on her file.
begin;
create temp table emp14_impact(n serial, area text, rows_total bigint, rows_before_dec9 bigint, detail text) on commit drop;

do $$
declare per clinic_people.people%rowtype; adm uuid; t record; tot bigint; bef bigint; datecol text; q text;
begin
  select * into per from clinic_people.people where code = 'EMP-000014';
  if per.id is null then insert into emp14_impact(area, detail) values ('person', 'EMP-000014 NOT FOUND'); return; end if;
  adm := per.admin_id;
  insert into emp14_impact(area, detail) values ('person', jsonb_build_object('name', per.full_name, 'status', per.status,
    'start_date', per.start_date, 'end_date', per.end_date, 'admin_id', adm, 'admin_name', (select name from public.admins where id = adm),
    'finance_subject', per.finance_subject, 'revision', per.revision, 'created_at', per.created_at)::text);

  -- clinic_people tables keyed by person_id
  for t in select c.table_name from information_schema.columns c join information_schema.tables x
             on x.table_schema = c.table_schema and x.table_name = c.table_name and x.table_type = 'BASE TABLE'
           where c.table_schema = 'clinic_people' and c.column_name = 'person_id' order by 1 loop
    select column_name into datecol from information_schema.columns where table_schema = 'clinic_people' and table_name = t.table_name
      and column_name in ('day', 'from_date', 'valid_from', 'starts_on', 'start_date', 'work_date', 'date', 'created_at')
      order by array_position(array['day', 'from_date', 'valid_from', 'starts_on', 'start_date', 'work_date', 'date', 'created_at'], column_name::text) limit 1;
    q := format('select count(*), %s from clinic_people.%I where person_id = $1',
      case when datecol is null then 'null::bigint' else format('count(*) filter (where %I::date < date %L)', datecol, '2026-12-09') end, t.table_name);
    execute q into tot, bef using per.id;
    if tot > 0 then
      insert into emp14_impact(area, rows_total, rows_before_dec9, detail) values ('clinic_people.' || t.table_name, tot, bef, 'by ' || coalesce(datecol, '(no date column)'));
    end if;
  end loop;

  -- rows her login created / owns in reception and finance
  if adm is not null then
    for t in select c.table_schema s, c.table_name tb, c.column_name col from information_schema.columns c join information_schema.tables x
               on x.table_schema = c.table_schema and x.table_name = c.table_name and x.table_type = 'BASE TABLE'
             where c.table_schema in ('clinic_reception', 'clinic_finance') and c.column_name in ('cashier_id', 'created_by', 'actor', 'actor_id', 'recorded_by')
               and c.data_type = 'uuid' order by 1, 2, 3 loop
      select column_name into datecol from information_schema.columns where table_schema = t.s and table_name = t.tb
        and column_name in ('opened_at', 'created_at', 'at') order by array_position(array['opened_at', 'created_at', 'at'], column_name::text) limit 1;
      execute format('select count(*), %s from %I.%I where %I = $1',
        case when datecol is null then 'null::bigint' else format('count(*) filter (where (%I::timestamptz at time zone %L)::date < date %L)', datecol, 'Africa/Cairo', '2026-12-09') end,
        t.s, t.tb, t.col) into tot, bef using adm;
      if tot > 0 then
        insert into emp14_impact(area, rows_total, rows_before_dec9, detail) values (t.s || '.' || t.tb || ' (' || t.col || ')', tot, bef, 'by ' || coalesce(datecol, '(no date column)'));
      end if;
    end loop;
    insert into emp14_impact(area, detail) values ('login', jsonb_build_object('created_at', (select created_at from public.admins where id = adm),
      'last_sign_in', (select u.last_sign_in_at from auth.users u join public.admins a on a.user_id = u.id where a.id = adm))::text);
  end if;

  insert into emp14_impact(area, rows_total, detail)
  select 'clinic_people.audit on her file', count(*), coalesce(jsonb_agg(jsonb_build_object('at', created_at, 'action', action,
           'start_before', before_data->>'start_date', 'start_after', after_data->>'start_date') order by created_at)::text, '[]')
  from clinic_people.audit where record_id = per.id;
end $$;

select n, area, rows_total, rows_before_dec9, detail from emp14_impact order by n;
rollback;
