-- A signed form is for the operation, the surgeon and the anaesthesia that are written on it (check I-F04), and an operation always has its surgeon and its anaesthetist (check I-F26).
-- Before: a booking changed from one operation to another, with another surgeon and another anaesthesia, kept the signed forms and the preparation: nothing was missing and the patient entered the room.
--   And the only surgeon could be taken off the team: the operation closed and no surgeon reached the patient's account.
-- Now, in the change of a booking: another operation or surgeon retires the surgery form; another operation, anaesthetist or anaesthesia retires the anaesthesia form; any of these opens the preparation
--   list again. What was signed, ticked or put off stays in the history: the old form keeps its picture and says when it was replaced, a step put off says «قبل تغيير الحجز» and does not cover the new one.
--   A new time or a new room only: everything stays.
-- In the team: before the room, the surgeon and the anaesthetist change from the booking only; after it, the last one of each is not removed (add the other one first); the closing asks for both.
-- Unchanged: the implants and the payer's answers, the wording, who books and who prepares, operations already inside or closed.
-- Rollback: supabase/rollbacks/20270104440000_operation_change_new_consent.rollback.sql · PGlite: tests/operation-change-new-consent-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.hospital_operations_act$',
       $a$      perform hospital.log(p_branch, 'operations', me, 'rebooked', o.id::text, l,$a$,
       $b$      -- 20270104440000: what was signed or prepared for another operation, surgeon or anaesthesia does not cover this one
      w := '[]';
      if (l->>'guide')::int <> o.guide_id or l->>'surgeon' <> o.surgeon then w := w || '["surgery"]'; end if;
      if (l->>'guide')::int <> o.guide_id or l->>'anaesthetist' <> o.anaesthetist or l->>'anaesthesia' <> o.anaesthesia then w := w || '["anaesthesia"]'; end if;
      if w <> '[]' then
        update hospital.op_forms set replaced_at = now() where op_id = o.id and replaced_at is null and w ? kind;
        update hospital.op_ready set done_at = null, by_id = null, note = left(concat_ws(' · ', nullif(note, ''), 'تم قبل تغيير الحجز'), 200) where op_id = o.id and done_at is not null;
        update hospital.op_waivers set step = 'old:' || id || ':' || step, label = label || ' · قبل تغيير الحجز' where op_id = o.id and (step like 'r:%' or step like 'f:%' and w ? substr(step, 3));
        perform hospital.notify(p_branch, 'operations', 'theatre_nurse', 'تغيّر حجز عملية: أعد التجهيز والإقرار', o.no || ' · ' || o.name);
        l := l || jsonb_build_object('retired', w);
      end if;
      perform hospital.log(p_branch, 'operations', me, 'rebooked', o.id::text, l,$b$),
      (2, '^public\.hospital_operations_act$',
       $a$  elsif p_action = 'team_end' then
$a$,
       $b$  elsif p_action = 'team_end' then
    select t2.role, t2.name into k, m from hospital.op_team t2 where t2.id = nullif(p->>'id', '')::bigint and t2.op_id = o.id and t2.ended_at is null;
    if k in ('surgeon', 'anaesthetist') then
      if o.in_at is null and m = (case k when 'surgeon' then o.surgeon else o.anaesthetist end) then raise exception '% يتغيّر من «تعديل الحجز»، لأن الإقرار باسمه', case k when 'surgeon' then 'الجراح' else 'طبيب التخدير' end; end if;
      if not exists (select 1 from hospital.op_team z where z.op_id = o.id and z.role = k and z.ended_at is null and z.id <> (p->>'id')::bigint) then raise exception 'لا تبقى العملية دون %. أضف الآخر أولًا', case k when 'surgeon' then 'جراح' else 'طبيب تخدير' end; end if;
    end if;
$b$),
      (3, '^hospital\.op_close_missing$',
       $a$    union all select 2, 'وقت العودة إلى القسم'$a$,
       $b$    union all select 1, 'اسم ' || k.t || ' في الفريق' from (values ('surgeon', 'الجراح'), ('anaesthetist', 'طبيب التخدير')) k(r, t) where not exists (select 1 from hospital.op_team z where z.op_id = p_op and z.role = k.r and z.ended_at is null)
    union all select 2, 'وقت العودة إلى القسم'$b$)) v(k, f, a, b) order by k loop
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
