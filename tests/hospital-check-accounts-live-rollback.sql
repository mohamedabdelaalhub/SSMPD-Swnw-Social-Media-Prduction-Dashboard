-- LIVE dry-run of the gate and account files of the hospital's check: 20270104425000 (choices, all off), 470000 (the exit permit), 480000 (files that owe), 485000 (the rule of the
-- days), 490000 (day case), 500000 (receipts), and their rollbacks. ONE transaction ending in ROLLBACK: nothing is kept. Invented people and amounts only; nothing touches the clinics' money.
-- Run BEFORE any of the files 20270104425000-505000 is applied. Expected: 13 rows, all PASS.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '110s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _v(k text primary key, v uuid) on commit drop;
create function pg_temp.v(p text) returns uuid language sql as $f$ select v from _v where k = p $f$;
create function pg_temp.say(p_step text, p_ok boolean, p_detail text default '') returns void language sql as $f$ insert into _r(step, ok, detail) values (p_step, coalesce(p_ok, false), left(p_detail, 300)) $f$;
-- one call as an invented person: the answer, or {"_error": "..."}
create function pg_temp.as_(p_who text, p_sql text) returns jsonb language plpgsql as $f$
declare v jsonb; m text; s text; home text := current_user; u text := pg_temp.v('u.' || p_who)::text; begin
  perform set_config('ssmpd.ro', '', true), set_config('ssmpd.ro_ws', '', true), set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u, true), set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v; exception when others then get stacked diagnostics m = message_text, s = returned_sqlstate; v := jsonb_build_object('_error', s || ' ' || left(m, 200)); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true), set_config('request.jwt.claim.role', '', true);
  return coalesce(v, '{}'::jsonb); end $f$;
create function pg_temp.shape() returns table(k text, d text) language sql as $f$
  select 'f ' || p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), '') from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'hospital', 'hospital_bill', 'case_file', 'inpatient', 'lab_rad') and not exists (select 1 from pg_depend x where x.objid = p.oid and x.deptype = 'e')
  union all select 'c ' || a.attrelid::regclass::text || '.' || a.attname, a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace where a.attnum > 0 and not a.attisdropped and c.relkind = 'r' and n.nspname in ('hospital', 'hospital_bill', 'case_file', 'inpatient', 'lab_rad')
  union all select 't ' || t.tgrelid::regclass::text || ' ' || t.tgname, pg_get_triggerdef(t.oid) from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname in ('hospital', 'hospital_bill', 'case_file', 'inpatient', 'lab_rad')
  union all select 'k ' || x.conrelid::regclass::text, string_agg(pg_get_constraintdef(x.oid), ' ; ' order by pg_get_constraintdef(x.oid)) from pg_constraint x join pg_namespace n on n.oid = x.connamespace where n.nspname in ('hospital', 'hospital_bill', 'case_file', 'inpatient', 'lab_rad') group by x.conrelid $f$;
create temp table _shape on commit drop as select * from pg_temp.shape();
-- the number of rows of every table of the hospital, before and after the files (counts only)
create function pg_temp.rows_() returns table(t text, c bigint) language plpgsql as $f$ declare x record; begin
  for x in select c.oid::regclass::text n from pg_class c join pg_namespace s on s.oid = c.relnamespace where c.relkind = 'r' and s.nspname in ('hospital', 'hospital_bill', 'case_file', 'inpatient', 'lab_rad') and c.relname not in ('setting_keys', 'outside_returns') loop
    t := x.n; execute 'select count(*) from ' || x.n into c; return next; end loop; end $f$;
create temp table _rows on commit drop as select * from pg_temp.rows_();
create temp table _psy on commit drop as select md5(pg_get_functiondef('public.psychology_snapshot'::regproc)) h;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from hospital.setting_keys where key = 'kitchen_allergy_doctor') then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
insert into hospital.setting_keys(key, service, label, kind, start, note, sort) values
  ('kitchen_allergy_doctor', 'kitchen', 'طلب إضافي لمريض لديه حساسية أو صنف ممنوع: ينتظر الطبيب المناوب', 'bool', 'false', 'وهي متوقفة تظهر الحساسية بالأحمر فقط', 9150),
  ('op_both_reason', 'operations', 'الجراح أو طبيب التخدير في عمليتين في الوقت نفسه: يلزم سبب مكتوب', 'bool', 'false', 'وهي متوقفة يظهر التعارض فقط', 8690);
