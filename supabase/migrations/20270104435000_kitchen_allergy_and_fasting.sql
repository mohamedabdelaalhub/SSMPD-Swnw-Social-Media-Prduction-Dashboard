-- The kitchen follows the allergy, the forbidden food, the fasting and the operating room, not only the kind of diet (check I-F02, I-F03).
-- Before: «كيك فول سوداني» was allowed and delivered to a patient whose diet says «حساسية: فول سوداني»; an allergy added after the order of the meal changed nothing; a meal was delivered to a
--   patient marked «بالعمليات» or lying in the operating room, a postponed meal was delivered as it is, and the doctor's approval of an order stayed good after he wrote a new diet.
-- Now: 1. an extra order of a patient with an allergy or a forbidden food shows it in red to whoever orders, cooks and delivers; it waits for the
--         doctor on duty only when the hospital chose so (setting «kitchen_allergy_doctor», off): free text cannot be matched safely.
--      2. a change of the allergy or of the forbidden food after the order of the meal is «تغيّر النظام الغذائي», as a change of the kind already was: the order of the meal is refreshed first.
--      3. nothing is delivered while the patient is «بالعمليات» or inside an operation, and a postponed meal is reopened first (the refresh does it), except when the fasting the doctor wrote has ended.
--      4. the kitchen sees the booked operation of the next 24 hours beside the meal times. How many hours the patient fasts stays the doctor's decision.
--      5. an approval holds for the diet it was given on: a later diet that the order does not fit asks again.
-- Unchanged: companions, the doctors' meals, prices and payments, who writes a diet and who approves, meals already delivered.
-- Rollback: supabase/rollbacks/20270104435000_kitchen_allergy_and_fasting.rollback.sql · PGlite: tests/kitchen-allergy-and-fasting-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if to_regprocedure('hospital.diet_alert(text, text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;

-- what must be seen before anything is given to the patient ('' = nothing is written). «لا يوجد» typed in the box is nothing
create function hospital.diet_alert(p_allergy text, p_forbidden text) returns text language sql immutable set search_path = pg_catalog as $$
  select concat_ws(' · ', 'حساسية: ' || a.v, 'ممنوع: ' || f.v) from (select nullif(regexp_replace(btrim(coalesce(p_allergy, '')), '^(لا|لا يوجد|لا توجد|مفيش|لايوجد|none|no|nil|-|\.)$', '', 'i'), '') v) a,
    (select nullif(regexp_replace(btrim(coalesce(p_forbidden, '')), '^(لا|لا يوجد|لا توجد|مفيش|لايوجد|none|no|nil|-|\.)$', '', 'i'), '') v) f $$;
-- the diet that was in force at a moment is not the one of now: its kind, its allergy or its forbidden food
create function hospital.diet_changed(p_stay uuid, p_at timestamptz) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select (d.diet, d.allergy, d.forbidden) is distinct from (n.diet, n.allergy, n.forbidden) from hospital.diet_orders d, hospital.diet_now(p_stay) n where d.stay_id = p_stay and d.doctor_at <= p_at order by d.id desc limit 1), false) $$;
-- in the operating room or in the recovery now
create function hospital.in_theatre(p_stay uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from hospital.operations o where o.stay_id = p_stay and o.in_at is not null and o.back_at is null and o.cancelled_at is null) $$;
revoke all on function hospital.diet_alert(text, text), hospital.diet_changed(uuid, timestamptz), hospital.in_theatre(uuid) from public, anon, authenticated;
-- grant-decision: hospital.diet_alert
-- grant-decision: hospital.diet_changed
-- grant-decision: hospital.in_theatre

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^hospital\.order_conflict$',
       $a$when not o.diet = any(i.diets) then 'مخالف للنظام الغذائي' else '' end$a$,
       $b$when not o.diet = any(i.diets) then 'مخالف للنظام الغذائي'
      when hospital.diet_alert(o.allergy, o.forbidden) <> '' and (select hospital.setting(y.branch_id, 'kitchen_allergy_doctor') = 'true' from inpatient.stays y where y.id = p_stay) then 'حساسية أو ممنوع مسجل' else '' end$b$),
      (2, '^hospital\.order_conflict$',
       $a$when o.timing = 'theatre' then 'المريض بالعمليات'$a$,
       $b$when o.timing = 'theatre' or hospital.in_theatre(p_stay) then 'المريض بالعمليات'$b$),
      (3, '^hospital\.kitchen_board$',
       $a$'note', coalesce(k.note, ''),
$a$,
       $b$'note', coalesce(k.note, ''), 'inside', hospital.in_theatre(s.stay_id),
        'operation', (select min(z.starts_at) from hospital.operations z where z.stay_id = s.stay_id and z.in_at is null and z.cancelled_at is null and z.starts_at between now() - interval '3 hours' and now() + interval '24 hours'),
$b$),
      (4, '^hospital\.kitchen_board$',
       $a$and (hospital.diet_now(x.stay_id)).diet is distinct from x.diet)$a$,
       $b$and ((hospital.diet_now(x.stay_id)).diet is distinct from x.diet or hospital.diet_changed(x.stay_id, h.approved_at)))$b$),
      (5, '^public\.hospital_kitchen_act$',
       $a$to_char(d.fasting_until at time zone 'Africa/Cairo', 'HH24:MI'); end if;
        if d.diet is distinct from x.diet then$a$,
       $b$to_char(d.fasting_until at time zone 'Africa/Cairo', 'HH24:MI'); end if;
        if d.timing = 'theatre' or hospital.in_theatre(x.stay_id) then raise exception 'المريض بالعمليات. لا تُسلَّم وجبته قبل عودته وتعديل مواعيده'; end if;
        if x.state = 'postponed' and not (x.reason = 'fasting' and d.timing = 'fasting') then raise exception 'الوجبة مؤجلة. حدِّث أمر الوجبة، أو غيّر حالتها أولًا'; end if;
        if d.diet is distinct from x.diet or hospital.diet_changed(x.stay_id, h.approved_at) then$b$),
      (6, '^public\.hospital_kitchen_act$',
       $a$      if o.who = 'patient' and o.doctor_by is null and hospital.order_conflict(o.stay_id, o.item_id) <> '' then raise exception 'تغيّر النظام الغذائي بعد الطلب. اسأل الطبيب أو سجّل طلبًا جديدًا'; end if;$a$,
       $b$      t := case when o.who = 'patient' then hospital.order_conflict(o.stay_id, o.item_id) else '' end; d := hospital.diet_now(o.stay_id);
      if t <> '' and hospital.in_theatre(o.stay_id) then raise exception 'المريض بالعمليات. لا يُسلَّم الطلب قبل عودته'; end if;
      -- the doctor's approval is of the diet he saw, not of one written after it
      if t <> '' and (o.doctor_by is null or d.doctor_at > o.doctor_at) then raise exception 'تغيّر النظام الغذائي بعد الطلب (%). ارفض الطلب وسجّل طلبًا جديدًا ليراه الطبيب', t; end if;$b$)) v(k, f, a, b) order by k loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 or (position(r.b in r.a) = 0 and position(r.b in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
