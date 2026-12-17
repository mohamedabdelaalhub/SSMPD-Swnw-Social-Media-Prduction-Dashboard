-- LIVE DRY-RUN of 20261218140000_close_shift_cash_guard.sql — everything ROLLS BACK. Self-contained: a throwaway shift on a real idle
-- collection drawer + a throwaway cash entry; failures sort first.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.close_shift_before_cash_guard(uuid,jsonb,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_close_shift(uuid,jsonb,text)') is null then raise exception 'دالة قفل الوردية مش موجودة'; end if;
end $$;

alter function public.clinic_finance_close_shift(uuid, jsonb, text) rename to close_shift_before_cash_guard;
alter function public.close_shift_before_cash_guard(uuid, jsonb, text) set schema clinic_finance;
revoke all on function clinic_finance.close_shift_before_cash_guard(uuid, jsonb, text) from public, anon, authenticated;

create function public.clinic_finance_close_shift(p_shift uuid, p_counts jsonb, p_note text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare total numeric := 0; c record; drawer boolean := false; custody boolean := false;
begin
  select exists (select 1 from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
                  where s.id = p_shift and s.status = 'open' and not coalesce(s.is_main, false) and r.treasury_kind = 'collection') into drawer;
  if drawer and to_regclass('clinic_finance.platform_custody') is not null then
    execute 'select exists (select 1 from clinic_finance.platform_custody pc join clinic_finance.shifts s on s.register_id = pc.register_id where s.id = $1)'
      into custody using p_shift;
  end if;
  if drawer and not custody and jsonb_typeof(p_counts) = 'object' then
    for c in select key, value from jsonb_each_text(p_counts) loop
      if c.key ~ '^[0-9]+(\.[0-9]+)?$' and c.value ~ '^[0-9]{1,7}$' then total := total + c.key::numeric * c.value::numeric; end if;
    end loop;
    if total > 0 then
      raise exception 'في الدرج % ج كاش — الوردية ما تتقفلش والفلوس جواها. سلّمها بـ«سلّم» (لزميل أو للخزنة الوسيطة أو للرئيسية) وهي بتقفل الوردية لوحدها بعد الاستلام', total
        using hint = 'close_with_cash';
    end if;
  end if;
  return clinic_finance.close_shift_before_cash_guard(p_shift, p_counts, p_note);
end $$;
revoke all on function public.clinic_finance_close_shift(uuid, jsonb, text) from public, anon;
grant execute on function public.clinic_finance_close_shift(uuid, jsonb, text) to authenticated;
-- <<< body <<<
do $$ declare src clinic_finance.registers%rowtype; who uuid; s uuid; e uuid; msg text; begin
  select * into src from clinic_finance.registers r where r.treasury_kind = 'collection' and r.assigned_to is not null
     and exists (select 1 from public.admins a where a.id = r.assigned_to and a.active)
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = r.assigned_to or x.register_id = r.id) and x.status = 'open' and x.ended_at is null and not x.is_main)
     and not exists (select 1 from clinic_finance.platform_custody pc where pc.register_id = r.id)
   order by r.name limit 1;
  if src.id is null then raise exception 'مفيش خزينة تحصيل مسؤولها فاضي للتجربة'; end if;
  who := src.assigned_to;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (src.id, who, gen_random_uuid(), 0) returning id into s;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run cash', s, who) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 300, 0), (e, '4110', 0, 300);
  begin
    perform public.clinic_finance_close_shift(s, '{"100":3}'::jsonb, 'dry-run');
    insert into t_res values ('01 close with 300 cash refused', false, 'it closed');
  exception when others then
    get stacked diagnostics msg = message_text;
    insert into t_res values ('01 close with 300 cash refused', msg like '%في الدرج 300%', msg);
  end;
  insert into t_res values ('02 shift still open', (select status from clinic_finance.shifts where id = s) = 'open', '');
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
