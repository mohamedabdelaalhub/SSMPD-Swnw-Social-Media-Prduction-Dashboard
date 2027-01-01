-- Live dry-run of 20261228170000_nursing_after_midnight.sql. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. Counts and right / wrong only: no name,
-- no file number, no amount. The clock cannot be moved here, so «after midnight» is made inside this transaction by putting the working day one day behind the
-- calendar date (clinic_reception.today() is replaced, then put back): the real rows of yesterday and today are read as they would be before the cutoff.
-- Best run in the daytime; between midnight and the cutoff the «same as before» rows say SKIP. FAILURES FIRST.
-- tests/nursing-after-midnight-sql.cjs fails if the two bodies below differ from the files.
begin;
set transaction isolation level repeatable read;   -- the clinic keeps working: every read below sees the same moment
savepoint night_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, ok boolean, actual text);
create temp table shot(phase text, kind text, id text, r jsonb);
create temp table defs as select p.oid, md5(pg_get_functiondef(p.oid)) h, (select array_agg(x::text order by x::text collate "C") from unnest(p.proacl) x) acl, p.proowner
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_reception') and p.prokind = 'f';
create temp table today_def as select pg_get_functiondef('clinic_reception.today()'::regprocedure) d, clinic_reception.today() was, (now() at time zone 'Africa/Cairo')::date cal;
create function pg_temp.sorted(j jsonb) returns jsonb language sql immutable as $f$
  select case when jsonb_typeof(j) = 'array' then (select coalesce(jsonb_agg(x order by x::text collate "C"), '[]') from jsonb_array_elements(j) x) else j end $f$;
create function pg_temp.read_all(p_phase text) returns void language plpgsql as $f$
declare ws uuid; v_uid uuid; j jsonb;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  -- head nursing sees every section, so nobody's clock-in changes the answer
  select xr_a.user_id into v_uid from public.admins xr_a where xr_a.active and xr_a.role = 'head_nursing' and xr_a.user_id is not null order by xr_a.created_at, xr_a.id limit 1;
  if ws is null or v_uid is null then raise exception 'no live workspace or no head nursing account to test with'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', v_uid::text, true);
  j := public.clinic_reception_nursing(ws, 'day', '{}');
  insert into shot select p_phase, 'day', x->>'id', x || jsonb_build_object('prep', pg_temp.sorted(x->'prep')) from jsonb_array_elements(j->'appointments') x;
  j := public.clinic_reception_performer(ws, 'today', '{}');
  insert into shot select p_phase, 'service', x->>'id', x || jsonb_build_object('bom', pg_temp.sorted(x->'bom'), 'location_ids', pg_temp.sorted(x->'location_ids')) from jsonb_array_elements(j->'orders') x;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $f$;
create function pg_temp.day_behind(p_on boolean) returns void language plpgsql as $f$
begin
  if p_on then execute $q$create or replace function clinic_reception.today() returns date language sql stable set search_path = pg_catalog as $z$ select (now() at time zone 'Africa/Cairo')::date - 1 $z$ $q$;
  else execute (select d from today_def); end if;
end $f$;
select pg_temp.read_all('before');
select pg_temp.day_behind(true); select pg_temp.read_all('before-night'); select pg_temp.day_behind(false);
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare f regprocedure; n int; d text; r record;
begin
  -- 1 = the list of clinic_reception_nursing('day'), in whichever layer holds it · 2 = clinic_reception_performer('today'). One transaction: both or none.
  for r in select * from (values
      (1, $a$where a2.workspace_id = p_workspace and (a2.starts_at at time zone 'Africa/Cairo')::date = day$a$,
          $b$where a2.workspace_id = p_workspace and ((a2.starts_at at time zone 'Africa/Cairo')::date = day
                       -- after midnight, before the working day changes: also who already arrived on the new date
                       or (nullif(p->>'date', '') is null and (now() at time zone 'Africa/Cairo')::date > day and (a2.starts_at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date and a2.status in ('arrived', 'completed')))$b$),
      (2, $a$and (v2.opened_at at time zone 'Africa/Cairo')::date = clinic_reception.today()$a$,
          $b$and ((v2.opened_at at time zone 'Africa/Cairo')::date = clinic_reception.today()
             -- after midnight, before the working day changes: also the visits opened since midnight
             or ((now() at time zone 'Africa/Cairo')::date > clinic_reception.today() and (v2.opened_at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date))$b$)) v(k, a, b) order by k loop
    select count(*), min(p.oid) into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where s.nspname in ('public', 'clinic_reception') and p.prokind = 'f'
       and case r.k when 1 then p.proname = 'clinic_reception_nursing' or p.proname like 'nursing\_before\_%' else p.proname = 'clinic_reception_performer' or p.proname like 'performer\_before\_%' end
       and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة)', r.k, n; end if;
    d := pg_get_functiondef(f);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة)', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;
