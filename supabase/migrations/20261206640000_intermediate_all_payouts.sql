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
begin;
set local lock_timeout = '5s';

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

commit;
