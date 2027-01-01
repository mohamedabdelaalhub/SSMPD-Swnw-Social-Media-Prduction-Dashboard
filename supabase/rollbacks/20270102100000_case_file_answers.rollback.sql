-- Rollback of 20270102100000_case_file_answers: the nine functions are again as in 20261231100000, 20261231110000 and 20261231300000, and the two settings go. Run it before the rollbacks of those files.
-- No line is deleted: the next reading of an account puts opposite lines where the old rules say something else. It refuses while an account has more than one companion now: the old rule cannot hold them.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('case_file.orders_of(case_file.accounts)') is null then raise exception 'هذا الملف غير مطبَّق'; end if;
  if exists (select 1 from case_file.companions where to_at is null group by account_id having count(*) > 1) then raise exception 'يوجد حساب عليه أكثر من مرافق الآن: سجّل خروجهم أولًا'; end if;
end $$;
-- >>> pins >>>
do $$ declare r record; begin
  for r in select * from (values
    ('case_file.from_days(case_file.accounts)', '701b0e39fa9c4f8367b7644e7ed84fb6'),
    ('case_file.from_companion(case_file.accounts)', '518b79c52f7b293da3faf79a90fdfdd0'),
    ('case_file.from_orders(case_file.accounts, text)', 'c37001de539e86678dfc80009ef07cf3'),
    ('case_file.sync(uuid)', '46f045fb92f431b8e3c0adb415ed0646'),
    ('case_file.one(case_file.accounts)', '5d40e80e624b99d12cbbadd6d7bcb53f'),
    ('public.case_file_act(uuid, text, jsonb)', 'dcc4ab88de224c146cb8e3671a598c10'),
    ('case_file.head(uuid)', '58780062fd0f9d2b8160fe461853df0b'),
    ('case_file.setup_board(uuid)', 'e445a9fa416f2ea7465cc647e6122f7e'),
    ('public.case_file_setup_act(uuid, text, jsonb)', '0d2ae904015bfc0f18cdff38c08ae36f')
  ) x(f, h) loop
    if to_regprocedure(r.f) is null or (select md5(prosrc) from pg_proc where oid = to_regprocedure(r.f)) <> r.h then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع — لم يُرجَع عن أي شيء', r.f; end if;
  end loop;
end $$;
-- <<< pins <<<

create or replace function case_file.from_days(a case_file.accounts) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select 'day_case', 'stay', 'حالة نهارية', y.procedure_name, 1::numeric, case_file.price_at(c.id, 'day_case', y.started_at), y.started_at, null::uuid, 'coverage', c.id
    from inpatient.stays y cross join lateral (select case_file.class_at(y.id, y.started_at) id) c where y.id = a.stay_id and y.kind = 'day_case'
  union all
  select d.day::text, 'stay', 'يوم إقامة', '', 1, case_file.price_at(c.id, 'stay', d.at), d.at, null, 'coverage', c.id
    from inpatient.stays y cross join lateral case_file.days(a.branch_id, y.started_at, coalesce(y.ended_at, now()), y.ended_at is not null) d cross join lateral (select case_file.class_at(y.id, d.at) id) c
   where y.id = a.stay_id and y.kind = 'stay' and d.counted $$;
create or replace function case_file.from_companion(a case_file.accounts) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select distinct on (d.day) d.day::text, 'companion', 'مرافق', 'الإقامة والوجبات الأساسية', 1::numeric, case_file.price_at(c.id, 'companion', greatest(d.at, m.from_at)), greatest(d.at, m.from_at), m.by_id, m.bearer, c.id
    from case_file.companions m join inpatient.stays y on y.id = a.stay_id cross join lateral case_file.days(a.branch_id, y.started_at, coalesce(y.ended_at, now()), y.ended_at is not null) d
    cross join lateral (select case_file.class_at(y.id, greatest(d.at, m.from_at)) id) c
   where m.account_id = a.id and d.counted and m.from_at < case_file.day_starts(a.branch_id, d.day + 1) and coalesce(m.to_at, 'infinity') > d.at and m.from_at <= now() order by d.day, m.from_at $$;
