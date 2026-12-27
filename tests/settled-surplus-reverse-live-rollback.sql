-- live dry-run of supabase/ops/20261227_settled_surplus_reverse_apply.sql: everything is undone at the end. Invented people, branch, drawer and amounts only; no
-- real case is touched and no real person is signed in. The entries carry the owner's id as the script does; that too goes with the rollback.
begin;
set local lock_timeout = '5s';
create temp table _r(n int, ok boolean, what text) on commit drop;
create temp table _body(k text primary key, b text not null) on commit drop;
insert into _body values ('body', $ops$
-- >>> body >>>
do $rev$
declare
  v_entry uuid := nullif(current_setting('ssmpd.rev_entry', true), '')::uuid; v_amount numeric := nullif(current_setting('ssmpd.rev_amount', true), '')::numeric;
  v_why text := btrim(coalesce(current_setting('ssmpd.rev_reason', true), '')); own uuid; c clinic_finance.cash_cases%rowtype; s clinic_finance.shifts%rowtype;
  e clinic_finance.entries%rowtype; q record; before_ numeric; income_ numeric; n int; new_id uuid; src uuid := gen_random_uuid();
begin
  if coalesce(current_setting('ssmpd.owner_confirmed', true), '') <> 'yes' then raise exception 'محتاج كلمة المالك — ssmpd.owner_confirmed'; end if;
  if v_entry is null or v_amount is null or length(v_why) < 5 then raise exception 'حدد القيد والمبلغ والسبب'; end if;
  select x.admin_id into own from clinic_finance.owner_override x join public.admins a on a.id = x.admin_id where x.scope = 'contracts' and a.active limit 1;
  if own is null then raise exception 'حساب المالك مش موجود'; end if;
  perform clinic_finance.lock_day();
  select * into c from clinic_finance.cash_cases where settle_entry_id = v_entry for update;
  if not found or c.settle_status is distinct from 'approved' or c.settle_kind is distinct from 'surplus_income' or c.status <> 'decided' then
    raise exception 'القيد ده مش تسوية زيادة معتمدة على ملف فرق (أو اترجع قبل كده)'; end if;
  select * into s from clinic_finance.shifts where id = c.shift_id;
  select * into e from clinic_finance.entries where id = v_entry;
  if e.source <> 'cash_case_settlement' or e.shift_id is distinct from c.shift_id then raise exception 'القيد مش على وردية الملف'; end if;
  select count(*) into n from clinic_finance.lines l where l.entry_id = v_entry
     and ((l.account = '4119' and l.credit >= v_amount and l.debit = 0) or (clinic_finance.is_cash_account(l.account) and l.debit >= v_amount and l.credit = 0));
  if n <> 2 or (select count(*) from clinic_finance.lines l where l.entry_id = v_entry) <> 2 then raise exception 'سطور القيد مش زي المتوقع — المبلغ أو الحسابات مختلفة'; end if;
  if exists (select 1 from clinic_finance.cross_shift_settlements z where z.case_id = c.id) then raise exception 'فيه تحصيل مريض اتاخد من الزيادة دي'; end if;
  if exists (select 1 from clinic_finance.platform_repairs x where x.case_id = c.id and x.status in ('pending', 'approved')) then raise exception 'فيه رجوع لفلوس المنصات على الملف ده بالفعل'; end if;
  if (select coalesce(sum(h.total), 0) from clinic_finance.platform_handovers h where h.from_shift = c.shift_id and h.status = 'in_transit') <> v_amount then
    raise exception 'المبلغ مش زي ظرف المنصات اللي لسه في الطريق من الوردية دي'; end if;
  before_ := clinic_finance.treasury_balance(s.register_id);
  income_ := (select sum(l.credit - l.debit) from clinic_finance.lines l where l.account = '4119');
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
    values ('cash_case_settlement', src, 'نصيب منصات اتسجل إيراد زيادة خزينة بالغلط — ' || left(v_why, 300), c.shift_id, own) returning id into new_id;
  insert into clinic_finance.lines(entry_id, account, debit, credit) select new_id, l.account, case when l.credit > 0 then v_amount else 0 end, case when l.debit > 0 then v_amount else 0 end from clinic_finance.lines l where l.entry_id = v_entry order by l.debit;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (own, 'cash_case_settle_reversed', c.id,
    jsonb_build_object('entry', v_entry, 'amount', v_amount, 'reversed_by', new_id, 'note', left(v_why, 1000), 'before', to_jsonb(c)));
  update clinic_finance.cash_cases set settle_status = 'rejected', settle_entry_id = null, settle_reviewed_by = own, settle_reviewed_at = now(),
    decision = 'correct_records', decision_note = left(v_why, 1000), settle_review_note = left(v_why, 1000), updated_by = own, updated_at = now() where id = c.id;
  if clinic_finance.treasury_balance(s.register_id) <> before_ - v_amount
     or (select sum(l.credit - l.debit) from clinic_finance.lines l where l.account = '4119') <> income_ - v_amount then
    raise exception 'الأرصدة ما طلعتش زي المتوقع — مفيش حاجة اتسجلت'; end if;
  select * into q from clinic_finance.platform_repair_plan(c.id);
  if q.why is not null or q.share <> v_amount or q.shortage <> 0 then raise exception 'رجوع فلوس المنصات مش هينفع بعد العكس: %', coalesce(q.why, 'المبلغ مختلف أو جزء منه غطّى عجز قديم'); end if;
  perform set_config('ssmpd.rev_case', c.id::text, true);
end $rev$;
-- <<< body <<<
$ops$), ('undo', $ops$
-- >>> undo >>>
do $und$
declare v_case uuid := nullif(current_setting('ssmpd.rev_case', true), '')::uuid; c clinic_finance.cash_cases%rowtype; a clinic_finance.audit%rowtype; old_ clinic_finance.cash_cases%rowtype; new_id uuid;
begin
  if coalesce(current_setting('ssmpd.owner_confirmed', true), '') <> 'yes' then raise exception 'محتاج كلمة المالك — ssmpd.owner_confirmed'; end if;
  perform clinic_finance.lock_day();
  select * into c from clinic_finance.cash_cases where id = v_case for update;
  select * into a from clinic_finance.audit where entity_id = v_case and action = 'cash_case_settle_reversed' order by created_at desc, id desc limit 1;
  if c.id is null or a.id is null then raise exception 'مفيش عكس متسجل على الملف ده'; end if;
  if c.settle_status is distinct from 'rejected' or c.status <> 'decided' or c.settle_reviewed_by is distinct from a.actor or c.settle_review_note is distinct from a.detail->>'note'
     or exists (select 1 from clinic_finance.platform_repairs x where x.case_id = c.id and x.status in ('pending', 'approved')) then
    raise exception 'حصل قرار جديد على الملف بعد العكس — مش هينفع يترجع أوتوماتيك'; end if;
  old_ := jsonb_populate_record(null::clinic_finance.cash_cases, a.detail->'before');
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('cash_case_settlement', gen_random_uuid(), 'رجوع تسوية زيادة خزينة بعد عكسها', c.shift_id, a.actor) returning id into new_id;
  insert into clinic_finance.lines(entry_id, account, debit, credit) select new_id, l.account, l.credit, l.debit from clinic_finance.lines l where l.entry_id = (a.detail->>'reversed_by')::uuid order by l.debit;
  update clinic_finance.cash_cases set settle_status = old_.settle_status, settle_entry_id = old_.settle_entry_id, settle_reviewed_by = old_.settle_reviewed_by,
    settle_reviewed_at = old_.settle_reviewed_at, decision = old_.decision, decision_note = old_.decision_note, settle_review_note = old_.settle_review_note, updated_by = a.actor, updated_at = now() where id = c.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (a.actor, 'cash_case_settle_reversal_undone', c.id, jsonb_build_object('entry', a.detail->'entry', 'posted_again_by', new_id));
end $und$;
-- <<< undo <<<
$ops$);
create temp table _w(k text primary key, id uuid not null default gen_random_uuid(), u uuid not null default gen_random_uuid()) on commit drop;
insert into _w(k) values ('cashier'), ('cashier2'), ('asker'), ('keeper'), ('holder'), ('owner'), ('other');
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'ssr-' || left(u::text, 8) || '@invalid.test', now(), now() from _w;
insert into public.admins(id, user_id, email, name, role, active) select id, u, 'ssr-' || left(u::text, 8) || '@invalid.test', 'تجربة ' || k || ' (rollback)',
  case when k = 'owner' then 'super_admin' when k like 'cashier%' then 'reception' else 'financial_manager' end, true from _w;
insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update) select id, 'accounting', true, true, true from _w where k in ('asker', 'keeper', 'holder', 'other');
create function pg_temp.w(p text) returns uuid language sql as $f$ select id from _w where k = p $f$;
create function pg_temp.call(p_who text, p_action text, p jsonb, p_token uuid default null) returns jsonb language plpgsql as $f$
declare s text; v jsonb; m text; hh text; home text := current_user; begin
  select u::text into s from _w where k = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', s, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', s, true), set_config('role', 'authenticated', true);
  begin
    if p_action = 'inbox' then v := public.clinic_review_inbox();
    elsif p_action = 'decide' then v := to_jsonb(public.clinic_finance_case_decide((p->>'id')::uuid, 'center', p->>'note', null, p_token));
    elsif p_action = 'settle_request' then v := public.clinic_finance_case_settle('request', p, p_token);
    elsif p_action = 'settle_review' then v := public.clinic_finance_case_settle('review', p, p_token);
    elsif p_action = 'receive' then v := public.clinic_finance_platform_custody('receive', p, p_token);
    else v := public.clinic_finance_platform_repair(p_action, p, p_token); end if;
  exception when others then get stacked diagnostics m = message_text, hh = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', hh); end;
  perform set_config('role', home, true), set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create function pg_temp.bal(p_account text) returns numeric language sql as $f$ select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = p_account $f$;
