-- Rollback of 20261229820000_request_limits_open: everybody is at 20 a day and 2,000 letters again. Longer requests already saved stay (the column check then keeps 100,000; the function refuses first).
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regclass('modreq.open_limits') is null then raise exception 'الملف مش مطبق'; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.modification_request_submit(jsonb)', 'if modreq.used_today(me) >= modreq.daily_limit() then', 'if not modreq.limits_open(me) and modreq.used_today(me) >= modreq.daily_limit() then'),
    ('public.modification_request_submit(jsonb)', 'if length(txt) > 2000 then', 'if length(txt) > 100000 or length(txt) > 2000 and not modreq.limits_open(me) then'),
    ('public.modification_request_submit(jsonb)', '''daily_limit'', modreq.daily_limit()', '''daily_limit'', case when modreq.limits_open(me) then null else modreq.daily_limit() end, ''max_chars'', case when modreq.limits_open(me) then 100000 else 2000 end'),
    ('public.modification_request_mine()', '''daily_limit'', modreq.daily_limit()', '''daily_limit'', case when modreq.limits_open(me) then null else modreq.daily_limit() end, ''max_chars'', case when modreq.limits_open(me) then 100000 else 2000 end')) v(f, a, b) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.b, ''))) / length(x.b) <> 1 then raise exception 'الدالة % مش زي المتوقع', x.f; end if;
    execute replace(d, x.b, x.a);
  end loop;
  if not exists (select 1 from modreq.requests where length(btrim(body)) > 2000) then
    alter table modreq.requests drop constraint requests_body_check;
    alter table modreq.requests add constraint requests_body_check check (length(btrim(body)) between 10 and 2000);
  end if;
end $p$;
drop function modreq.limits_set(uuid, boolean);
drop function modreq.limits_open(uuid);
drop table modreq.open_limits;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
