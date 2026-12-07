-- Live dry-run for 20261206640000_intermediate_all_payouts.sql («خلّي مريم تصرف كل المصروفات») — needs 20261206620000 applied first.
-- Self-contained: the migration body verbatim (without begin/commit), then real roles (Mariam = the register's accountant cashier on her
-- live open shift, the financial manager, + a TEMPORARY plain accountant inside the transaction), then ROLLBACK. 20,000 fixture cash.
begin;
set local lock_timeout = '5s';
-- ===== migration 20261206640000 body (verbatim, without begin/commit) =====
-- «خلّي مريم تصرف كل المصروفات» (owner 2026-12-06 via main chat 7). After 20261206620000 («الخزينة الوسيطة»): Mariam's intermediate
-- register may pay ANY expense through the existing official request paths (general expenses of every category, petty requests, suppliers,
-- lab / dental / laser / social through their own requests, doctors' %, platforms …) — same conditions as before:
--   * the request is created by the register's cashier on her OWN open intermediate shift (each path's own check_shift),
--   * it is posted only when someone ELSE with FM / GM / super admin approves it (each path's own review + this re-check),
--   * no cap except the proven cash of the shift (post() already refuses more), alert-only above alert_amount (now also suppliers).
-- Generic rule: clinic_finance.intermediate_any_pay_ok(shift) = the shift is an open intermediate shift, the poster is FM / GM / super
-- admin, and the poster is NOT the shift's cashier. Two anchor patches (saved for rollback):
--   * register_direction: 'pay' on that receive-only register is allowed for its cashier (to file a request) and for such an approver;
--   * cash_line_guard: a credit on that shift is allowed for such an approver.
-- Everything else stays as it was: other collection drawers are still receive-only; the cashier herself can never post a payout from it
-- (except the paths that were already open to every cashier: shift expenses / drawer requests with their own limits).
-- Also: the alert trigger covers supplier payments, the week summary and the screen list supplier payments and «مصروفات» of any category.
-- Nothing removed. Rollback: supabase/rollbacks/20261206640000_intermediate_all_payouts.rollback.sql
-- Live dry-run (ROLLBACK): tests/intermediate-all-payouts-live-rollback.sql

do $$ begin
  if to_regclass('clinic_finance.intermediate_registers') is null or to_regprocedure('clinic_finance.intermediate_pay_ok(text,uuid,uuid,numeric)') is null then
    raise exception 'طبّق 20261206620000 (الخزينة الوسيطة) الأول'; end if;
  if to_regprocedure('clinic_finance.intermediate_any_pay_ok(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into clinic_finance.intermediate_saved_defs(name, def) values
  ('all_register_direction', pg_get_functiondef('clinic_finance.register_direction(uuid,text)'::regprocedure)),
  ('all_cash_line_guard', pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure)),
  ('all_intermediate_alert', pg_get_functiondef('clinic_finance.intermediate_alert()'::regprocedure)),
  ('all_intermediate_week', pg_get_functiondef('clinic_finance.intermediate_week(uuid,date,date)'::regprocedure)),
  ('all_clinic_finance_intermediate', pg_get_functiondef('public.clinic_finance_intermediate(text,jsonb,uuid)'::regprocedure));

create function clinic_finance.intermediate_any_pay_ok(p_shift uuid) returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select coalesce(clinic_finance.intermediate_open_shift(p_shift) and clinic_finance.intermediate_approver()
    and exists (select 1 from clinic_finance.shifts s where s.id = p_shift and s.cashier_id is distinct from public.my_admin_id()), false)
$$;
revoke all on function clinic_finance.intermediate_any_pay_ok(uuid) from public, anon, authenticated;

do $$
declare d text; n int;
  pairs text[][] := array[
    array['clinic_finance.register_direction(uuid,text)',
          $a$elsif p_direction='pay' and mode='receive' then raise exception$a$,
          $b$elsif p_direction='pay' and mode='receive' and not (clinic_finance.intermediate_own_shift(p_shift) or clinic_finance.intermediate_any_pay_ok(p_shift)) then raise exception$b$],
    array['clinic_finance.cash_line_guard()',
          $a$and e.source<>'shift_expense'$a$,
          $b$and not clinic_finance.intermediate_any_pay_ok(e.shift_id) and e.source<>'shift_expense'$b$],
    array['public.clinic_finance_intermediate(text,jsonb,uuid)',
          $a$            order by st.created_at desc limit 30)) z),$a$,
          $b$            order by st.created_at desc limit 30)
          union all
          (select jsonb_build_object('kind', 'supplier', 'id', spx.id, 'at', spx.created_at, 'amount', spx.amount, 'status', spx.status,
                  'details', coalesce((select su.name from public.inventory_suppliers su where su.id = spx.supplier_id), 'مورد') || ' — ' || spx.reference,
                  'by', (select name from public.admins where id = spx.created_by), 'reviewed_by', (select name from public.admins where id = (to_jsonb(spx)->>'reviewed_by')::uuid),
                  'over_alert', spx.amount > i.alert_amount)
             from clinic_finance.supplier_actions spx join clinic_finance.shifts s on s.id = spx.shift_id
            where s.register_id = g.id and spx.kind = 'supplier_payment' and spx.method = 'cash'
            order by spx.created_at desc limit 30)) z),$b$]];
  i int;
