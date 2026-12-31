-- LIVE dry-run of 20261231650000_payout_withdraw: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 11 rows, all ok.
-- who asked for a doctor payout may take it back; the review rule stays as it is
-- The body and the way back are the files themselves, word for word (tests/check-fix-finance-sql.cjs checks it).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table t_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table t_who(k text primary key, id uuid, u uuid) on commit drop;
create temp table t_v(k text primary key, v text) on commit drop;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into t_out values (n, what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.put(p_k text, p_v text) returns text language sql as $f$ insert into t_v values (p_k, p_v) on conflict (k) do update set v = excluded.v returning v $f$;
create function pg_temp.val(p_k text) returns text language sql stable as $f$ select v from t_v where k = p_k $f$;
create function pg_temp.act(p_k text) returns void language sql as $f$ select set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u::text, true) from t_who where k = p_k $f$;
-- runs one statement as that person: its value, or «no: » and the server's message
create function pg_temp.try(p_k text, p_sql text) returns text language plpgsql as $f$ declare r text; begin perform pg_temp.act(p_k); execute p_sql into r; return coalesce(r, '-'); exception when others then return 'no: ' || sqlerrm; end $f$;
create function pg_temp.sigs() returns table(sig text, d text) language sql as $f$ select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'clinic_prices') $f$;
create temp table t_defs on commit drop as select * from pg_temp.sigs();
create temp table t_ent on commit drop as select coalesce(max(event_no), 0) n from clinic_finance.entries;
do $pre$ declare x record; g uuid; b uuid := public.default_branch_id(); uu uuid; begin
  for x in select * from (values ('owner', 'super_admin'), ('gm', 'general_manager'), ('fm', 'financial_manager'), ('acc', 'accountant'), ('desk', 'reception'), ('desk2', 'reception')) t(k, r) loop
    uu := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (uu, 'authenticated', 'authenticated', 'cf-' || left(uu::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (uu, 'cf-' || left(uu::text, 8) || '@invalid.test', 'تجربة ' || x.k, x.r, true) returning id into g;
    insert into public.admin_branches(admin_id, branch_id) values (g, b) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (g, b) on conflict (admin_id) do update set branch_id = excluded.branch_id;
    if x.k in ('fm', 'acc') then insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (g, 'accounting', true, true, true, true); end if;
    insert into t_who values (x.k, g, uu);
  end loop;
end $pre$;
do $s$ declare w uuid; d uuid; begin
  select id into w from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() order by created_at limit 1;
  insert into clinic_reception.providers(workspace_id, name, department, branch, doctor_key) values (w, 'طبيب تجربة cf', 'قسم', 'فرع', 'doc-cf') returning id into d;
  perform pg_temp.act('fm'); perform clinic_reception.post(w, 'cf_trial', gen_random_uuid(), 'أتعاب تجربة', '5111', '2120', 1000, jsonb_build_object('provider_id', d));
end $s$;
update t_ent set n = (select coalesce(max(event_no), 0) from clinic_finance.entries);
create function pg_temp.ask(p_who text, p_ref text) returns text language sql as $f$ insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, reference, period_from, period_to, payload, created_by, token, branch_id)
  select 'doc-cf', 100, 0, 'bank', p_ref, current_date, current_date, '{}', id, gen_random_uuid(), public.default_branch_id() from t_who where k = p_who returning id::text $f$;
create function pg_temp.cmd(p_who text, p_action text, p jsonb) returns text language sql as $f$ select pg_temp.try(p_who, format('select public.clinic_finance_doctor_command(%L, %L::jsonb, gen_random_uuid())', p_action, p)) $f$;
create function pg_temp.st(p_k text) returns text language sql as $f$ select status from clinic_finance.doctor_payouts where id = pg_temp.val(p_k)::uuid $f$;
select pg_temp.put('a', pg_temp.ask('fm', 'CF-A')), pg_temp.put('b', pg_temp.ask('acc', 'CF-B')), pg_temp.put('c', pg_temp.ask('acc', 'CF-C'));
select pg_temp.say(1, 'before: nobody can decide the request of the financial manager', bool_and(x like 'no:%') and pg_temp.st('a') = 'pending', string_agg(x, ' / ')) from (select pg_temp.cmd(w, 'payout_review', jsonb_build_object('id', pg_temp.val('a'), 'approve', false, 'note', 'رفض')) x from unnest(array['fm', 'gm', 'owner']) w) q;
select pg_temp.say(2, 'before: no way to take it back', x like 'no:%', x) from pg_temp.cmd('fm', 'payout_withdraw', jsonb_build_object('id', pg_temp.val('a'), 'note', 'غلط')) x;
-- >>> body >>>
set local lock_timeout = '5s';
create function clinic_finance.payout_withdraw(p jsonb) returns uuid language plpgsql security definer set search_path to 'pg_catalog', 'public' as $$
declare me uuid; r clinic_finance.doctor_payouts%rowtype; why text := btrim(coalesce(p->>'note', ''));
begin
  perform clinic_finance.lock_day();
  me := clinic_finance.require_access('create');
  select * into r from clinic_finance.doctor_payouts where id = clinic_finance.try_uuid(p->>'id') for update;
  if not found or r.created_by <> me then raise exception 'السحب لصاحب الطلب بس' using errcode = '42501'; end if;
  if exists (select 1 from clinic_finance.desk_payouts d where d.payout_id = r.id) then raise exception 'الطلب ده من الاستقبال — راجعه من شاشة صرف الدكتور'; end if;
  if r.status <> 'pending' then raise exception 'الطلب اتاخد فيه قرار خلاص'; end if;
  if length(why) < 3 then raise exception 'اكتب سبب السحب'; end if;
  update clinic_finance.doctor_payouts set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = 'صاحب الطلب سحبه — ' || left(why, 300) where id = r.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'doctor_payout_withdraw', r.id, jsonb_build_object('note', why, 'gross', r.gross, 'doctor_key', r.doctor_key));
  return r.id;
