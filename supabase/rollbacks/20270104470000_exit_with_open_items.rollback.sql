-- Rollback of 20270104470000_exit_with_open_items: the permit asks only for the clearance again; what was open and why is lost with its columns.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

drop function hospital.exit_open(uuid);
alter table hospital.patient_permits drop column open_items, drop column reason;

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.hospital_security_act$',
       $a$c jsonb; k text;
begin$a$,
       $b$c jsonb; k text; o jsonb;
begin$b$),
      (2, '^public\.hospital_security_act$',
       $a$  elsif p_action = 'exit_permit' then
$a$,
       $b$  elsif p_action = 'exit_permit' then
    if exists (select 1 from case_file.branches where branch_id = p_branch and case_on) then perform case_file.sync_branch(p_branch); end if;
$b$),
      (3, '^public\.hospital_security_act$',
       $a$    if (p->>'cleared')::boolean is not true then raise exception 'لا يصدر إذن الخروج قبل المخالصة المالية'; end if;
    if exists (select 1 from hospital.patient_permits where stay_id = y.id and state <> 'refused') then raise exception 'إذن الخروج صدر من قبل'; end if;
    insert into hospital.patient_permits(branch_id, kind, no, stay_id, issued_by, cleared) values (p_branch, 'exit', hospital.next_no(p_branch, 'exit_permit', 'خ-'), y.id, me, true) returning id into v;
    perform hospital.log(p_branch, 'security', me, 'exit_permit', v::text, null, jsonb_build_object('stay', y.id));
$a$,
       $b$    if exists (select 1 from hospital.patient_permits where stay_id = y.id and state <> 'refused') then raise exception 'إذن الخروج صدر من قبل'; end if;
    -- what is open now, read here and not taken from the screen
    o := hospital.exit_open(y.id); t := btrim(coalesce(p->>'reason', ''));
    if (o->>'inside')::boolean then raise exception 'المريض داخل العمليات الآن. لا يصدر إذن الخروج'; end if;
    if (p->>'cleared')::boolean is not true then raise exception 'لا يصدر إذن الخروج قبل المخالصة المالية'; end if;
    if (o->>'money')::boolean then raise exception 'لا يصدر إذن الخروج وحساب المريض مفتوح: %. تُسوّى في حسابات المرضى أولًا', (select string_agg((x->>'t') || ' ' || (x->>'v'), '، ') from jsonb_array_elements(o->'items') x where (x->>'money')::boolean); end if;
    if jsonb_array_length(o->'items') > 0 and length(t) < 3 then raise exception 'على المريض بنود مفتوحة: %. اكتب سبب الخروج قبل إقفالها', (select string_agg((x->>'t') || ' ' || (x->>'v'), '، ') from jsonb_array_elements(o->'items') x); end if;
    insert into hospital.patient_permits(branch_id, kind, no, stay_id, issued_by, cleared, open_items, reason) values (p_branch, 'exit', hospital.next_no(p_branch, 'exit_permit', 'خ-'), y.id, me, true, o->'items', left(t, 500)) returning id into v;
    perform hospital.log(p_branch, 'security', me, 'exit_permit', v::text, null, jsonb_build_object('stay', y.id, 'open', o->'items'), t);
$b$),
      (4, '^public\.hospital_security_act$',
       $a$    if (p->>'match')::boolean and btrim(coalesce(p->>'no', '')) <> q.no then raise exception 'رقم الإذن لا يطابق هذا المريض'; end if;
$a$,
       $b$    if (p->>'match')::boolean and btrim(coalesce(p->>'no', '')) <> q.no then raise exception 'رقم الإذن لا يطابق هذا المريض'; end if;
    if (p->>'match')::boolean and exists (select 1 from inpatient.stays where id = q.stay_id and ended_at is null) then
      if exists (select 1 from case_file.branches where branch_id = p_branch and case_on) then perform case_file.sync_branch(p_branch); end if;
      o := hospital.exit_open(q.stay_id);
      if (o->>'inside')::boolean then raise exception 'المريض داخل العمليات الآن. لا يخرج من البوابة'; end if;
      if (o->>'money')::boolean and not hospital_bill.is_on(p_branch) then raise exception 'تغيّر حساب المريض بعد إصدار الإذن، ويلزم إذن جديد. اختر «غير مطابق» ليصل إشعار إلى مكتب الدخول'; end if;
    end if;
$b$),
      (5, '^hospital\.security_board$',
       $a$'expected', y.expected_end,
$a$,
       $b$'expected', y.expected_end, 'cleared', q.cleared,
            'open', case when y.ended_at is null and hospital.has_duty(p_branch, array['admission_office']) then case when q.id is null then hospital.exit_open(y.id) else jsonb_build_object('items', q.open_items) end end, 'reason', case when hospital.has_duty(p_branch, array['admission_office']) then q.reason end,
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
