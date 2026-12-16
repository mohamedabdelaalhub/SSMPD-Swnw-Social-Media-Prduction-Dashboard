-- Live dry-run of 20261214280000_practice_leak_guards — ONE transaction ending in ROLLBACK (nothing kept, nothing sent).
-- The body is applied, then checked against the REAL live functions. Fixture inside the transaction only: a throwaway TRIAL workspace
-- (owner = an active admin without a trial workspace), a provider / patient / appointment / request in it. No real person, booking, shift
-- or stock is touched; the approvals sweep is NOT executed (it sends notices) — its definition is checked instead. Output: table + «999».
begin;
set local statement_timeout = '120s';
create temp table pg_res(n serial, chk text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.practice_guard_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null or to_regprocedure('clinic_reception.request_decision_notify()') is null
     or to_regprocedure('clinic_reception.notify_nursing()') is null or to_regprocedure('clinic_reception.approval_alerts_sweep(date)') is null
     or to_regprocedure('public.clinic_rcm_day_summary(uuid,date,date,uuid)') is null or to_regprocedure('public.kpi_hub_aggregates(integer)') is null then
    raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

create table clinic_reception.practice_guard_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.practice_guard_saved_defs enable row level security;
revoke all on clinic_reception.practice_guard_saved_defs from public, anon, authenticated;

create function clinic_reception.ws_is_live(p_workspace uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace and w.mode = 'live')
$$;
revoke all on function clinic_reception.ws_is_live(uuid) from public, anon, authenticated;

-- r1
create function clinic_reception.provider_trial_no_doctor_key() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.doctor_key is not null and not clinic_reception.ws_is_live(new.workspace_id) then new.doctor_key := null; end if;
  return new;
end $$;
revoke all on function clinic_reception.provider_trial_no_doctor_key() from public, anon, authenticated;
create trigger trg_provider_trial_no_doctor_key before insert or update of doctor_key, workspace_id on clinic_reception.providers
  for each row execute function clinic_reception.provider_trial_no_doctor_key();

-- r3 / r4 / r5 / r6: anchored in-place patches
do $$
declare d text; n int; sig text; a text; b text; i int;
  p text[] := array[
    -- r3: a decided row of a non-live workspace notifies nobody (rows without workspace_id — finance tables — are unchanged)
    'clinic_reception.request_decision_notify()',
    $a$begin
  begin
    if st is null$a$,
    $b$begin
  if r ? 'workspace_id' and nullif(r->>'workspace_id', '') is not null and not clinic_reception.ws_is_live((r->>'workspace_id')::uuid) then return new; end if;
  begin
    if st is null$b$,
    -- r4
    'clinic_reception.notify_nursing()',
    $a$begin
  begin
    day := (new.starts_at at time zone 'Africa/Cairo')::date;$a$,
    $b$begin
  if not clinic_reception.ws_is_live(new.workspace_id) then return new; end if;
  begin
    day := (new.starts_at at time zone 'Africa/Cairo')::date;$b$,
    -- r5a
    'clinic_reception.approval_alerts_sweep(date)',
    $a$      from clinic_reception.approval_cases c
      cross join lateral$a$,
    $b$      from clinic_reception.approval_cases c
      join clinic_reception.workspaces pw_ on pw_.id = c.workspace_id and pw_.mode = 'live'
      cross join lateral$b$,
    -- r5b
    'public.clinic_rcm_day_summary(uuid,date,date,uuid)',
    $a$      from clinic_reception.approval_cases c
     where case when whole$a$,
    $b$      from clinic_reception.approval_cases c
      join clinic_reception.workspaces pw_ on pw_.id = c.workspace_id and pw_.mode = 'live'
     where case when whole$b$,
    -- r6
    'public.kpi_hub_aggregates(integer)',
    $a$arrived_at from clinic_reception.appointments)$a$,
    $b$arrived_at from clinic_reception.appointments ap_ where clinic_reception.ws_is_live(ap_.workspace_id))$b$];
begin
  i := 1;
  while i < array_length(p, 1) loop
    sig := p[i]; a := p[i + 1]; b := p[i + 2];
    d := pg_get_functiondef(sig::regprocedure);
    n := (length(d) - length(replace(d, a, ''))) / length(a);
    if n <> 1 then raise exception '% : نقطة الربط موجودة % مرة', sig, n; end if;
    insert into clinic_reception.practice_guard_saved_defs values (sig, d);
    execute replace(d, a, b);
    i := i + 3;
  end loop;
end $$;

-- r2: the reviewers' inbox lists live workspaces only
do $$ begin
  alter function public.clinic_review_inbox() rename to review_inbox_before_live_only;
  alter function public.review_inbox_before_live_only() set schema clinic_reception;
