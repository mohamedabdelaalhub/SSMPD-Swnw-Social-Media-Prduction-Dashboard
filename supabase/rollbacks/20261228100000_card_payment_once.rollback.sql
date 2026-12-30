-- Exact rollback of 20261228100000_card_payment_once.sql: the old conditions come back, no row changes.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$ begin
  if to_regprocedure('clinic_finance.ec_payment_in_file(uuid)') is null then raise exception 'الملف ده مش متطبق'; end if;
end $$;
do $$
declare f regprocedure; b text; n int; a constant text := 'not clinic_finance.ec_payment_in_file(m.id)'; z constant text := 'not exists (select 1 from clinic_finance.ec_sheet_outbox o where o.op = ''payment_row'' and o.ref_id = m.id and o.status = ''done'')';
begin
  select count(*), min(p.oid::regprocedure::text) into n, b from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'ro_inner') and p.prosrc like '%ec_partner_payments%' and position(a in p.prosrc) > 0;
  if n <> 1 then raise exception 'شاشة «مصروفات ومطالبات» على السيرفر مختلفة عن المتوقع (%)', n; end if;
  f := b::regprocedure; b := pg_get_functiondef(f);
  if (length(b) - length(replace(b, a, ''))) / length(a) <> 2 then raise exception 'شاشة «مصروفات ومطالبات» على السيرفر مختلفة عن المتوقع'; end if;
  execute replace(b, a, z);
end $$;
drop trigger aa_ec_partner_move_check on clinic_finance.partner_moves;
drop function clinic_finance.ec_partner_move_check();
drop function clinic_finance.ec_payment_in_file(uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
