-- A doctor (sono_doctor) no longer passes the reception gates on his own — only through his own screens (owner 2026-12-21:
-- «ليه طبيب سونو ظاهرله دا؟» — a pure doctor saw outpatient services, patient phones and balances; the main chat asked to close the
-- server side too). Until now clinic_reception.access(ws, 'view' / 'execute') let ANY sono_doctor in on the live workspace, so a doctor
-- could call clinic_reception_snapshot / journey snapshot / owed / follow_ups / family / social_links / booking_details / holds /
-- cross_shift / custom_package / supply_sale … directly and read phones and amounts.
-- What changes: in the three gate functions, every `public.has_role('sono_doctor')` becomes
--     (public.has_role('sono_doctor') and (current_setting('ssmpd.doctor_scope', true) = '1' or <performer flag of this workspace>))
-- i.e. the doctor passes only while one of HIS screens is running on the server:
--   * public.doctor_day («عيادتي اليوم»: نادِ / ابدأ / إنهاء) sets the transaction-local flag ssmpd.doctor_scope around its
--     clinic_reception_journey_command call (in-place patch, two anchors);
--   * public.clinic_reception_nursing — the doctor's actions only (triage_get, triage_confirm_profile, notifications,
--     notifications_read, open_file): a thin wrapper (rename-wrap, previous = public.nursing_before_doctor_scope) sets the flag
--     around the call; every other action / role goes through unchanged;
--   * public.clinic_reception_performer («تنفيذ وتسجيل المستلزمات») already sets clinic_reception.performer_exec = workspace
--     around its execute (20261125210000) — honoured as is.
-- The flag cannot be set by a client (PostgREST exposes no set_config, one RPC per transaction) and is cleared after each call.
-- A doctor who ALSO holds reception / nursing / head_nursing / finance … keeps everything through that role. Nursing, head
-- nursing, doctor assistant, reception, customer service, finance: unchanged (same text, only the sono_doctor term is narrowed).
-- Gates (live text, anchors counted): clinic_reception.access_before_journey_sandbox (1), clinic_reception.access_before_management_pilot
-- (2: view + execute), clinic_reception.is_pilot_participant (1). Old bodies saved in clinic_reception.doctor_day_saved_defs.
-- Needs 20261221310000 (doctor_day ICD) applied first, so a later doctor_day replace cannot drop the flag.
-- Not in this file (owner decision): RLS "archive or leads read patients" / search_patients_basic follow the archive flag.
-- Nothing removed. Rollback: supabase/rollbacks/20261221320000_doctor_reception_gate.rollback.sql
-- Live dry-run (rolled back): tests/doctor-reception-gate-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'doctor_visit_notes'
                  and column_name = 'diagnosis_icd_code') then
    raise exception 'طبّق «عيادتي اليوم — ICD-11 والروشتة» (20261221310000) الأول'; end if;
  if exists (select 1 from clinic_reception.doctor_day_saved_defs where sig like 'gate-prior:%') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_nursing(uuid,text,jsonb)') is null then raise exception 'clinic_reception_nursing مش موجودة'; end if;
  if to_regprocedure('public.nursing_before_doctor_scope(uuid,text,jsonb)') is not null then raise exception 'nursing_before_doctor_scope موجودة من قبل'; end if;
end $$;

-- ---------------------------------------------------------------- 1. the three gates
do $$
declare r record; d text; n int; total int := 0;
  a text := $a$public.has_role('sono_doctor')$a$;
  b_ws text := $b$(public.has_role('sono_doctor') and (current_setting('ssmpd.doctor_scope', true) = '1' or coalesce(current_setting('clinic_reception.performer_exec', true), '') = p_workspace::text))$b$;
  b_any text := $b$(public.has_role('sono_doctor') and (current_setting('ssmpd.doctor_scope', true) = '1' or coalesce(current_setting('clinic_reception.performer_exec', true), '') <> ''))$b$;
begin
  for r in select x.sig, x.expected, x.ws from (values
      ('clinic_reception.access_before_journey_sandbox(uuid,text)', 1, true),
      ('clinic_reception.access_before_management_pilot(uuid,text)', 2, true),
      ('clinic_reception.is_pilot_participant()', 1, false)) x(sig, expected, ws) loop
    if to_regprocedure(r.sig) is null then raise exception 'gate % not found', r.sig; end if;
    d := pg_get_functiondef(to_regprocedure(r.sig));
    n := (length(d) - length(replace(d, a, ''))) / length(a);
    if n <> r.expected then raise exception 'gate %: sono_doctor term found % times (expected %)', r.sig, n, r.expected; end if;
    insert into clinic_reception.doctor_day_saved_defs values ('gate-prior:' || r.sig, d);
    execute replace(d, a, case when r.ws then b_ws else b_any end);
    total := total + n;
  end loop;
  if total <> 4 then raise exception 'gates patched % times (expected 4)', total; end if;
end $$;

-- ---------------------------------------------------------------- 2. doctor_day sets the flag around its journey call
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

-- ---------------------------------------------------------------- 3. the doctor's actions of «تشغيل اليوم — التمريض»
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
commit;