alter table case_file.branches add column receipt_second boolean not null default false, add column day_case_stay boolean not null default false;
alter table lab_rad.settings add column range_note_on boolean not null default false;
-- <<< body <<<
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
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if to_regprocedure('case_file.open_after(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
-- the accounts of a branch whose patient left more than 30 days ago and on which something is still open
create function case_file.open_after(p_branch uuid) returns setof uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select a.id from case_file.accounts a join inpatient.stays y on y.id = a.stay_id
    left join lateral (select coalesce(sum(z.received) filter (where z.state = 'paid'), 0) paid, coalesce(bool_or(z.state = 'waiting'), false) ask from case_file.payments z where z.account_id = a.id) z on true
    left join lateral (select coalesce(sum(case when l.state <> 'on' or l.amount is null then 0 when y.payer = 'cash' or l.bearer = 'patient' then l.amount when l.bearer = 'payer' then 0 else l.amount - round(l.amount * a.payer_share / 100, 2) end), 0) due,
        coalesce(bool_or(l.state = 'waiting' or (l.state = 'on' and not l.reversed and l.reverses is null
          and ((l.amount is null and not exists (select 1 from case_file.lines k where k.corrects = l.id and k.state = 'on')) or (l.amount <> 0 and y.payer <> 'cash' and l.bearer not in ('patient', 'payer') and a.payer_share is null)))), false) open
      from case_file.lines l where l.account_id = a.id) l on true
   where a.branch_id = p_branch and y.ended_at <= now() - interval '30 days' and (l.open or z.ask or l.due > z.paid) $$;
revoke all on function case_file.open_after(uuid) from public, anon, authenticated;
-- grant-decision: case_file.open_after

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^case_file\.board$',
       $a$(y.ended_at is null or y.ended_at > now() - interval '30 days')));$a$,
       $b$(y.ended_at is null or y.ended_at > now() - interval '30 days' or a.id in (select case_file.open_after(p_branch)))));$b$)) v(k, f, a, b) order by k loop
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
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if to_regprocedure('case_file.rule_at(uuid, timestamptz)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
-- the rule in force at a moment: what the first change after it replaced; no change since = the rule of now
create function case_file.rule_at(p_branch uuid, p_at timestamptz) returns case_file.branches language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s case_file.branches; h jsonb;
begin
  select * into strict s from case_file.branches where branch_id = p_branch;
  select before into h from case_file.setting_history where branch_id = p_branch and what = 'rules' and at > p_at order by id limit 1;
  if found and h is not null then
    s.day_start := coalesce((h->>'day_start')::time, s.day_start); s.leave_hours := coalesce((h->>'leave_hours')::integer, s.leave_hours);
    s.short_stay := coalesce(h->>'short_stay', s.short_stay); s.before_start := coalesce(h->>'before_start', s.before_start);
  end if;
  return s;
end $$;
revoke all on function case_file.rule_at(uuid, timestamptz) from public, anon, authenticated;
-- grant-decision: case_file.rule_at

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^case_file\.days$',
       $a$  select * into strict s from case_file.branches where branch_id = p_branch;
  a := case_file.day_of(p_branch, p_from);$a$,
       $b$  s := case_file.rule_at(p_branch, case when p_gone then p_to else 'infinity' end);                                                           -- gone: the rule of the day he left
  a := ((p_from at time zone 'Africa/Cairo') - (s.day_start - time '00:00'))::date;$b$),
      (2, '^case_file\.days$',
       $a$z := greatest(a, case_file.day_of(p_branch, p_to));$a$,
       $b$z := greatest(a, ((p_to at time zone 'Africa/Cairo') - (s.day_start - time '00:00'))::date);$b$),
      (3, '^case_file\.days$',
       $a$at := greatest(p_from, case_file.day_starts(p_branch, day));$a$,
       $b$at := greatest(p_from, (day + s.day_start) at time zone 'Africa/Cairo');$b$),
      (4, '^case_file\.days$',
       $a$p_from < case_file.day_starts(p_branch, a) then$a$,
       $b$p_from < (a + s.day_start) at time zone 'Africa/Cairo' then$b$),
      (5, '^case_file\.from_companion$',
       $a$m.from_at < case_file.day_starts(a.branch_id, d.day + 1)$a$,
       $b$m.from_at < ((d.day + 1) + (case_file.rule_at(a.branch_id, coalesce(y.ended_at, 'infinity'))).day_start) at time zone 'Africa/Cairo'$b$)) v(k, f, a, b) order by k loop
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
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if to_regprocedure('case_file.day_case_over(inpatient.stays)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
create function case_file.day_case_over(y inpatient.stays) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select y.kind = 'day_case' and coalesce(y.ended_at, now()) > y.started_at + (select make_interval(mins => day_case_minutes) from inpatient.settings where branch_id = y.branch_id) $$;
revoke all on function case_file.day_case_over(inpatient.stays) from public, anon, authenticated;
-- grant-decision: case_file.day_case_over

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^inpatient\.stay_guard$',
       $a$  if new.ended_at is not null then return new; end if;$a$,
       $b$  if new.ended_at is not null then return new; end if;
  if tg_op = 'UPDATE' and new.kind = 'stay' and old.kind = 'day_case' and (new.branch_id, new.patient_id, new.started_at, new.expected_end) = (old.branch_id, old.patient_id, old.started_at, old.expected_end) then return new; end if;   -- only its name changed: the bed and the times are the same$b$),
      (2, '^case_file\.file_row$',
       $a$'is_test', a.is_test, 'sums',$a$,
       $b$'is_test', a.is_test, 'over', case_file.day_case_over(y), 'may_stay', (select day_case_stay from case_file.branches where branch_id = a.branch_id), 'sums',$b$),
      (3, '^hospital\.exit_open$',
       $a$      if (s->>'waiting')::int > 0 then$a$,
       $b$      if case_file.day_case_over(y) and (select day_case_stay from case_file.branches where branch_id = y.branch_id) then i := i || jsonb_build_object('t', 'حالة نهارية تجاوزت مدتها', 'v', 'لم تُحوَّل إلى إقامة', 'money', false); end if;
      if (s->>'waiting')::int > 0 then$b$),
      (4, '^public\.case_file_act$',
       $a$  elsif p_action = 'companion' then
$a$,
       $b$  elsif p_action = 'to_stay' then                                            -- a day case past its limit: its days are counted from the entry
    t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب التحويل');
    if not (select day_case_stay from case_file.branches where branch_id = p_branch) then raise exception 'تحويل الحالة النهارية إلى إقامة غير مفعّل في هذا المستشفى'; end if;
    if not case_file.day_case_over(y) then raise exception 'تُحوَّل الحالة النهارية إلى إقامة بعد تجاوز مدتها فقط'; end if;
    update inpatient.stays set kind = 'stay' where id = y.id;
    perform inpatient.log(p_branch, me, 'to_stay', y.id::text, null, jsonb_build_object('kind', 'day_case'), jsonb_build_object('kind', 'stay'), t);
    perform case_file.log(a, me, 'to_stay', jsonb_build_object('kind', 'day_case'), jsonb_build_object('kind', 'stay'), t);
    perform case_file.sync(a.id);

  elsif p_action = 'companion' then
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
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.case_file_act$',
       $a$t := hospital.need(p->>'receipt', 1, 60, 'اكتب رقم الإيصال');
      if exists (select 1 from case_file.payments$a$,
       $b$t := hospital.need(p->>'receipt', 1, 60, 'اكتب رقم الإيصال');
      if v <> z.amount and (p->>'differs') is distinct from 'true' then raise exception 'المبلغ المستلم غير المطلوب (%). راجع الرقم، أو أكّد أنه صحيح', to_char(z.amount, 'FM999,999,990.##'); end if;
      if exists (select 1 from case_file.payments$b$),
      (2, '^public\.case_file_act$',
       $a$      t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإلغاء');
      update case_file.payments set state = 'cancelled'$a$,
       $b$      if p_action = 'void' and z.received_by = me and (select receipt_second from case_file.branches where branch_id = p_branch) then raise exception 'يلغي الإيصال شخص غير من سجّله' using errcode = '42501'; end if;
      t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإلغاء');
      update case_file.payments set state = 'cancelled'$b$),
      (3, '^public\.hospital_kitchen_act$',
       $a$      update hospital.charges set paid_at = now(), paid_by = me, receipt_no = t where service = 'kitchen' and source = o.id::text and paid_at is null;$a$,
       $b$      if exists (select 1 from hospital.charges c where c.branch_id = p_branch and c.paid_at is not null and c.receipt_no = t and c.stay_id is distinct from o.stay_id) then raise exception 'رقم الإيصال مسجل لمريض آخر'; end if;
      update hospital.charges set paid_at = now(), paid_by = me, receipt_no = t where service = 'kitchen' and source = o.id::text and paid_at is null;$b$)) v(k, f, a, b) order by k loop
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
select pg_temp.say('the files add no row and change no count in the hospital''s tables', not exists (select * from _rows except select * from pg_temp.rows_()), (select count(*) || ' tables' from _rows));
select pg_temp.say('the live psychology list is not touched', (select h from _psy) = md5(pg_get_functiondef('public.psychology_snapshot'::regproc)));
create function pg_temp.z() returns uuid language sql as $f$ select 'b0000000-0000-4000-8000-000000000002'::uuid $f$;
-- one action of a hospital screen, as an invented person
create function pg_temp.do_(p_who text, p_fn text, p_action text, p jsonb) returns jsonb language sql as $f$ select pg_temp.as_(p_who, format('select to_jsonb(public.%I(%L, %L, %L))', p_fn, pg_temp.z(), p_action, p)) $f$;
create function pg_temp.duty(p_who text, variadic p_duties text[]) returns void language sql as $f$ insert into hospital.assignments(branch_id, duty, admin_id, given_by) select pg_temp.z(), d, pg_temp.v('a.' || p_who), pg_temp.v('a.boss') from unnest(p_duties) d $f$;
create function pg_temp.local_(t timestamptz) returns text language sql as $f$ select to_char(t at time zone 'Africa/Cairo', 'YYYY-MM-DD"T"HH24:MI') $f$;
-- an invented patient, and a stay on a free bed
create function pg_temp.patient(p_key text, p_name text, p_age int, p_sex text) returns uuid language plpgsql as $f$ declare i uuid; begin
  insert into public.patients(full_name, phone, age, gender, branch_id, created_by) values (p_name, '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), coalesce(p_age, 30), coalesce(p_sex, 'male'), pg_temp.z(), pg_temp.v('a.boss')) returning id into i;
  if p_age is null then execute 'set local session_replication_role = replica'; update public.patients set age = null, gender = null where id = i; execute 'set local session_replication_role = origin'; end if;   -- an old file without an age
  insert into _v values ('p.' || p_key, i); return i; end $f$;
create function pg_temp.admit(p_key text, p_from interval, p_kind text default 'stay', p_payer text default 'cash') returns uuid language plpgsql as $f$ declare i uuid; bed int; begin
  select d.id into bed from inpatient.beds d join inpatient.units u on u.id = d.unit_id where d.branch_id = pg_temp.z() and d.active and u.counted and d.kind = 'normal' and not exists (select 1 from inpatient.cleanings c where c.bed_id = d.id and c.ended_at is null)
    and not exists (select 1 from inpatient.stay_beds s where s.bed_id = d.id and s.ended_at is null) and not exists (select 1 from inpatient.bookings b where b.bed_id = d.id and inpatient.live(b)) order by d.id limit 1;
  insert into inpatient.stays(branch_id, patient_id, kind, started_at, expected_end, doctor, source, payer, order_reviewed, is_test, created_by) values (pg_temp.z(), pg_temp.v('p.' || p_key), p_kind, now() - p_from, case when p_kind = 'day_case' then now() - p_from else now() end + interval '5 hours', 'د. تجربة', 'direct', p_payer, true, true, pg_temp.v('a.boss')) returning id into i;
  insert into inpatient.stay_beds(branch_id, stay_id, bed_id, started_at, created_by) values (pg_temp.z(), i, bed, now() - p_from, pg_temp.v('a.boss')); insert into _v values ('s.' || p_key, i); return i; end $f$;
do $t$
declare x record; u uuid; a uuid; z uuid := pg_temp.z(); j jsonb; k jsonb; b jsonb; s text; at text := 'people'; res jsonb := '[]'; home text := current_user; item int; cls text; acc uuid; acc2 uuid; acc3 uuid; due numeric; pay uuid; r jsonb; pr uuid; pno text; n1 int; n2 int;
begin
  begin
  for x in select * from (values ('boss', 'super_admin', 'مالك تجربة وهمي'), ('office', 'reception', 'مكتب دخول وهمي'), ('guard', 'reception', 'أمن تجربة وهمي'), ('acc', 'reception', 'حسابات مرضى وهمي'), ('cash', 'reception', 'خزنة تجربة أول'), ('cash2', 'reception', 'خزنة تجربة ثان')) q(k, r, nm) loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'hacc-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'hacc-' || left(u::text, 8) || '@invalid.test', x.nm, x.r, true) returning id into a;
    insert into _v values ('u.' || x.k, u), ('a.' || x.k, a);
  end loop;
  insert into public.admin_branches(admin_id, branch_id) select q.v, z from _v q where q.k like 'a.%' on conflict do nothing;
    at := 'services'; perform pg_temp.patient('one', 'مريض تجربة أول', 30, 'male'), pg_temp.patient('old', 'مريض تجربة قديم', 40, 'male'), pg_temp.patient('day', 'مريض تجربة نهاري', 50, 'male'), pg_temp.patient('off', 'مريض تجربة رابع', 60, 'male');
    update hospital.branches set support_on = true, setup_mode = true where branch_id = z; update inpatient.settings set inpatient_on = true where branch_id = z; update hospital_bill.branches set bill_on = false where branch_id = z; update case_file.branches set case_on = false where branch_id = z;
    insert into hospital.branch_services(branch_id, service, is_on, on_at, changed_by) values (z, 'security', true, now(), pg_temp.v('a.boss')) on conflict (branch_id, service) do update set is_on = true;
    perform pg_temp.duty('office', 'admission_office'), pg_temp.duty('guard', 'guard'), pg_temp.duty('acc', 'patient_accounts'), pg_temp.duty('cash', 'hospital_cash'), pg_temp.duty('cash2', 'hospital_cash');
    perform pg_temp.admit('off', interval '2 hours'); j := pg_temp.do_('office', 'hospital_security_act', 'exit_permit', jsonb_build_object('stay_id', pg_temp.v('s.off'), 'cleared', false, 'reason', 'سبب تجربة')); insert into hospital.hotel_items(branch_id, name, kind, unit, diets) values (z, 'صنف تجربة وهمي', 'food', 'قطعة', array['normal']) returning id into item;
    insert into hospital.hotel_orders(branch_id, stay_id, place, who, item_id, name, qty, payer, state, is_test, created_by) values (z, pg_temp.v('s.off'), 'غرفة تجربة', 'companion', item, 'صنف تجربة وهمي', 1, 'service', 'open', true, pg_temp.v('a.boss')); k := pg_temp.do_('office', 'hospital_security_act', 'exit_permit', jsonb_build_object('stay_id', pg_temp.v('s.off'), 'cleared', false, 'reason', 'سبب تجربة'));
  res := res || jsonb_build_array(jsonb_build_array('patients'' accounts off: no permit, and nothing kept as cleared, without the word «تمت»', coalesce(j->>'_error' like '%المخالصة المالية%' and k->>'_error' like '%المخالصة المالية%' and not exists (select 1 from hospital.patient_permits where stay_id = pg_temp.v('s.off')), false), left(coalesce(k->>'_error', 'issued'), 300)));
    j := pg_temp.do_('office', 'hospital_security_act', 'exit_permit', jsonb_build_object('stay_id', pg_temp.v('s.off'), 'cleared', true)); k := pg_temp.do_('office', 'hospital_security_act', 'exit_permit', jsonb_build_object('stay_id', pg_temp.v('s.off'), 'cleared', true, 'reason', 'سبب تجربة'));
  res := res || jsonb_build_array(jsonb_build_array('something else open needs a written reason, which stays with the permit', coalesce(j->>'_error' like '%اكتب سبب الخروج%' and not k ? '_error' and (select cleared and reason = 'سبب تجربة' and jsonb_array_length(open_items) = 1 from hospital.patient_permits where stay_id = pg_temp.v('s.off')), false), left(coalesce(j->>'_error', 'issued') || ' / ' || coalesce(k->>'_error', 'issued'), 300)));
    at := 'accounts on'; update case_file.branches set case_on = true, on_since = now() - interval '60 days', day_start = '12:00', leave_hours = 24, short_stay = 'one', before_start = 'join' where branch_id = z;
    b := pg_temp.do_('boss', 'case_file_setup_act', 'class', '{"name": "درجة تجربة وهمية", "stay": "300", "companion": "60", "day_case": "150"}'); if b ? '_error' then raise exception '%', b->>'_error'; end if; select e->>'id' into cls from jsonb_array_elements(b->'classes') e where e->>'name' = 'درجة تجربة وهمية';
    for x in select id from inpatient.units where branch_id = z and counted loop perform pg_temp.do_('boss', 'case_file_setup_act', 'place', jsonb_build_object('unit_id', x.id::text, 'class_id', cls)); end loop;
    perform pg_temp.admit('one', interval '3 hours'); j := pg_temp.do_('office', 'hospital_security_act', 'exit_permit', jsonb_build_object('stay_id', pg_temp.v('s.one'), 'cleared', true, 'reason', 'يسدد غدًا'));
  res := res || jsonb_build_array(jsonb_build_array('nobody leaves with money unpaid, whatever is typed', coalesce(j->>'_error' like '%حساب المريض مفتوح%' and not exists (select 1 from hospital.patient_permits where stay_id = pg_temp.v('s.one')), false), left(coalesce(j->>'_error', 'issued'), 300)));
    at := 'payment'; perform case_file.sync_branch(z); select id into acc from case_file.accounts where stay_id = pg_temp.v('s.one'); select (case_file.sums(c)->>'left')::numeric into due from case_file.accounts c where c.id = acc;
    j := pg_temp.do_('acc', 'case_file_act', 'ask', jsonb_build_object('account', acc, 'amount', due::text, 'told', 'patient')); if j ? '_error' then raise exception '%', j->>'_error'; end if; select id into pay from case_file.payments where account_id = acc and state = 'waiting'; r := jsonb_build_object('account', acc, 'payment', pay, 'method', 'cash', 'receipt', 'ZZ-1');
    j := pg_temp.do_('cash', 'case_file_act', 'receive', r || jsonb_build_object('received', (due * 100)::text)); k := pg_temp.do_('cash', 'case_file_act', 'receive', r || jsonb_build_object('received', due::text));
  res := res || jsonb_build_array(jsonb_build_array('an amount that is not the asked one is confirmed first', coalesce(j->>'_error' like '%غير المطلوب%' and not k ? '_error', false), left(coalesce(j->>'_error', 'accepted') || ' / ' || coalesce(k->>'_error', 'received'), 300)));
    at := 'void'; update case_file.branches set receipt_second = true where branch_id = z; j := pg_temp.do_('cash', 'case_file_act', 'void', jsonb_build_object('account', acc, 'payment', pay, 'reason', 'رقم خطأ')); update case_file.branches set receipt_second = false where branch_id = z; k := pg_temp.do_('cash', 'case_file_act', 'void', jsonb_build_object('account', acc, 'payment', pay, 'reason', 'رقم خطأ'));
  res := res || jsonb_build_array(jsonb_build_array('the one who recorded a receipt cancels it as today; only another person when the hospital chose it', coalesce(j->>'_error' like '%شخص غير من سجّله%' and not k ? '_error', false), left(coalesce(j->>'_error', 'cancelled') || ' / ' || coalesce(k->>'_error', 'cancelled'), 300)));
    j := pg_temp.do_('acc', 'case_file_act', 'ask', jsonb_build_object('account', acc, 'amount', due::text, 'told', 'patient')); select id into pay from case_file.payments where account_id = acc and state = 'waiting'; j := pg_temp.do_('cash', 'case_file_act', 'receive', jsonb_build_object('account', acc, 'payment', pay, 'method', 'cash', 'receipt', 'ZZ-2', 'received', due::text)); if j ? '_error' then raise exception '%', j->>'_error'; end if;
    at := 'permit'; j := pg_temp.do_('office', 'hospital_security_act', 'exit_permit', jsonb_build_object('stay_id', pg_temp.v('s.one'), 'cleared', true)); if j ? '_error' then raise exception '%', j->>'_error'; end if; select q.id, q.no into pr, pno from hospital.patient_permits q where q.stay_id = pg_temp.v('s.one') and q.state = 'issued';
    insert into case_file.lines(branch_id, account_id, source, ref, grp, name, qty, unit_price, amount, bearer, at, by_id) values (z, acc, 'operation', 'zz-1', 'theatre', 'بند تجربة', 1, 70, 70, 'patient', now(), pg_temp.v('a.acc')); j := pg_temp.do_('guard', 'hospital_security_act', 'exit_check', jsonb_build_object('permit_id', pr, 'no', pno, 'match', true));
  res := res || jsonb_build_array(jsonb_build_array('paid: the permit is issued; something added after it stops the gate', coalesce(j->>'_error' like '%تغيّر حساب المريض%' and (select ended_at is null from inpatient.stays where id = pg_temp.v('s.one')), false), left(coalesce(j->>'_error', 'left'), 300)));
    at := 'old file'; perform pg_temp.admit('old', interval '45 days'); perform case_file.sync_branch(z); select id into acc2 from case_file.accounts where stay_id = pg_temp.v('s.old');
    execute 'set local session_replication_role = replica'; update inpatient.stay_beds set ended_at = now() - interval '40 days' where stay_id = pg_temp.v('s.old'); update inpatient.stays set ended_at = now() - interval '40 days', expected_end = now() - interval '40 days' where id = pg_temp.v('s.old'); execute 'set local session_replication_role = origin';
    b := pg_temp.as_('acc', format('select public.case_file(%L)', z));
  res := res || jsonb_build_array(jsonb_build_array('the file of a patient who left owing 40 days ago is still in the list', coalesce(exists (select 1 from case_file.open_after(z) q where q = acc2) and exists (select 1 from jsonb_array_elements(b->'files') e where e->>'id' = acc2::text), false), left(coalesce(b->>'_error', jsonb_array_length(b->'files') || ' files'), 300)));
    at := 'rule'; select count(*) filter (where d.counted) into n1 from inpatient.stays y, lateral case_file.days(z, y.started_at, y.ended_at, true) d where y.id = pg_temp.v('s.old');
    j := pg_temp.do_('boss', 'case_file_setup_act', 'rules', '{"day_start": "12:00", "leave_hours": "72", "short_stay": "one", "before_start": "join", "alert_percent": "80"}'); if j ? '_error' then raise exception '%', j->>'_error'; end if; select count(*) filter (where d.counted) into n2 from inpatient.stays y, lateral case_file.days(z, y.started_at, y.ended_at, true) d where y.id = pg_temp.v('s.old');
  res := res || jsonb_build_array(jsonb_build_array('a new rule for the days does not change a patient who has left', coalesce(n1 = n2 and n1 > 0, false), left(n1 || ' = ' || n2, 300)));
    at := 'day case'; perform pg_temp.admit('day', interval '20 hours', 'day_case'); perform case_file.sync_branch(z); select id into acc3 from case_file.accounts where stay_id = pg_temp.v('s.day'); s := 'سبب تجربة';
    j := pg_temp.do_('acc', 'case_file_act', 'to_stay', jsonb_build_object('account', acc3, 'reason', s)); select case_file.file_row(c) into b from case_file.accounts c where c.id = acc3; update case_file.branches set day_case_stay = true where branch_id = z; k := pg_temp.do_('acc', 'case_file_act', 'to_stay', jsonb_build_object('account', acc3, 'reason', s));
  res := res || jsonb_build_array(jsonb_build_array('a day case past its limit is marked; it becomes a stay only when the hospital chose it', coalesce((b->>'over')::boolean and j->>'_error' like '%غير مفعّل%' and not k ? '_error' and (select kind from inpatient.stays where id = pg_temp.v('s.day')) = 'stay', false), left(coalesce(j->>'_error', 'turned') || ' / ' || coalesce(k->>'_error', 'turned'), 300)));
    at := 'bill'; select (case_file.sums(c)->>'left')::numeric into due from case_file.accounts c where c.id = acc3; insert into case_file.payments(branch_id, account_id, amount, told, state, asked_by, received, method, receipt_no, received_by, received_at) values (z, acc3, due, 'patient', 'paid', pg_temp.v('a.acc'), due, 'cash', 'ZZ-3', pg_temp.v('a.cash'), now());
    update hospital_bill.branches set bill_on = true where branch_id = z; j := pg_temp.do_('office', 'hospital_security_act', 'exit_permit', jsonb_build_object('stay_id', pg_temp.v('s.day'), 'cleared', true, 'reason', s));
  res := res || jsonb_build_array(jsonb_build_array('where the final bill is on, the admission office issues no permit, also for a paid account', coalesce(j->>'_error' like '%تصدره حسابات المرضى%' and not exists (select 1 from hospital.patient_permits where stay_id = pg_temp.v('s.day')), false), left(coalesce(j->>'_error', 'issued'), 300)));
    raise exception using errcode = 'ZZ001';   -- everything of the trial goes back here; the answers stay
  exception when sqlstate 'ZZ001' then null;
    when others then get stacked diagnostics s = pg_exception_context; res := res || jsonb_build_array(jsonb_build_array('STOPPED at ' || at, false, left(sqlerrm || ' | ' || s, 500)));
  end;
  perform set_config('role', home, true), set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  insert into _r(step, ok, detail) select e->>0, (e->>1)::boolean, e->>2 from jsonb_array_elements(res) e;
end $t$;
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.case_file_act$',
       $a$t := hospital.need(p->>'receipt', 1, 60, 'اكتب رقم الإيصال');
      if exists (select 1 from case_file.payments$a$,
       $b$t := hospital.need(p->>'receipt', 1, 60, 'اكتب رقم الإيصال');
      if v <> z.amount and (p->>'differs') is distinct from 'true' then raise exception 'المبلغ المستلم غير المطلوب (%). راجع الرقم، أو أكّد أنه صحيح', to_char(z.amount, 'FM999,999,990.##'); end if;
      if exists (select 1 from case_file.payments$b$),
      (2, '^public\.case_file_act$',
       $a$      t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإلغاء');
      update case_file.payments set state = 'cancelled'$a$,
       $b$      if p_action = 'void' and z.received_by = me and (select receipt_second from case_file.branches where branch_id = p_branch) then raise exception 'يلغي الإيصال شخص غير من سجّله' using errcode = '42501'; end if;
      t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإلغاء');
      update case_file.payments set state = 'cancelled'$b$),
      (3, '^public\.hospital_kitchen_act$',
       $a$      update hospital.charges set paid_at = now(), paid_by = me, receipt_no = t where service = 'kitchen' and source = o.id::text and paid_at is null;$a$,
       $b$      if exists (select 1 from hospital.charges c where c.branch_id = p_branch and c.paid_at is not null and c.receipt_no = t and c.stay_id is distinct from o.stay_id) then raise exception 'رقم الإيصال مسجل لمريض آخر'; end if;
      update hospital.charges set paid_at = now(), paid_by = me, receipt_no = t where service = 'kitchen' and source = o.id::text and paid_at is null;$b$)) v(k, f, a, b) order by k desc loop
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
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^inpatient\.stay_guard$',
       $a$  if new.ended_at is not null then return new; end if;$a$,
       $b$  if new.ended_at is not null then return new; end if;
  if tg_op = 'UPDATE' and new.kind = 'stay' and old.kind = 'day_case' and (new.branch_id, new.patient_id, new.started_at, new.expected_end) = (old.branch_id, old.patient_id, old.started_at, old.expected_end) then return new; end if;   -- only its name changed: the bed and the times are the same$b$),
      (2, '^case_file\.file_row$',
       $a$'is_test', a.is_test, 'sums',$a$,
       $b$'is_test', a.is_test, 'over', case_file.day_case_over(y), 'may_stay', (select day_case_stay from case_file.branches where branch_id = a.branch_id), 'sums',$b$),
      (3, '^hospital\.exit_open$',
       $a$      if (s->>'waiting')::int > 0 then$a$,
       $b$      if case_file.day_case_over(y) and (select day_case_stay from case_file.branches where branch_id = y.branch_id) then i := i || jsonb_build_object('t', 'حالة نهارية تجاوزت مدتها', 'v', 'لم تُحوَّل إلى إقامة', 'money', false); end if;
      if (s->>'waiting')::int > 0 then$b$),
      (4, '^public\.case_file_act$',
       $a$  elsif p_action = 'companion' then
$a$,
       $b$  elsif p_action = 'to_stay' then                                            -- a day case past its limit: its days are counted from the entry
    t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب التحويل');
    if not (select day_case_stay from case_file.branches where branch_id = p_branch) then raise exception 'تحويل الحالة النهارية إلى إقامة غير مفعّل في هذا المستشفى'; end if;
    if not case_file.day_case_over(y) then raise exception 'تُحوَّل الحالة النهارية إلى إقامة بعد تجاوز مدتها فقط'; end if;
    update inpatient.stays set kind = 'stay' where id = y.id;
    perform inpatient.log(p_branch, me, 'to_stay', y.id::text, null, jsonb_build_object('kind', 'day_case'), jsonb_build_object('kind', 'stay'), t);
    perform case_file.log(a, me, 'to_stay', jsonb_build_object('kind', 'day_case'), jsonb_build_object('kind', 'stay'), t);
    perform case_file.sync(a.id);

  elsif p_action = 'companion' then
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

drop function case_file.day_case_over(inpatient.stays);
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^case_file\.days$',
       $a$  select * into strict s from case_file.branches where branch_id = p_branch;
  a := case_file.day_of(p_branch, p_from);$a$,
       $b$  s := case_file.rule_at(p_branch, case when p_gone then p_to else 'infinity' end);                                                           -- gone: the rule of the day he left
  a := ((p_from at time zone 'Africa/Cairo') - (s.day_start - time '00:00'))::date;$b$),
      (2, '^case_file\.days$',
       $a$z := greatest(a, case_file.day_of(p_branch, p_to));$a$,
       $b$z := greatest(a, ((p_to at time zone 'Africa/Cairo') - (s.day_start - time '00:00'))::date);$b$),
      (3, '^case_file\.days$',
       $a$at := greatest(p_from, case_file.day_starts(p_branch, day));$a$,
       $b$at := greatest(p_from, (day + s.day_start) at time zone 'Africa/Cairo');$b$),
      (4, '^case_file\.days$',
       $a$p_from < case_file.day_starts(p_branch, a) then$a$,
       $b$p_from < (a + s.day_start) at time zone 'Africa/Cairo' then$b$),
      (5, '^case_file\.from_companion$',
       $a$m.from_at < case_file.day_starts(a.branch_id, d.day + 1)$a$,
       $b$m.from_at < ((d.day + 1) + (case_file.rule_at(a.branch_id, coalesce(y.ended_at, 'infinity'))).day_start) at time zone 'Africa/Cairo'$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;

drop function case_file.rule_at(uuid, timestamptz);
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^case_file\.board$',
       $a$(y.ended_at is null or y.ended_at > now() - interval '30 days')));$a$,
       $b$(y.ended_at is null or y.ended_at > now() - interval '30 days' or a.id in (select case_file.open_after(p_branch)))));$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;

drop function case_file.open_after(uuid);
-- <<< rollback <<<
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
-- >>> rollback >>>
set local lock_timeout = '5s';
alter table case_file.branches drop column receipt_second, drop column day_case_stay;
alter table lab_rad.settings drop column range_note_on;
delete from hospital.setting_history where key in ('kitchen_allergy_doctor', 'op_both_reason');
delete from hospital.settings where key in ('kitchen_allergy_doctor', 'op_both_reason');
delete from hospital.setting_keys where key in ('kitchen_allergy_doctor', 'op_both_reason');
-- <<< rollback <<<
select pg_temp.say('the rollbacks give back every function, column, trigger, check and grant', not exists ((select * from _shape except select * from pg_temp.shape()) union all (select * from pg_temp.shape() except select * from _shape)), (select count(*) || ' objects' from _shape));
select lpad(n::text, 2, '0') as n, case when ok then 'PASS' else 'FAIL' end as result, step, detail from _r order by _r.n;
rollback;