end $$;
revoke all on function clinic_finance.payout_withdraw(jsonb) from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_doctor_command(text,jsonb,uuid)', $q$declare k text; amt numeric;
begin
$q$,
     $q$declare k text; amt numeric;
begin
  if p_action = 'payout_withdraw' then return clinic_finance.payout_withdraw(p_payload); end if;
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
select pg_temp.say(3, 'after: another person cannot withdraw it, and a reason is asked for', a like 'no: السحب لصاحب الطلب%' and b like 'no: السحب لصاحب الطلب%' and c like 'no: اكتب سبب السحب%', concat_ws(' / ', a, b, c))
  from pg_temp.cmd('acc', 'payout_withdraw', jsonb_build_object('id', pg_temp.val('a'), 'note', 'غلط')) a, pg_temp.cmd('gm', 'payout_withdraw', jsonb_build_object('id', pg_temp.val('a'), 'note', 'غلط')) b, pg_temp.cmd('fm', 'payout_withdraw', jsonb_build_object('id', pg_temp.val('a'), 'note', '')) c;
select pg_temp.put('x', pg_temp.cmd('fm', 'payout_withdraw', jsonb_build_object('id', pg_temp.val('a'), 'note', 'طلب غلط')));
select pg_temp.say(4, 'the requester withdraws it: closed, the reason kept, nothing posted', pg_temp.val('x') = pg_temp.val('a') and status = 'rejected' and review_note = 'صاحب الطلب سحبه — طلب غلط' and (select count(*) from clinic_finance.entries where event_no > (select n from t_ent)) = 0, review_note) from clinic_finance.doctor_payouts where id = pg_temp.val('a')::uuid;
select pg_temp.say(5, 'only once', x like 'no: الطلب اتاخد فيه قرار%', x) from pg_temp.cmd('fm', 'payout_withdraw', jsonb_build_object('id', pg_temp.val('a'), 'note', 'تاني')) x;
select pg_temp.say(6, 'an accountant can take back their own request too', x not like 'no:%' and pg_temp.st('b') = 'rejected', x) from pg_temp.cmd('acc', 'payout_withdraw', jsonb_build_object('id', pg_temp.val('b'), 'note', 'مكرر')) x;
select pg_temp.say(7, 'the financial manager still decides the requests of others', x not like 'no:%' and pg_temp.st('c') = 'rejected', x) from pg_temp.cmd('fm', 'payout_review', jsonb_build_object('id', pg_temp.val('c'), 'approve', false, 'note', 'رفض')) x;
select pg_temp.put('d', pg_temp.ask('fm', 'CF-D'));
select pg_temp.say(8, 'and still not their own; reception cannot withdraw', a like 'no:%' and b like 'no:%' and pg_temp.st('d') = 'pending', a || ' / ' || b) from pg_temp.cmd('fm', 'payout_review', jsonb_build_object('id', pg_temp.val('d'), 'approve', true, 'note', 'موافق')) a, pg_temp.cmd('desk', 'payout_withdraw', jsonb_build_object('id', pg_temp.val('d'), 'note', 'غلط')) b;
select pg_temp.say(9, 'the inner function is not open to anyone', not has_function_privilege('authenticated', 'clinic_finance.payout_withdraw(jsonb)', 'execute') and not has_function_privilege('anon', 'clinic_finance.payout_withdraw(jsonb)', 'execute'), null);
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance.payout_withdraw', 'clinic_finance_doctor_command']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_doctor_command(text,jsonb,uuid)', $q$declare k text; amt numeric;
begin
  if p_action = 'payout_withdraw' then return clinic_finance.payout_withdraw(p_payload); end if;
$q$,
     $q$declare k text; amt numeric;
begin
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.payout_withdraw(jsonb);
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select n, chk, ok, detail from t_out order by n;
rollback;
