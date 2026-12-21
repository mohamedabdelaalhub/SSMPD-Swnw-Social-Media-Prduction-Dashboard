-- Live dry-run of 20261221320000_doctor_reception_gate.sql (a doctor passes the reception gates only through his own screens).
-- ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. No patient data is read or printed: the gates are called
-- directly (clinic_reception.access returns an admin id or raises), doctor_day / nursing use random appointment ids. The rollback file
-- is run inside the same transaction and checked. Output: ONE table, FAILURES FIRST.
-- Accounts (docs/LIVE-TESTS.md plain-admin pick, set by jwt claims): a linked sono_doctor with no other role, a plain nursing, a plain reception.
--   G1 before: the doctor passes view + execute (the leak)      G2 four bodies saved, doctor_day + nursing wrapper carry the flag
--   G3/G4 doctor: view / execute refused                         G5 with the doctor_day flag: execute passes
--   G6 with the performer flag of this workspace: execute passes G7 doctor_day list answers; a foreign call still refused
--   G8 nursing triage_get (doctor action) passes (answer has «triage»), flag cleared; nursing «day» refused
--   G11 the doctor still finds the live workspace (performer «تنفيذ»)
--   G9 nursing, G10 reception: view + execute unchanged          R1 rollback: the doctor passes view again, wrapper gone
begin;
savepoint gate_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, expected text, actual text, ok boolean);
do $t$
declare ws uuid; err text; st text; v jsonb; n int;
  doc_admin uuid; doc_uid uuid; nur_admin uuid; nur_uid uuid; rec_admin uuid; rec_uid uuid;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  if ws is null then raise exception 'no live workspace'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'sono_doctor', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into doc_admin, doc_uid
    from public.admins xr_a join clinic_people.people xr_pe on xr_pe.admin_id = xr_a.id and nullif(btrim(xr_pe.doctor_key), '') is not null
   where xr_a.active and xr_a.role = 'sono_doctor' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','nursing','customer_service'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if doc_admin is null then raise exception 'no plain sono_doctor account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'nursing', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into nur_admin, nur_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'nursing' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','nursing','customer_service'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if nur_admin is null then raise exception 'no plain nursing account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','nursing','customer_service'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', doc_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', doc_uid::text, true);
  begin perform clinic_reception.access(ws, 'view'); err := 'PASSED'; st := '';
  exception when others then err := sqlerrm; st := coalesce(nullif(sqlstate, ''), 'ERR'); end;
  insert into dry values ('G1 before: doctor view passes (the leak)', 'passes', st || ' ' || err, st = '');
  begin perform clinic_reception.access(ws, 'execute'); err := 'PASSED'; st := '';
  exception when others then err := sqlerrm; st := coalesce(nullif(sqlstate, ''), 'ERR'); end;
  insert into dry values ('G1b before: doctor execute passes', 'passes', st || ' ' || err, st = '');
end $t$;
-- >>> BEGIN migration body (verbatim, without begin/commit) <<<
do $$ begin
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'doctor_visit_notes'
                  and column_name = 'diagnosis_icd_code') then
    raise exception 'طبّق «عيادتي اليوم — ICD-11 والروشتة» (20261221310000) الأول'; end if;
  if exists (select 1 from clinic_reception.doctor_day_saved_defs where sig like 'gate-prior:%') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_nursing(uuid,text,jsonb)') is null then raise exception 'clinic_reception_nursing مش موجودة'; end if;
  if to_regprocedure('public.nursing_before_doctor_scope(uuid,text,jsonb)') is not null then raise exception 'nursing_before_doctor_scope موجودة من قبل'; end if;
end $$;

do $$
declare r record; d text; n int; total int := 0;
  a text := $a$public.has_role('sono_doctor')$a$;
  b_ws text := $b$(public.has_role('sono_doctor') and (current_setting('ssmpd.doctor_scope', true) = '1' or coalesce(current_setting('clinic_reception.performer_exec', true), '') = p_workspace::text))$b$;
