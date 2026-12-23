-- LIVE DRY-RUN of 20261223230000_simple_shifts_refund_colleague.sql — everything ROLLS BACK. PASS/FAIL only: no names, no real figures.
-- Run the WHOLE file as postgres, before the apply. The eight simple-shifts files and «إلغاء واسترداد» (20261222110000) must already be live.
-- Throwaway people, drawers, patient and visits only. The switch is ON inside this transaction only.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
-- >>> body 20261223230000 >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.refund_takes') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.hand_in_drawer(uuid)') is null or to_regprocedure('clinic_finance.simple_shifts_on()') is null then
    raise exception 'طبّق ملف «سلّمت الفلوس» (20261223120000) الأول'; end if;
  if to_regclass('clinic_reception.cancel_refunds') is null then raise exception 'طبّق «إلغاء واسترداد» (20261222110000) الأول'; end if;
end $$;

create table clinic_reception.refund_takes (
  refund_id uuid primary key references clinic_reception.cancel_refunds(id),
  payer_id uuid not null references public.admins(id),
  asker_id uuid not null references public.admins(id),
  from_shift uuid not null references clinic_reception.shifts(id),
  to_shift uuid not null references clinic_reception.shifts(id),
  taken_at timestamptz not null default clock_timestamp(),
  check (payer_id <> asker_id), check (from_shift <> to_shift)
);
alter table clinic_reception.refund_takes enable row level security;
revoke all on clinic_reception.refund_takes from public, anon, authenticated;
create table clinic_reception.refund_take_saved_defs (sig text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.refund_take_saved_defs enable row level security;
revoke all on clinic_reception.refund_take_saved_defs from public, anon, authenticated;

-- the person's open drawer in the branch of the shift that asked (reception shift ids); null when there is none
create function clinic_reception.refund_take_shift(p_from uuid, p_admin uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select s.id from clinic_reception.shifts a join clinic_finance.shifts af on af.id = a.finance_shift_id
    join clinic_reception.shifts s on s.workspace_id = a.workspace_id and s.cashier_id = p_admin and s.status = 'open' and s.id <> a.id
    join clinic_finance.shifts f on f.id = s.finance_shift_id and f.cashier_id = p_admin and f.status = 'open' and f.ended_at is null and f.branch_id = af.branch_id
   where a.id = p_from and clinic_finance.hand_in_drawer(f.register_id) order by s.opened_at desc limit 1
$$;
revoke all on function clinic_reception.refund_take_shift(uuid, uuid) from public, anon, authenticated;

-- what the visit card needs: who pays, and whether the button shows for me
create function clinic_reception.refund_take_json(x clinic_reception.cancel_refunds) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when not x.performed or x.settle <> 'cash' then '{}'::jsonb
    when t.refund_id is not null then jsonb_build_object('payer', clinic_finance.hand_in_name(t.payer_id), 'payer_me', t.payer_id = public.my_admin_id())
    when x.status = 'waiting_approval' and x.created_by is distinct from public.my_admin_id() and clinic_finance.simple_shifts_on()
         and clinic_reception.refund_take_shift(x.shift_id, public.my_admin_id()) is not null then '{"can_take": true}'::jsonb
    else '{}'::jsonb end
  from (select 1) o left join clinic_reception.refund_takes t on t.refund_id = x.id
$$;
revoke all on function clinic_reception.refund_take_json(clinic_reception.cancel_refunds) from public, anon, authenticated;

create function clinic_reception.refund_take(p_workspace uuid, p_me uuid, p_id uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x clinic_reception.cancel_refunds%rowtype; t clinic_reception.refund_takes%rowtype; to_ uuid;
begin
  perform clinic_reception.sync_native_links(p_workspace);
  select * into x from clinic_reception.cancel_refunds where id = p_id and workspace_id = p_workspace for update;
  if not found or not x.performed or x.settle <> 'cash' then raise exception 'الطلب ده مش رد كاش مستني' using hint = 'not_waiting'; end if;
  select * into t from clinic_reception.refund_takes where refund_id = x.id;
  if found then
    if t.payer_id = p_me then return clinic_reception.cancel_refund_json(x) || '{"replayed": true}'; end if;
    raise exception '% هيدفعها من درجه خلاص', clinic_finance.hand_in_name(t.payer_id) using hint = 'taken'; end if;
  if x.status <> 'waiting_approval' or x.decided_by is not null
     or not exists (select 1 from clinic_reception.requests r where r.id = x.request_id and r.status = 'pending') then
    raise exception 'الطلب اترد عليه خلاص' using hint = 'not_waiting'; end if;
  if not clinic_finance.simple_shifts_on() then raise exception 'الورديات البسيطة مقفولة' using hint = 'off'; end if;
  if x.created_by = p_me then raise exception 'ده طلبك إنت، وهيتدفع من ورديتك' using hint = 'own'; end if;
  to_ := clinic_reception.refund_take_shift(x.shift_id, p_me);
  if to_ is null then raise exception 'لازم يكون درجك مفتوح في نفس الفرع' using hint = 'no_drawer'; end if;
  perform 1 from clinic_reception.shifts where id = to_ and status = 'open' for update;
  if not found then raise exception 'لازم يكون درجك مفتوح في نفس الفرع' using hint = 'no_drawer'; end if;
  if x.amount > clinic_finance.cash_limit((select finance_shift_id from clinic_reception.shifts where id = to_)) then
    raise exception 'الكاش اللي في درجك مش مكفّي' using hint = 'cash'; end if;
  insert into clinic_reception.refund_takes(refund_id, payer_id, asker_id, from_shift, to_shift) values (x.id, p_me, x.created_by, x.shift_id, to_);
  update clinic_reception.cancel_refunds set shift_id = to_ where id = x.id returning * into x;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  values (x.workspace_id, p_me, 'cancel_refund_taken', x.visit_id, (select jsonb_build_object('cancel_refund', x.id, 'amount', x.amount, 'asker', q.asker_id, 'from_shift', q.from_shift, 'to_shift', q.to_shift)
            from clinic_reception.refund_takes q where q.refund_id = x.id));
  begin
    insert into public.task_notifications(recipient_id, task_id, kind, message)
    values (x.created_by, null, 'review', 'رد فلوس ' || trim(to_char(x.amount, 'FM999999990.00')) || ' ج.م اللي طلبته: ' || clinic_finance.hand_in_name(p_me) || ' هيدفعه من درجه. ما تدفعوش إنت.');
  exception when others then null; end;
  return clinic_reception.cancel_refund_json(x);
end $$;
revoke all on function clinic_reception.refund_take(uuid, uuid, uuid) from public, anon, authenticated;

-- the payer never decides it, whatever screen or function the decision comes from
create function clinic_reception.refund_take_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare payer uuid;
begin
  if old.status <> 'waiting_approval' or old.decided_by is not null then return new; end if;
  select payer_id into payer from clinic_reception.refund_takes where refund_id = new.id;
  if payer is not null and (payer = new.decided_by or payer = public.my_admin_id()) then
    raise exception 'الفلوس دي هتتدفع من درجك، فلازم حد تاني يرد على الطلب' using errcode = '42501', hint = 'payer'; end if;
  return new;
end $$;
revoke all on function clinic_reception.refund_take_guard() from public, anon, authenticated;
create trigger refund_take_guard before update of status, decided_by on clinic_reception.cancel_refunds for each row execute function clinic_reception.refund_take_guard();

-- the payer hears the answer: amount only, never a patient name. A failure never stops the money
create function clinic_reception.refund_take_told() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = old.status or new.status not in ('done', 'rejected') then return null; end if;
  begin
    insert into public.task_notifications(recipient_id, task_id, kind, message)
    select t.payer_id, null, 'review', case when new.status = 'done' then 'اتوافق على رد ' || trim(to_char(new.amount, 'FM999999990.00')) || ' ج.م. ادفعها للمريض دلوقتي من درجك.'
             else 'اترفض رد ' || trim(to_char(new.amount, 'FM999999990.00')) || ' ج.م. ما تدفعش حاجة.' end
      from clinic_reception.refund_takes t where t.refund_id = new.id;
  exception when others then null; end;
  return null;
end $$;
revoke all on function clinic_reception.refund_take_told() from public, anon, authenticated;
create trigger refund_take_told after update of status on clinic_reception.cancel_refunds for each row execute function clinic_reception.refund_take_told();

create function clinic_reception.refund_take_inbox(p_refund uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select jsonb_build_object('refund_payer', clinic_finance.hand_in_name(t.payer_id), 'refund_payer_me', t.payer_id = public.my_admin_id())
                     from clinic_reception.refund_takes t where t.refund_id = p_refund), '{}'::jsonb)
$$;
revoke all on function clinic_reception.refund_take_inbox(uuid) from public, anon, authenticated;

do $$
declare x record; d text; n int;
begin
  for x in select * from (values
    ('clinic_reception.cancel_refund_json(clinic_reception.cancel_refunds)',
     $a$from clinic_reception.orders o where o.id = any(x.order_ids)))$a$,
     $b$from clinic_reception.orders o where o.id = any(x.order_ids))) || clinic_reception.refund_take_json(x)$b$),
    ('public.clinic_reception_cancel_refund(uuid,text,jsonb,uuid)',
     $a$  if p_action in ('context', 'submit') then
$a$,
     $b$  if p_action = 'take' then return clinic_reception.refund_take(p_workspace, me, nullif(p->>'id', '')::uuid); end if;
  if p_action in ('context', 'submit') then
$b$),
    -- the wrapper of 20261222110000, whatever later wrappers renamed it to
    ((select case when count(*) = 1 then min(q.oid::regprocedure::text) end from pg_proc q where q.proname like '%review_inbox%' and q.prosrc like '%-- cancel_refund wrapper%'),
     $a$else e || jsonb_build_object('refund_settle', c.settle,$a$,
     $b$else e || clinic_reception.refund_take_inbox(c.id) || jsonb_build_object('refund_settle', c.settle,$b$)) v(sig, a, b)
  loop
    if x.sig is null or to_regprocedure(x.sig) is null then raise exception 'مش موجودة: %', coalesce(x.sig, 'قايمة المراجعة بتاعة «إلغاء واسترداد»'); end if;
    d := pg_get_functiondef(x.sig::regprocedure); n := (length(d) - length(replace(d, x.a, ''))) / length(x.a);
    if n <> 1 then raise exception 'نقطة الربط في % اتغيّرت (% مرة، md5 %)', x.sig, n, md5(d); end if;
    insert into clinic_reception.refund_take_saved_defs(sig, def) values (x.sig, d);
    execute replace(d, x.a, x.b);
  end loop;
end $$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body 20261223230000 <<<
-- one call exactly as the browser makes it, signed in as that person
create function pg_temp.as_(p_admin uuid, p_fn text, p_ws uuid, p_action text, p jsonb) returns jsonb language plpgsql as $f$
declare u text; v jsonb;
begin
  select user_id::text into u from public.admins where id = p_admin;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
  begin execute format('select to_jsonb(public.%I($1, $2, $3, $4))', p_fn) into v using p_ws, p_action, p, gen_random_uuid();
  exception when others then v := jsonb_build_object('error', left(sqlerrm, 200)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
-- a throwaway account with its own drawer (its role is set once, at insert: live refuses a later change), made inside this transaction (rolled back), so the file runs at any hour and borrows nobody's drawer
create function pg_temp.drawer(p_branch uuid, p_role text) returns table(reg uuid, who uuid, br uuid) language plpgsql as $f$
declare u uuid := gen_random_uuid(); a uuid; g uuid; acct text; tag text := left(u::text, 8);
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'ss-dryrun-' || tag || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'ss-dryrun-' || tag || '@invalid.test', 'تجربة ورديات (rollback) ' || tag, p_role, true) returning id into a;
  select r.id into g from clinic_finance.registers r where r.assigned_to = a and r.treasury_kind = 'collection';
  if g is null then
    acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0');
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'درج تجربة ورديات (rollback) ' || tag, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
    values ('درج تجربة ورديات (rollback) ' || tag, 0, a, 'collection', acct, a, (select m.id from clinic_finance.registers m where m.treasury_kind = 'main' order by m.branch_id is not distinct from p_branch desc, m.created_at limit 1), p_branch) returning id into g;
  end if;
  if not clinic_finance.hand_in_drawer(g) or (select r.branch_id from clinic_finance.registers r where r.id = g) is distinct from p_branch then raise exception 'درج التجربة ما اتعملش صح'; end if;
  return query select g, a, p_branch;
end $f$;
do $$ declare b0 uuid; a1 record; a2 record; a3 record; w uuid; gm uuid; gu uuid := gen_random_uuid(); s1 uuid; s2 uuid; s3 uuid; r1 uuid; e uuid; v jsonb; i jsonb; j jsonb; c record; pat uuid; ap uuid; vis uuid; o uuid; rf uuid; rq uuid;
  posted boolean := false; k int := 0; due numeric; c1 numeric; c2 numeric; why text := 'no service to try'; mb text := ''; cr constant text := 'clinic_reception_cancel_refund'; cmd constant text := 'clinic_reception_command'; st text;
  t0 constant timestamptz := (((now() at time zone 'Africa/Cairo')::date + time '05:00') at time zone 'Africa/Cairo');   -- 05:00 today: no real booking to overlap or crowd
begin
  select x.id into w from clinic_reception.workspaces x where x.mode = 'live' order by x.created_at limit 1;
  select r.branch_id into b0 from clinic_finance.registers r where clinic_finance.hand_in_drawer(r.id) order by r.created_at, r.id limit 1;
  -- a1 asks; a2 pays and is a manager, the hardest case for «the payer never approves»; a3 is another reception colleague
  select * into a1 from pg_temp.drawer(b0, 'reception'); select * into a2 from pg_temp.drawer(b0, 'general_manager'); select * into a3 from pg_temp.drawer(b0, 'reception');
  update clinic_finance.registers set operation_mode = 'both' where id in (a1.reg, a2.reg, a3.reg) and operation_mode <> 'both';
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (gu, 'authenticated', 'authenticated', 'ss-dryrun-gm-' || left(gu::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (gu, 'ss-dryrun-gm-' || left(gu::text, 8) || '@invalid.test', 'تجربة مدير (rollback)', 'general_manager', true) returning id into gm;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) select w, z.id, z.c from (values (a1.who, array['view', 'book', 'execute', 'collect']), (a3.who, array['view', 'book', 'execute', 'collect']), (a2.who, array['view', 'book', 'execute', 'collect', 'review']), (gm, array['view', 'book', 'execute', 'collect', 'review'])) z(id, c) on conflict do nothing;
  insert into public.admin_branches(admin_id, branch_id) values (a1.who, b0), (a2.who, b0), (a3.who, b0), (gm, b0) on conflict do nothing;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (a1.reg, a1.who, gen_random_uuid(), 0) returning id into s1;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (a2.reg, a2.who, gen_random_uuid(), 0) returning id into s2;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (a3.reg, a3.who, gen_random_uuid(), 0) returning id into s3;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect', s2, a2.who) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 100000, 0), (e, '4110', 0, 100000);
  perform clinic_reception.sync_native_links(w); select id into r1 from clinic_reception.shifts where finance_shift_id = s1;
  -- a performed, paid service: the pairs used last on live are tried first, each in its own patient and visit, until one posts
  for c in select q.service_id, q.provider_id, sv.price, to_jsonb(sv) snap from (select z.service_id, z.provider_id, max(z.created_at) at from clinic_reception.orders z join clinic_reception.invoices n on n.order_id = z.id
               where z.workspace_id = w and z.entitlement_id is null group by 1, 2 union all select x.id, p.id, null from clinic_reception.services x join clinic_reception.providers p on p.workspace_id = x.workspace_id and p.department = x.department and p.active where x.workspace_id = w) q
             join clinic_reception.services sv on sv.id = q.service_id and sv.active and sv.price between 1 and 50000 join clinic_reception.providers pv on pv.id = q.provider_id and pv.active order by q.at desc nulls last limit 25 loop
    k := k + 1;
    begin
      insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (w, 'RTK-' || left(gen_random_uuid()::text, 8), 'مريض تجربة تراجع', '0109' || lpad((floor(random() * 10000000))::int::text, 7, '0'), a1.who) returning id into pat;
      insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, status, created_by) values (w, pat, c.provider_id, c.service_id, t0, t0 + interval '10 minutes', 'unknown', 'arrived', a1.who) returning id into ap;
      insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (w, ap, pat, 'open', a1.who) returning id into vis;
      insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by) values (w, vis, c.service_id, c.provider_id, c.price, c.snap, a1.who) returning id into o;
      due := clinic_reception.order_patient_estimate(o);
      v := pg_temp.as_(a1.who, cmd, w, 'collect', jsonb_build_object('patient_id', pat, 'method', 'cash', 'amount', due::text, 'reference', 'RTK-' || left(gen_random_uuid()::text, 8), 'shift_id', r1));
      if v ? 'error' then raise exception 'collect: %', v->>'error'; end if;
      v := pg_temp.as_(gm, cmd, w, 'execute', jsonb_build_object('id', o, 'materials', '[]'::jsonb, 'additional_confirmed', true));
      if v ? 'error' then raise exception 'execute: %', v->>'error'; end if;
      if not exists (select 1 from clinic_reception.invoices n where n.order_id = o) then
        v := pg_temp.as_(gm, cmd, w, 'visit_close', jsonb_build_object('id', vis, 'reason', 'dry-run'));
        if v ? 'error' then raise exception 'visit_close: %', v->>'error'; end if; end if;
      if not exists (select 1 from clinic_reception.invoices n where n.order_id = o and n.kind = 'service') then raise exception 'not posted'; end if;
      v := pg_temp.as_(a1.who, cr, w, 'submit', jsonb_build_object('visit_id', vis, 'order_ids', jsonb_build_array(o), 'settle', 'cash', 'reason_code', 'changed_mind'));
      if v->>'status' is distinct from 'waiting_approval' then raise exception 'submit: %', coalesce(v->>'error', v->>'status'); end if;
      posted := true;
    exception when others then why := left(sqlerrm, 160); end;
    exit when posted;
  end loop;
  insert into t_res values ('01 fixture: a performed paid service, refund asked in cash', posted, case when posted then 'service no. ' || k || ' tried' else why end);
  if not posted then return; end if;
  rf := (v->>'id')::uuid; select request_id into rq from clinic_reception.cancel_refunds where id = rf;
  update clinic_finance.simple_shift_settings set enabled = false where id;
  v := pg_temp.as_(a2.who, cr, w, 'take', jsonb_build_object('id', rf));
  insert into t_res values ('02 OFF: refused', v ? 'error', coalesce(v->>'error', v->>'status'));
  update clinic_finance.simple_shift_settings set enabled = true where id;
  i := pg_temp.as_(a2.who, cr, w, 'board', jsonb_build_object('appointment_ids', jsonb_build_array(ap)))#>'{rows,0,items,0}';
  j := pg_temp.as_(a3.who, cr, w, 'board', jsonb_build_object('appointment_ids', jsonb_build_array(ap)))#>'{rows,0,items,0}';
  v := pg_temp.as_(a1.who, cr, w, 'board', jsonb_build_object('appointment_ids', jsonb_build_array(ap)))#>'{rows,0,items,0}';
  insert into t_res values ('03 the button shows for both colleagues, not for the asker', (i->>'can_take')::boolean and (j->>'can_take')::boolean and not v ? 'can_take', '');
  v := pg_temp.as_(a1.who, cr, w, 'take', jsonb_build_object('id', rf));
  insert into t_res values ('04 the asker cannot take it', v ? 'error', coalesce(v->>'error', v->>'status'));
  update clinic_finance.shifts set ended_at = now() where id = s2;
  v := pg_temp.as_(a2.who, cr, w, 'take', jsonb_build_object('id', rf));
  insert into t_res values ('05 no open drawer: refused', v ? 'error', coalesce(v->>'error', v->>'status'));
  update clinic_finance.shifts set ended_at = null where id = s2;
  c1 := clinic_finance.shift_cash(s1); c2 := clinic_finance.shift_cash(s2);
  v := pg_temp.as_(a2.who, cr, w, 'take', jsonb_build_object('id', rf));
  insert into t_res values ('06 the colleague takes it, no money moves', (v->>'payer_me')::boolean and clinic_finance.shift_cash(s1) = c1 and clinic_finance.shift_cash(s2) = c2, coalesce(v->>'error', v->>'status'));
  v := pg_temp.as_(a3.who, cr, w, 'take', jsonb_build_object('id', rf));
  insert into t_res values ('07 one payer only', coalesce(v->>'error', '') like '%هيدفعها من درجه خلاص%', coalesce(v->>'error', v->>'status'));
  v := pg_temp.as_(a2.who, cmd, w, 'request_review', jsonb_build_object('id', rq, 'approve', true, 'note', 'dry-run'));
  insert into t_res values ('08 the payer cannot approve, even as a manager', coalesce(v->>'error', '') like '%لازم حد تاني يرد%', coalesce(v->>'error', 'approved'));
  v := pg_temp.as_(gm, cmd, w, 'request_review', jsonb_build_object('id', rq, 'approve', true, 'note', 'dry-run'));
  select status into st from clinic_reception.cancel_refunds where id = rf;
  insert into t_res select '09 approved by another: out of the payer''s drawer only', st = 'done' and clinic_finance.shift_cash(s2) = c2 - x.amount and clinic_finance.shift_cash(s1) = c1, coalesce(v->>'error', st) from clinic_reception.cancel_refunds x where x.id = rf;
  insert into t_res select '10 every entry balances', count(*) = 0, '' from (select l.entry_id from clinic_finance.lines l join clinic_finance.entries q on q.id = l.entry_id where q.shift_id in (s1, s2) group by 1 having sum(l.debit) <> sum(l.credit)) z;
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
