-- Rollback of 20261212300000_reception_visit_edit.sql: «تعديل الزيارة» goes away (the request RPC, the preview and the decision layer);
-- clinic_reception.review_operation goes back to the previous body. Fee moves already posted stay: they are normal reception journal
-- entries, and their rows stay readable in clinic_reception.visit_edit_lines. The table and the 'visit_edit' kind are kept when any
-- request of that kind exists (history); otherwise both are removed. The decision-notice label is reverted.
begin;
drop function if exists public.clinic_reception_visit_edit_request(uuid, uuid, jsonb, text, uuid);
drop function if exists public.clinic_reception_visit_edit_preview(uuid, uuid);
drop function if exists clinic_reception.review_operation(uuid, jsonb, uuid);
alter function clinic_reception.review_operation_before_visit_edit(uuid, jsonb, uuid) rename to review_operation;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;
drop function if exists clinic_reception.visit_edit_quote(uuid, uuid);

create or replace function clinic_reception.money_request_kind(p_kind text) returns boolean language sql immutable set search_path = pg_catalog as $$
  select p_kind in ('refund', 'service_void', 'method_fix', 'credit_note', 'package_cancel', 'receipt_amount_fix',
                    'doctor_payout', 'supplier_payout', 'expense', 'fund',
                    'claim_correction', 'claim_submit', 'claim_contractual', 'claim_loss', 'claim_payment')
$$;
revoke all on function clinic_reception.money_request_kind(text) from public, anon, authenticated;

do $$ declare d text; begin
  if exists (select 1 from clinic_reception.requests where kind = 'visit_edit') then
    raise notice 'visit_edit requests exist: the kind and clinic_reception.visit_edit_lines are kept as history'; return; end if;
  drop table if exists clinic_reception.visit_edit_lines;
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_reception.requests'::regclass and conname = 'requests_kind_check';
  if d is not null and position(', ''visit_edit''::text' in d) > 0 then
    execute 'alter table clinic_reception.requests drop constraint requests_kind_check';
    execute 'alter table clinic_reception.requests add constraint requests_kind_check ' || replace(d, ', ''visit_edit''::text', '');
  end if;
end $$;

do $$ declare d text; begin
  if to_regprocedure('clinic_reception.request_decision_notify()') is null then return; end if;
  d := pg_get_functiondef('clinic_reception.request_decision_notify()'::regprocedure);
  if position($a$when x = 'visit_edit' then 'تعديل زيارة' $a$ in d) = 0 then return; end if;
  d := replace(d, $a$when x = 'visit_edit' then 'تعديل زيارة' $a$, '');
  d := replace(d, $a$x not in ('service_void', 'visit_edit')$a$, $a$x not in ('service_void')$a$);
  execute d;
end $$;

notify pgrst, 'reload schema';
commit;
