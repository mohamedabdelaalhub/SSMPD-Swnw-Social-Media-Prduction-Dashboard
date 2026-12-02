-- «تحويل من دكتور» as a booking source (owner 2026-12-02 «موافق على شكل التحويل»; mockup docs/ui-references/mockups/referral-own-patient.html,
-- cards 1-2 only — «مريض الدكتور نفسه» waits for the owner's fee decision and is NOT here).
-- Recording only: the referring doctor goes in the existing appointments.referrer_* fields (20261123120000); the referral COMMISSION
-- still comes from the service order's «الطبيب المُحيل» exactly as today (owner question 2 still open). Money / fees: untouched.
--   * public.clinic_reception_command (body of the 20261202210000 wrapper replaced; that body saved in auto_time_saved_defs):
--     a manual 'book' / 'walk_in' on the live workspace with source 'doctor_referral' and no referrer_kind is refused
--     («اختار الدكتور المحوِّل — من المركز أو من بره», hint referrer_required). Everything else exactly as 20261202210000.
--     'reschedule' («تعديل الحجز»): the screen always sent «مصدر الحجز» but the reschedule never stored it (only time / service /
--     doctor). Now, after the unchanged reschedule succeeds, a sent source (not empty / 'unknown') is saved on the still-booked
--     appointment and logged 'booking_source_changed' {from, to}. 'doctor_referral' there also needs referrer_kind.
--   * Masa «تحويلات أطباء» (method 3 and Masa's doctors 14-56): clinic_reception.masa_appointment_source and
--     clinic_reception.source_fix_suggest now give 'doctor_referral' (was 'referral' = «ترشيح»).
--   * «تصحيح المصدر» accepts 'doctor_referral' (source_fix_allowed / source_fix_label).
--   * one-time relabel: appointments whose source was set to 'referral' by the Masa trigger / backfill (clinic_reception.audit
--     'masa_source_applied' to 'referral') and are still 'referral' → 'doctor_referral', each logged 'masa_source_relabeled'.
-- Rollback: supabase/rollbacks/20261202220000_doctor_referral_source.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.command_before_source_required(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.masa_appointment_source(text)') is null or to_regprocedure('clinic_reception.source_fix_suggest(uuid)') is null
     or to_regprocedure('clinic_reception.source_fix_allowed(text)') is null or to_regprocedure('clinic_reception.source_fix_label(text)') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'appointments' and column_name = 'referrer_kind') then
    raise exception 'طبّق 20261123120000 و20261202200000 و20261202210000 الأول';
  end if;
  if exists (select 1 from clinic_reception.auto_time_saved_defs where name = 'command_source_before_doctor_referral') then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  insert into clinic_reception.auto_time_saved_defs values
    ('command_source_before_doctor_referral', pg_get_functiondef('public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure)),
    ('masa_appointment_source_before_doctor_referral', pg_get_functiondef('clinic_reception.masa_appointment_source(text)'::regprocedure)),
    ('source_fix_suggest_before_doctor_referral', pg_get_functiondef('clinic_reception.source_fix_suggest(uuid)'::regprocedure)),
    ('source_fix_allowed_before_doctor_referral', pg_get_functiondef('clinic_reception.source_fix_allowed(text)'::regprocedure)),
    ('source_fix_label_before_doctor_referral', pg_get_functiondef('clinic_reception.source_fix_label(text)'::regprocedure));
end $$;

-- 1) the screen wrapper: source required (unchanged) + the referring doctor required for «تحويل من دكتور»
create or replace function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare ctx text; src text; screen boolean; r jsonb; ap clinic_reception.appointments%rowtype; me uuid;
begin
  if p_action = 'reschedule' and jsonb_typeof(p_payload) = 'object' then
    src := nullif(btrim(coalesce(p_payload->>'source', '')), '');
    if src = 'doctor_referral' and nullif(btrim(coalesce(p_payload->>'referrer_kind', '')), '') is null then
      raise exception 'اختار الدكتور المحوِّل — من المركز أو من بره' using hint = 'referrer_required';
    end if;
    r := clinic_reception.command_before_source_required(p_workspace, p_action, p_payload, p_token);
    -- «تعديل الحجز» shows «مصدر الحجز»: the chosen source is now saved too (the reschedule itself never stored it)
    if src is not null and src <> 'unknown' and length(src) <= 40 then
      select * into ap from clinic_reception.appointments where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace for update;
      if found and ap.status = 'booked' and ap.source is distinct from src then
        update clinic_reception.appointments set source = src where id = ap.id;
        me := public.my_admin_id();
        if me is not null then
          insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
            values (p_workspace, me, 'booking_source_changed', ap.id, jsonb_build_object('from', ap.source, 'to', src));
        end if;
      end if;
    end if;
    return r;
  end if;
  if p_action in ('book', 'walk_in') then
    src := nullif(btrim(coalesce(p_payload->>'source', '')), '');
    if src is null or src = 'unknown' or (src = 'doctor_referral' and nullif(btrim(coalesce(p_payload->>'referrer_kind', '')), '') is null) then
      get diagnostics ctx = pg_context;
      -- only a call straight from the screen (one function frame: this one; an ad-hoc DO block counts as the screen);
      -- auto booking / follow-ups / agent arrivals call it from inside another function and keep working
      screen := (select count(*) from regexp_split_to_table(coalesce(ctx, ''), E'\n') ln where ln ~ 'function ' and ln !~ 'inline_code_block') <= 1
         and exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace and w.mode = 'live')
         and public.my_admin_id() is distinct from (select s.system_admin_id from clinic_reception.auto_book_settings s where s.id limit 1);
      if screen and (src is null or src = 'unknown') then
        raise exception 'اختار مصدر الحجز الأول — المريض جه منين؟ (لو مش عارف اسأل المريض)' using hint = 'source_required';
      end if;
      if screen then
        raise exception 'اختار الدكتور المحوِّل — من المركز أو من بره' using hint = 'referrer_required';
      end if;
    end if;
  end if;
  return clinic_reception.command_before_source_required(p_workspace, p_action, p_payload, p_token);
end $$;

-- 2) Masa «تحويلات أطباء» → doctor_referral
create or replace function clinic_reception.masa_appointment_source(p_group text) returns text language sql immutable as $$
  select case p_group when 'vezeeta' then 'vezeeta' when 'akshef' then 'akshef' when 'clinidu' then 'clinidu' when 'clinido' then 'clinidu'
    when 'facebook' then 'facebook' when 'social' then 'facebook' when 'whatsapp' then 'whatsapp' when 'phone' then 'phone'
    when 'website' then 'website' when 'doctor_referral' then 'doctor_referral' when 'clinic' then 'walk_in' end $$;
revoke all on function clinic_reception.masa_appointment_source(text) from public, anon, authenticated;

create or replace function clinic_reception.source_fix_suggest(p_appointment uuid) returns text language sql stable security definer
set search_path = pg_catalog, public as $$
  select case clinic_reception.masa_source_group(m.booking_method_id, m.source_kind)
           when 'vezeeta' then 'vezeeta' when 'akshef' then 'akshef' when 'clinidu' then 'clinidu' when 'clinido' then 'clinidu'
           when 'facebook' then 'facebook' when 'social' then 'facebook' when 'whatsapp' then 'whatsapp' when 'phone' then 'phone'
           when 'website' then 'website' when 'doctor_referral' then 'doctor_referral' when 'clinic' then 'walk_in' end
    from clinic_reception.external_bookings e
    join clinic_reception.masa_bookings m on m.official_booking_id = coalesce(nullif(e.official_booking_id, ''), case when e.source = 'masa' then e.external_id end)
   where e.appointment_id = p_appointment and (m.booking_method_id is not null or m.source_kind is not null)
   order by e.updated_at desc nulls last limit 1 $$;
revoke all on function clinic_reception.source_fix_suggest(uuid) from public, anon, authenticated;

-- 3) «تصحيح المصدر» accepts it
create or replace function clinic_reception.source_fix_allowed(p text) returns boolean language sql immutable as $$
  select p in ('vezeeta','akshef','clinidu','kafaret','facebook','instagram','whatsapp','phone','walk_in','referral','doctor_referral','website','club','syndicate') $$;
