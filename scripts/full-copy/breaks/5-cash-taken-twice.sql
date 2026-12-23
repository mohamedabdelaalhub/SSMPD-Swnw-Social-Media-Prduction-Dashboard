-- receiving money from a colleague posts it a second time
create function clinic_finance.zz_break_twice() returns trigger language plpgsql as $b$ begin
  if new.source = 'treasury_peer_in' then
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('x_again', new.source_id, 'x', new.shift_id, new.created_by);
    insert into clinic_finance.lines(entry_id, account, debit, credit) select id, (select r.account_code from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = new.shift_id), 5, 0 from clinic_finance.entries where source = 'x_again' and source_id = new.source_id
      union all select id, '4119', 0, 5 from clinic_finance.entries where source = 'x_again' and source_id = new.source_id;
  end if; return null; end $b$;
create trigger zzz_break after insert on clinic_finance.entries for each row execute function clinic_finance.zz_break_twice();
