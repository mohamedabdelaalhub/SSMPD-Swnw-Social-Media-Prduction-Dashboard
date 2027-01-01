-- Live dry-run of 20261228160000_nursing_paid_flag.sql. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept.
-- The real list of today is read before, with the new key, and after the rollback file, as a plain nurse and as head nursing. Only counts, times and right / wrong
-- come out: no name, no file number, no amount. The rows are compared by id (two bookings of the same minute have no fixed order). FAILURES FIRST.
-- tests/nursing-paid-flag-sql.cjs fails if the two bodies below differ from the files.
begin;
set transaction isolation level repeatable read;   -- the clinic keeps working: every read below sees the same moment
savepoint paid_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, ok boolean, actual text);
create temp table shot(phase text, who text, id text, r jsonb);
create temp table top(phase text, who text, r jsonb, ms numeric);
create temp table defs as select p.oid, md5(pg_get_functiondef(p.oid)) h, (select array_agg(x::text order by x::text collate "C") from unnest(p.proacl) x) acl, p.proowner
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_reception') and p.prokind = 'f';
create function pg_temp.read_day(p_phase text) returns void language plpgsql as $f$
declare ws uuid; v_who text; v_uid uuid; j jsonb; t timestamptz;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  if ws is null then raise exception 'no live workspace'; end if;
  foreach v_who in array array['nurse', 'head'] loop
    v_uid := null;
    if v_who = 'nurse' then
      -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'nursing', signed in, no privileged extra role
      select xr_a.user_id into v_uid from public.admins xr_a
       where xr_a.active and xr_a.role = 'nursing' and xr_a.user_id is not null
         and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                          and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
       order by xr_a.created_at, xr_a.id limit 1;
    else
      select xr_a.user_id into v_uid from public.admins xr_a where xr_a.active and xr_a.role = 'head_nursing' and xr_a.user_id is not null order by xr_a.created_at, xr_a.id limit 1;
    end if;
    if v_uid is null then raise exception 'no % account to test with', v_who; end if;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', v_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', v_uid::text, true);
    t := clock_timestamp(); j := public.clinic_reception_nursing(ws, 'day', '{}');
    insert into top values (p_phase, v_who, j - 'appointments', extract(epoch from clock_timestamp() - t) * 1000);
    insert into shot select p_phase, v_who, x->>'id', x || jsonb_build_object('prep', (select coalesce(jsonb_agg(k order by k collate "C"), '[]') from jsonb_array_elements_text(x->'prep') k))
      from jsonb_array_elements(j->'appointments') x;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $f$;
select pg_temp.read_day('before');
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare f regprocedure; n int; d text;
  a text := $a$'ticket_no', x.ticket_no, 'triage', x.triage,$a$;
  b text := $b$'ticket_no', x.ticket_no, 'triage', x.triage,
              'paid', (select clinic_reception.visit_to_collect(pv.id) = 0 from clinic_reception.visits pv where pv.appointment_id = x.id and pv.workspace_id = p_workspace),$b$;
begin
  if to_regprocedure('clinic_reception.visit_to_collect(uuid)') is null then raise exception 'visit_to_collect غير موجودة'; end if;
  -- the per-patient list sits in one of the layers under clinic_reception_nursing: exactly one of them may hold it, once
  select count(*), min(p.oid) into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'clinic_reception') and p.prokind = 'f' and (p.proname = 'clinic_reception_nursing' or p.proname like 'nursing\_before\_%')
     and position(a in p.prosrc) > 0;
  if n <> 1 then raise exception 'قائمة مرضى التمريض موجودة في % دالة (المتوقع واحدة)', n; end if;
  d := pg_get_functiondef(f);
  if position('clinic_reception.visit_to_collect(pv.id)' in d) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'موضع التعديل موجود % مرة (المتوقع مرة واحدة)', n; end if;
  execute replace(d, a, b);