create function pg_temp.post(p_source text, p_shift uuid, p_by uuid, p_at timestamptz, p_debit text, p_credit text, p_amount numeric, p_id uuid default gen_random_uuid()) returns void language plpgsql as $f$
declare e uuid; begin
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by, created_at) values (p_source, p_id, 'تجربة (rollback)', p_shift, p_by, p_at) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, p_debit, p_amount, 0), (e, p_credit, 0, p_amount);
end $f$;

create function pg_temp.run_rev(p_entry uuid, p_amount numeric, p_ok text) returns text language plpgsql as $f$
begin
  perform set_config('ssmpd.rev_entry', p_entry::text, true), set_config('ssmpd.rev_amount', p_amount::text, true), set_config('ssmpd.rev_reason', 'تجربة عكس', true), set_config('ssmpd.owner_confirmed', p_ok, true);
  execute (select b from _body where k = 'body'); return 'done';
exception when others then return left(sqlerrm, 300);
end $f$;
do $t$
declare br uuid := gen_random_uuid(); m uuid := gen_random_uuid(); d uuid := gen_random_uuid(); cu uuid := gen_random_uuid(); sm uuid := gen_random_uuid(); s1 uuid := gen_random_uuid(); s0 uuid := gen_random_uuid();
  a text[] := '{}'; code text; i int; c1 uuid; h1 uuid; k1 uuid := gen_random_uuid(); t0 timestamptz := now() - interval '3 hours'; e1 uuid; v jsonb; x jsonb; y jsonb; r text; r2 text; r3 text;
  inc0 numeric; tr0 numeric; snap jsonb; n0 bigint; rep uuid;
