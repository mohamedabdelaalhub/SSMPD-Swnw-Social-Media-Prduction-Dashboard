-- LIVE dry-run, no migration: a drawer pays an approved request only from its OWN shift's cash. Everything ROLLS BACK. As postgres. Invented people and amounts, no names.
-- The case: a cashier's shift of yesterday is ended and counted but not received yet; today's shift is on the same drawer. Before 20261224300000 the limit added the two.
-- Rows 6-8 show how the two shifts read once both are received (what the settlement screen would offer), if the notes really came from yesterday's envelope and if they did not.
-- ONLY AFTER CLOSING: it holds the finance day lock until its rollback.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.rpc(p_who uuid, p_sql text, p_action text, p jsonb, p_token uuid, p_ws uuid default null) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p_action, p, p_token, p_ws;
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;

do $$
declare res jsonb := '[]'; at text := 'people'; home text := current_user; ws uuid; br uuid := gen_random_uuid(); m uuid := gen_random_uuid(); who uuid[] := '{}'; us uuid[] := '{}'; d uuid; old uuid; new uuid; sm uuid := gen_random_uuid();
  u uuid; g uuid; code text; i int; en uuid; v jsonb; w jsonb; x jsonb; y jsonb; ro uuid; rn uuid; r1 uuid; r2 uuid; lim0 numeric; lim1 numeric; e_ text; env numeric; tr uuid; co uuid; cn uuid; early numeric; a_old numeric; a_new numeric; d_old numeric; d_new numeric; n int;
  cash constant text := 'select public.clinic_finance_treasury_command($1, $2, $3) where $4 is null';
  req constant text := 'select public.clinic_finance_drawer_request($1, $2) where $3 is null and $4 is null';