begin
  for r in select x.sig, x.expected, x.ws from (values
      ('clinic_reception.access_before_journey_sandbox(uuid,text)', 1, true),
      ('clinic_reception.access_before_management_pilot(uuid,text)', 2, true)) x(sig, expected, ws) loop
    if to_regprocedure(r.sig) is null then raise exception 'gate % not found', r.sig; end if;
    d := pg_get_functiondef(to_regprocedure(r.sig));
    n := (length(d) - length(replace(d, a, ''))) / length(a);
    if n <> r.expected then raise exception 'gate %: sono_doctor term found % times (expected %)', r.sig, n, r.expected; end if;
    insert into clinic_reception.doctor_day_saved_defs values ('gate-prior:' || r.sig, d);
    execute replace(d, a, b_ws);
    total := total + n;
  end loop;
  if total <> 3 then raise exception 'gates patched % times (expected 3)', total; end if;
end $$;

do $$
declare d text;
  a1 text := $a$return public.clinic_reception_journey_command(a.workspace_id,$a$;
  b1 text := $b$perform set_config('ssmpd.doctor_scope', '1', true);
    v := public.clinic_reception_journey_command(a.workspace_id,$b$;
  a2 text := $a$      coalesce(tok, gen_random_uuid()));
  end if;$a$;
  b2 text := $b$      coalesce(tok, gen_random_uuid()));
    perform set_config('ssmpd.doctor_scope', '', true);
    return v;
  end if;$b$;
begin
  d := pg_get_functiondef('public.doctor_day(text,jsonb)'::regprocedure);
  if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 then raise exception 'doctor_day anchor 1 not found exactly once'; end if;
  if (length(d) - length(replace(d, a2, ''))) / length(a2) <> 1 then raise exception 'doctor_day anchor 2 not found exactly once'; end if;
  insert into clinic_reception.doctor_day_saved_defs values ('gate-prior:public.doctor_day(text,jsonb)', d);
  execute replace(replace(d, a1, b1), a2, b2);
end $$;
revoke all on function public.doctor_day(text, jsonb) from public, anon;
grant execute on function public.doctor_day(text, jsonb) to authenticated;

