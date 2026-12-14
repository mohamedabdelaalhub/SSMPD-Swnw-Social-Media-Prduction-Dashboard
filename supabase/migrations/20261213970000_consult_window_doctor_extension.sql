-- Consultation window (meeting 2026-12-13, owner «كمل على كله بالترتيب», relayed by main chat 9):
--   «الاستشارة خلال أسبوعين، و+أسبوعين استثناء بتعليمات الطبيب؛ وعند الحجز تظهر الخدمات السابقة: اسم الخدمة + تاريخ الزيارة + اسم الطبيب بس».
-- The window itself is the EXISTING «متابعة» system (20261128160000): per service, N included follow-ups valid for D days with the SAME doctor,
-- then the follow-up fee. «أسبوعين» = valid_days 14 on the consultation services — data set by the accounts / managers in «إعدادات المتابعة»
-- (or the separate ops script), not code. This file adds:
--   1. «+أسبوعين بتعليمات الطبيب»: follow_up_extensions gets doctor_instruction (boolean). A request may be 1..3 days as before, or up to 14 days
--      ONLY when marked «بتعليمات الطبيب» (the reason names the doctor's instruction). Still approved by ANOTHER person with the follow-up
--      management right (accounts / managers) — unchanged; once per follow-up — unchanged; the extensions list shows the flag.
--   2. public.clinic_reception_previous_services(workspace, patient): the patient's last executed services — service name, visit date, doctor name
--      ONLY (no medical record, no prices, no notes). Any member who may view the workspace.
-- In-place anchored patches on public.clinic_reception_follow_up (old body saved), one constraint replaced (old definition saved), one new function.
-- Nothing removed. Rollback: supabase/rollbacks/20261213970000_consult_window_doctor_extension.rollback.sql
-- Live dry-run: tests/consult-window-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_follow_up(uuid,text,jsonb)') is null or to_regclass('clinic_reception.follow_up_extensions') is null then
    raise exception 'طبّق «متابعة» (20261128160000) الأول'; end if;
  if to_regclass('clinic_reception.consult_window_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.consult_window_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.consult_window_saved_defs enable row level security;
revoke all on clinic_reception.consult_window_saved_defs from public, anon, authenticated;

-- 1a. the days CHECK (found by its definition) → 1..14, and more than 3 only «بتعليمات الطبيب»
alter table clinic_reception.follow_up_extensions add column doctor_instruction boolean not null default false;
do $$
declare c text;
begin
  select conname into c from pg_constraint where conrelid = 'clinic_reception.follow_up_extensions'::regclass and contype = 'c'
     and pg_get_constraintdef(oid) ~ 'days >= 1\) AND \(days <= 3\)';
  if c is null then raise exception 'follow_up_extensions days check not found'; end if;
  insert into clinic_reception.consult_window_saved_defs
    select 'constraint:' || c, pg_get_constraintdef(oid) from pg_constraint where conname = c and conrelid = 'clinic_reception.follow_up_extensions'::regclass;
  execute format('alter table clinic_reception.follow_up_extensions drop constraint %I', c);
end $$;
alter table clinic_reception.follow_up_extensions add constraint follow_up_extensions_days_check
  check (days between 1 and 14 and (days <= 3 or doctor_instruction));

-- 1b. the RPC: request + list
do $$
declare d text; p text; i int; n int;
  pairs text[][] := array[
    array[$a$if coalesce((p->>'days')::int, 0) not between 1 and 3 then raise exception 'المدّ يوم أو يومين بحد أقصى 3 أيام'; end if;$a$,
          $b$if coalesce((p->>'days')::int, 0) not between 1 and (case when coalesce((p->>'doctor_instruction')::boolean, false) then 14 else 3 end) then
      raise exception 'المدّ يوم أو يومين بحد أقصى 3 أيام — أو لحد 14 يوم (أسبوعين) بتعليمات الطبيب'; end if;$b$],
    array[$a$insert into clinic_reception.follow_up_extensions(follow_up_id, days, reason, requested_by) values (f.id, (p->>'days')::int, btrim(p->>'reason'), me) returning * into e;$a$,
          $b$insert into clinic_reception.follow_up_extensions(follow_up_id, days, reason, requested_by, doctor_instruction)
      values (f.id, (p->>'days')::int, btrim(p->>'reason'), me, coalesce((p->>'doctor_instruction')::boolean, false)) returning * into e;$b$],
    array[$a$jsonb_build_object('id', x.id, 'days', x.days, 'reason', x.reason,$a$,
          $b$jsonb_build_object('id', x.id, 'days', x.days, 'reason', x.reason, 'doctor_instruction', x.doctor_instruction,$b$]];
begin
  d := pg_get_functiondef('public.clinic_reception_follow_up(uuid,text,jsonb)'::regprocedure);
  insert into clinic_reception.consult_window_saved_defs values ('public.clinic_reception_follow_up(uuid,text,jsonb)', d);
  p := d;
  for i in 1 .. array_length(pairs, 1) loop
    n := (length(p) - length(replace(p, pairs[i][1], ''))) / length(pairs[i][1]);
    if n <> 1 then raise exception 'clinic_reception_follow_up anchor % found % times (expected 1, md5 %)', i, n, md5(d); end if;
    p := replace(p, pairs[i][1], pairs[i][2]);
  end loop;
  execute p;
end $$;

-- 2. previous services strip at booking: service + date + doctor ONLY
create function public.clinic_reception_previous_services(p_workspace uuid, p_patient uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform clinic_reception.access(p_workspace, 'view');
  return coalesce((select jsonb_agg(jsonb_build_object('service', x.service, 'date', x.d, 'doctor', x.doctor) order by x.d desc, x.at desc)
    from (select s.name service, (v.opened_at at time zone 'Africa/Cairo')::date d, pr.name doctor, o.created_at at
            from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
            join clinic_reception.services s on s.id = o.service_id join clinic_reception.providers pr on pr.id = o.provider_id
           where o.workspace_id = p_workspace and v.patient_id = p_patient and o.status = 'completed' and not coalesce((to_jsonb(s)->>'placeholder')::boolean, false)
           order by v.opened_at desc, o.created_at desc limit 12) x), '[]'::jsonb);
end $$;
revoke all on function public.clinic_reception_previous_services(uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_previous_services(uuid, uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