-- <<< body <<<
select pg_temp.read_all('after');
select pg_temp.day_behind(true); select pg_temp.read_all('after-night'); select pg_temp.day_behind(false);
insert into dry select 'two functions changed; owners and rights as before', count(*) filter (where d.h <> md5(pg_get_functiondef(d.oid))) = 2
    and count(*) filter (where d.acl is distinct from (select array_agg(x::text order by x::text collate "C") from unnest(p.proacl) x) or d.proowner <> p.proowner) = 0,
    count(*) filter (where d.h <> md5(pg_get_functiondef(d.oid))) || ' changed' from defs d join pg_proc p on p.oid = d.oid;
insert into dry select 'now (' || k || '): the answer is the same as before', (t.was <> t.cal) or not exists (select 1 from (select id, r from shot where phase = 'before' and kind = k) b
    full join (select id, r from shot where phase = 'after' and kind = k) a using (id) where a.r is distinct from b.r),
    case when t.was <> t.cal then 'SKIP: run before the cutoff' else (select count(*) from shot where phase = 'after' and kind = k) || ' rows' end from today_def t, unnest(array['day', 'service']) k;
insert into dry select 'after midnight (' || k || '): nothing that was shown is lost or changed', count(b.id) = 0, count(b.id) || ' wrong' from unnest(array['day', 'service']) k
  left join shot b on b.phase = 'before-night' and b.kind = k and not exists (select 1 from shot a where a.phase = 'after-night' and a.kind = k and a.id = b.id and a.r = b.r) group by k;
insert into dry select 'after midnight: each row once', count(*) = count(distinct kind || id), count(*) || ' rows' from shot where phase = 'after-night';
insert into dry select 'after midnight: what is added to the list has arrived, on the calendar date', count(*) filter (where ap.status not in ('arrived', 'completed') or (ap.starts_at at time zone 'Africa/Cairo')::date <> t.cal) = 0, count(*) || ' added'
  from today_def t, shot a join clinic_reception.appointments ap on ap.id = a.id::uuid where a.phase = 'after-night' and a.kind = 'day' and not exists (select 1 from shot b where b.phase = 'before-night' and b.kind = 'day' and b.id = a.id);
insert into dry select 'after midnight: nobody who arrived on the calendar date is missing', count(*) = 0, count(*) || ' missing' from today_def t, clinic_reception.appointments ap
  where ap.workspace_id = (select id from clinic_reception.workspaces where mode = 'live' order by id limit 1) and (ap.starts_at at time zone 'Africa/Cairo')::date = t.cal and ap.status in ('arrived', 'completed')
    and not exists (select 1 from shot a where a.phase = 'after-night' and a.kind = 'day' and a.id = ap.id::text);
insert into dry select 'after midnight: every added service is of a visit opened on the calendar date', count(*) filter (where (v.opened_at at time zone 'Africa/Cairo')::date <> t.cal) = 0, count(*) || ' added'
  from today_def t, shot a join clinic_reception.orders o on o.id = a.id::uuid join clinic_reception.visits v on v.id = o.visit_id
  where a.phase = 'after-night' and a.kind = 'service' and not exists (select 1 from shot b where b.phase = 'before-night' and b.kind = 'service' and b.id = a.id);
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare f regprocedure; n int; d text; r record;
begin
  -- 1 = the list of clinic_reception_nursing('day'), in whichever layer holds it · 2 = clinic_reception_performer('today'). One transaction: both or none.
  for r in select * from (values
      (1, $a$where a2.workspace_id = p_workspace and (a2.starts_at at time zone 'Africa/Cairo')::date = day$a$,
          $b$where a2.workspace_id = p_workspace and ((a2.starts_at at time zone 'Africa/Cairo')::date = day
                       -- after midnight, before the working day changes: also who already arrived on the new date
                       or (nullif(p->>'date', '') is null and (now() at time zone 'Africa/Cairo')::date > day and (a2.starts_at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date and a2.status in ('arrived', 'completed')))$b$),
      (2, $a$and (v2.opened_at at time zone 'Africa/Cairo')::date = clinic_reception.today()$a$,
          $b$and ((v2.opened_at at time zone 'Africa/Cairo')::date = clinic_reception.today()
             -- after midnight, before the working day changes: also the visits opened since midnight
             or ((now() at time zone 'Africa/Cairo')::date > clinic_reception.today() and (v2.opened_at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date))$b$)) v(k, a, b) order by k loop
    select count(*), min(p.oid) into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where s.nspname in ('public', 'clinic_reception') and p.prokind = 'f'
       and case r.k when 1 then p.proname = 'clinic_reception_nursing' or p.proname like 'nursing\_before\_%' else p.proname = 'clinic_reception_performer' or p.proname like 'performer\_before\_%' end
       and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'التعديل رقم % موجود في % دالة (المتوقع واحدة)', r.k, n; end if;
    d := pg_get_functiondef(f);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة)', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;
-- <<< rollback <<<
insert into dry select 'after the rollback: every function as it was', count(*) = 0, count(*) || ' different' from defs d where d.h <> md5(pg_get_functiondef(d.oid));
select step, case when ok then 'PASS' else 'FAIL' end result, actual from dry order by ok, step collate "C";
rollback;
