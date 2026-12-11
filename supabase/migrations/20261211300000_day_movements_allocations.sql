-- «تفاصيل الحركة» (owner 2026-12-11: «اتحصّل في وردية تانية … ليه مش بيقول لي وردية مين؟ … مفهومش تواريخ»; sample «الشكل كويس»).
-- Before: each service of clinic_finance_day_movements carried 'payments' = only the receipts of the selected shift(s), and the screen
-- called «collected_total − collected_here» «اتحصّل في وردية تانية». Patient credit, package sessions and employee debt have no
-- receipt in any shift, so they were shown as «another shift» too (e.g. 78.52 of an 80 service used from the patient's credit at
-- «تنفيذ», 1.48 cash in this shift), and a real other-shift payment never said whose shift or when.
-- Now (read-only RPC, in-place anchor patch of the kept body clinic_finance.day_movements_before_money_scope; same scope, arguments
-- and grants; the money-scope wrapper is untouched): every service also gets 'allocations' — every amount that covers it, any shift:
--   source (payment / credit / package / employee), amount, at, here (inside the shown shift(s)), method, receipt_no, by (who took
--   the payment), shift (cashier, opened_at, register) and, for credit, credit_from (the latest credit to the patient before it:
--   journal source, at, receipt_no). Nothing else is changed or removed.
-- Rollback: supabase/rollbacks/20261211300000_day_movements_allocations.rollback.sql (restores the saved definition).
begin;

do $$ begin
  if to_regprocedure('clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)') is null then
    raise exception 'طبّق ملف نطاق الفلوس للاستقبال (20261205220500) أولًا'; end if;
  if to_regclass('clinic_finance.day_movements_alloc_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.day_movements_alloc_saved(name text primary key, def text not null);
revoke all on clinic_finance.day_movements_alloc_saved from public, anon, authenticated;
insert into clinic_finance.day_movements_alloc_saved
  values ('day_movements_before_money_scope', pg_get_functiondef('clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)'::regprocedure));

do $patch$
declare def text := (select def from clinic_finance.day_movements_alloc_saved where name = 'day_movements_before_money_scope');
  a1 text := $a$          'collected_total', coalesce((select sum(a.amount) from clinic_reception.allocations a where a.invoice_id = i.id), 0),$a$;
  b1 text := $a$          'collected_total', coalesce((select sum(a.amount) from clinic_reception.allocations a where a.invoice_id = i.id), 0),
          'allocations', coalesce((select jsonb_agg(jsonb_build_object(
              'source', ca.source, 'amount', ca.amount, 'at', coalesce(cp.created_at, ca.created_at),
              'here', cp.id is not null and exists (select 1 from al ah where ah.payment_id = cp.id),
              'method', cp.method, 'receipt_no', to_jsonb(cp)->>'receipt_no',
              'by', (select coalesce(nullif(trim(to_jsonb(ab)->>'name'), ''), 'موظف') from public.admins ab where ab.id = cp.created_by),
              'shift', (select jsonb_build_object('cashier', coalesce(nullif(trim(to_jsonb(sa)->>'name'), ''), 'موظف'), 'opened_at', sf.opened_at, 'register', sr.name)
                          from clinic_finance.shifts sf left join public.admins sa on sa.id = sf.cashier_id left join clinic_finance.registers sr on sr.id = sf.register_id
                         where cp.id is not null
                           and (sf.id = (select rs2.finance_shift_id from clinic_reception.shifts rs2 where rs2.id = cp.shift_id)
                                or (cp.shift_id is null and sf.cashier_id = cp.created_by and cp.created_at between sf.opened_at and coalesce(sf.closed_at, 'infinity'::timestamptz)))
                         order by sf.opened_at desc limit 1),
              'credit_from', case when ca.source = 'credit' then (
                  select jsonb_build_object('kind', jv.source, 'at', jv.created_at,
                           'receipt_no', (select to_jsonb(px)->>'receipt_no' from clinic_reception.payments px where px.id = jv.source_id))
                    from clinic_reception.journal jv join clinic_reception.journal_lines jl on jl.entry_id = jv.id and jl.account = '2150' and jl.credit > 0
                   where jv.workspace_id = ca.workspace_id and jv.dimensions->>'patient_id' = i.patient_id::text and jv.created_at <= ca.created_at
                   order by jv.created_at desc limit 1) end
            ) order by coalesce(cp.created_at, ca.created_at), ca.id)
            from clinic_reception.allocations ca left join clinic_reception.payments cp on cp.id = ca.payment_id where ca.invoice_id = i.id), '[]'),$a$;
begin
  if (length(def) - length(replace(def, a1, ''))) / length(a1) <> 1 then
    raise exception 'شكل دالة حركات اليوم اتغيّر؛ راجع الملف قبل التطبيق'; end if;
  execute replace(def, a1, b1);
end $patch$;

commit;