begin
  insert into public.inventory_branches(id, name) values (br, 'SSR ' || br);
  insert into public.admin_active_branch(admin_id, branch_id) select id, br from _w on conflict (admin_id) do update set branch_id = excluded.branch_id;
  for i in 1..3 loop
    code := 'SSR' || i || left(replace(gen_random_uuid()::text, '-', ''), 6); a := a || code;
    insert into clinic_finance.accounts(code, name, kind) values (code, 'SSR dry-run (rollback) ' || i, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (code, false, true);
  end loop;
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, branch_id) values (m, 'SSR main ' || m, 0, pg_temp.w('owner'), 'main', a[1], br);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id) values
    (d, 'SSR drawer ' || m, 0, pg_temp.w('owner'), 'collection', a[2], pg_temp.w('cashier'), m, br), (cu, 'SSR custody ' || m, 0, pg_temp.w('owner'), 'collection', a[3], pg_temp.w('holder'), m, br);
  perform set_config('ssmpd.platform_custody_setup', 'on', true);
  update clinic_finance.registers set assigned_to = pg_temp.w('holder') where id in (select c.register_id from clinic_finance.platform_custody c where c.active);
  update clinic_finance.platform_custody set holder_id = pg_temp.w('holder') where active; get diagnostics i = row_count;
  perform set_config('ssmpd.platform_custody_setup', '', true);
  if i = 0 then insert into clinic_finance.platform_custody(register_id, holder_id, start_date, active) values (cu, pg_temp.w('holder'), current_date - 1, true); end if;

  -- an older surplus of 40 of the same drawer, still open; then 400 collected, a platform share of 60 left the book, 401.25 counted and handed over: +61.25, the 60 is in it
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opened_at, status, opening_book, branch_id) values (s0, d, pg_temp.w('cashier'), gen_random_uuid(), t0 - interval '1 day', 'open', 0, br);
  perform pg_temp.post('manual', s0, pg_temp.w('owner'), t0 - interval '1 day', a[2], '4119', 100);
  update clinic_finance.shifts set status = 'reviewed', closed_at = t0 - interval '20 hours', counted = 140 where id = s0;
  insert into clinic_finance.cash_cases(shift_id, difference, updated_by) values (s0, 40, pg_temp.w('cashier'));
  perform pg_temp.post('treasury_transfer_out', s0, pg_temp.w('owner'), t0 - interval '20 hours', '1119', a[2], 140);
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opened_at, status, opening_book, branch_id) values (s1, d, pg_temp.w('cashier'), gen_random_uuid(), t0, 'open', 0, br);
  perform pg_temp.post('manual', s1, pg_temp.w('owner'), t0, a[2], '4119', 400);
  insert into clinic_finance.platform_handovers(register_id, from_shift, total, created_by, created_at) values (d, s1, 60, pg_temp.w('cashier'), t0) returning id into h1;
  perform pg_temp.post('platform_share_out', s1, pg_temp.w('cashier'), t0, '1119', a[2], 60, h1);
  update clinic_finance.shifts set status = 'reviewed', closed_at = t0 + interval '1 hour', counted = 401.25 where id = s1;
  insert into clinic_finance.cash_cases(shift_id, difference, status, decision, decision_note, updated_by) values (s1, 61.25, 'decided', 'no_employee_charge', 'تجربة', pg_temp.w('other')) returning id into c1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from _w where k = 'keeper'), 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', (select u::text from _w where k = 'keeper'), true);
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opened_at, status, opening_book, is_main, branch_id) values (sm, m, pg_temp.w('keeper'), gen_random_uuid(), t0, 'open', 0, true, br);
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  perform pg_temp.post('treasury_transfer_out', s1, pg_temp.w('owner'), t0 + interval '1 hour', '1119', a[2], 401.25, k1);
  perform pg_temp.post('treasury_transfer_in', sm, pg_temp.w('owner'), t0 + interval '1 hour', a[1], '1119', 401.25, k1);

  inc0 := pg_temp.bal('4119'); tr0 := pg_temp.bal('1119');
  v := pg_temp.call('asker', 'settle_request', jsonb_build_object('id', c1, 'kind', 'surplus_income', 'note', 'تجربة'), gen_random_uuid());
  x := pg_temp.call('other', 'settle_review', jsonb_build_object('id', c1, 'approve', true, 'note', 'تجربة'), gen_random_uuid());
  select settle_entry_id into e1 from clinic_finance.cash_cases where id = c1;
  insert into _r values (1, e1 is not null and pg_temp.bal('4119') = inc0 - 61.25, 'the mistake: the surplus with the platform share in it became income ' || coalesce(v->>'error', '') || coalesce(x->>'error', ''));
  y := pg_temp.call('asker', 'request', jsonb_build_object('id', c1, 'note', 'سبب'), gen_random_uuid());
  insert into _r values (2, y->>'error' like '%تسوية بالفعل%', 'no screen can put it right now: ' || coalesce(y->>'error', '-'));
  select to_jsonb(c) into snap from clinic_finance.cash_cases c where id = c1; select count(*) into n0 from clinic_finance.entries;
  r := pg_temp.run_rev(e1, 60, 'no'); r2 := pg_temp.run_rev(e1, 61.25, 'yes'); r3 := pg_temp.run_rev(gen_random_uuid(), 60, 'yes');
  insert into _r values (3, r like '%كلمة المالك%' and r2 like '%ظرف المنصات%' and r3 like '%مش تسوية زيادة%' and (select count(*) from clinic_finance.entries) = n0 and (select to_jsonb(c) from clinic_finance.cash_cases c where id = c1) = snap,
    'without his word, with the whole surplus or another entry: refused, nothing written');
  r := pg_temp.run_rev(e1, 60, 'yes');
  insert into _r values (4, r = 'done' and pg_temp.bal('4119') = inc0 - 1.25 and pg_temp.bal('1119') = tr0 and clinic_finance.case_settle_book(d) = -100 and (select count(*) from clinic_finance.entries) = n0 + 1
    and exists (select 1 from clinic_finance.entries where id = e1), 'reversed: only the real 1.25 is still income, the envelope still on its way, one new entry, the old one still there: ' || r);
  insert into _r values (5, (select settle_status = 'rejected' and settle_entry_id is null and status = 'decided' and decision = 'correct_records' from clinic_finance.cash_cases where id = c1)
    and exists (select 1 from clinic_finance.audit where entity_id = c1 and action = 'cash_case_settle_reversed' and detail->'before' = snap), 'the case is finished as a records correction and its old row is in the audit');
  r := pg_temp.run_rev(e1, 60, 'yes');
  insert into _r values (6, r like '%اترجع قبل كده%', 'a second run is refused');
  v := pg_temp.call('asker', 'settle_request', jsonb_build_object('id', c1, 'kind', 'surplus_income', 'note', 'تجربة'), gen_random_uuid());
  insert into _r values (12, v->>'error' like '%طلب تصحيح السجلات%', 'nobody can ask to settle it again: ' || coalesce(v->>'error', '-'));
  -- the undo, and then the reversal once more
  begin
    perform set_config('ssmpd.rev_case', c1::text, true); execute (select b from _body where k = 'undo');
    insert into _r values (7, pg_temp.bal('4119') = inc0 - 61.25 and (select to_jsonb(c) - 'updated_at' - 'updated_by' from clinic_finance.cash_cases c where id = c1) = snap - 'updated_at' - 'updated_by', 'the undo: the settlement counts again and the case has its old row');
  exception when others then insert into _r values (7, false, 'undo: ' || sqlerrm); end;
  r := pg_temp.run_rev(e1, 60, 'yes');
  v := pg_temp.call('asker', 'request', jsonb_build_object('id', c1, 'note', 'فلوس المنصات'), gen_random_uuid()); rep := (v->>'id')::uuid;
  x := pg_temp.call('keeper', 'review', jsonb_build_object('id', rep, 'approve', true, 'shortage', 0), gen_random_uuid());
  insert into _r values (8, r = 'done' and x->>'status' = 'approved' and pg_temp.bal('1119') = tr0 and pg_temp.bal(a[1]) = 341.25 and clinic_finance.case_settle_book(d) = -40 and pg_temp.bal('4119') = inc0 - 1.25,
    'then the screen: the share leaves the safe for its envelope, no income ' || coalesce(v->>'error', '') || coalesce(x->>'error', ''));
  begin execute (select b from _body where k = 'undo'); r2 := 'done'; exception when others then r2 := sqlerrm; end;
  insert into _r values (9, r2 like '%قرار جديد%', 'the undo is refused once the repair is in the books');
  v := pg_temp.call('asker', 'settle_request', jsonb_build_object('id', c1, 'kind', 'surplus_income', 'note', 'تجربة'), gen_random_uuid());
  insert into _r values (10, clinic_finance.case_todo(c1) is null and v ? 'error' and pg_temp.bal('4119') = inc0 - 1.25,
    'the case is finished: nothing left to decide, and it cannot be settled again: ' || coalesce(v->>'error', '-'));
  insert into _r values (11, not exists (select 1 from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.shift_id in (s0, s1, sm) group by e.id having sum(l.debit) <> sum(l.credit)), 'every entry balances');
exception when others then insert into _r values (90, false, 'stopped: ' || sqlerrm);
end $t$;
insert into _r select 99, count(*) = 12 and bool_and(ok is true), 'all rows' from _r;
select n, ok, what from _r order by n;
rollback;
