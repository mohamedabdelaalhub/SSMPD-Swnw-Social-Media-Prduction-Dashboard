-- LIVE dry-run of 20270104150000_shift_difference_by_movement.sql and its rollback. ONE transaction ending in ROLLBACK, run as postgres: nothing is kept.
-- Invented people only; no real person, text or amount is printed (counts at most). Expected: 14 rows, all PASS. Written by a script: tests/live-dry-runs-in-step.cjs
-- fails when the two bodies below differ from the files.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '110s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.defs() returns table(f text, h text) language sql as $f$
  select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || p.proowner || coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), '') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where p.prokind = 'f' and n.nspname in ('public', 'clinic_reception', 'clinic_finance') and not exists (select 1 from pg_depend x where x.objid = p.oid and x.deptype = 'e') $f$;
create temp table _defs on commit drop as select * from pg_temp.defs();
create function pg_temp.changed() returns text language sql as $f$ select coalesce(string_agg(split_part(coalesce(a.f, b.f), '(', 1), ', ' order by coalesce(a.f, b.f)), '') from _defs a full join pg_temp.defs() b using (f) where a.h is distinct from b.h $f$;
-- the changed functions against the expected ones, as sets (the server sorts names in another order than a local copy): '' = exactly these; +name = not expected, -name = missing
create function pg_temp.odd(p_expected text[]) returns text language sql as $f$
  select coalesce(string_agg(case when e.f is null then '+' || c.f else '-' || e.f end, ', '), '')
    from (select distinct split_part(coalesce(a.f, b.f), '(', 1) f from _defs a full join pg_temp.defs() b using (f) where a.h is distinct from b.h) c
    full join (select distinct x f from unnest(p_expected) x) e using (f) where c.f is null or e.f is null $f$;
create function pg_temp.acl() returns text language sql as $f$ select md5(string_agg(f || substr(h, 33), '|' order by f)) from pg_temp.defs() $f$;
create temp table _acl on commit drop as select pg_temp.acl() a;
create temp table _v(k text primary key, v uuid default gen_random_uuid()) on commit drop;
create function pg_temp.v(p text) returns uuid language sql as $f$ insert into _v(k) values (p) on conflict (k) do update set k = excluded.k returning v $f$;
create function pg_temp.letters(p text) returns text language sql as $f$ select translate(left(md5(p), 7), '0123456789abcdef', 'ابتجحدرسصطعفقكلم') $f$;   -- an invented word, letters only
create function pg_temp.person(p_who text, p_role text) returns uuid language plpgsql as $f$ declare u uuid := pg_temp.v('u.' || p_who); a uuid; begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'dry-' || left(u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'dry-' || left(u::text, 8) || '@invalid.test', 'موظف تجربة ' || pg_temp.letters(u::text), p_role, true) returning id into a;
  insert into _v values ('a.' || p_who, a); return a; end $f$;
create function pg_temp.sign(p_who text) returns void language plpgsql as $f$ declare u text := case when p_who is null then '' else pg_temp.v('u.' || p_who)::text end; begin
  perform set_config('request.jwt.claims', case when u = '' then '' else jsonb_build_object('sub', u, 'role', 'authenticated')::text end, true), set_config('request.jwt.claim.sub', u, true), set_config('request.jwt.claim.role', case when u = '' then '' else 'authenticated' end, true); end $f$;
