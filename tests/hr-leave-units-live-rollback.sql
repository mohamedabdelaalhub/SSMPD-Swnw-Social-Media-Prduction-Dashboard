-- Live dry-run of 20261207500000_hr_leave_units_match — migration body verbatim (no begin/commit), checks through the real
-- public.hr_command as the owner (HR manager), then ROLLBACK: nothing stays.
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_people.requests') is null or to_regprocedure('clinic_people.leave_rules()') is null then raise exception 'قواعد الإجازات مش متطبّقة'; end if;
  if to_regprocedure('clinic_people.leave_units_match()') is not null then raise exception '20261207500000 متطبّق قبل كده'; end if;
end $$;

create function clinic_people.leave_units_match() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare days integer;
begin
  if new.kind is distinct from 'leave' or new.from_date is null or new.to_date is null or new.units is null then return new; end if;
  if tg_op = 'UPDATE' then
    if (new.from_date, new.to_date, new.units) is not distinct from (old.from_date, old.to_date, old.units) then return new; end if;
    if new.return_status = 'approved' and old.return_status is distinct from 'approved' then return new; end if;
  end if;
  days := new.to_date - new.from_date + 1;
  if new.units <> days and length(btrim(coalesce(new.notice_reason, ''))) < 3 then
    raise exception 'عدد أيام الإجازة (%) مش زي مدتها من % لـ % (% يوم) — صحّحه أو اكتب السبب في «سبب الاستثناء»',
      trim_scale(new.units), new.from_date, new.to_date, days;
  end if;
  return new;
end $$;
revoke all on function clinic_people.leave_units_match() from public, anon, authenticated;
create trigger requests_leave_units_match before insert or update on clinic_people.requests
  for each row execute function clinic_people.leave_units_match();


-- ===== checks (real roles, real data; everything below is rolled back) =====
create temp table lu_result(step text, ok boolean, detail text) on commit drop;
do $$
declare own_u uuid; pid uuid; q uuid; q2 uuid; x record;
begin
  select user_id into own_u from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and active;
  select p.id into pid from clinic_people.people p where p.status <> 'ended' and p.kind <> 'doctor' order by p.created_at, p.id limit 1;
  if own_u is null or pid is null then raise exception 'owner login / an employee missing'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', own_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', own_u::text, true);
  insert into lu_result values ('00 fixture', true, 'person ' || pid);
  -- 01 annual leave 5 days saved as 1 without a reason → refused (the EMP-000008 case)
  begin perform public.hr_command('request', jsonb_build_object('person_id', pid, 'kind', 'leave', 'leave_type', 'annual', 'from_date', '2027-02-01', 'to_date', '2027-02-05', 'units', 1, 'note', 'تجربة (rollback)'));
    insert into lu_result values ('01 annual 5 days as 1, no reason → refused', false, 'NOT refused');
  exception when others then insert into lu_result values ('01 annual 5 days as 1, no reason → refused', sqlerrm like '%مش زي مدتها%5 يوم%', sqlerrm); end;
  -- 02 matching days → saved
  begin q := public.hr_command('request', jsonb_build_object('person_id', pid, 'kind', 'leave', 'leave_type', 'annual', 'from_date', '2027-02-01', 'to_date', '2027-02-05', 'units', 5, 'note', 'تجربة (rollback)'));
    insert into lu_result values ('02 annual 5 days as 5 → saved', (select units from clinic_people.requests where id = q) = 5, q::text);
  exception when others then insert into lu_result values ('02 annual 5 days as 5', false, sqlerrm); end;
  -- 03 a different number WITH a written reason → saved
  begin q2 := public.hr_command('request', jsonb_build_object('person_id', pid, 'kind', 'leave', 'leave_type', 'annual', 'from_date', '2027-03-01', 'to_date', '2027-03-05', 'units', 4,
                'note', 'تجربة (rollback)', 'notice_reason', 'يوم منهم راحته الأسبوعية'));
    insert into lu_result values ('03 different days with a written reason → saved', (select units from clinic_people.requests where id = q2) = 4, q2::text);
  exception when others then insert into lu_result values ('03 different days with a reason', false, sqlerrm); end;
  -- 04 editing the period so it no longer matches, without a reason → refused
  begin update clinic_people.requests set to_date = '2027-02-10' where id = q;
    insert into lu_result values ('04 edit that breaks the match → refused', false, 'NOT refused');
  exception when others then insert into lu_result values ('04 edit that breaks the match → refused', sqlerrm like '%مش زي مدتها%', sqlerrm); end;
  -- 05 the approved early return (its own reviewed count) still goes through
  begin update clinic_people.requests set to_date = '2027-02-03', units = 2, return_status = 'approved' where id = q;
    insert into lu_result values ('05 approved early return not blocked', (select units from clinic_people.requests where id = q) = 2, 'ok');
  exception when others then insert into lu_result values ('05 approved early return not blocked', false, sqlerrm); end;
  -- 06 other kinds untouched (a permission of 2 hours on one day)
  begin perform public.hr_command('request', jsonb_build_object('person_id', pid, 'kind', 'permission', 'from_date', '2027-02-10', 'to_date', '2027-02-10', 'units', 2, 'note', 'تجربة (rollback)'));
    insert into lu_result values ('06 a permission (hours) is not affected', true, 'ok');
  exception when others then insert into lu_result values ('06 a permission (hours) is not affected', false, sqlerrm); end;
  -- 07 nothing existing breaks: every pending / approved leave matches or has a reason
  insert into lu_result values ('07 no existing leave would be refused', not exists (select 1 from clinic_people.requests r where r.kind = 'leave' and r.status in ('pending', 'approved')
    and r.units <> (r.to_date - r.from_date + 1) and length(btrim(coalesce(r.notice_reason, ''))) < 3 and r.id not in (q, q2)), 'ok');
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from lu_result order by step;
do $$ begin if exists (select 1 from lu_result where not ok) then raise exception 'leave units live check failed'; end if; end $$;
rollback;
