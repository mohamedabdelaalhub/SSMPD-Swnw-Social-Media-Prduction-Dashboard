-- A patient entered the operating room, or lay on the machine of an exam, and it was decided not to do it (check I-F07).
-- Before: after the entry the booking could not be cancelled, «انتهاء العملية» wanted an incision, and the closing wanted the three stages: the case never ended, the room stayed «busy» and refused the next
--   patient. An exam that had started could not be cancelled either.
-- Now: «لم تُجرَ العملية» (action abort) between the entry and the incision: a reason, a time, where the patient goes, and the signature of the surgeon, the anaesthetist or the manager. The case goes on from there
--   as every other one: recovery or the ward, the cleaning of the room, the supplies, the closing. The safety stages that did not happen, and the steps put off, are not asked for.
--   The account gets the same rows, marked «لم تُجرَ العملية», without a price: patient accounts decide on each. After the incision the case ends by its own steps, as before.
--   An exam that started may be closed with a reason, like one that waits.
-- Rows: four columns on hospital.operations and one check that lets a case end without an incision when it was not done.
-- Rollback: supabase/rollbacks/20270101340000_operation_not_done.rollback.sql · PGlite: tests/operation-not-done-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if exists (select 1 from information_schema.columns where table_schema = 'hospital' and table_name = 'operations' and column_name = 'aborted_at') then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
alter table hospital.operations add column aborted_at timestamptz check (aborted_at >= in_at), add column aborted_by uuid references public.admins(id), add column abort_reason text not null default '' check (length(abort_reason) <= 300), add column abort_sig text;
alter table hospital.operations add constraint operations_aborted check ((aborted_at is null) = (aborted_by is null) and (aborted_at is null or (incision_at is null and length(btrim(abort_reason)) >= 5 and abort_sig is not null)));
do $c$
declare c text;
begin
  select conname into c from pg_constraint where conrelid = 'hospital.operations'::regclass and contype = 'c' and pg_get_constraintdef(oid) = 'CHECK (((end_at IS NULL) OR (incision_at IS NOT NULL)))';
  if c is null then raise exception 'شرط الأوقات في العمليات غير متوقع — لم يُطبَّق أي شيء'; end if;
  execute format('alter table hospital.operations drop constraint %I', c);
  execute format('alter table hospital.operations add constraint %I check (end_at is null or incision_at is not null or aborted_at is not null)', c);
end $c$;

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.hospital_operations_act$',
       $a$    when p_action = 'payer' then array['theatre_approvals']
$a$,
       $b$    when p_action = 'payer' then array['theatre_approvals']
    when p_action = 'abort' then array['theatre_surgeon', 'theatre_anaesthetist', 'theatre_manager']
$b$),
      (2, '^public\.hospital_operations_act$',
       $a$    if exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = k) then raise exception 'بدأت هذه المرحلة من قبل'; end if;
$a$,
       $b$    if exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = k) then raise exception 'بدأت هذه المرحلة من قبل'; end if;
    if o.aborted_at is not null then raise exception 'سُجّل أن العملية لم تُجرَ'; end if;