begin
  for i in 1 .. array_length(pairs, 1) loop
    d := pg_get_functiondef(pairs[i][1]::regprocedure);
    n := (length(d) - length(replace(d, pairs[i][2], ''))) / length(pairs[i][2]);
    if n <> 1 then raise exception 'نقطة الربط في % اتغيّرت (لقيتها % مرة، md5 %)', pairs[i][1], n, md5(d); end if;
    execute replace(d, pairs[i][2], pairs[i][3]);
  end loop;
end $$;

-- the alert now also covers supplier payments, and names the request kind
create or replace function clinic_finance.intermediate_alert() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare reg uuid; lim numeric; amt numeric; what text; msg text;
begin
  if new.shift_id is null or not clinic_finance.intermediate_open_shift(new.shift_id) then return new; end if;
  if tg_table_name = 'doctor_payouts' then
    if new.method <> 'cash' then return new; end if; amt := new.gross - new.withheld; what := 'صرف لطبيب';
  elsif tg_table_name = 'requests' then
    amt := new.amount; what := case when new.kind = 'general_expense' and new.payload->>'category' = 'electricity' then 'كهربا'
                                    when new.kind = 'general_expense' then 'مصروف' when new.kind = 'expense' then 'نثريات' else 'طلب صرف' end;
  elsif tg_table_name = 'supplier_actions' then
    if new.kind <> 'supplier_payment' or new.method is distinct from 'cash' then return new; end if; amt := new.amount; what := 'سداد مورد';
  else
    if new.method <> 'cash' then return new; end if; amt := new.amount; what := 'سداد منصة';
  end if;
  reg := clinic_finance.intermediate_register_of(new.shift_id);
  select alert_amount into lim from clinic_finance.intermediate_registers where register_id = reg;
  if lim is null or amt is null or amt <= lim then return new; end if;
  msg := left('تنبيه: طلب ' || what || ' من ' || (select r.name from clinic_finance.registers r where r.id = reg) || ' بمبلغ '
    || to_char(amt, 'FM999,999,990.00') || ' ج — أكبر من ' || to_char(lim, 'FM999,999,990') || ' ج. مستني اعتمادك.', 200);
  insert into public.staff_notifications(recipient_admin_id, kind, title)
  select x, 'treasury_alert', msg from clinic_finance.intermediate_approver_ids() x where x is distinct from new.created_by;
  insert into clinic_finance.intermediate_reminders(register_id, kind, for_date, source_id, message, summary, recipients)
  values (reg, 'alert', (now() at time zone 'Africa/Cairo')::date, new.id, msg, jsonb_build_object('amount', amt, 'limit', lim, 'what', what),
          (select coalesce(jsonb_agg(jsonb_build_object('admin_id', x, 'dashboard', true)), '[]'::jsonb) from clinic_finance.intermediate_approver_ids() x where x is distinct from new.created_by))
  on conflict do nothing;
  return new;
