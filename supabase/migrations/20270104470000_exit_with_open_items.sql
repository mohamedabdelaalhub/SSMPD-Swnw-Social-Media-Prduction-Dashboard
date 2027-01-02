-- Nobody leaves the hospital owing, and nobody leaves with something still open without the people who decide seeing it (check I-F01; the medical director, 2027-01-01: for now a patient does not leave with
--   money unpaid; the same for leaving against advice and for a transfer).
-- Before: the exit permit asked only «المخالصة المالية: تمت»; it read nothing. A patient who owed left with a clean permit, and nothing said so to anybody.
-- Now the permit reads the patient's file when it is made: what is left on him, lines without a price, a correction or a payment that waits: with any of these there is no permit, and the message names them.
--   An operation not closed or still booked, tests that did not finish, and kitchen orders that were not delivered: the admission office sees them and writes a reason, which the permit keeps.
-- «المخالصة المالية: تمت» is asked from the admission office every time, as before: a permit is never kept as cleared without it, whether the patients' accounts are on or off.
-- At the gate the account is read again: if something is due by then, a new permit is needed. Nobody leaves while an operation of his is inside the room.
-- The guard sees no amount. Where the final bill is on (20270102120000) the permit and its money stay patient accounts' own, by its own checks.
-- Permits issued before stay as they are.
-- Rollback: supabase/rollbacks/20270104470000_exit_with_open_items.rollback.sql · PGlite: tests/exit-with-open-items-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if to_regprocedure('hospital.exit_open(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
alter table hospital.patient_permits add column open_items jsonb not null default '[]', add column reason text not null default '';

-- what is still open on a stay. {money: something of the money is open, inside: an operation is inside the room now, items: [{t, v, money}]}
create function hospital.exit_open(p_stay uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare y inpatient.stays; a case_file.accounts; s jsonb; i jsonb := '[]'; l numeric; n integer; m numeric;
begin
  select * into strict y from inpatient.stays where id = p_stay;
  if exists (select 1 from case_file.branches where branch_id = y.branch_id and case_on) then
    select * into a from case_file.accounts where stay_id = y.id;
    if not found then i := i || jsonb_build_object('t', 'حساب المريض', 'v', 'لم يُفتح بعد', 'money', true);
    else
      s := case_file.sums(a); l := (s->>'left')::numeric;
      if l > 0 then i := i || jsonb_build_object('t', 'المتبقي على المريض', 'v', to_char(l, 'FM999,999,990.##') || ' جنيه', 'money', true); end if;
      if (s->>'unsplit')::numeric > 0 then i := i || jsonb_build_object('t', 'مبلغ لم تُحدَّد نسبة الجهة فيه', 'v', to_char((s->>'unsplit')::numeric, 'FM999,999,990.##') || ' جنيه', 'money', true); end if;
      if (s->>'unpriced')::int > 0 then i := i || jsonb_build_object('t', 'بنود بلا سعر', 'v', s->>'unpriced', 'money', true); end if;
      if (s->>'waiting')::int > 0 then i := i || jsonb_build_object('t', 'تصحيحات تنتظر الاعتماد', 'v', s->>'waiting', 'money', true); end if;
      select sum(amount) into m from case_file.payments where account_id = a.id and state = 'waiting';
      if m > 0 then i := i || jsonb_build_object('t', 'طلب دفع لم يُحصَّل', 'v', to_char(m, 'FM999,999,990.##') || ' جنيه', 'money', true); end if;
    end if;
  end if;
  select count(*) into n from hospital.operations where stay_id = y.id and cancelled_at is null and in_at is not null and closed_at is null;
  if n > 0 then i := i || jsonb_build_object('t', 'عملية لم تُقفل', 'v', n::text, 'money', false); end if;
  select count(*) into n from hospital.operations where stay_id = y.id and cancelled_at is null and in_at is null;
  if n > 0 then i := i || jsonb_build_object('t', 'عملية محجوزة، تُلغى بالخروج', 'v', n::text, 'money', false); end if;
  select count(*) into n from lab_rad.orders where branch_id = y.branch_id and patient_id = y.patient_id and source <> 'clinics' and created_at >= y.started_at and status not in ('approved', 'reported', 'closed');
  if n > 0 then i := i || jsonb_build_object('t', 'تحاليل وأشعة لم تنتهِ', 'v', n::text, 'money', false); end if;
  select count(*) into n from hospital.hotel_orders where stay_id = y.id and state in ('doctor', 'open');
  if n > 0 then i := i || jsonb_build_object('t', 'طلبات مطبخ لم تُسلَّم', 'v', n::text, 'money', false); end if;
  return jsonb_build_object('money', exists (select 1 from jsonb_array_elements(i) x where (x->>'money')::boolean), 'items', i,
    'inside', exists (select 1 from hospital.operations where stay_id = y.id and cancelled_at is null and in_at is not null and back_at is null and closed_at is null));
end $$;
revoke all on function hospital.exit_open(uuid) from public, anon, authenticated;
-- grant-decision: hospital.exit_open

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
$b$)) v(k, f, a, b) order by k loop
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
