-- Rollback of 20261130040000_list_member_shares: drops the table. Refuses if it already holds rows (they come from a list import;
-- roll that import back first).
begin;
do $$ begin
  if to_regclass('clinic_prices.list_member_shares') is not null and exists (select 1 from clinic_prices.list_member_shares) then
    raise exception 'clinic_prices.list_member_shares has rows — roll back the syndicate list imports first';
  end if;
end $$;
drop table if exists clinic_prices.list_member_shares;
commit;