alter function public.clinic_reception_nursing(uuid, text, jsonb) rename to nursing_before_doctor_scope;
revoke all on function public.nursing_before_doctor_scope(uuid, text, jsonb) from public, anon, authenticated;
create function public.clinic_reception_nursing(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; scoped boolean := p_action in ('triage_get', 'triage_confirm_profile', 'notifications', 'notifications_read', 'open_file')
                                   and public.has_role('sono_doctor');
begin
  if scoped then perform set_config('ssmpd.doctor_scope', '1', true); end if;
  r := public.nursing_before_doctor_scope(p_workspace, p_action, p_payload);
  if scoped then perform set_config('ssmpd.doctor_scope', '', true); end if;
  return r;
end $$;
revoke all on function public.clinic_reception_nursing(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_nursing(uuid, text, jsonb) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- >>> END migration body <<<
do $t$
declare ws uuid; err text; st text; v jsonb; n int;
  doc_admin uuid; doc_uid uuid; nur_admin uuid; nur_uid uuid; rec_admin uuid; rec_uid uuid;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  if ws is null then raise exception 'no live workspace'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'sono_doctor', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into doc_admin, doc_uid
    from public.admins xr_a join clinic_people.people xr_pe on xr_pe.admin_id = xr_a.id and nullif(btrim(xr_pe.doctor_key), '') is not null
   where xr_a.active and xr_a.role = 'sono_doctor' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','nursing','customer_service'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if doc_admin is null then raise exception 'no plain sono_doctor account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'nursing', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into nur_admin, nur_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'nursing' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','nursing','customer_service'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if nur_admin is null then raise exception 'no plain nursing account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','nursing','customer_service'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  select count(*) into n from clinic_reception.doctor_day_saved_defs where sig like 'gate-prior:%';
  insert into dry values ('G2 3 bodies saved (2 gates + doctor_day)', '3', n::text, n = 3);
  insert into dry values ('G2b doctor_day + nursing wrapper carry the flag', 'true true',
    (strpos((select prosrc from pg_proc where oid = 'public.doctor_day(text,jsonb)'::regprocedure), 'ssmpd.doctor_scope') > 0)::text || ' ' ||
    (strpos((select prosrc from pg_proc where oid = 'public.clinic_reception_nursing(uuid,text,jsonb)'::regprocedure), 'ssmpd.doctor_scope') > 0)::text,
    strpos((select prosrc from pg_proc where oid = 'public.doctor_day(text,jsonb)'::regprocedure), 'ssmpd.doctor_scope') > 0
    and strpos((select prosrc from pg_proc where oid = 'public.clinic_reception_nursing(uuid,text,jsonb)'::regprocedure), 'ssmpd.doctor_scope') > 0);
  insert into dry values ('G2c is_pilot_participant unchanged (workspace list for the performer)', 'sono term kept',
    case when strpos(pg_get_functiondef('clinic_reception.is_pilot_participant()'::regprocedure), 'ssmpd.doctor_scope') = 0 then 'sono term kept' else 'changed' end,
    strpos(pg_get_functiondef('clinic_reception.is_pilot_participant()'::regprocedure), 'ssmpd.doctor_scope') = 0);
  -- ---- doctor
  perform set_config('request.jwt.claims', jsonb_build_object('sub', doc_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', doc_uid::text, true);
  begin perform clinic_reception.access(ws, 'view'); err := 'PASSED'; st := '';
  exception when others then err := sqlerrm; st := coalesce(nullif(sqlstate, ''), 'ERR'); end;
  insert into dry values ('G3 doctor: view refused', 'refused', st || ' ' || err, st <> '');
  begin perform clinic_reception.access(ws, 'execute'); err := 'PASSED'; st := '';
  exception when others then err := sqlerrm; st := coalesce(nullif(sqlstate, ''), 'ERR'); end;
  insert into dry values ('G4 doctor: execute refused', 'refused', st || ' ' || err, st <> '');
  perform set_config('ssmpd.doctor_scope', '1', true); begin perform clinic_reception.access(ws, 'execute'); err := 'PASSED'; st := '';
  exception when others then err := sqlerrm; st := coalesce(nullif(sqlstate, ''), 'ERR'); end;
  perform set_config('ssmpd.doctor_scope', '', true); insert into dry values ('G5 doctor inside doctor_day (flag): execute passes', 'passes', st || ' ' || err, st = '');
  perform set_config('clinic_reception.performer_exec', ws::text, true); begin perform clinic_reception.access(ws, 'execute'); err := 'PASSED'; st := '';
  exception when others then err := sqlerrm; st := coalesce(nullif(sqlstate, ''), 'ERR'); end;
  perform set_config('clinic_reception.performer_exec', '', true); insert into dry values ('G6 doctor inside the performer (flag = this workspace): execute passes', 'passes', st || ' ' || err, st = '');
  begin
    execute 'set local role authenticated';
    v := public.doctor_day('list', '{}'::jsonb);
    execute 'reset role'; err := 'linked=' || coalesce(v->>'linked', 'null'); st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('G7 doctor: doctor_day list still answers', 'linked=true', st || err, st = '' and err = 'linked=true');
  begin
    execute 'set local role authenticated';
    perform public.doctor_day('call', jsonb_build_object('appointment_id', gen_random_uuid()));
    execute 'reset role'; err := 'ACCEPTED'; st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('G7b doctor: doctor_day call of a foreign appointment still refused', '42501', st || ' ' || err, st = '42501');
  begin
    execute 'set local role authenticated';
    v := public.clinic_reception_nursing(ws, 'triage_get', jsonb_build_object('appointment_id', gen_random_uuid()));
    execute 'reset role'; err := 'has triage=' || coalesce(jsonb_typeof(v) = 'object' and v ? 'triage', false); st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('G8 doctor: nursing triage_get (doctor action) still passes', 'passes, has triage=true', st || err, st = '' and err = 'has triage=true');
  insert into dry values ('G8b flag cleared after the call', 'empty', coalesce(current_setting('ssmpd.doctor_scope', true), 'unset'),
    coalesce(current_setting('ssmpd.doctor_scope', true), '') = '');
  begin
    execute 'set local role authenticated';
    v := public.clinic_reception_nursing(ws, 'day', '{}'::jsonb);
    execute 'reset role'; err := 'ACCEPTED'; st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('G8c doctor: nursing day (not a doctor action) refused', 'refused', st || ' ' || err, st <> '');
  begin
    execute 'set local role authenticated';
    v := public.clinic_reception_workspaces();
    execute 'reset role'; err := 'live=' || (select count(*) from jsonb_array_elements(coalesce(v, '[]'::jsonb)) x where x->>'mode' = 'live'); st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('G11 doctor: still finds the live workspace (performer «تنفيذ»)', 'live=1', st || err, st = '' and err = 'live=1');
  -- ---- nursing / reception unchanged
  perform set_config('request.jwt.claims', jsonb_build_object('sub', nur_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', nur_uid::text, true);
  begin perform clinic_reception.access(ws, 'view'); err := 'PASSED'; st := '';
  exception when others then err := sqlerrm; st := coalesce(nullif(sqlstate, ''), 'ERR'); end;
  insert into dry values ('G9 nursing: view passes', 'passes', st || ' ' || err, st = '');
  begin perform clinic_reception.access(ws, 'execute'); err := 'PASSED'; st := '';
  exception when others then err := sqlerrm; st := coalesce(nullif(sqlstate, ''), 'ERR'); end;
  insert into dry values ('G9b nursing: execute passes', 'passes', st || ' ' || err, st = '');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin perform clinic_reception.access(ws, 'view'); err := 'PASSED'; st := '';
  exception when others then err := sqlerrm; st := coalesce(nullif(sqlstate, ''), 'ERR'); end;
  insert into dry values ('G10 reception: view passes', 'passes', st || ' ' || err, st = '');
  begin perform clinic_reception.access(ws, 'execute'); err := 'PASSED'; st := '';
  exception when others then err := sqlerrm; st := coalesce(nullif(sqlstate, ''), 'ERR'); end;
  insert into dry values ('G10b reception: execute passes', 'passes', st || ' ' || err, st = '');
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $t$;
-- >>> BEGIN rollback body (verbatim, without begin/commit) <<<
do $$
declare r record;
begin
  if not exists (select 1 from clinic_reception.doctor_day_saved_defs where sig like 'gate-prior:%') then
    raise exception 'saved gate bodies not found — nothing to roll back'; end if;
  for r in select sig, def from clinic_reception.doctor_day_saved_defs where sig like 'gate-prior:%' loop
    execute r.def;
  end loop;
  delete from clinic_reception.doctor_day_saved_defs where sig like 'gate-prior:%';
end $$;
revoke all on function public.doctor_day(text, jsonb) from public, anon;
grant execute on function public.doctor_day(text, jsonb) to authenticated;
drop function public.clinic_reception_nursing(uuid, text, jsonb);
alter function public.nursing_before_doctor_scope(uuid, text, jsonb) rename to clinic_reception_nursing;
revoke all on function public.clinic_reception_nursing(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_nursing(uuid, text, jsonb) to authenticated;
-- >>> END rollback body <<<
do $t$
declare ws uuid; err text; st text; v jsonb; n int;
  doc_admin uuid; doc_uid uuid; nur_admin uuid; nur_uid uuid; rec_admin uuid; rec_uid uuid;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  if ws is null then raise exception 'no live workspace'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'sono_doctor', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into doc_admin, doc_uid
    from public.admins xr_a join clinic_people.people xr_pe on xr_pe.admin_id = xr_a.id and nullif(btrim(xr_pe.doctor_key), '') is not null
   where xr_a.active and xr_a.role = 'sono_doctor' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','nursing','customer_service'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if doc_admin is null then raise exception 'no plain sono_doctor account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'nursing', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into nur_admin, nur_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'nursing' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','nursing','customer_service'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if nur_admin is null then raise exception 'no plain nursing account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','nursing','customer_service'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', doc_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', doc_uid::text, true);
  begin perform clinic_reception.access(ws, 'view'); err := 'PASSED'; st := '';
  exception when others then err := sqlerrm; st := coalesce(nullif(sqlstate, ''), 'ERR'); end;
  insert into dry values ('R1 after rollback: doctor view passes again (as before)', 'passes', st || ' ' || err, st = '');
  insert into dry values ('R1b nursing wrapper removed, bodies cleared', 'true 0',
    (to_regprocedure('public.nursing_before_doctor_scope(uuid,text,jsonb)') is null)::text || ' ' || (select count(*) from clinic_reception.doctor_day_saved_defs where sig like 'gate-prior:%'),
    to_regprocedure('public.nursing_before_doctor_scope(uuid,text,jsonb)') is null and not exists (select 1 from clinic_reception.doctor_day_saved_defs where sig like 'gate-prior:%'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $t$;
select step, expected, actual, case when ok then 'PASS' else 'FAIL' end result from dry order by ok, step;
rollback;