end $m$;
-- <<< body <<<
select pg_temp.read_day('after');
insert into dry select 'one function changed; its owner and rights as before', count(*) filter (where d.h <> md5(pg_get_functiondef(d.oid))) = 1
    and count(*) filter (where d.acl is distinct from (select array_agg(x::text order by x::text collate "C") from unnest(p.proacl) x) or d.proowner <> p.proowner) = 0,
    count(*) filter (where d.h <> md5(pg_get_functiondef(d.oid))) || ' changed' from defs d join pg_proc p on p.oid = d.oid;
insert into dry select w || ': same patients', (select count(*) from shot where phase = 'before' and who = w) = (select count(*) from shot where phase = 'after' and who = w)
    and not exists (select 1 from shot b where b.phase = 'before' and b.who = w and not exists (select 1 from shot a where a.phase = 'after' and a.who = w and a.id = b.id)),
    (select count(*) from shot where phase = 'after' and who = w) || ' patients' from unnest(array['nurse', 'head']) w;
insert into dry select 'every patient identical but for the new key', count(*) = 0, count(*) || ' different'
  from shot b join shot a on a.phase = 'after' and a.who = b.who and a.id = b.id where b.phase = 'before' and a.r - 'paid' is distinct from b.r;
insert into dry select 'the rest of the answer identical', count(*) = 0, count(*) || ' different' from top b join top a on a.phase = 'after' and a.who = b.who where b.phase = 'before' and a.r is distinct from b.r;
insert into dry select 'the key is always there: yes, no or null', count(*) = 0, count(*) || ' wrong' from shot where phase = 'after' and (not r ? 'paid' or jsonb_typeof(r->'paid') not in ('boolean', 'null'));
insert into dry select 'null exactly when there is no visit', count(*) = 0, count(*) || ' wrong' from shot s where phase = 'after'
    and (r->>'paid' is null) <> not exists (select 1 from clinic_reception.visits v where v.appointment_id = s.id::uuid);
insert into dry select 'yes exactly when nothing is left to collect', count(*) = 0, count(*) || ' wrong' from shot s join clinic_reception.visits v on v.appointment_id = s.id::uuid
  where phase = 'after' and (r->>'paid')::boolean is distinct from (clinic_reception.visit_to_collect(v.id) = 0);
insert into dry select 'counts (' || who || ')', true, count(*) filter (where r->>'paid' = 'true') || ' collected, ' || count(*) filter (where r->>'paid' = 'false') || ' not collected, ' || count(*) filter (where r->>'paid' is null) || ' without a visit'
  from shot where phase = 'after' group by who;
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare f regprocedure; n int; d text;
  a text := $a$'ticket_no', x.ticket_no, 'triage', x.triage,$a$;
  b text := $b$'ticket_no', x.ticket_no, 'triage', x.triage,
              'paid', (select clinic_reception.visit_to_collect(pv.id) = 0 from clinic_reception.visits pv where pv.appointment_id = x.id and pv.workspace_id = p_workspace),$b$;
begin
  select count(*), min(p.oid) into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'clinic_reception') and p.prokind = 'f' and (p.proname = 'clinic_reception_nursing' or p.proname like 'nursing\_before\_%')
     and position(b in p.prosrc) > 0;
  if n <> 1 then raise exception 'علامة التحصيل موجودة في % دالة (المتوقع واحدة)', n; end if;
  d := pg_get_functiondef(f);
  if (length(d) - length(replace(d, b, ''))) / length(b) <> 1 then raise exception 'علامة التحصيل ليست في موضع واحد'; end if;
  execute replace(d, b, a);
end $m$;
-- <<< rollback <<<
select pg_temp.read_day('back');
insert into dry select 'after the rollback: every function as it was', count(*) = 0, count(*) || ' different' from defs d where d.h <> md5(pg_get_functiondef(d.oid));
insert into dry select 'after the rollback: the answer as it was', count(*) = 0, count(*) || ' different'
  from shot b full join shot a on a.who = b.who and a.id = b.id and a.phase = 'back' where b.phase = 'before' and a.r is distinct from b.r;
insert into dry select 'time in ms (' || phase || ', ' || who || ')', true, round(ms, 1)::text from top;
select step, case when ok then 'PASS' else 'FAIL' end result, actual from dry order by ok, step collate "C";
rollback;