create or replace function clinic_reception.source_fix_label(p text) returns text language sql immutable as $$
  select case p when 'vezeeta' then 'فيزيتا' when 'akshef' then 'اكشف' when 'clinidu' then 'كلينيدو' when 'kafaret' then 'كفارة وسلامتك'
    when 'facebook' then 'فيسبوك' when 'instagram' then 'إنستجرام' when 'whatsapp' then 'واتساب' when 'phone' then 'حجز تليفون'
    when 'walk_in' then 'حضور مباشر' when 'referral' then 'ترشيح' when 'doctor_referral' then 'تحويل من دكتور' when 'website' then 'حجز من الموقع'
    when 'club' then 'نادي' when 'syndicate' then 'نقابة' when 'unknown' then 'غير معروف' else p end $$;
revoke all on function clinic_reception.source_fix_allowed(text) from public, anon, authenticated;
revoke all on function clinic_reception.source_fix_label(text) from public, anon, authenticated;

-- 4) one-time relabel of the Masa-set 'referral' rows
do $$ declare n int; begin
  with x as (
    select distinct on (au.entity_id) au.entity_id, au.workspace_id, au.actor_id
      from clinic_reception.audit au where au.action = 'masa_source_applied' and au.detail->>'to' = 'referral' order by au.entity_id, au.id desc),
  upd as (
    update clinic_reception.appointments a set source = 'doctor_referral' from x where a.id = x.entity_id and a.source = 'referral'
    returning a.id, x.workspace_id, x.actor_id)
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    select workspace_id, actor_id, 'masa_source_relabeled', id, jsonb_build_object('from', 'referral', 'to', 'doctor_referral') from upd;
  get diagnostics n = row_count;
  raise notice 'Masa «تحويلات أطباء» relabelled referral → doctor_referral: %', n;
end $$;
commit;