end $$;
revoke all on function clinic_finance.intermediate_alert() from public, anon, authenticated;
create trigger intermediate_alert_supplier after insert on clinic_finance.supplier_actions for each row execute function clinic_finance.intermediate_alert();

-- week summary: «electricity» now carries every general / petty expense of the register; suppliers and «other» payouts are added
do $$
declare d text := pg_get_functiondef('clinic_finance.intermediate_week(uuid,date,date)'::regprocedure);
  a constant text := $a$'electricity', (select coalesce(sum(credit), 0) from mv where source = 'general_expense'),$a$;
  b constant text := $b$'electricity', (select coalesce(sum(credit), 0) from mv where source in ('general_expense', 'expense')),
    'suppliers', (select coalesce(sum(credit), 0) from mv where source = 'supplier_payment'),
    'other_paid', (select coalesce(sum(credit), 0) from mv where source not in ('general_expense', 'expense', 'supplier_payment', 'doctor_payment',
                     'month_end_settlement', 'shift_instapay_deposit', 'treasury_transfer_out', 'treasury_peer_in')),$b$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في intermediate_week اتغيّرت (md5 %)', md5(d); end if;
  execute replace(d, a, b);
end $$;

-- ===== checks (real roles; everything below is rolled back) =====
create temp table ap_result(step text, ok boolean, detail text) on commit drop;
do $$
declare mar uuid := '55b4f324-bb44-4890-9a4c-e5b4fcb1f750'; mar_u uuid; fm uuid; fm_u uuid; acc uuid; acc_u uuid; reg uuid; sh uuid; rid uuid; sid uuid; sup uuid;
  c0 numeric; c1 numeric; other uuid;