create or replace function case_file.from_orders(a case_file.accounts, p_kind text) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select o.id::text, p_kind, t.name, o.doctor, 1::numeric, null::numeric, o.created_at, o.created_by, 'coverage', null::integer
    from lab_rad.orders o join lab_rad.tests t on t.id = o.test_id join inpatient.stays y on y.id = a.stay_id
   where o.branch_id = a.branch_id and o.patient_id = a.patient_id and o.source <> 'clinics' and o.status <> 'closed' and (t.kind = 'lab') = (p_kind = 'lab')
     and o.created_at >= y.started_at and (y.ended_at is null or o.created_at <= y.ended_at) $$;
create or replace function case_file.sync(p_account uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; s text; l record; op record;
begin
  select * into strict a from case_file.accounts where id = p_account for update;
  foreach s in array array['day', 'companion', 'kitchen', 'supplies', 'lab', 'radiology'] loop
    for l in select x.id from case_file.lines x where x.account_id = a.id and x.source = s and x.reverses is null and not x.reversed and not exists (select 1 from case_file.from_source(a, s) d where d.ref = x.ref) order by x.id loop
      perform case_file.withdraw(a, l.id, null, case s when 'day' then 'تغيّر حساب الأيام' when 'companion' then 'تغيّرت مدة المرافق أو حساب الأيام' else 'أُلغي من مصدره' end);
    end loop;
    insert into case_file.lines(branch_id, account_id, source, ref, grp, name, detail, qty, unit_price, amount, class_id, bearer, at, by_id)
      select a.branch_id, a.id, s, d.ref, d.grp, d.name, d.detail, d.qty, d.unit_price, round(d.qty * d.unit_price, 2), d.class_id, d.bearer, d.at, d.by_id from case_file.from_source(a, s) d order by d.at, d.ref
      on conflict (account_id, source, ref) where reverses is null and not reversed and ref is not null do nothing;
    -- a price that came later: only a line that has none, and that accounts did not price by a correction
    for l in update case_file.lines x set unit_price = d.unit_price, amount = round(x.qty * d.unit_price, 2), class_id = coalesce(x.class_id, d.class_id) from case_file.from_source(a, s) d
      where x.account_id = a.id and x.source = s and x.ref = d.ref and x.reverses is null and not x.reversed and x.amount is null and d.unit_price is not null
        and not exists (select 1 from case_file.lines k where k.corrects = x.id and k.state <> 'refused') returning x.name, x.amount loop
      perform case_file.log(a, null, 'priced', null, jsonb_build_object('name', l.name, 'amount', l.amount));
    end loop;
  end loop;
  -- the closed operations of the stay: each ready row once, through the one door
  for op in select x.* from case_file.from_operations(a) with ordinality x(ref, grp, name, detail, qty, unit_price, at, by_id, bearer, class_id, n)
      where not exists (select 1 from case_file.lines k where k.account_id = a.id and k.source = 'operation' and k.ref = x.ref and k.reverses is null and not k.reversed) order by x.n loop
    perform case_file.operation_line(a.stay_id, op.ref, op.name, op.grp, op.qty, null, op.at, op.by_id);
  end loop;
end $$;
create or replace function case_file.one(a case_file.accounts) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with x as (select l.*, q.payer, q.patient from case_file.lines l left join case_file.parts(a) q on q.id = l.id where l.account_id = a.id)
  select case_file.file_row(a) || jsonb_build_object('doctor', y.doctor, 'source', y.source, 'source_name', y.source_name, 'procedure', y.procedure_name,
    'groups', (select coalesce(jsonb_agg(jsonb_build_object('grp', g.grp, 'total', g.t, 'payer', g.e, 'patient', g.p, 'unsplit', g.u, 'n', g.n)), '[]') from (select grp, sum(amount) filter (where state = 'on') t, coalesce(sum(payer), 0) e, coalesce(sum(patient), 0) p, bool_or(state = 'on' and amount is not null and payer is null) u, count(*) n from x group by grp) g),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'grp', x.grp, 'source', x.source, 'ref', case when x.source = 'companion' or (x.source = 'day' and x.ref <> 'day_case') then x.ref end, 'name', x.name, 'detail', x.detail, 'qty', x.qty, 'unit_price', x.unit_price, 'amount', x.amount, 'payer', x.payer, 'patient', x.patient,
        'class', (select name from case_file.classes where id = x.class_id), 'bearer', x.bearer, 'state', x.state, 'reversed', x.reversed, 'reverses', x.reverses, 'corrects', x.corrects, 'at', x.at, 'by', hospital.who(x.by_id), 'mine', x.by_id = public.my_admin_id(), 'reason', x.reason,
        'decided_by', hospital.who(x.decided_by), 'decided_at', x.decided_at, 'decide_note', x.decide_note) order by x.at, x.id), '[]') from x),
    'day_list', case when y.kind = 'stay' then (select jsonb_agg(jsonb_build_object('day', d.day, 'counted', d.counted, 'why', d.why) order by d.day) from case_file.days(a.branch_id, y.started_at, coalesce(y.ended_at, now()), y.ended_at is not null) d) else '[]' end,
    'companions', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'bearer', m.bearer, 'from', m.from_at, 'to', m.to_at, 'by', hospital.who(m.by_id)) order by m.from_at), '[]') from case_file.companions m where m.account_id = a.id),
    'payments', (select coalesce(jsonb_agg(case_file.pay_row(z) order by z.asked_at desc), '[]') from case_file.payments z where z.account_id = a.id),
    'reviews', (select coalesce(jsonb_agg(jsonb_build_object('day', r.day, 'action', r.action, 'told', r.told, 'told_at', r.told_at, 'note', r.note, 'by', hospital.who(r.by_id), 'at', r.at) order by r.id desc), '[]') from case_file.reviews r where r.account_id = a.id),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', u.at, 'by', hospital.who(u.actor_id), 'action', u.action, 'before', u.before, 'after', u.after, 'reason', u.reason) order by u.id desc), '[]') from (select * from case_file.audit where account_id = a.id order by id desc limit 100) u))
    from inpatient.stays y where y.id = a.stay_id $$;
