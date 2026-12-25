-- live dry-run of 20261224450000_platform_custody_new_holder: everything is undone at the end. Two invented people only; no real person is signed in.
begin;
set local lock_timeout = '5s';
create temp table _r(n int, ok boolean, what text) on commit drop;
create temp table _before on commit drop as select md5(pg_get_functiondef('clinic_finance.platform_custody_ensure_register(uuid)'::regprocedure)) h,
  (select proacl::text from pg_proc where oid = 'clinic_finance.platform_custody_ensure_register(uuid)'::regprocedure) acl;
create temp table _p on commit drop as select gen_random_uuid() fm, gen_random_uuid() nw, gen_random_uuid() ufm, gen_random_uuid() unw;
insert into auth.users(id, aud, role, email, created_at, updated_at) select ufm, 'authenticated', 'authenticated', 'pcu-fm-' || left(ufm::text, 8) || '@invalid.test', now(), now() from _p
  union all select unw, 'authenticated', 'authenticated', 'pcu-new-' || left(unw::text, 8) || '@invalid.test', now(), now() from _p;
insert into public.admins(id, user_id, email, name, role, active) select fm, ufm, 'pcu-fm-' || left(ufm::text, 8) || '@invalid.test', 'تجربة مدير (rollback)', 'super_admin', true from _p
  union all select nw, unw, 'pcu-new-' || left(unw::text, 8) || '@invalid.test', 'تجربة مسؤول (rollback)', 'general_manager', true from _p;
create temp table _s on commit drop as
  select (select register_id from clinic_finance.platform_custody_registers) reg, (select assigned_to from clinic_finance.registers where id = (select register_id from clinic_finance.platform_custody_registers)) holder,
         (select start_date from clinic_finance.platform_custody where active) start_date,
         (select coalesce(sum(in_transit), 0) from clinic_finance.platform_custody_held()) transit,
         (select coalesce(sum(abs(held) + pending_pay + returning_), 0) from clinic_finance.platform_custody_held()) held,
         (select count(*) from clinic_finance.shifts s where s.register_id = (select register_id from clinic_finance.platform_custody_registers) and s.status <> 'reviewed') open_shifts,
         (select count(*) from clinic_finance.entries) entries;
select set_config('request.jwt.claims', json_build_object('sub', ufm, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', ufm::text, true) from _p;

create function pg_temp.change() returns text language plpgsql as $f$
declare m text;
begin
  perform public.clinic_finance_platform_custody('settings', jsonb_build_object('holder_id', (select nw from _p), 'start_date', (select start_date from _s)));
  return 'ok';
exception when others then return sqlerrm; end $f$;

do $t$ declare r text; s record; begin
  select * into s from _s;
  if s.transit = 0 or s.held <> 0 or s.open_shifts <> 0 then raise notice 'precondition changed: transit %, held %, open %', s.transit, s.held, s.open_shifts; end if;
  r := pg_temp.change();
  insert into _r values (1, case when s.transit > 0 then r like '%لسه فيها فلوس%' else true end, 'before: refused while a share is on its way: ' || left(r, 60));
end $t$;

-- >>> body >>>
do $mig$
declare d text; a text := $a$select coalesce(sum(h.held + h.in_transit + h.pending_pay + h.returning_), 0) into busy from clinic_finance.platform_custody_held() h;$a$; b text := $b$select coalesce(sum(abs(h.held) + h.pending_pay + h.returning_), 0) into busy from clinic_finance.platform_custody_held() h;$b$;
begin
  if to_regprocedure('clinic_finance.platform_custody_ensure_register(uuid)') is null then raise exception '20261207300000 (خزنة عهدة المنصات) مش متطبّق'; end if;
  d := pg_get_functiondef('clinic_finance.platform_custody_ensure_register(uuid)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception '20261224450000: platform_custody_ensure_register is not the expected version'; end if;
  execute replace(d, a, b);
end $mig$;

-- <<< body <<<

do $t$ declare r text; s record; begin
  select * into s from _s;
  r := pg_temp.change();
  insert into _r values
    (2, r = 'ok', 'after: the change goes through: ' || left(r, 120)),
    (3, (select g.assigned_to = p.nw from clinic_finance.registers g, _p p where g.id = s.reg), 'the custody register has the new person in charge'),
    (4, (select c.holder_id = p.nw and c.register_id = s.reg and c.start_date = s.start_date from clinic_finance.platform_custody c, _p p where c.active), 'same register, same start day'),
    (5, (select coalesce(sum(in_transit), 0) from clinic_finance.platform_custody_held()) = s.transit, 'every envelope is still on its way'),
    (6, (select count(*) from clinic_finance.entries) = s.entries, 'no entry was written'),
    (7, (select count(*) from clinic_finance.audit a, _p p where a.action = 'platform_custody_holder_changed' and a.actor = p.fm) = 1, 'the change is in the audit');
end $t$;
select set_config('request.jwt.claims', json_build_object('sub', unw, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', unw::text, true) from _p;
insert into _r select 8, coalesce((v->'me'->>'holder')::boolean, false) and coalesce((select sum((x->>'total')::numeric) from jsonb_array_elements(v->'in_transit') x), 0) = (select transit from _s),
  'the new person sees all the envelopes to receive' from (select public.clinic_finance_platform_custody('status', '{}'::jsonb) v) z;
select set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);

-- >>> rollback >>>
do $mig$
declare d text; a text := $a$select coalesce(sum(abs(h.held) + h.pending_pay + h.returning_), 0) into busy from clinic_finance.platform_custody_held() h;$a$; b text := $b$select coalesce(sum(h.held + h.in_transit + h.pending_pay + h.returning_), 0) into busy from clinic_finance.platform_custody_held() h;$b$;
begin
  if to_regprocedure('clinic_finance.platform_custody_ensure_register(uuid)') is null then raise exception '20261207300000 (خزنة عهدة المنصات) مش متطبّق'; end if;
  d := pg_get_functiondef('clinic_finance.platform_custody_ensure_register(uuid)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception '20261224450000 is not applied'; end if;
  execute replace(d, a, b);
end $mig$;

-- <<< rollback <<<
insert into _r select 9, md5(pg_get_functiondef('clinic_finance.platform_custody_ensure_register(uuid)'::regprocedure)) = h, 'the rollback restores the function exactly' from _before;
insert into _r select 10, (select proacl::text from pg_proc where oid = 'clinic_finance.platform_custody_ensure_register(uuid)'::regprocedure) is not distinct from acl, 'grants unchanged' from _before;
select n, case when ok then 'PASS' else 'FAIL' end result, what from _r order by n;
rollback;
