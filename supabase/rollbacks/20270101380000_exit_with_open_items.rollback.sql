-- Rollback of 20270101380000_exit_with_open_items: the permit asks only for the clearance again; what was open and why is lost with its columns.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

drop function hospital.exit_open(uuid);
-- a permit made with something open keeps its row; the old rule asks for the clearance mark
update hospital.patient_permits set cleared = true where kind = 'exit' and cleared is not true;
alter table hospital.patient_permits drop constraint patient_permits_check;
alter table hospital.patient_permits add constraint patient_permits_check check ((kind = 'exit' and stay_id is not null and booking_id is null and cleared) or (kind = 'entry' and booking_id is not null and stay_id is null));
alter table hospital.patient_permits drop column left_amount, drop column open_items, drop column reason, drop column approval_id;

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
       $a$when 'exit_permit' then array['admission_office'] when 'move_sign'$a$,
       $b$when 'exit_permit' then array['admission_office'] when 'permit_sign' then array['admin_manager'] when 'move_sign'$b$),
      (3, '^public\.hospital_security_act$',
       $a$  elsif p_action = 'exit_permit' then
$a$,
       $b$  elsif p_action = 'exit_permit' then
    if exists (select 1 from case_file.branches where branch_id = p_branch and case_on) then perform case_file.sync_branch(p_branch); end if;
$b$),
      (4, '^public\.hospital_security_act$',
       $a$    if (p->>'cleared')::boolean is not true then raise exception 'لا يصدر إذن الخروج قبل المخالصة المالية'; end if;
    if exists (select 1 from hospital.patient_permits where stay_id = y.id and state <> 'refused') then raise exception 'إذن الخروج صدر من قبل'; end if;
    insert into hospital.patient_permits(branch_id, kind, no, stay_id, issued_by, cleared) values (p_branch, 'exit', hospital.next_no(p_branch, 'exit_permit', 'خ-'), y.id, me, true) returning id into v;
    perform hospital.log(p_branch, 'security', me, 'exit_permit', v::text, null, jsonb_build_object('stay', y.id));
$a$,
       $b$    if exists (select 1 from hospital.patient_permits where stay_id = y.id and state <> 'refused') then raise exception 'إذن الخروج صدر من قبل'; end if;
    -- what is open now, read here and not taken from the screen
    o := hospital.exit_open(y.id); t := btrim(coalesce(p->>'reason', ''));
    if (o->>'inside')::boolean then raise exception 'المريض داخل العمليات الآن. لا يصدر إذن الخروج'; end if;
    if jsonb_array_length(o->'items') = 0 and (p->>'cleared')::boolean is not true then raise exception 'لا يصدر إذن الخروج قبل المخالصة المالية'; end if;
    if jsonb_array_length(o->'items') > 0 and length(t) < 3 then raise exception 'على المريض بنود مفتوحة: %. اكتب سبب الخروج قبل إقفالها', (select string_agg((x->>'t') || ' ' || (x->>'v'), '، ') from jsonb_array_elements(o->'items') x); end if;
    insert into hospital.patient_permits(branch_id, kind, no, stay_id, issued_by, cleared, left_amount, open_items, reason)
      values (p_branch, 'exit', hospital.next_no(p_branch, 'exit_permit', 'خ-'), y.id, me, not (o->>'money')::boolean, (o->>'left')::numeric, o->'items', left(t, 500)) returning id into v;
    if (o->>'money')::boolean then
      update hospital.patient_permits set approval_id = hospital.approval_open(p_branch, 'security', v::text, array['admin_manager'], me) where id = v;
      perform hospital.notify(p_branch, 'security', 'admin_manager', 'خروج مريض بانتظار موافقتك', (select full_name from public.patients where id = y.patient_id) || ' · الحساب لم يُقفل', true);
    end if;
    perform hospital.log(p_branch, 'security', me, 'exit_permit', v::text, null, jsonb_build_object('stay', y.id, 'open', o->'items'), t);
  elsif p_action = 'permit_sign' then
    select * into q from hospital.patient_permits where branch_id = p_branch and kind = 'exit' and id = (p->>'permit_id')::uuid for update;
    if not found or q.approval_id is null or q.state <> 'issued' then raise exception 'لا يوجد طلب موافقة على هذا الخروج'; end if;
    t := hospital.approval_sign(p_branch, q.approval_id, 'admin_manager', (p->>'ok')::boolean, p->>'note', me);
    if t = 'rejected' then update hospital.patient_permits set state = 'refused', checked_by = me, checked_at = now(), note = left(btrim(p->>'note'), 200) where id = q.id; end if;
    perform hospital.notify(p_branch, 'security', 'admission_office', case t when 'approved' then 'تمت الموافقة على الخروج' else 'رُفض الخروج' end, 'رقم الإذن ' || q.no || case when t = 'rejected' then ' · ' || btrim(p->>'note') else '' end, t = 'rejected');
$b$),
      (5, '^public\.hospital_security_act$',
       $a$    if (p->>'match')::boolean and btrim(coalesce(p->>'no', '')) <> q.no then raise exception 'رقم الإذن لا يطابق هذا المريض'; end if;
$a$,
       $b$    if (p->>'match')::boolean and btrim(coalesce(p->>'no', '')) <> q.no then raise exception 'رقم الإذن لا يطابق هذا المريض'; end if;
    if (p->>'match')::boolean and exists (select 1 from inpatient.stays where id = q.stay_id and ended_at is null) then
      if q.approval_id is not null and (select state from hospital.approvals where id = q.approval_id) <> 'approved' then raise exception 'لا يخرج المريض قبل موافقة المدير الإداري على إذنه' using errcode = '42501'; end if;
      if exists (select 1 from case_file.branches where branch_id = p_branch and case_on) then perform case_file.sync_branch(p_branch); end if;
      o := hospital.exit_open(q.stay_id);
      if (o->>'inside')::boolean then raise exception 'المريض داخل العمليات الآن. لا يخرج من البوابة'; end if;
      if (o->>'left')::numeric > greatest(coalesce(q.left_amount, 0), 0) or ((o->>'money')::boolean and q.approval_id is null) then raise exception 'تغيّر حساب المريض بعد إصدار الإذن، ويلزم إذن جديد. اختر «غير مطابق» ليصل إشعار إلى مكتب الدخول'; end if;
    end if;
$b$),
      (6, '^hospital\.security_board$',
       $a$'expected', y.expected_end,
$a$,
       $b$'expected', y.expected_end, 'approval', hospital.approval_json(q.approval_id), 'cleared', q.cleared,
            'open', case when y.ended_at is null and hospital.has_duty(p_branch, array['admission_office', 'admin_manager']) then case when q.id is null then hospital.exit_open(y.id) else jsonb_build_object('items', q.open_items) end end, 'reason', case when hospital.has_duty(p_branch, array['admission_office', 'admin_manager']) then q.reason end,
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
