-- Rollback of 20270104460000_stay_end_closes_open_work: what a patient asked for stays open after he leaves, as before. What was closed meanwhile stays closed.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

drop trigger stay_ended on inpatient.stays;
drop function hospital.stay_ended();
-- the old rule knows no «cancelled»: such a meal goes back to «postponed», with its note
update hospital.meal_lines set state = 'postponed', reason = 'other' where state = 'cancelled';
alter table hospital.meal_lines drop constraint meal_lines_state_check;
alter table hospital.meal_lines add constraint meal_lines_state_check check (state in ('waiting', 'delivered', 'postponed'));
do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^hospital\.kitchen_board$',
       $a$where h.branch_id = p_branch and h.day = today and h.meal = m))) from unnest($a$,
       $b$where h.branch_id = p_branch and h.day = today and h.meal = m and x.state <> 'cancelled'))) from unnest($b$),
      (2, '^public\.hospital_kitchen_act$',
       $a$delete from hospital.meal_lines z where z.sheet_id = h.id and z.state <> 'delivered' and ($a$,
       $b$delete from hospital.meal_lines z where z.sheet_id = h.id and z.state not in ('delivered', 'cancelled') and ($b$),
      (3, '^public\.hospital_kitchen_act$',
       $a$    if not found then raise exception 'الوجبة غير موجودة'; end if;
$a$,
       $b$    if not found then raise exception 'الوجبة غير موجودة'; end if;
    if x.state = 'cancelled' then raise exception 'أُلغيت الوجبة: %', x.note; end if;
$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