create or replace function public.case_file_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; a case_file.accounts; y inpatient.stays; l case_file.lines; m case_file.companions; z case_file.payments; t text; v numeric; q numeric; f timestamptz; b jsonb; was jsonb;
begin
  me := case_file.access(p_branch, case when p_action in ('receive', 'void') then array['hospital_cash'] else array['patient_accounts'] end);
  select * into a from case_file.accounts where id::text = p->>'account' and branch_id = p_branch for update;
  if not found then raise exception 'الملف غير موجود'; end if;
  select * into y from inpatient.stays where id = a.stay_id;
  if p_action <> 'receive' and p_action <> 'void' then perform case_file.sync(a.id); end if;

  if p_action = 'terms' then                                                 -- the payer's percentage, and what it approved: an amount, days, or both
    if y.payer = 'cash' then raise exception 'المريض نقدي: لا توجد جهة لها موافقة'; end if;
    if coalesce(btrim(p->>'share'), '') <> '' then v := round(hospital.num(p->>'share', 0, 100, 'اكتب نسبة الجهة من 0 إلى 100'), 2); end if;
    if coalesce(btrim(p->>'amount'), '') <> '' then q := round(hospital.num(p->>'amount', 0.01, 99999999, 'اكتب مبلغ الموافقة بالأرقام'), 2); end if;
    if coalesce(btrim(p->>'days'), '') <> '' and p->>'days' !~ '^[1-9]\d{0,2}$' then raise exception 'اكتب عدد الأيام من 1 إلى 999'; end if;
    was := jsonb_build_object('share', a.payer_share, 'amount', a.limit_amount, 'days', a.limit_days); b := jsonb_build_object('share', v, 'amount', q, 'days', nullif(p->>'days', '')::int);
    if b = was then raise exception 'لم يتغيّر شيء'; end if;
    if was <> '{"share":null,"amount":null,"days":null}' then t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب التغيير'); else t := left(btrim(coalesce(p->>'reason', '')), 500); end if;
    update case_file.accounts set payer_share = v, limit_amount = q, limit_days = nullif(p->>'days', '')::int where id = a.id returning * into a;
    perform case_file.log(a, me, 'terms', was, b, t);

  elsif p_action = 'companion' then
    t := hospital.need(p->>'name', 2, 120, 'اكتب اسم المرافق'); perform hospital.pick(p->>'bearer', array['patient', 'payer'], 'اختر على حساب من');
    if y.payer = 'cash' and p->>'bearer' = 'payer' then raise exception 'المريض نقدي: المرافق على المريض'; end if;
    if y.ended_at is not null then raise exception 'خرج المريض'; end if;
    if exists (select 1 from case_file.companions where account_id = a.id and to_at is null) then raise exception 'يوجد مرافق على الحساب الآن'; end if;
    f := inpatient.at(p->>'from'); if f > now() + interval '10 minutes' then raise exception 'وقت البداية لم يأت بعد'; end if; f := least(greatest(f, y.started_at), now());
    if exists (select 1 from case_file.companions where account_id = a.id and to_at > f) then raise exception 'يوجد مرافق آخر في هذا الوقت'; end if;
    insert into case_file.companions(branch_id, account_id, name, bearer, from_at, by_id) values (p_branch, a.id, t, p->>'bearer', f, me);
    perform case_file.log(a, me, 'companion', null, jsonb_build_object('name', t, 'from', f, 'bearer', p->>'bearer')); perform case_file.sync(a.id);
  elsif p_action = 'companion_end' then
    select * into m from case_file.companions where account_id = a.id and to_at is null for update; if not found then raise exception 'لا يوجد مرافق الآن'; end if;
    f := inpatient.at(p->>'to'); if f < m.from_at - interval '1 minute' or f > now() + interval '10 minutes' then raise exception 'وقت الخروج يكون بعد البداية وليس في المستقبل'; end if; f := greatest(least(f, now()), m.from_at);
    update case_file.companions set to_at = f, ended_by = me where id = m.id;
    perform case_file.log(a, me, 'companion_end', null, jsonb_build_object('name', m.name, 'to', f)); perform case_file.sync(a.id);

  elsif p_action = 'manual' then                                             -- it waits: another person of the same duty approves it
    t := hospital.need(p->>'name', 2, 200, 'اكتب اسم الخدمة أو الصنف'); perform hospital.pick(p->>'grp', array['stay', 'medical', 'supplies', 'drugs', 'lab', 'radiology', 'theatre', 'doctors', 'companion', 'room', 'other'], 'اختر المجموعة');
    q := hospital.num(p->>'qty', 0.001, 9999, 'اكتب العدد'); v := round(hospital.num(p->>'price', 0, 9999999, 'اكتب السعر. خدمة بلا سعر لا تُسجَّل'), 2);
    perform hospital.pick(p->>'bearer', case when y.payer = 'cash' then array['coverage', 'patient'] else array['coverage', 'patient', 'payer'] end, 'اختر من يتحمله'); perform hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإضافة');
    insert into case_file.lines(branch_id, account_id, source, grp, name, qty, unit_price, amount, bearer, state, at, by_id, reason) values (p_branch, a.id, 'manual', p->>'grp', t, q, v, round(q * v, 2), p->>'bearer', 'waiting', now(), me, btrim(p->>'reason')) returning * into l;
    perform case_file.log(a, me, 'manual', null, jsonb_build_object('name', t, 'amount', l.amount), l.reason);
  elsif p_action in ('correct', 'bearer') then
    select * into l from case_file.lines where id::text = p->>'line' and account_id = a.id for update;
    if not found then raise exception 'البند غير موجود'; end if;
    if l.reversed or l.reverses is not null or l.corrects is not null or l.state <> 'on' then raise exception 'هذا البند لا يُعدَّل'; end if;
    t := hospital.need(p->>'reason', 3, 500, 'اكتب السبب');
    if p_action = 'bearer' then
      if y.payer = 'cash' then raise exception 'المريض نقدي: كل البنود عليه'; end if;
      perform hospital.pick(p->>'bearer', array['coverage', 'patient', 'payer'], 'اختر من يتحمله'); if l.bearer = p->>'bearer' then raise exception 'لم يتغيّر شيء'; end if;
      update case_file.lines set bearer = p->>'bearer' where id = l.id or corrects = l.id;
      perform case_file.log(a, me, 'bearer', jsonb_build_object('name', l.name, 'bearer', l.bearer), jsonb_build_object('name', l.name, 'bearer', p->>'bearer'), t);
    else                                                                     -- the right amount is typed; the new line is the difference
      v := round(hospital.num(p->>'amount', 0, 99999999, 'اكتب المبلغ الصحيح'), 2);
      if exists (select 1 from case_file.lines where corrects = l.id and state = 'waiting') then raise exception 'يوجد تصحيح ينتظر الاعتماد'; end if;
      select coalesce(l.amount, 0) + coalesce(sum(amount), 0) into q from case_file.lines where corrects = l.id and state = 'on';
      if v = q and (l.amount is not null or exists (select 1 from case_file.lines where corrects = l.id and state = 'on')) then raise exception 'لم يتغيّر شيء'; end if;
      insert into case_file.lines(branch_id, account_id, source, grp, name, qty, unit_price, amount, class_id, bearer, state, corrects, at, by_id, reason) values (p_branch, a.id, 'manual', l.grp, 'تصحيح: ' || left(l.name, 180), 1, v - q, v - q, l.class_id, l.bearer, 'waiting', l.id, now(), me, t);
      perform case_file.log(a, me, 'correct', jsonb_build_object('name', l.name, 'amount', case when l.amount is null and q = 0 then null else q end), jsonb_build_object('name', l.name, 'amount', v), t);
    end if;
  elsif p_action = 'decide' then
    select * into l from case_file.lines where id::text = p->>'line' and account_id = a.id for update;
    if not found or l.state <> 'waiting' then raise exception 'البند لا ينتظر الاعتماد'; end if;
    if l.by_id = me then raise exception 'يعتمد البند شخص آخر غير من سجّله' using errcode = '42501'; end if;
    if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر الاعتماد أو الرفض'; end if;
    if (p->>'ok')::boolean then t := left(btrim(coalesce(p->>'note', '')), 500); else t := hospital.need(p->>'note', 3, 500, 'اكتب سبب الرفض'); end if;
    update case_file.lines set state = case when (p->>'ok')::boolean then 'on' else 'refused' end, decided_by = me, decided_at = now(), decide_note = t where id = l.id;
    perform case_file.log(a, me, case when (p->>'ok')::boolean then 'approved' else 'refused' end, null, jsonb_build_object('name', l.name, 'amount', l.amount), t);

  elsif p_action = 'ask' then                                                -- payments: a record only, nothing is posted anywhere
    v := round(hospital.num(p->>'amount', 0.01, 99999999, 'اكتب المبلغ المطلوب'), 2); perform hospital.pick(p->>'told', array['patient', 'companion', 'entity'], 'اختر من أُبلغ');
    if exists (select 1 from case_file.payments where account_id = a.id and state = 'waiting') then raise exception 'يوجد طلب دفعة ينتظر الخزنة'; end if;
    insert into case_file.payments(branch_id, account_id, amount, told, note, asked_by) values (p_branch, a.id, v, p->>'told', left(btrim(coalesce(p->>'note', '')), 500), me);
    perform case_file.log(a, me, 'ask', null, jsonb_build_object('amount', v, 'told', p->>'told'), p->>'note');
  elsif p_action in ('ask_cancel', 'receive', 'void') then
    select * into z from case_file.payments where id::text = p->>'payment' and account_id = a.id for update; if not found then raise exception 'الدفعة غير موجودة'; end if;
    if z.state <> (case p_action when 'void' then 'paid' else 'waiting' end) then raise exception '%', case when z.state = 'paid' then 'سُجِّل إيصال هذه الدفعة من قبل' when z.state = 'cancelled' then 'الدفعة ملغاة' else 'الدفعة لم تُحصَّل بعد' end; end if;
    if p_action = 'receive' then
      v := round(hospital.num(p->>'received', 0.01, 99999999, 'اكتب المبلغ المستلم'), 2); perform hospital.pick(p->>'method', array['cash', 'card', 'transfer'], 'اختر طريقة الدفع'); t := hospital.need(p->>'receipt', 1, 60, 'اكتب رقم الإيصال');
      if exists (select 1 from case_file.payments where branch_id = p_branch and receipt_no = t and state = 'paid') then raise exception 'رقم الإيصال مسجل من قبل'; end if;
      update case_file.payments set state = 'paid', received = v, method = p->>'method', receipt_no = t, received_by = me, received_at = now() where id = z.id;
      perform case_file.log(a, me, 'receive', null, jsonb_build_object('amount', v, 'receipt', t, 'method', p->>'method'));
    else
      t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإلغاء');
      update case_file.payments set state = 'cancelled', cancelled_by = me, cancelled_at = now(), cancel_reason = t where id = z.id;
      perform case_file.log(a, me, p_action, jsonb_build_object('amount', coalesce(z.received, z.amount), 'receipt', z.receipt_no), null, t);
    end if;

  elsif p_action = 'review' then
    perform hospital.pick(p->>'action', array['ok', 'extend', 'payment', 'doctor'], 'اختر الإجراء');
    if p->>'action' = 'extend' and y.payer = 'cash' then raise exception 'المريض نقدي: لا توجد موافقة تُمدَّد'; end if;
    if coalesce(p->>'told', '') <> '' then
      perform hospital.pick(p->>'told', array['patient', 'companion', 'entity'], 'اختر من أُبلغ'); if coalesce(p->>'told_at', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' then raise exception 'اكتب وقت الإبلاغ مثل 09:15'; end if;
      f := inpatient.at(hospital.day(now()) || 'T' || (p->>'told_at')); if f > now() + interval '10 minutes' then raise exception 'وقت الإبلاغ لم يأت بعد'; end if;
    elsif p->>'action' in ('extend', 'payment') then raise exception 'اختر من أُبلغ'; end if;
    insert into case_file.reviews(branch_id, account_id, day, action, told, told_at, note, by_id) values (p_branch, a.id, hospital.day(now()), p->>'action', nullif(p->>'told', ''), f, left(btrim(coalesce(p->>'note', '')), 500), me);
    perform case_file.log(a, me, 'review', null, jsonb_build_object('action', p->>'action', 'told', nullif(p->>'told', '')), p->>'note');
  else raise exception 'إجراء غير معروف';
  end if;
  b := case_file.board(p_branch);
  if (b #>> '{can,accounts}')::boolean then select * into a from case_file.accounts where id = a.id; b := b || jsonb_build_object('file', case_file.one(a)); end if;
  return b;
end $$;
create or replace function case_file.head(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('now', now(), 'today', hospital.day(now()), 'branch', jsonb_build_object('id', l.id, 'name', l.name_ar, 'color', i.color), 'setup_mode', b.setup_mode,
    'me', jsonb_build_object('id', public.my_admin_id(), 'name', hospital.who(public.my_admin_id())),
    'can', jsonb_build_object('accounts', hospital.has_duty(p_branch, array['patient_accounts']), 'cash', hospital.has_duty(p_branch, array['hospital_cash']), 'setup', public.has_role('super_admin')),
    'rules', jsonb_build_object('day_start', to_char(b.day_start, 'HH24:MI'), 'leave_hours', b.leave_hours, 'short_stay', b.short_stay, 'before_start', b.before_start, 'alert_percent', b.alert_percent))
    from case_file.branches b join inpatient.settings i on i.branch_id = b.branch_id join clinic_finance.branch_list l on l.id = b.branch_id where b.branch_id = p_branch $$;
create or replace function case_file.setup_board(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case_file.head(p_branch) || jsonb_build_object(
    'classes', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'active', c.active, 'stay', case_file.price_now(c.id, 'stay'), 'companion', case_file.price_now(c.id, 'companion'), 'day_case', case_file.price_now(c.id, 'day_case')) order by c.id), '[]')
      from case_file.classes c where c.branch_id = p_branch),
    'units', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'name', u.name, 'class_id', (select class_id from case_file.placed where unit_id = u.id),
        'beds', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'class_id', (select class_id from case_file.placed where bed_id = d.id)) order by d.sort, d.id), '[]') from inpatient.beds d where d.unit_id = u.id)) order by u.sort, u.id), '[]')
      from inpatient.units u where u.branch_id = p_branch and u.counted),
    'duties', (select jsonb_agg(jsonb_build_object('code', d.code, 'name', d.name, 'people', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'admin_id', a.admin_id, 'name', hospital.who(a.admin_id)) order by a.id), '[]')
        from hospital.assignments a where a.branch_id = p_branch and a.duty = d.code and a.ended_at is null)) order by d.sort) from hospital.duties d where d.code in ('patient_accounts', 'hospital_cash')),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.name), '[]') from public.admins m where m.active and m.role <> 'ai_assistant'
        and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch))),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', x.at, 'by', hospital.who(x.by_id), 'what', x.what, 'before', x.before, 'after', x.after) order by x.id desc), '[]') from (select * from case_file.setting_history where branch_id = p_branch order by id desc limit 60) x)) $$;
