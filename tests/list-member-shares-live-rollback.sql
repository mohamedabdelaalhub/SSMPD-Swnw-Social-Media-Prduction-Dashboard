-- Live dry run of 20261130040000_list_member_shares. Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261130040000_list_member_shares.sql)" \
--        -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261130040000_list_member_shares.rollback.sql)" -f tests/list-member-shares-live-rollback.sql
begin;
select 'before: table exists (must be f)' part, to_regclass('clinic_prices.list_member_shares') is not null ok;
:body
select 'table created, RLS on' part, c.relrowsecurity ok from pg_class c where c.oid = 'clinic_prices.list_member_shares'::regclass;
select 'no grants to anon / authenticated (must be t)' part,
       not has_table_privilege('authenticated', 'clinic_prices.list_member_shares', 'select') and not has_table_privilege('anon', 'clinic_prices.list_member_shares', 'select') ok;
create temp table lms_r(step text, ok boolean);
do $$ declare lid uuid := (select id from clinic_prices.lists order by id limit 1); begin
  if lid is null then insert into lms_r values ('a list exists to test on', false); return; end if;
  insert into clinic_prices.list_member_shares(list_id, external_code, external_name, total, member_share, parents_share) values (lid, '5804', 'test', 407, 285, 285);
  insert into lms_r values ('valid row (407 / 285 / 285) accepted', true);
  begin insert into clinic_prices.list_member_shares(list_id, external_code, external_name, total, member_share) values (lid, '9999', 'x', 100, 150);
        insert into lms_r values ('member share > total refused', false);
  exception when check_violation then insert into lms_r values ('member share > total refused', true); end;
  begin insert into clinic_prices.list_member_shares(list_id, external_code, external_name, total, member_share) values (lid, '5804', 'test', 407, 1);
        insert into lms_r values ('duplicate line refused', false);
  exception when unique_violation then insert into lms_r values ('duplicate line refused', true); end;
  delete from clinic_prices.list_member_shares where external_name = 'test';
end $$;
select 'check' part, step, ok from lms_r;
:rb
select 'rollback: table dropped' part, to_regclass('clinic_prices.list_member_shares') is null ok;
rollback;