begin
  select user_id into mar_u from public.admins where id = mar and active;
  select id, user_id into fm, fm_u from public.admins where active and role = 'financial_manager' and user_id is not null order by created_at limit 1;
  acc_u := gen_random_uuid();
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (acc_u, 'authenticated', 'authenticated', 'ap-acc-dryrun-' || left(acc_u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (acc_u, 'ap-acc-dryrun-' || left(acc_u::text, 8) || '@invalid.test', 'تجربة محاسب (rollback)', 'accountant', true) returning id into acc;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (acc, 'accounting', true, true, true, false)
    on conflict (admin_id, module_key) do update set can_view = true, can_create = true, can_update = true;
  select register_id into reg from clinic_finance.intermediate_registers limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  select id into sh from clinic_finance.shifts where register_id = reg and cashier_id = mar and status = 'open' and ended_at is null order by opened_at desc limit 1;
  if sh is null then sh := public.clinic_finance_open_shift(reg, gen_random_uuid()); end if;
  perform clinic_finance.post('treasury_peer_in', gen_random_uuid(), 'تجربة rollback — استلام من زميل', sh, '1111', '1119', 20000);
  insert into ap_result values ('00 setup', true, 'shift ' || sh || ', cash ' || clinic_finance.shift_cash(sh));
  -- 01 internet bill 550 (general expense «other») by Mariam on her shift
  begin
    rid := public.clinic_finance_request(jsonb_build_object('kind', 'general_expense', 'category', 'other', 'method', 'cash', 'shift_id', sh,
             'amount', 550, 'reason', 'تجربة rollback — فاتورة النت', 'evidence', 'فاتورة تجربة'), gen_random_uuid());
    insert into ap_result values ('01 Mariam requests the internet bill 550', exists (select 1 from clinic_finance.requests where id = rid and status = 'pending' and shift_id = sh), rid::text);
  exception when others then insert into ap_result values ('01 Mariam requests the internet bill 550', false, sqlerrm); end;
  -- 02 Mariam can never post a payout from her shift herself
  begin
    perform clinic_finance.post('general_expense', rid, 'تجربة', sh, '5224', '1111', 550);
    insert into ap_result values ('02 Mariam cannot pay without approval', false, 'NOT refused');
  exception when others then insert into ap_result values ('02 Mariam cannot pay without approval', true, sqlerrm); end;
  -- 03 a plain accountant cannot approve
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc_u::text, true);
  begin
    perform public.clinic_finance_review_request(rid, true, 'تجربة اعتماد');
    insert into ap_result values ('03 plain accountant cannot approve', false, 'NOT refused');
  exception when others then insert into ap_result values ('03 plain accountant cannot approve', true, sqlerrm); end;
  -- 04 the FM approves → paid from her shift
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  c0 := clinic_finance.shift_cash(sh);
  begin
    perform public.clinic_finance_review_request(rid, true, 'تجربة اعتماد فاتورة النت');
    c1 := clinic_finance.shift_cash(sh);
    insert into ap_result values ('04 FM approves → paid from her shift', c1 = c0 - 550 and (select status from clinic_finance.requests where id = rid) = 'approved', c0 || ' → ' || c1);
  exception when others then insert into ap_result values ('04 FM approves → paid from her shift', false, sqlerrm); end;
  -- 05 supplier payment 100 by Mariam → 06 the FM approves
  select s.id into sup from public.inventory_suppliers s where s.active and clinic_finance.supplier_balance(s.id) >= 100 order by s.name limit 1;
  if sup is null then
    insert into ap_result values ('05 Mariam supplier payment from her shift', true, 'SKIPPED — no supplier with 100 due on live');
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
    begin
      sid := public.clinic_finance_supplier_command('request', jsonb_build_object('kind', 'supplier_payment', 'supplier_id', sup, 'amount', 100, 'method', 'cash',
               'shift_id', sh, 'reference', 'تجربة rollback', 'note', 'تجربة سداد مورد'), gen_random_uuid());
      insert into ap_result values ('05 Mariam supplier payment from her shift', exists (select 1 from clinic_finance.supplier_actions where id = sid and shift_id = sh and status = 'pending'), sup::text);
    exception when others then insert into ap_result values ('05 Mariam supplier payment from her shift', false, sqlerrm); end;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
    c0 := clinic_finance.shift_cash(sh);
    begin
      perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', sid, 'approve', true, 'note', 'تجربة اعتماد مورد'), gen_random_uuid());
      c1 := clinic_finance.shift_cash(sh);
      insert into ap_result values ('06 FM approves the supplier payment → paid from her shift', c1 = c0 - 100, c0 || ' → ' || c1);
    exception when others then insert into ap_result values ('06 FM approves the supplier payment → paid from her shift', false, sqlerrm); end;
  end if;
  -- 07 the FM still cannot pay from any OTHER collection drawer
  select s.id into other from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
   where s.status = 'open' and not s.is_main and r.treasury_kind = 'collection' and s.register_id <> reg limit 1;
  if other is null then insert into ap_result values ('07 other drawers stay receive-only', true, 'no other open drawer');
  else
    begin
      perform clinic_finance.post('supplier_payment', gen_random_uuid(), 'تجربة', other, '2111', '1111', 1);
      insert into ap_result values ('07 other drawers stay receive-only', false, 'NOT refused');
    exception when others then insert into ap_result values ('07 other drawers stay receive-only', true, sqlerrm); end;
  end if;
  -- 08 the screen lists it and the week summary counts it
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin
    insert into ap_result values ('08 screen + week summary', (public.clinic_finance_intermediate('status', '{}'::jsonb, null)->'week'->>'electricity')::numeric >= 550,
      left((public.clinic_finance_intermediate('status', '{}'::jsonb, null)->'week')::text, 200));
  exception when others then insert into ap_result values ('08 screen + week summary', false, sqlerrm); end;
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from ap_result order by step;
do $$ begin if exists (select 1 from ap_result where not ok) then raise exception 'intermediate all payouts live check failed'; end if; end $$;
rollback;