create or replace function public.case_file_setup_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := case_file.setup_access(p_branch); s case_file.branches; c case_file.classes; a hospital.assignments; t text; k text; v numeric; was jsonb; now_ jsonb; v_unit integer; v_bed integer; n integer;
begin
  select * into s from case_file.branches where branch_id = p_branch for update;
  if p_action = 'rules' then
    if coalesce(p->>'day_start', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' then raise exception 'اكتب بداية اليوم مثل 12:00'; end if;
    perform hospital.num(p->>'leave_hours', 0, 72, 'اكتب عدد الساعات من 0 إلى 72'); perform hospital.num(p->>'alert_percent', 1, 100, 'اكتب نسبة التنبيه من 1 إلى 100');
    if p->>'leave_hours' !~ '^\d+$' or p->>'alert_percent' !~ '^\d+$' then raise exception 'اكتب أرقامًا صحيحة'; end if;
    perform hospital.pick(p->>'short_stay', array['one', 'none'], 'اختر حساب الإقامة القصيرة'); perform hospital.pick(p->>'before_start', array['join', 'own'], 'اختر حساب ما قبل بداية اليوم');
    was := case_file.head(p_branch)->'rules';
    update case_file.branches set day_start = (p->>'day_start')::time, leave_hours = (p->>'leave_hours')::int, short_stay = p->>'short_stay', before_start = p->>'before_start', alert_percent = (p->>'alert_percent')::int, updated_by = me, updated_at = now() where branch_id = p_branch;
    now_ := case_file.head(p_branch)->'rules'; if now_ is distinct from was then perform case_file.remember(p_branch, me, 'rules', was, now_); end if;

  elsif p_action = 'class' then                                              -- a class and its three prices. An empty price = none
    t := hospital.need(p->>'name', 2, 60, 'اكتب اسم الدرجة');
    if exists (select 1 from case_file.classes where branch_id = p_branch and name = t and id::text is distinct from nullif(p->>'id', '')) then raise exception 'توجد درجة بنفس الاسم'; end if;
    if coalesce(p->>'id', '') = '' then insert into case_file.classes(branch_id, name) values (p_branch, t) returning * into c;
    else
      select * into c from case_file.classes where id::text = p->>'id' and branch_id = p_branch for update; if not found then raise exception 'الدرجة غير موجودة'; end if;
      if jsonb_typeof(p->'active') is distinct from 'boolean' then raise exception 'اختر حالة الدرجة'; end if;
      if not (p->>'active')::boolean and exists (select 1 from case_file.placed where class_id = c.id) then raise exception 'الدرجة مستخدمة في وحدة أو سرير. غيّرها هناك أولًا'; end if;
      was := jsonb_build_object('name', c.name, 'active', c.active);
      update case_file.classes set name = t, active = (p->>'active')::boolean where id = c.id returning * into c;
    end if;
    now_ := jsonb_build_object('name', c.name, 'active', c.active);
    foreach k in array array['stay', 'companion', 'day_case'] loop
      v := case when coalesce(btrim(p->>k), '') = '' then null else round(hospital.num(p->>k, 0, 9999999, 'اكتب السعر بالأرقام'), 2) end;
      if was is not null then was := was || jsonb_build_object(k, case_file.price_now(c.id, k)); end if; now_ := now_ || jsonb_build_object(k, v);
      if v is distinct from case_file.price_now(c.id, k) then insert into case_file.prices(branch_id, class_id, kind, price, by_id) values (p_branch, c.id, k, v, me); end if;
    end loop;
    if now_ is distinct from was then perform case_file.remember(p_branch, me, 'class', was, now_); end if;

  elsif p_action = 'place' then                                              -- the class of a unit, or of one bed. Empty = none (a bed goes back to its unit's class)
    if coalesce(p->>'bed_id', '') <> '' then select id into v_bed from inpatient.beds where id::text = p->>'bed_id' and branch_id = p_branch;
    else select id into v_unit from inpatient.units where id::text = p->>'unit_id' and branch_id = p_branch; end if;
    if v_bed is null and v_unit is null then raise exception 'اختر الوحدة أو السرير'; end if;
    if coalesce(p->>'class_id', '') <> '' then select * into c from case_file.classes where id::text = p->>'class_id' and branch_id = p_branch and active; if not found then raise exception 'اختر الدرجة'; end if; end if;
    select x.class_id into n from case_file.placed x where x.bed_id = v_bed or x.unit_id = v_unit;
    if n is distinct from c.id then
      delete from case_file.placed where bed_id = v_bed or unit_id = v_unit;
      if c.id is not null then insert into case_file.placed(branch_id, unit_id, bed_id, class_id, by_id) values (p_branch, v_unit, v_bed, c.id, me); end if;
      t := coalesce((select u.name || ' · ' || d.name from inpatient.beds d join inpatient.units u on u.id = d.unit_id where d.id = v_bed), (select name from inpatient.units where id = v_unit));
      perform case_file.remember(p_branch, me, 'place', jsonb_build_object('place', t, 'class', (select name from case_file.classes where id = n)), jsonb_build_object('place', t, 'class', c.name));
    end if;

  elsif p_action = 'assign' then
    select name into k from hospital.duties where code = p->>'duty' and code in ('patient_accounts', 'hospital_cash'); if not found then raise exception 'اختر المهمة'; end if;
    select m.name into t from public.admins m where m.id::text = p->>'admin_id' and m.active and m.role <> 'ai_assistant' and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch));
    if not found then raise exception 'اختر شخصًا يعمل في هذا الفرع'; end if;
    if exists (select 1 from hospital.assignments where branch_id = p_branch and duty = p->>'duty' and admin_id::text = p->>'admin_id' and ended_at is null) then raise exception 'المهمة مسجلة لهذا الشخص'; end if;
    insert into hospital.assignments(branch_id, duty, admin_id, given_by) values (p_branch, p->>'duty', (p->>'admin_id')::uuid, me);
    perform case_file.remember(p_branch, me, 'assign', null, jsonb_build_object('duty', k, 'person', t));

  elsif p_action = 'unassign' then
    update hospital.assignments set ended_at = now(), ended_by = me where id::text = p->>'id' and branch_id = p_branch and duty in ('patient_accounts', 'hospital_cash') and ended_at is null returning * into a;
    if not found then raise exception 'المهمة انتهت من قبل'; end if;
    perform case_file.remember(p_branch, me, 'unassign', jsonb_build_object('duty', (select name from hospital.duties where code = a.duty), 'person', hospital.who(a.admin_id)), null);
  else raise exception 'إجراء غير معروف';
  end if;
  return case_file.setup_board(p_branch);
end $$;
drop function case_file.orders_of(case_file.accounts), case_file.day_case_price(uuid, integer, timestamptz);
drop index case_file.companions_one_open;
create unique index companions_one_open on case_file.companions(account_id) where to_at is null;
alter table case_file.branches drop column day_case, drop column day_case_share;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
