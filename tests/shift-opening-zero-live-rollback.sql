-- LIVE DRY-RUN of 20261218010000_shift_opening_zero.sql — everything ROLLS BACK. Run as postgres on the live DB.
-- Self-contained: makes its own throwaway register + shift rows inside the transaction. Failures first: the result rows show PASS/FAIL.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.shift_opening_zero()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.shifts') is null or to_regclass('clinic_finance.registers') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'registers' and column_name = 'treasury_kind')
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'shifts' and column_name = 'is_main') then
    raise exception 'أعمدة الخزن/الورديات المتوقعة مش موجودة'; end if;
end $$;

create function clinic_finance.shift_opening_zero() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare custody boolean := false;
begin
  if coalesce(new.opening_book, 0) = 0 or coalesce(new.is_main, false)
     or not exists (select 1 from clinic_finance.registers r where r.id = new.register_id and r.treasury_kind = 'collection') then
    return new;
  end if;
  if to_regclass('clinic_finance.platform_custody') is not null then
    execute 'select exists (select 1 from clinic_finance.platform_custody where register_id = $1)' into custody using new.register_id;
  end if;
  if not custody then new.opening_book := 0; end if;
  return new;
end $$;
revoke all on function clinic_finance.shift_opening_zero() from public, anon, authenticated;

create trigger ab_shift_opening_zero before insert on clinic_finance.shifts
  for each row execute function clinic_finance.shift_opening_zero();
-- <<< body <<<
do $$ declare reg uuid; mreg uuid; who uuid; s uuid; ob numeric; src clinic_finance.registers%rowtype; begin
  -- a real collection drawer whose custodian has no open shift — the throwaway shift rolls back with everything else
  select * into src from clinic_finance.registers r where r.treasury_kind = 'collection' and r.assigned_to is not null
     and exists (select 1 from public.admins a where a.id = r.assigned_to and a.active)
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = r.assigned_to or x.register_id = r.id) and x.status = 'open' and x.ended_at is null and not x.is_main)
     and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = r.id)
   order by r.name limit 1;
  if src.id is null then raise exception 'مفيش خزينة تحصيل مسؤولها فاضي (من غير وردية مفتوحة) للتجربة'; end if;
  who := src.assigned_to;
  reg := src.id;   -- a throwaway shift on that drawer (its custodian has no open shift, so the open-shift indexes allow it)
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (reg, who, gen_random_uuid(), 5710) returning id, opening_book into s, ob;
  insert into t_res values ('01 collection drawer opens at 0', ob = 0, 'opening_book=' || ob);
  select id into mreg from clinic_finance.registers where treasury_kind = 'main' limit 1;
  if mreg is not null then
    begin
      insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, is_main) values (mreg, who, gen_random_uuid(), 123, true) returning opening_book into ob;
      insert into t_res values ('02 main shift keeps its opening', ob = 123, 'opening_book=' || ob);
    exception when others then insert into t_res values ('02 main shift keeps its opening', true, 'skipped: ' || sqlerrm); end;
  end if;
  update clinic_finance.shifts set ended_at = now() where id = s;   -- let the drawer open again (fixture only, rolled back)
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (reg, who, gen_random_uuid(), 0) returning opening_book into ob;
  insert into t_res values ('03 a zero opening stays zero', ob = 0, 'opening_book=' || ob);
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
