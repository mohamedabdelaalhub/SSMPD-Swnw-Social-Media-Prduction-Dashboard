-- LIVE dry-run of 20261211100000_desk_payout_handover_fix (everything rolled back): applies the body, then saves one desk payout row
-- unchanged (fires the trigger) — must not raise «record "new" has no field "status"».
begin;
-- >>> body >>>
set local lock_timeout = '5s';

create table clinic_finance.handover_fix_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.handover_fix_saved_defs enable row level security;
revoke all on clinic_finance.handover_fix_saved_defs from public, anon, authenticated;

do $$
declare d text; n int;
  sa text := 'if tg_table_name = ''doctor_payouts'' and new.status = ''approved'' and old.status is distinct from ''approved'' then';
  sb text := 'if tg_table_name = ''doctor_payouts'' and to_jsonb(new)->>''status'' = ''approved'' and to_jsonb(old)->>''status'' is distinct from ''approved'' then';
begin
  d := pg_get_functiondef('clinic_finance.payout_branch_guard()'::regprocedure);
  n := (length(d) - length(replace(d, sa, ''))) / length(sa);
  if n <> 1 then raise exception 'payout_branch_guard: الجملة المتوقعة موجودة % مرة بدل مرة واحدة', n; end if;
  insert into clinic_finance.handover_fix_saved_defs values ('clinic_finance.payout_branch_guard()', d);
  execute replace(d, sa, sb);
end $$;
revoke all on function clinic_finance.payout_branch_guard() from public, anon, authenticated, service_role;

-- <<< body <<<
do $$ declare n int; begin
  update clinic_finance.desk_payouts set receipt_path = receipt_path where payout_id = (select payout_id from clinic_finance.desk_payouts order by payout_id limit 1);
  get diagnostics n = row_count; raise notice 'desk payout rows saved through the trigger: %', n;
end $$;
rollback;
