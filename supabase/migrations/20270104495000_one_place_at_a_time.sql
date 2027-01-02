-- One person is not in two places at the same hour (check I-F17, I-F21).
-- Before: the same surgeon or the same doctor of anaesthesia was booked in two operating rooms for one hour, and the same patient on two beds for the same nights, and nobody was told.
-- Now: when the surgeon or the doctor of anaesthesia of a booking has another operation at that time, that operation is named on the screen and in the log. It stays possible: one may hand over, or the first
--   may end early. A written reason is asked for only when the hospital chose so (setting «op_both_reason», off).
--   A second live booking of a bed for the same patient at overlapping times is refused, with the first bed and its time.
-- Names are compared as they are written, without the spaces at the ends. Bookings made before do not change.
-- Rollback: supabase/rollbacks/20270104495000_one_place_at_a_time.rollback.sql · PGlite: tests/one-place-at-a-time-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.hospital_operations_act$',
       $a$then raise exception 'المريض له عملية أخرى في هذا الوقت'; end if;
$a$,
       $b$then raise exception 'المريض له عملية أخرى في هذا الوقت'; end if;
    -- the surgeon or the anaesthetist is in another operation then: only with a reason
    select string_agg(distinct q.who || ' ' || q.name || ' له ' || z.no || ' من ' || inpatient.hm(z.starts_at) || ' إلى ' || inpatient.hm(z.ends_at), '، ') into m
      from (values ('الجراح', btrim(p->>'surgeon')), ('طبيب التخدير', btrim(p->>'anaesthetist'))) q(who, name) join hospital.operations z on z.branch_id = p_branch and z.cancelled_at is null and z.left_at is null and z.id is distinct from o.id
        and q.name in (btrim(z.surgeon), btrim(z.anaesthetist)) and tstzrange(z.starts_at, z.ends_at) && tstzrange(at_, at_ + make_interval(mins => n));
    if m is not null and hospital.setting(p_branch, 'op_both_reason') = 'true' and length(btrim(coalesce(p->>'both', ''))) < 3 then raise exception '%. غيّر الموعد، أو اكتب سبب الجمع بين العمليتين', m; end if;
$b$),
      (2, '^public\.hospital_operations_act$',
       $a$perform hospital.log(p_branch, 'operations', me, 'booked', o.id::text, null, jsonb_build_object('room', o.room_id, 'starts_at', o.starts_at, 'minutes', o.minutes));$a$,
       $b$perform hospital.log(p_branch, 'operations', me, 'booked', o.id::text, null, jsonb_build_object('room', o.room_id, 'starts_at', o.starts_at, 'minutes', o.minutes), case when m is not null then concat_ws(': ', m, nullif(btrim(p->>'both'), '')) else '' end);$b$),
      (3, '^public\.hospital_operations_act$',
       $a$'surgeon', o.surgeon, 'anaesthetist', o.anaesthetist, 'anaesthesia', o.anaesthesia));
$a$,
       $b$'surgeon', o.surgeon, 'anaesthetist', o.anaesthetist, 'anaesthesia', o.anaesthesia), case when m is not null then concat_ws(': ', m, nullif(btrim(p->>'both'), '')) else '' end);
$b$),
      (4, '^public\.inpatient_act$',
       $a$then raise exception 'المريض موجود على سرير الآن'; end if;
    insert into inpatient.bookings($a$,
       $b$then raise exception 'المريض موجود على سرير الآن'; end if;
    select z.* into b from inpatient.bookings z where z.branch_id = p_branch and z.patient_id = (p->>'patient_id')::uuid and inpatient.live(z) and tstzrange(z.arrive_at, z.until_at) && tstzrange(v_from, v_to) order by z.arrive_at limit 1;
    if found then raise exception 'المريض له حجز قائم على % من % إلى %. ألغِه أولًا أو اختر موعدًا آخر', (select e.name || ' · ' || q.name from inpatient.beds e join inpatient.units q on q.id = e.unit_id where e.id = b.bed_id), inpatient.hm(b.arrive_at), inpatient.hm(b.until_at); end if;
    insert into inpatient.bookings($b$)) v(k, f, a, b) order by k loop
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