end $$;
revoke all on function clinic_reception.review_inbox_before_live_only() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- practice_leak_guards wrapper
declare r jsonb := clinic_reception.review_inbox_before_live_only(); k text; out jsonb := '{}'::jsonb; v jsonb;
begin
  if r is null or jsonb_typeof(r) <> 'object' then return r; end if;
  for k, v in select * from jsonb_each(r) loop
    if jsonb_typeof(v) = 'array' then
      v := coalesce((select jsonb_agg(e order by o) from jsonb_array_elements(v) with ordinality x(e, o)
                      where not (jsonb_typeof(e) = 'object' and nullif(e->>'workspace_id', '') is not null
                                 and not clinic_reception.ws_is_live((e->>'workspace_id')::uuid))), '[]'::jsonb);
    end if;
    out := out || jsonb_build_object(k, v);
  end loop;
  return out;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare tw uuid; own uuid; pr uuid; pt uuid; ap uuid; rq uuid; n0 int; n1 int; r jsonb; fm uuid; fu uuid; err text; live_ws uuid;
begin
  insert into pg_res(chk, ok, detail) values ('00 body applied (every anchor found once)', to_regclass('clinic_reception.practice_guard_saved_defs') is not null,
    (select string_agg(sig, ', ') from clinic_reception.practice_guard_saved_defs));
  select id into live_ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select a.id into own from public.admins a where a.active and not exists (select 1 from clinic_reception.workspaces w where w.owner_id = a.id and w.mode = 'trial') order by a.created_at limit 1;
  begin
    insert into clinic_reception.workspaces(name, owner_id, mode, branch_id) values ('تجربة الحماية — تتلغي', own, 'trial', public.default_branch_id()) returning id into tw;
    insert into clinic_reception.providers(workspace_id, name, department, branch, active, doctor_key)
      select tw, 'دكتور تجربة الحماية', p.department, p.branch, true, p.doctor_key from clinic_reception.providers p where p.workspace_id = live_ws and p.doctor_key is not null limit 1
      returning id into pr;
  exception when others then err := left(sqlerrm, 200); end;
  insert into pg_res(chk, ok, detail) values ('01 a trial provider never keeps a real doctor_key', pr is not null and (select doctor_key is null from clinic_reception.providers where id = pr), coalesce(err, 'null'));
  -- r4: a trial booking for today sends no staff notification
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (tw, 'ZZ-PG-1', 'مريض تجربة الحماية', '', own) returning id into pt;
    select count(*) into n0 from public.staff_notifications;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      select tw, pt, pr, s.id, now() + interval '5 minutes', now() + interval '25 minutes', 'booked', own from clinic_reception.services s where s.workspace_id = live_ws limit 1 returning id into ap;
    select count(*) into n1 from public.staff_notifications;
  exception when others then err := left(sqlerrm, 200); end;
  insert into pg_res(chk, ok, detail) values ('02 a trial booking today notifies no nurse', ap is not null and n1 = n0, coalesce(err, (n1 - n0)::text || ' new'));
  -- r3: a decided trial request makes no bell notice
  begin
    select count(*) into n0 from public.request_decision_notices;
    insert into clinic_reception.requests(workspace_id, kind, amount, payload, reason, evidence, created_by)
      values (tw, 'refund', 0, '{}'::jsonb, 'تجربة الحماية', 'تجربة', own) returning id into rq;
    update clinic_reception.requests set status = 'approved' where id = rq;
    select count(*) into n1 from public.request_decision_notices;
  exception when others then err := left(sqlerrm, 200); rq := null; end;
  insert into pg_res(chk, ok, detail) values ('03 a decided trial request rings no bell', rq is not null and n1 = n0, coalesce(err, (n1 - n0)::text || ' new'));
  -- r2: the reviewers inbox (as a financial manager) lists no trial item
  select a.id, a.user_id into fm, fu from public.admins a where a.active and a.user_id is not null and a.role = 'financial_manager' order by a.created_at limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fu::text, true);
  begin r := public.clinic_review_inbox(); exception when others then err := left(sqlerrm, 200); r := null; end;
  insert into pg_res(chk, ok, detail) values ('04 reviewers inbox runs and lists no trial item', r is not null and not exists (
    select 1 from jsonb_each(r) e, jsonb_array_elements(case when jsonb_typeof(e.value) = 'array' then e.value else '[]'::jsonb end) x where x->>'workspace_id' = tw::text),
    coalesce(err, 'ok'));
  begin r := to_jsonb(public.clinic_rcm_day_summary(null, current_date, current_date, null)); err := null; exception when others then err := left(sqlerrm, 200); end;
  insert into pg_res(chk, ok, detail) values ('05 RCM day summary still runs (live-only join)', err is null, coalesce(err, 'ok'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into pg_res(chk, ok, detail) values ('06 the approvals sweep reads live workspaces only (definition)',
    position('pw_.mode = ''live''' in pg_get_functiondef('clinic_reception.approval_alerts_sweep(date)'::regprocedure)) > 0, 'checked, not run');
  begin r := public.kpi_hub_aggregates(4); err := null; exception when others then err := left(sqlerrm, 200); end;
  insert into pg_res(chk, ok, detail) values ('07 KPI hub still runs (live appointments only)', err is null, coalesce(err, 'ok'));
end $post$;

insert into pg_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 8, count(*) filter (where ok) || '/' || count(*) from pg_res;
select n, chk, ok, detail from pg_res order by n;
rollback;