-- one call as an invented person (null = the patient's phone, no account): the answer, or the error
create function pg_temp.as_(p_who text, p_sql text) returns jsonb language plpgsql as $f$
declare v jsonb; m text; s text; home text := current_user; begin
  perform pg_temp.sign(p_who); perform set_config('role', case when p_who is null then 'anon' else 'authenticated' end, true);
  begin execute p_sql into v; exception when others then get stacked diagnostics m = message_text, s = returned_sqlstate; v := jsonb_build_object('_error', s || ' ' || left(m, 160)); end;
  perform set_config('role', home, true); perform pg_temp.sign(null); return v; end $f$;
create function pg_temp.phone() returns text language sql volatile as $f$ select '011' || lpad((floor(random() * 1e8))::bigint::text, 8, '0') $f$;
create temp table _diff on commit drop as select id, clinic_finance.shift_own_difference(id) d from clinic_finance.shifts;
create function pg_temp.sums() returns text language sql as $f$ select md5(concat_ws('|', (select count(*) || '/' || coalesce(sum(debit), 0) || '/' || coalesce(sum(credit), 0) from clinic_finance.lines), (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where clinic_finance.is_cash_account(account)),
  (select string_agg(id || coalesce(difference::text, ''), ',' order by shift_id) from clinic_finance.cash_cases), (select string_agg(id || status || coalesce(end_counted::text, '') || coalesce(ended_at::text, ''), ',' order by id) from clinic_finance.shifts))) $f$;
create temp table _sum on commit drop as select pg_temp.sums() h, (select count(*) from clinic_finance.shifts where status = 'open' and ended_at is null) n;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.shift_end_event()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if md5(pg_get_functiondef('clinic_finance.shift_own_difference(uuid)'::regprocedure)) <> '02cc7f449975b174d7f12410d13a4571' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
alter table clinic_finance.shifts add column end_event_no bigint;
comment on column clinic_finance.shifts.end_event_no is 'the last movement of this shift when its count was saved; null = ended before 20270104150000, or not ended';

create function clinic_finance.shift_end_event() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.ended_at is null then new.end_event_no := null;                     -- taken back («رجوع عن التسليم»): the next end keeps a new number
  elsif old.ended_at is null then
    new.end_event_no := coalesce((select max(e.event_no) from clinic_finance.entries e where e.shift_id = new.id), 0);
  end if;
  return new;
end $$;
revoke all on function clinic_finance.shift_end_event() from public, anon, authenticated;
create trigger shift_end_event before update of ended_at on clinic_finance.shifts for each row execute function clinic_finance.shift_end_event();

do $m$ declare g regprocedure := 'clinic_finance.shift_own_difference(uuid)'; d text := pg_get_functiondef(g);
  a constant text := $a$and e.created_at < coalesce(s.ended_at, s.closed_at)$a$;
begin
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  execute replace(d, a, 'and case when s.end_event_no is not null then e.event_no <= s.end_event_no else e.created_at < coalesce(s.ended_at, s.closed_at) end');
end $m$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
insert into _r(step, ok, detail) select '01 only what should change did; owners and rights as before', pg_temp.odd(array['clinic_finance.shift_end_event', 'clinic_finance.shift_own_difference']) = '', pg_temp.odd(array['clinic_finance.shift_end_event', 'clinic_finance.shift_own_difference']);
insert into _r(step, ok, detail) select '02 no amount changed: the books, the drawers, the shortage files and every shift', h = pg_temp.sums(), '' from _sum;
insert into _r(step, ok, detail) select '03 the difference of every shift that already ended is the same', count(*) filter (where d is distinct from clinic_finance.shift_own_difference(id)) = 0, count(*) filter (where d is not null) || ' shifts compared' from _diff;
insert into _r(step, ok, detail) select '04 the new function is closed to users', not has_function_privilege('authenticated', 'clinic_finance.shift_end_event()', 'execute') and not has_function_privilege('anon', 'clinic_finance.shift_end_event()', 'execute'), '';
create function pg_temp.shift(p_k text) returns void language plpgsql as $f$ begin
  execute 'set local session_replication_role = replica';
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, branch_id) values (pg_temp.v('reg.' || p_k), 'خزينة تجربة ' || pg_temp.letters(p_k || random()), 0, pg_temp.v('a.cash'), 'collection', public.default_branch_id());
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book, branch_id) select pg_temp.v('s.' || p_k), r.id, pg_temp.v('a.cash'), gen_random_uuid(), 0, r.branch_id from clinic_finance.registers r where r.id = pg_temp.v('reg.' || p_k);
  execute 'set local session_replication_role = origin'; end $f$;
-- one movement of the drawer: balanced, in the book of an invented shift only
create function pg_temp.move(p_k text, p_amount numeric, p_at interval default '0') returns void language plpgsql as $f$ declare e uuid := gen_random_uuid(); begin
  execute 'set local session_replication_role = replica';
  insert into clinic_finance.entries(id, source, source_id, description, shift_id, created_by, created_at, branch_id) select e, 'treasury_transfer_out', gen_random_uuid(), 'حركة تجربة', s.id, s.cashier_id, now() + p_at, s.branch_id from clinic_finance.shifts s where s.id = pg_temp.v('s.' || p_k);
  insert into clinic_finance.lines(entry_id, account, debit, credit, branch_id) select e, x.a, greatest(x.v, 0), greatest(-x.v, 0), (select branch_id from clinic_finance.shifts where id = pg_temp.v('s.' || p_k)) from (values ((select code from clinic_finance.cash_accounts order by code limit 1), p_amount), ('4', -p_amount)) x(a, v);
  execute 'set local session_replication_role = origin'; end $f$;