$b$),
      (3, '^public\.hospital_operations_act$',
       $a$    elsif k in ('anaesthesia', 'incision') then
$a$,
       $b$    elsif k in ('anaesthesia', 'incision') then
      if o.aborted_at is not null then raise exception 'سُجّل أن العملية لم تُجرَ'; end if;
$b$),
      (4, '^public\.hospital_operations_act$',
       $a$      if not exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = 'out' and z.done_at is not null) then$a$,
       $b$      if o.aborted_at is null and not exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = 'out' and z.done_at is not null) then$b$),
      (5, '^public\.hospital_operations_act$',
       $a$  elsif p_action = 'cleaned' then
    if o.left_at$a$,
       $b$  elsif p_action = 'abort' then                                                -- inside the room and nothing was cut: the case ends here, with the reason
    if o.in_at is null then raise exception 'المريض لم يدخل الغرفة. استخدم «إلغاء الحجز»'; end if;
    if o.aborted_at is not null then raise exception 'سُجّل أن العملية لم تُجرَ من قبل'; end if;
    if o.incision_at is not null then raise exception 'تم الشق الجراحي. سجّل انتهاء العملية بخطواتها'; end if;
    q := hospital.need(p->>'reason', 5, 300, 'اكتب سبب عدم إجراء العملية'); k := hospital.sig(p->>'sig'); m := coalesce(p->>'next', '');
    if not (m ~ '^b:\d{1,9}$' and exists (select 1 from inpatient.beds z where z.id = substr(m, 3)::int and z.branch_id = p_branch and z.kind = 'recovery' and z.active)) and not (m ~ '^u:\d{1,9}$' and exists (select 1 from inpatient.units z where z.id = substr(m, 3)::int and z.branch_id = p_branch and z.counted))
      then raise exception 'اختر إلى أين ينتقل المريض'; end if;
    prev := coalesce(o.anaesthesia_at, o.in_at); at_ := case when nullif(p->>'at', '') is null then now() else inpatient.at(p->>'at') end;
    if at_ > now() then raise exception 'الوقت لم يأتِ بعد'; end if;
    if at_ < date_trunc('minute', prev) then raise exception 'الوقت قبل آخر خطوة مسجلة'; end if;
    at_ := greatest(at_, prev);
    update hospital.operations set aborted_at = at_, aborted_by = me, abort_reason = q, abort_sig = k, end_at = at_, next_bed = case when m like 'b:%' then substr(m, 3)::int end, next_unit = case when m like 'u:%' then substr(m, 3)::int end where id = o.id;
    perform hospital.notify(p_branch, 'operations', 'theatre_manager', 'لم تُجرَ العملية', o.no || ' · ' || q, true);
  elsif p_action = 'cleaned' then
    if o.left_at$b$),
      (6, '^hospital\.op_close_missing$',
       $a$where o.id = p_op and (select count(*) from hospital.op_stages s$a$,
       $b$where o.id = p_op and o.aborted_at is null and (select count(*) from hospital.op_stages s$b$),
      (7, '^hospital\.op_close_missing$',
       $a$from hospital.op_open_steps(p_op) s where not ($a$,
       $b$from hospital.op_open_steps(p_op) s where not exists (select 1 from hospital.operations z where z.id = p_op and z.aborted_at is not null) and not ($b$),
      (8, '^hospital\.op_close_missing$',
       $a$and i.kind <> 'kit' and i.signed_at is null$a$,
       $b$and i.kind <> 'kit' and i.signed_at is null and (i.used is distinct from 0 or not exists (select 1 from hospital.operations z where z.id = p_op and z.aborted_at is not null))$b$),
      (9, '^hospital\.operation_account$',
       $a$'فتح غرفة العمليات · ' || o.category item$a$,
       $b$'فتح غرفة العمليات · ' || o.category || case when o.aborted_at is not null then ' · لم تُجرَ العملية' else '' end item$b$),
      (10, '^hospital\.operation_account$',
       $a$select 3, t.id, 'team:' || t.id, t.role, t.name, 1$a$,
       $b$select 3, t.id, 'team:' || t.id, t.role, t.name || case when o.aborted_at is not null then ' · لم تُجرَ العملية' else '' end, 1$b$),
      (11, '^hospital\.op_json$',
       $a$'returned_at', o.returned_at,
$a$,
       $b$'returned_at', o.returned_at, 'aborted_at', o.aborted_at, 'abort_reason', o.abort_reason, 'aborted_by', hospital.who(o.aborted_by),
$b$),
      (12, '^hospital\.operations_board$',
       $a$'left_at', o.left_at, 'closed_at', o.closed_at,
$a$,
       $b$'left_at', o.left_at, 'closed_at', o.closed_at, 'aborted', o.aborted_at is not null,
$b$),
      (13, '^public\.lab_rad_exam_act$',
       $a$elsif p_action = 'close' then perform lab_rad.close_order(p_branch, me, p, kinds, array['waiting']);$a$,
       $b$elsif p_action = 'close' then perform lab_rad.close_order(p_branch, me, p, kinds, array['waiting', 'started']);$b$)) v(k, f, a, b) order by k loop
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