begin
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  insert into public.inventory_branches(id, name) values (br, 'DPS ' || br);
  for i in 1..4 loop
    u := gen_random_uuid(); us := us || u;
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'dps-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'dps-' || left(u::text, 8) || '@invalid.test', 'تجربة درج ' || i || ' (rollback)', case when i < 4 then 'reception' else 'financial_manager' end, true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i < 4 then array['view', 'book', 'execute', 'collect'] else array['view'] end) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (g, br) on conflict (admin_id) do update set branch_id = excluded.branch_id;
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (who[4], 'accounting', true, true, true, false) on conflict do nothing;
  at := 'main safe';
  code := 'DPSM' || left(replace(gen_random_uuid()::text, '-', ''), 6);
  insert into clinic_finance.accounts(code, name, kind) values (code, 'DPS dry-run (rollback)', 'asset'); insert into clinic_finance.account_config(code, is_system, is_postable) values (code, false, true);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, branch_id) values (m, 'DPS main ' || m, 0, who[4], 'main', code, br);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', us[4], 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', us[4]::text, true);
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, status, opening_book, is_main, branch_id) values (sm, m, who[4], gen_random_uuid(), 'open', 0, true, br);
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);

  -- 1: the refusal. 2: yesterday's envelope arrives with the notes missing. 3: it arrives whole.
  for i in 1..3 loop
    at := 'drawer ' || i; d := gen_random_uuid(); old := gen_random_uuid(); new := gen_random_uuid();
    code := 'DPS' || i || left(replace(gen_random_uuid()::text, '-', ''), 6);
    insert into clinic_finance.accounts(code, name, kind) values (code, 'DPS dry-run (rollback) ' || i, 'asset'); insert into clinic_finance.account_config(code, is_system, is_postable) values (code, false, true);
    insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id) values (d, 'DPS drawer ' || d, 0, who[4], 'collection', code, who[i], m, br);
    insert into clinic_finance.shifts(id, register_id, cashier_id, token, status, opening_book, branch_id, opened_at) values (old, d, who[i], gen_random_uuid(), 'open', 0, br, now() - interval '1 day');
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by, created_at) values ('manual', gen_random_uuid(), 'DPS dry-run (rollback)', old, who[4], now() - interval '20 hours') returning id into en;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (en, code, 500, 0), (en, '4110', 0, 500);
    v := pg_temp.rpc(who[i], cash, 'end_shift', jsonb_build_object('shift_id', old, 'counts', '{"200": 3, "50": 1}'::jsonb, 'note', 'تجربة زيادة'), gen_random_uuid()); if v ? 'error' then raise exception 'end old: %', v->>'error'; end if;
    insert into clinic_finance.shifts(id, register_id, cashier_id, token, status, opening_book, branch_id, opened_at) values (new, d, who[i], gen_random_uuid(), 'open', 0, br, now());
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by, created_at) values ('manual', gen_random_uuid(), 'DPS dry-run (rollback)', new, who[4], now() - interval '2 hours') returning id into en;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (en, code, 600, 0), (en, '4110', 0, 600);
    -- what is really paid is an «incentive»: an advance also needs an employee of the drawer's branch. The one that must be refused is an advance: the cash check comes first.
    insert into clinic_finance.drawer_requests(kind, subject, subject_name, amount, reason, requested_by, token, status, approved_by, approved_at) values ('incentive', 'dps-' || i || '-a', 'تجربة', 500, 'تجربة حافز', who[i], gen_random_uuid(), 'approved', who[4], now()) returning id into r1;
    insert into clinic_finance.drawer_requests(kind, subject, subject_name, amount, reason, requested_by, token, status, approved_by, approved_at) values ('advance', 'dps-' || i || '-b', 'تجربة', 600, 'تجربة سلفة', who[i], gen_random_uuid(), 'approved', who[4], now()) returning id into r2;

    if i = 1 then
      lim0 := clinic_finance.cash_limit(new);
      v := pg_temp.rpc(who[1], req, 'pay', jsonb_build_object('id', r1), null); lim1 := clinic_finance.cash_limit(new);
      res := res || jsonb_build_array(jsonb_build_array('1 yesterday 500 in the books, counted 650, not received; today 600: the limit is today''s 600, not the two together; an approved 500 is paid, 100 left',
        lim0 = 600 and clinic_finance.shift_available(new) = 100 and not v ? 'error' and v->>'status' = 'paid' and lim1 = 100, concat_ws(' / ', lim0, v->>'error', v->>'status', lim1)));
      w := pg_temp.rpc(who[1], req, 'pay', jsonb_build_object('id', r2), null);
      res := res || jsonb_build_array(jsonb_build_array('2 «اتصرف» on an approved 600 with 100 in the drawer: refused, it says 100; nothing posted, the request still waits approved',
        w->>'error' like '%(100%' and clinic_finance.shift_cash(new) = 100 and (select status from clinic_finance.drawer_requests where id = r2) = 'approved' and not exists (select 1 from clinic_finance.entries where source = 'drawer_payout' and source_id = r2), concat_ws(' / ', w->>'error', w->>'status', clinic_finance.shift_cash(new))));
      begin   -- the second lock: the posting itself, without the screen's check
        perform set_config('request.jwt.claims', jsonb_build_object('sub', us[1], 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', us[1]::text, true);
        perform clinic_finance.post('drawer_payout', r2, 'DPS dry-run (rollback)', new, '1142', '1111', 600); e_ := 'POSTED';
      exception when others then e_ := sqlerrm; end;
      perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
      res := res || jsonb_build_array(jsonb_build_array('3 the posting itself refuses it too', e_ like 'الكاش المتاح لا يكفي للصرف%', e_));
      update clinic_finance.drawer_requests set amount = 100, kind = 'incentive' where id = r2;
      w := pg_temp.rpc(who[1], req, 'pay', jsonb_build_object('id', r2), null);
      res := res || jsonb_build_array(jsonb_build_array('4 the last 100 is paid: the drawer is at 0, never below', w->>'status' = 'paid' and clinic_finance.shift_cash(new) = 0, concat_ws(' / ', w->>'error', clinic_finance.shift_cash(new))));
      continue;
    end if;

    -- as it happened before the change: both paid, today's shift is 500 below zero
    at := 'overspent ' || i;
    foreach g in array array[r1, r2] loop
      insert into clinic_finance.entries(source, source_id, description, shift_id, created_by, created_at) values ('drawer_payout', g, 'DPS dry-run (rollback)', new, who[i], now() - interval '1 hour') returning id into en;
      insert into clinic_finance.lines(entry_id, account, debit, credit) select en, '1142', q.amount, 0 from clinic_finance.drawer_requests q where q.id = g;
      insert into clinic_finance.lines(entry_id, account, debit, credit) select en, '1111', 0, q.amount from clinic_finance.drawer_requests q where q.id = g;
      update clinic_finance.drawer_requests set status = 'paid', paid_shift = new, paid_at = now(), entry_id = en where id = g;
    end loop;
    v := pg_temp.rpc(who[i], cash, 'end_shift', jsonb_build_object('shift_id', new, 'counts', '{"20": 1}'::jsonb, 'note', 'تجربة زيادة'), gen_random_uuid());
    if i = 2 then res := res || jsonb_build_array(jsonb_build_array('5 a shift 500 below zero can still be ended with the 20 counted in it', not v ? 'error' and clinic_finance.shift_cash(new) = -500, concat_ws(' / ', v->>'error', clinic_finance.shift_cash(new)))); end if;
    if v ? 'error' then raise exception 'end new: %', v->>'error'; end if;
    -- today's envelope is received first
    at := 'receive ' || i;
    select id into tr from clinic_finance.treasury_transfers where from_shift = new and status = 'pending';
    w := pg_temp.rpc(who[4], cash, 'transfer_review', jsonb_build_object('id', tr, 'approve', true, 'counted', 20), gen_random_uuid()); if w ? 'error' then raise exception 'receive new: %', w->>'error'; end if;
    select id, difference into cn, d_new from clinic_finance.cash_cases where shift_id = new; early := clinic_finance.case_settle_amount(cn);
    env := case i when 2 then 130 else 650 end;   -- 130 = 650 less the 520 the drawer paid beyond its own cash
    select id into tr from clinic_finance.treasury_transfers where from_shift = old and status = 'pending';
    w := pg_temp.rpc(who[4], cash, 'transfer_review', jsonb_build_object('id', tr, 'approve', true, 'counted', env), gen_random_uuid()); if w ? 'error' then raise exception 'receive old: %', w->>'error'; end if;
    select id, difference into co, d_old from clinic_finance.cash_cases where shift_id = old; a_old := clinic_finance.case_settle_amount(co); a_new := clinic_finance.case_settle_amount(cn);
    if i = 2 then
      res := res || jsonb_build_array(jsonb_build_array('6 only today''s envelope received: its case would offer the whole 520 as a surplus - so nothing is settled before both are received', d_new = 520 and early = 520, concat_ws(' / ', d_new, early)));
      res := res || jsonb_build_array(jsonb_build_array('7 the notes came from yesterday''s envelope (130 left in it): -370 and +520 cancel; nothing to settle on yesterday, only the real 150 on today',
        d_old = -370 and a_old = 0 and a_new = 150, concat_ws(' / ', d_old, a_old, a_new, clinic_finance.case_todo(co), clinic_finance.case_todo(cn))));
    else
      res := res || jsonb_build_array(jsonb_build_array('8 yesterday''s envelope is whole (650): +150 and +520, both stay to be explained - the 520 came from somewhere else',
        d_old = 150 and a_old = 150 and a_new = 520, concat_ws(' / ', d_old, a_old, a_new)));
    end if;
  end loop;
  select count(*) into n from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.created_by = any(who) group by 1 having sum(l.debit) <> sum(l.credit)) z;
  res := res || jsonb_build_array(jsonb_build_array('9 every entry balances', n = 0, n::text));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z.x->>0, coalesce((z.x->>1)::boolean, false), z.x->>2 from jsonb_array_elements(res) with ordinality z(x, o) order by o;
end $$;
select step, ok, detail from _r order by n;
rollback;
