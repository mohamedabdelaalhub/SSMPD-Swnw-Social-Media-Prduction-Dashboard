-- A patient does not enter an operating room that is not clean yet (check O-F20), and a room with a patient inside is not free (check O-F21).
-- Before: the calendar said «الغرفة تنتظر التنظيف» and the next patient entered with no word; the cleaner then closed the sterilisation while the operation was running; and a room whose operation ran past
--   its time was shown free and booked for somebody else.
-- Now: 1. the cleaning after the last operation of the room, and any cleaning request that is open on it, is a step of the next operation («تنظيف غرفة العمليات», from two hours before its time).
--         A life-saving case may put it off with a written reason, like the other steps; the reason covers this cleaning only.
--      2. the cleaning after an operation, and the preparation of the room, are not started or closed while a patient is inside.
--      3. a booking that starts before the patient inside is expected to leave is refused.
-- Unchanged: beds, the general areas, a spill or an ordinary request during an operation, who cleans, the times already recorded.
-- Rollback: supabase/rollbacks/20270104445000_theatre_clean_before_entry.rollback.sql · PGlite: tests/theatre-clean-before-entry-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if to_regprocedure('hospital.room_dirty(uuid, integer)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;

-- what the operating room still waits for: the operation or the request, so a reason given for one never covers the next. null = clean
create function hospital.room_dirty(p_branch uuid, p_room integer) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select z.id::text from (select o.* from hospital.operations o where o.branch_id = p_branch and o.room_id = p_room and o.left_at is not null order by o.left_at desc limit 1) z
      where hospital.op_clean((select o from hospital.operations o where o.id = z.id)) <> 'clean' and not exists (select 1 from hospital.clean_jobs j where j.branch_id = p_branch and j.place_key = 'b:' || p_room and j.done_at > z.left_at)),
    (select j.id::text from hospital.clean_jobs j where j.branch_id = p_branch and j.place_key = 'b:' || p_room and j.done_at is null order by j.asked_at limit 1)) $$;
revoke all on function hospital.room_dirty(uuid, integer) from public, anon, authenticated;
-- grant-decision: hospital.room_dirty

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^hospital\.op_open_steps$',
       $a$and i.payer_state <> 'approved' and i.dropped_at is null) x order by$a$,
       $b$and i.payer_state <> 'approved' and i.dropped_at is null
    union all select 'c:' || d.v, 'تنظيف غرفة العمليات', 3, 0 from hospital.operations o cross join lateral (select hospital.room_dirty(o.branch_id, o.room_id) v) d where o.id = p_op and o.in_at is null and o.cancelled_at is null and o.starts_at < now() + interval '2 hours' and d.v is not null) x order by$b$),
      (2, '^public\.hospital_operations_act$',
       $a$      if m is not null then raise exception 'لا يدخل المريض الغرفة قبل: %', m; end if;
$a$,
       $b$      if m is not null then raise exception 'لا يدخل المريض الغرفة قبل: %', m; end if;
      m := hospital.room_dirty(p_branch, o.room_id);
      if m is not null and not exists (select 1 from hospital.op_waivers z where z.op_id = o.id and z.step = 'c:' || m) then raise exception 'لا يدخل المريض الغرفة قبل: تنظيف غرفة العمليات'; end if;
$b$),
      (3, '^public\.hospital_operations_act$',
       $a$    if exists (select 1 from hospital.operations z where z.stay_id = y.id and z.cancelled_at is null and z.back_at is null$a$,
       $b$    -- the operation that is running may pass its time: the room is not free before it is expected to end, and never now
    select greatest(least(z.ends_at, z.in_at + make_interval(mins => z.minutes)), now() + interval '15 minutes') into nxt from hospital.operations z where z.branch_id = p_branch and z.room_id = (p->>'room')::int and z.in_at is not null and z.left_at is null and z.id is distinct from o.id;
    if found and at_ < nxt then raise exception 'الغرفة فيها مريض الآن، والمتوقع بعد %', inpatient.hm(nxt) using errcode = '23P01'; end if;
    if exists (select 1 from hospital.operations z where z.stay_id = y.id and z.cancelled_at is null and z.back_at is null$b$),
      (4, '^public\.hospital_housekeeping_act$',
       $a$    if x.cleaning_id is not null then select * into c from inpatient.cleanings where id = x.cleaning_id for update;$a$,
       $b$    if p_action in ('start', 'done') and x.kind in ('after_case', 'theatre_prep') and exists (select 1 from hospital.operations z where z.branch_id = p_branch and 'b:' || z.room_id = x.place_key and z.in_at is not null and z.left_at is null) then
      raise exception 'المريض داخل الغرفة الآن. يبدأ التعقيم وينتهي بعد خروجه'; end if;
    if x.cleaning_id is not null then select * into c from inpatient.cleanings where id = x.cleaning_id for update;$b$)) v(k, f, a, b) order by k loop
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
