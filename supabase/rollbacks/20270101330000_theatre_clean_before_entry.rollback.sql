-- Rollback of 20270101330000_theatre_clean_before_entry: a room that waits for its cleaning takes the next patient without a word, as before. Reasons recorded meanwhile stay in the history.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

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
    if x.cleaning_id is not null then select * into c from inpatient.cleanings where id = x.cleaning_id for update;$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;

drop function hospital.room_dirty(uuid, integer);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
