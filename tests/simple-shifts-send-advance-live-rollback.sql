-- LIVE DRY-RUN of 20261223233000_simple_shifts_send_with_advance.sql — everything ROLLS BACK. PASS/FAIL only: no names, no real figures.
-- Run the WHOLE file as postgres, before the apply. Every simple-shifts file up to 20261223220000 must already be live.
-- Throwaway people, drawers, patient and visit only. The switch is ON inside this transaction only.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
-- >>> body 20261223233000 >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.send_advance_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.advance_saved_defs') is null or position('clinic_finance.auto_close_shift' in pg_get_functiondef('clinic_reception.pre_service_shift_guard()'::regprocedure)) = 0 then
    raise exception 'طبّق ملف قفل 4 الفجر مع كاش قبل الخدمة (20261223220000) الأول'; end if;
end $$;

create table clinic_finance.send_advance_saved_defs (sig text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.send_advance_saved_defs enable row level security;
revoke all on clinic_finance.send_advance_saved_defs from public, anon, authenticated;

do $$
declare x record; d text; n int; f constant text := 'clinic_finance.clinic_finance_hand_in_before_parts(text,jsonb,uuid)';
begin
  if to_regprocedure(f) is null then raise exception 'مش موجودة: %', f; end if;
  insert into clinic_finance.send_advance_saved_defs(sig, def) values (f, pg_get_functiondef(f::regprocedure));
  for x in select * from (values
    ($a$      update clinic_finance.shifts set ended_at = ended, end_counted = amt,$a$,
     $b$      perform set_config('clinic_finance.auto_close_shift', s.id::text, true);   -- 20261223233000: pre-service cash stays on the person's name
      update clinic_finance.shifts set ended_at = ended, end_counted = amt,$b$),
    ($a$      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'hand_in_sent', h.id, jsonb_build_object($a$,
     $b$      perform set_config('clinic_finance.auto_close_shift', '', true);
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'hand_in_sent', h.id, jsonb_build_object('advance', clinic_reception.holds_of(me), $b$)) t(a, b)
  loop
    d := pg_get_functiondef(f::regprocedure); n := (length(d) - length(replace(d, x.a, ''))) / length(x.a);
    if n <> 1 then raise exception 'anchor in % found % times (md5 %): the live body changed, nothing applied', f, n, md5(d); end if;
    execute replace(d, x.a, x.b);
  end loop;
end $$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body 20261223233000 <<<
-- one call exactly as the browser makes it, signed in as that person
create function pg_temp.as_(p_admin uuid, p_sql text, a1 text, a2 jsonb) returns jsonb language plpgsql as $f$
declare u text; v jsonb;
begin
  select user_id::text into u from public.admins where id = p_admin;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
  begin execute p_sql into v using a1, a2, gen_random_uuid();
  exception when others then v := jsonb_build_object('error', left(sqlerrm, 200)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
-- a throwaway reception account with its own drawer, made inside this transaction (rolled back), so the file runs at any hour and borrows nobody's drawer
create function pg_temp.drawer(p_branch uuid) returns table(reg uuid, who uuid, br uuid) language plpgsql as $f$
declare u uuid := gen_random_uuid(); a uuid; g uuid; acct text; tag text := left(u::text, 8);
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'ss-dryrun-' || tag || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'ss-dryrun-' || tag || '@invalid.test', 'تجربة ورديات (rollback) ' || tag, 'reception', true) returning id into a;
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
do $$ declare b0 uuid; a1 record; a2 record; w uuid; s uuid; s2 uuid; e uuid; h uuid; v jsonb; x clinic_finance.shifts%rowtype; msg text; person uuid; pat uuid; pr uuid; svc uuid; ap uuid; vis uuid; due numeric;
  hin constant text := 'select public.clinic_finance_hand_in($1, $2, $3)'; hol text;
  t0 constant timestamptz := (((now() at time zone 'Africa/Cairo')::date + time '05:00') at time zone 'Africa/Cairo');   -- 05:00 today: no real booking to overlap or crowd
begin
  select k.id into w from clinic_reception.workspaces k where k.mode = 'live' order by k.created_at limit 1;
  hol := format('select public.clinic_reception_holds(%L::uuid, $1, $2, $3)', w);
  select r.branch_id into b0 from clinic_finance.registers r where clinic_finance.hand_in_drawer(r.id) order by r.created_at, r.id limit 1;
  select * into a1 from pg_temp.drawer(b0); select * into a2 from pg_temp.drawer(b0);
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (w, a1.who, array['view', 'book', 'execute', 'collect']) on conflict do nothing;
  insert into public.admin_branches(admin_id, branch_id) values (a1.who, a1.br), (a2.who, a2.br) on conflict do nothing;
  insert into clinic_finance.hand_in_receivers(branch_id, receiver_admin, receiver_register) values (a1.br, a2.who, a2.reg)
    on conflict (branch_id) do update set receiver_admin = excluded.receiver_admin, receiver_register = excluded.receiver_register, deputy_admin = null, deputy_register = null;
  update clinic_finance.simple_shift_settings set enabled = true where id;
  -- a patient, an open visit, and the cashier's open shift with 10 in the drawer
  insert into public.patients(full_name, phone, age, created_by) values ('مريض تجربة تراجع', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, a1.who) returning id into person;
  insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by) select w, id, coalesce(patient_code, 'ADV-' || left(id::text, 8)), full_name, phone, a1.who from public.patients where id = person returning id into pat;
  select p.id, q.id into pr, svc from clinic_reception.services q join clinic_reception.providers p on p.workspace_id = q.workspace_id and p.active and p.department = q.department where q.workspace_id = w and q.active order by q.id, p.id limit 1;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by) values (w, pat, pr, svc, t0, t0 + interval '15 minutes', 'arrived', a1.who) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (w, ap, pat, 'open', a1.who, now()) returning id into vis;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (a1.reg, a1.who, gen_random_uuid(), 0, now() - interval '2 hours') returning id into s;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect', s, a1.who) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 10, 0), (e, '4110', 0, 10);
  perform clinic_reception.sync_native_links(w);
  v := pg_temp.as_(a1.who, hol, 'take', jsonb_build_object('patient_id', pat, 'visit_id', vis, 'amount', 7)); h := (v->>'id')::uuid;
  insert into t_res values ('01 fixture: 7 taken before the service, not in the drawer', h is not null and clinic_finance.shift_cash(s) = 10, coalesce(v->>'error', v->>'status'));
  begin update clinic_finance.shifts set ended_at = now() where id = s; msg := 'closed'; exception when others then msg := left(sqlerrm, 200); end;
  insert into t_res values ('02 any other close is still refused with that cash in hand', msg like '%معاك فلوس قبل الخدمة%', msg);
  update clinic_finance.simple_shift_settings set enabled = false where id;
  v := pg_temp.as_(a1.who, hin, 'send', jsonb_build_object('shift_id', s, 'amount', 10));
  insert into t_res values ('03 OFF: the button is refused, the shift stays open', v ? 'error' and (select status from clinic_finance.shifts where id = s) = 'open', coalesce(v->>'error', v->>'status'));
  update clinic_finance.simple_shift_settings set enabled = true where id;
  v := pg_temp.as_(a1.who, hin, 'state', '{}');
  insert into t_res values ('04 the count screen knows what to leave out', (v->'advance'->>'amount')::numeric = 7, coalesce(v->>'error', (v->'advance')::text));
  v := pg_temp.as_(a1.who, hin, 'send', jsonb_build_object('shift_id', s, 'amount', 10)); select * into x from clinic_finance.shifts where id = s;
  insert into t_res values ('05 the button closes it, the receiver gets the drawer only', v->>'status' = 'sent' and x.status = 'submitted' and (select sent_amount from clinic_finance.hand_ins where shift_id = s) = 10
    and (select sum(q.debit) from clinic_finance.lines q join clinic_finance.entries y on y.id = q.entry_id where y.shift_id = s and q.account = '1119') = 10, coalesce(v->>'error', v->>'status'));
  insert into t_res select '06 the cash stays pending on the same name', status = 'pending' and holder_id = a1.who and amount = 7, status from clinic_reception.pre_service_holds where id = h;
  begin perform clinic_reception.sync_native_links(w); msg := (select status from clinic_reception.shifts where finance_shift_id = s); exception when others then msg := left(sqlerrm, 200); end;
  insert into t_res values ('07 the reception copy follows, the screen is not stopped', msg = 'submitted', msg);
  v := pg_temp.as_(a2.who, hin, 'receive', jsonb_build_object('id', (select id from clinic_finance.hand_ins where shift_id = s), 'amount', 10));
  insert into t_res values ('08 received with no difference, listed by name', v->>'status' = 'received' and not exists (select 1 from clinic_finance.cash_cases where shift_id = s)
    and exists (select 1 from clinic_finance.advance_carried() c where c.holder = a1.who), coalesce(v->>'error', v->>'status'));
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (w, pat, vis, 'service', 100, 'خدمة تجربة (rollback)');
  update clinic_reception.visits set status = 'completed', closed_at = now() where id = vis; due := clinic_reception.visit_owed(vis);
  v := pg_temp.as_(a1.who, hol, 'convert', jsonb_build_object('visit_id', vis));
  select q.id into s2 from clinic_finance.shifts q where q.cashier_id = a1.who and q.status = 'open';
  insert into t_res values ('09 after the visit: the next shift opens by itself and takes the receipt', (v->>'converted')::numeric = 7 and s2 is not null and s2 <> s and clinic_finance.shift_cash(s2) = 7 and clinic_reception.visit_owed(vis) = due - 7,
    coalesce(v->>'error', v->>'reason', 'converted'));
  insert into t_res select '10 nothing left on the name', status = 'converted' and not exists (select 1 from clinic_finance.advance_carried() c where c.holder = a1.who), status from clinic_reception.pre_service_holds where id = h;
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
