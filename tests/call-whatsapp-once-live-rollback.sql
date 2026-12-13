-- Live dry-run of 20261213910000_call_whatsapp_once — ONE transaction ending in ROLLBACK (no message is sent: nothing commits).
-- As a plain reception member (role authenticated, own JWT) on the live Sono workspace, through the real
-- public.clinic_reception_journey_command('call'): BEFORE the body two calls on one booking queue two «queue_called» messages; AFTER
-- the body two calls on another booking queue ONE; both still log two «queue.called» events each.
-- Output: one table + «999 all checks». Ids / counts only.
begin;
set local statement_timeout = '120s';
create temp table co_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table co_ctx(k text primary key, v uuid) on commit drop;
do $pre$
declare ws uuid; uid uuid; a1 uuid; a2 uuid; err text; r jsonb; n1 int;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select xr_a.user_id into uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.admin_id = xr_a.id and m.workspace_id = ws and 'execute' = any(m.capabilities))
   order by xr_a.created_at limit 1;
  -- two of today's arrived bookings (or the latest arrived ones)
  select id into a1 from clinic_reception.appointments where workspace_id = ws and status = 'arrived' order by starts_at desc limit 1;
  select id into a2 from clinic_reception.appointments where workspace_id = ws and status = 'arrived' and id <> a1 order by starts_at desc limit 1;
  insert into co_ctx values ('ws', ws), ('uid', uid), ('a1', a1), ('a2', a2);
  insert into co_res(chk, ok, detail) values ('00 fixture', uid is not null and a1 is not null and a2 is not null, coalesce(left(a1::text, 8), '-') || ' / ' || coalesce(left(a2::text, 8), '-'));
  perform set_config('request.jwt.claims', jsonb_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
  begin
    perform set_config('role', 'authenticated', true);
    r := public.clinic_reception_journey_command(ws, 'call', jsonb_build_object('appointment_id', a1), gen_random_uuid());
    r := public.clinic_reception_journey_command(ws, 'call', jsonb_build_object('appointment_id', a1), gen_random_uuid());
    perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  select count(*) into n1 from clinic_reception.outbox where appointment_id = a1 and kind = 'queue_called' and created_at >= now();
  insert into co_res(chk, ok, detail) values ('01 before: two calls → two messages (the bug, as reception)', err is null and n1 = 2, coalesce(err, n1 || ' messages'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

create table clinic_reception.call_once_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.call_once_saved_defs enable row level security;
revoke all on clinic_reception.call_once_saved_defs from public, anon, authenticated;

do $$
declare r record; d text; n int; total int := 0;
  ca text := 'perform clinic_reception.queue_journey_message(p_workspace,a.id,''queue_called'',body,ev::text,me,jsonb_build_object(''event_id'',ev));';
  cb text := 'perform clinic_reception.queue_journey_message(p_workspace,a.id,''queue_called'',body,''call:''||a.id::text,me,jsonb_build_object(''event_id'',ev));';
begin
  for r in select p.oid from pg_proc p join pg_namespace s on s.oid = p.pronamespace
            where s.nspname in ('public', 'clinic_reception') and strpos(p.prosrc, ca) > 0 loop
    d := pg_get_functiondef(r.oid);
    n := (length(d) - length(replace(d, ca, ''))) / length(ca);
    total := total + n;
    insert into clinic_reception.call_once_saved_defs values (r.oid::regprocedure::text, d);
    execute replace(d, ca, cb);
  end loop;
  if total <> 1 then raise exception 'call message anchor found % times (expected 1)', total; end if;
end $$;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare ws uuid; uid uuid; a2 uuid; err text; r jsonb; n int; ev int;
begin
  select v into ws from co_ctx where k = 'ws'; select v into uid from co_ctx where k = 'uid'; select v into a2 from co_ctx where k = 'a2';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
  begin
    perform set_config('role', 'authenticated', true);
    r := public.clinic_reception_journey_command(ws, 'call', jsonb_build_object('appointment_id', a2), gen_random_uuid());
    r := public.clinic_reception_journey_command(ws, 'call', jsonb_build_object('appointment_id', a2), gen_random_uuid());
    perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  select count(*) into n from clinic_reception.outbox where appointment_id = a2 and kind = 'queue_called' and created_at >= now();
  select count(*) into ev from clinic_reception.journey_events where appointment_id = a2 and event_type = 'queue.called' and event_at >= now();   -- journey_events' own time column is event_at
  insert into co_res(chk, ok, detail) values ('02 after: two calls → ONE message (as reception)', err is null and n = 1, coalesce(err, n || ' messages'));
  insert into co_res(chk, ok, detail) values ('03 every call still logged as an event', ev = 2, ev || ' events');
  insert into co_res(chk, ok, detail) values ('04 one function patched', (select count(*) from clinic_reception.call_once_saved_defs) = 1, (select string_agg(sig, ', ') from clinic_reception.call_once_saved_defs));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;
select chk, ok, detail from co_res order by chk;
select '999 all checks' chk, bool_and(ok) ok, count(*) n from co_res;
rollback;