create function pg_temp.own(p_k text) returns numeric language sql as $f$ select clinic_finance.shift_own_difference(pg_temp.v('s.' || p_k)) $f$;
do $t$
declare at text := 'fixture'; s text; d numeric; n bigint; begin begin
  perform pg_temp.person('cash', 'reception');
  at := '05'; perform pg_temp.shift('a'); perform pg_temp.move('a', 400, '-1 hour'); perform pg_temp.move('a', -100);   -- the platform share leaves in the same call as the count: the same time
  update clinic_finance.shifts set ended_at = now(), end_counted = 290 where id = pg_temp.v('s.a');
  insert into _r(step, ok, detail) values ('05 ten short with money that left in the same call: ten, not a hundred and ten', pg_temp.own('a') = -10, pg_temp.own('a')::text);
  select end_event_no into n from clinic_finance.shifts where id = pg_temp.v('s.a');
  insert into _r(step, ok, detail) values ('06 the number of the last movement is kept on the shift', n = (select max(event_no) from clinic_finance.entries where shift_id = pg_temp.v('s.a')), '');
  perform pg_temp.move('a', -290); insert into _r(step, ok, detail) values ('07 the hand-in posted after the end stays outside', pg_temp.own('a') = -10, pg_temp.own('a')::text);
  at := '08'; perform pg_temp.shift('b'); perform pg_temp.move('b', 400, '-1 hour'); perform pg_temp.move('b', 400, '2 seconds'); update clinic_finance.shifts set ended_at = now(), end_counted = 800 where id = pg_temp.v('s.b');
  insert into _r(step, ok, detail) values ('08 a collection saved while the count waited is in the book: no difference', pg_temp.own('b') = 0, pg_temp.own('b')::text);
  at := '09'; update clinic_finance.shifts set ended_at = null, end_counted = null where id = pg_temp.v('s.b');
  insert into _r(step, ok, detail) values ('09 the hand-in taken back: the number goes', (select end_event_no is null from clinic_finance.shifts where id = pg_temp.v('s.b')) and pg_temp.own('b') is null, '');
  perform pg_temp.move('b', 50); update clinic_finance.shifts set ended_at = now(), end_counted = 845 where id = pg_temp.v('s.b');
  insert into _r(step, ok, detail) values ('10 ended again after one more collection: the new number counts it', pg_temp.own('b') = -5, pg_temp.own('b')::text);
  at := '11'; insert into clinic_finance.cash_cases(shift_id, difference) values (pg_temp.v('s.a'), -110); select difference into d from clinic_finance.cash_cases where shift_id = pg_temp.v('s.a');
  insert into _r(step, ok, detail) values ('11 the shortage file of that shift opens with ten', d = -10, d::text);
  insert into _r(step, ok, detail) select '12 no open shift was ended or changed', count(*) = (select x.n from _sum x), count(*) || ' open' from clinic_finance.shifts where status = 'open' and ended_at is null and id not in (pg_temp.v('s.a'), pg_temp.v('s.b'));
exception when others then get stacked diagnostics s = message_text; insert into _r(step, ok, detail) values ('XX stopped at ' || at, false, left(s, 200)); end;
end $t$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $m$ declare g regprocedure := 'clinic_finance.shift_own_difference(uuid)'; d text := pg_get_functiondef(g);
  a constant text := 'and case when s.end_event_no is not null then e.event_no <= s.end_event_no else e.created_at < coalesce(s.ended_at, s.closed_at) end';
begin
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  execute replace(d, a, $a$and e.created_at < coalesce(s.ended_at, s.closed_at)$a$);
end $m$;
drop trigger shift_end_event on clinic_finance.shifts;
drop function clinic_finance.shift_end_event();
alter table clinic_finance.shifts drop column end_event_no;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '98 rollback: every function letter for letter, rights as before', pg_temp.changed() = '', pg_temp.changed();
insert into _r(step, ok, detail) select '999 all', bool_and(ok), count(*) filter (where ok) || ' of ' || count(*) from _r;
select case when ok then 'PASS' else 'FAIL' end as r, step, detail from _r order by n;
rollback;
