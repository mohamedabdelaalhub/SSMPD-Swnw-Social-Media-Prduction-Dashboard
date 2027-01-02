-- LIVE dry-run of 20270104220000_month_end_item_once: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 12 rows, all ok.
-- one paper is recorded once; a paid line is not cancelled
-- The body and the way back are the files themselves, word for word.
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
create function pg_temp.sigs() returns table(sig text, d text) language sql as $f$ select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'clinic_prices', 'clinic_people', 'clinic_inventory') $f$;
create temp table t_defs on commit drop as select * from pg_temp.sigs();
create temp table t_ent on commit drop as select coalesce(max(event_no), 0) n from clinic_finance.entries;
do $pre$ declare x record; g uuid; b uuid := public.default_branch_id(); uu uuid; begin
  for x in select * from (values ('owner', 'super_admin'), ('gm', 'general_manager'), ('fm', 'financial_manager'), ('acc', 'accountant'), ('desk', 'reception'), ('desk2', 'reception')) t(k, r) loop
    uu := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (uu, 'authenticated', 'authenticated', 'cf-' || left(uu::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (uu, 'cf-' || left(uu::text, 8) || '@invalid.test', 'تجربة ' || case x.k when 'owner' then 'مالك' when 'gm' then 'مدير عام' when 'fm' then 'مدير مالي' when 'acc' then 'محاسب' when 'desk' then 'استقبال أول' else 'استقبال ثان' end, x.r, true) returning id into g;
    insert into public.admin_branches(admin_id, branch_id) values (g, b) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (g, b) on conflict (admin_id) do update set branch_id = excluded.branch_id;
    if x.k in ('fm', 'acc') then insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (g, 'accounting', true, true, true, true); end if;
    insert into t_who values (x.k, g, uu);
  end loop;
end $pre$;
create temp table t_keep_s on commit drop as select id, md5(s::text) m from clinic_finance.shifts s where status = 'open';
create temp table t_keep_l on commit drop as select count(*) n, coalesce(sum(l.debit), 0) d, coalesce(sum(l.credit), 0) c, coalesce(max(e.event_no), 0) e from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id;
create function pg_temp.me(p_who text, p_a text, p jsonb) returns text language sql as $f$ select pg_temp.try(p_who, format('select public.clinic_finance_month_end(%L, %L::jsonb)', p_a, p)) $f$;
create function pg_temp.item(p_who text, p_ref text, p_amount int, p_more jsonb default '{}') returns text language sql as $f$ select pg_temp.me(p_who, 'add_item', jsonb_build_object('party', 'dental_lab', 'ref', p_ref, 'description', 'تركيبة', 'amount', p_amount, 'token', gen_random_uuid()) || p_more) $f$;
create function pg_temp.left_() returns numeric language plpgsql as $f$ declare r numeric; begin perform pg_temp.act('fm'); select (x->>'remaining')::numeric into r from jsonb_array_elements(public.clinic_finance_month_end('statement', '{}')->'parties') x where x->>'key' = 'dental_lab'; return r; end $f$;
select pg_temp.say(1, 'before: two people record the same paper', a not like 'no:%' and b not like 'no:%', null) from pg_temp.item('desk', 'CF-0', 700) a, pg_temp.item('desk2', 'CF-0', 700) b;
-- >>> body >>>
set local lock_timeout = '5s';
-- false = as today: the same number with the same amount may be recorded again
create function clinic_finance.month_end_item_once_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_finance.month_end_item_once_on() from public, anon, authenticated;
-- false = as today: a line of a month that was paid may be cancelled
create function clinic_finance.month_end_paid_line_kept_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_finance.month_end_paid_line_kept_on() from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', array['9ecad73349687ee168145e3f0f702933', 'c2ff2ec1766d4118a866c304a089141d'], array['3690e1d1a2c4a33d9cf2fb14972d924e', '064b4db91a2224bf12ef49a97d1b45ff'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$    insert into clinic_finance.month_end_items(party, day, ref,$q$,
     $q$    if clinic_finance.month_end_item_once_on() and not coalesce((p->>'again')::boolean, false) then
      select * into it from clinic_finance.month_end_items i where i.party = p->>'party' and i.voided_at is null and i.amount = amt
        and lower(btrim(i.ref)) = lower(btrim(coalesce(p->>'ref', ''))) order by i.created_at limit 1;
      if found then raise exception 'متسجلة قبل كده: رقم % بنفس المبلغ — سجّلها % يوم %', it.ref, coalesce((select name from public.admins where id = it.created_by), '—'),
        to_char(it.created_at at time zone 'Africa/Cairo', 'DD/MM/YYYY') using hint = 'same_item'; end if;
    end if;
    insert into clinic_finance.month_end_items(party, day, ref,$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$returning * into it;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_item_void'$q$,
     $q$returning * into it;
    m := date_trunc('month', it.day)::date;
    select coalesce(sum(z.amount), 0) into left_ from clinic_finance.month_end_settlements z where z.party = it.party and z.month = m and z.status in ('pending', 'approved');
    if clinic_finance.month_end_paid_line_kept_on() and left_ > 0 and left_ > (select coalesce(sum(l.amount), 0) from clinic_finance.month_end_lines(it.party, m, (m + interval '1 month' - interval '1 day')::date) l) then
      raise exception 'السطر ده داخل في مبلغ اتسدد أو مستني اعتماد (% جنيه في شهر %) — مينفعش يتلغي بعد السداد. لو السداد لسه مستني، ارفضه الأول', trim_scale(left_), to_char(m, 'YYYY-MM'); end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_item_void'$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.say(7, 'both settings off: the same paper is recorded again, as today', x not like 'no:%', null) from pg_temp.item('desk', 'CF-0', 700) x;
create or replace function clinic_finance.month_end_item_once_on() returns boolean language sql stable set search_path = pg_catalog as $$ select true $$;
select pg_temp.say(2, 'after: the second is told who recorded it', a not like 'no:%' and b like 'no: متسجلة قبل كده%تجربة استقبال أول يوم%', b) from pg_temp.item('desk', 'CF-1', 700) a, pg_temp.item('desk2', ' cf-1 ', 700) b;
select pg_temp.say(3, 'another amount, another number, and a second real piece (again) are recorded', a not like 'no:%' and b not like 'no:%' and c not like 'no:%', null) from pg_temp.item('desk', 'CF-1', 650) a, pg_temp.item('desk', 'CF-2', 700) b, pg_temp.item('desk2', 'CF-1', 700, '{"again":true}') c;
select pg_temp.put('i', pg_temp.item('desk', 'CF-9', 900)::jsonb->>'id');
select pg_temp.say(4, 'an unpaid line is cancelled, and its number is free again', a not like 'no:%' and b not like 'no:%', a) from pg_temp.me('fm', 'void_item', jsonb_build_object('id', pg_temp.val('i'), 'reason', 'غلط')) a, lateral (select pg_temp.put('i', pg_temp.item('desk', 'CF-9', 900)::jsonb->>'id') b) z;
insert into clinic_finance.month_end_settlements(party, month, amount, method, reference, created_by, token) select 'dental_lab', date_trunc('month', now() at time zone 'Africa/Cairo')::date, pg_temp.left_(), 'bank', 'CF-S', id, gen_random_uuid() from t_who where k = 'fm';
do $b$ begin begin perform pg_temp.put('v', pg_temp.me('fm', 'void_item', jsonb_build_object('id', pg_temp.val('i'), 'reason', 'غلط'))); raise exception '%', pg_temp.val('v') not like 'no:%' and pg_temp.left_() = -900; exception when others then perform pg_temp.say(8, 'the second setting off: a line inside a waiting payment is cancelled, as today', sqlerrm in ('t', 'true'), sqlerrm); end; end $b$;
create or replace function clinic_finance.month_end_paid_line_kept_on() returns boolean language sql stable set search_path = pg_catalog as $$ select true $$;
select pg_temp.say(5, 'a line inside a waiting payment is not cancelled', x like 'no: السطر ده داخل%', x) from pg_temp.me('fm', 'void_item', jsonb_build_object('id', pg_temp.val('i'), 'reason', 'غلط')) x;
update clinic_finance.month_end_settlements set status = 'approved' where reference = 'CF-S';
select pg_temp.say(6, 'nor after it was paid; the month stays at zero, not minus', x like 'no: السطر ده داخل%' and pg_temp.left_() = 0, x) from pg_temp.me('fm', 'void_item', jsonb_build_object('id', pg_temp.val('i'), 'reason', 'غلط')) x;
create or replace function clinic_finance.month_end_item_once_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
create or replace function clinic_finance.month_end_paid_line_kept_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance.clinic_finance_month_end_before_audit', 'clinic_finance.month_end_item_once_on', 'clinic_finance.month_end_paid_line_kept_on']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', array['3690e1d1a2c4a33d9cf2fb14972d924e', '064b4db91a2224bf12ef49a97d1b45ff'], array['9ecad73349687ee168145e3f0f702933', 'c2ff2ec1766d4118a866c304a089141d'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$returning * into it;
    m := date_trunc('month', it.day)::date;
    select coalesce(sum(z.amount), 0) into left_ from clinic_finance.month_end_settlements z where z.party = it.party and z.month = m and z.status in ('pending', 'approved');
    if clinic_finance.month_end_paid_line_kept_on() and left_ > 0 and left_ > (select coalesce(sum(l.amount), 0) from clinic_finance.month_end_lines(it.party, m, (m + interval '1 month' - interval '1 day')::date) l) then
      raise exception 'السطر ده داخل في مبلغ اتسدد أو مستني اعتماد (% جنيه في شهر %) — مينفعش يتلغي بعد السداد. لو السداد لسه مستني، ارفضه الأول', trim_scale(left_), to_char(m, 'YYYY-MM'); end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_item_void'$q$,
     $q$returning * into it;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_item_void'$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$    if clinic_finance.month_end_item_once_on() and not coalesce((p->>'again')::boolean, false) then
      select * into it from clinic_finance.month_end_items i where i.party = p->>'party' and i.voided_at is null and i.amount = amt
        and lower(btrim(i.ref)) = lower(btrim(coalesce(p->>'ref', ''))) order by i.created_at limit 1;
      if found then raise exception 'متسجلة قبل كده: رقم % بنفس المبلغ — سجّلها % يوم %', it.ref, coalesce((select name from public.admins where id = it.created_by), '—'),
        to_char(it.created_at at time zone 'Africa/Cairo', 'DD/MM/YYYY') using hint = 'same_item'; end if;
    end if;
    insert into clinic_finance.month_end_items(party, day, ref,$q$,
     $q$    insert into clinic_finance.month_end_items(party, day, ref,$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.month_end_paid_line_kept_on();
drop function clinic_finance.month_end_item_once_on();
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;
