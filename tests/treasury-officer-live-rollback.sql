-- LIVE dry-run of 20270103306000_treasury_officer.sql («مسئول الخزنة»). Everything is rolled back; nothing is sent, nobody keeps the key.
-- Run it BEFORE this file is applied. Invented people, drawers, shifts, patients and returns only (amount 1, no money posted); no real shift is read for the trial or changed.
-- Checks: without the key she is refused everywhere and the inbox adds nothing; with it she reviews the collection shift (audit says treasury_officer), cannot review her own / the main /
-- the intermediate one, a short note is refused, «راجعت» works on another employee's return and is refused on hers, approve is refused, the per-cashier read works, the inbox shows the rows;
-- the financial manager's path is unchanged; the books and the open shifts of today are untouched; the rollback puts every function, ACL and the constraint back.
do $g$ begin
  if to_regclass('clinic_reception.arrival_voids') is null then raise exception 'apply 20261218473000_arrival_void first'; end if;
  if to_regprocedure('clinic_finance.treasury_officer()') is not null then raise exception 'already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create temp table _md5(name text primary key, h text) on commit drop;
insert into _md5 values
  ('review_shift', md5(pg_get_functiondef('public.clinic_finance_review_shift(uuid,text)'::regprocedure))),
  ('review_shift_acl', (select coalesce(array_to_string(array(select x::text from unnest(proacl) x order by 1), ' '), 'default') from pg_proc where oid = 'public.clinic_finance_review_shift(uuid,text)'::regprocedure)),
  ('inbox', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure))),
  ('inbox_acl', (select coalesce(array_to_string(array(select x::text from unnest(proacl) x order by 1), ' '), 'default') from pg_proc where oid = 'public.clinic_review_inbox()'::regprocedure)),
  ('av_review', md5(pg_get_functiondef('public.clinic_finance_arrival_void_review(text,jsonb,uuid)'::regprocedure))),
  ('av_review_acl', (select coalesce(array_to_string(array(select x::text from unnest(proacl) x order by 1), ' '), 'default') from pg_proc where oid = 'public.clinic_finance_arrival_void_review(text,jsonb,uuid)'::regprocedure)),
  ('extra_check', md5((select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'public.admin_extra_roles'::regclass and conname = 'admin_extra_roles_role_check')));

-- the books as they were before this run (everything made here carries now()): ledger, journal, every drawer and safe, and the shifts that are open
create function pg_temp.books() returns text language sql as $f$ select concat_ws(' | ',
  (select 'ledger ' || count(*) || ' ' || coalesce(sum(l.debit), 0) || ' ' || coalesce(sum(l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.created_at < now()),
  (select 'journal ' || count(*) || ' ' || coalesce(sum(l.debit), 0) || ' ' || coalesce(sum(l.credit), 0) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.created_at < now()),
  (select 'drawers ' || coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.created_at < now() and l.account in (select g.account_code from clinic_finance.registers g)),
  (select 'open shifts ' || count(*) || ' ' || md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.id), '')) from clinic_finance.shifts s where s.status = 'open' and s.opened_at < now())) $f$;
create temp table _books on commit drop as select pg_temp.books() b;
create temp table _w(k text primary key, id uuid not null default gen_random_uuid(), u uuid not null default gen_random_uuid(), nm text) on commit drop;
insert into _w(k, nm) values ('officer', 'مسئول خزنة تجربة'), ('fm', 'مدير مالي تجربة'), ('cash', 'كاشير تجربة أول'), ('cashmain', 'أمين تجربة رئيسية'), ('cashint', 'كاشير تجربة ثالث');
create function pg_temp.w(p text) returns uuid language sql as $f$ select id from _w where k = p $f$;
create function pg_temp.be(p text) returns void language plpgsql as $f$ declare x text := (select u::text from _w where k = p); begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', x, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', x, true); end $f$;
-- a drawer of this trial with its own account, in the given branch; kind main / collection / intermediate
create function pg_temp.drawer(p_kind text, p_branch uuid, p_who text) returns uuid language plpgsql as $f$
declare r uuid := gen_random_uuid(); a text; begin
  loop a := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts z where z.code = a); end loop;
  insert into clinic_finance.accounts(code, name, kind) values (a, 'TO dry-run (rollback)', 'asset'); insert into clinic_finance.account_config(code, is_system, is_postable) values (a, false, true);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
    values (r, 'TO dry-run (rollback) ' || r, 0, pg_temp.w('fm'), case p_kind when 'main' then 'main' else 'collection' end, a, case when p_kind = 'main' then null else pg_temp.w(p_who) end,
            case when p_kind <> 'main' then (select m.id from clinic_finance.registers m where m.treasury_kind = 'main' and m.branch_id is not distinct from p_branch order by m.id limit 1) end, p_branch);
  if p_kind = 'intermediate' then insert into clinic_finance.intermediate_registers(register_id) values (r); end if;
  return r; end $f$;
-- a shift of it that waits for its review, counted 1 (a count of 0 reviews itself). Opened and counted in the name of its own cashier: a main safe opens for nobody else
create function pg_temp.waiting(p_reg uuid, p_who text, p_branch uuid) returns uuid language plpgsql as $f$
declare i uuid; begin
  perform pg_temp.be(p_who);
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, branch_id) values (p_reg, pg_temp.w(p_who), gen_random_uuid(), 0, p_branch) returning id into i;
  update clinic_finance.shifts set ended_at = now(), closed_at = now(), end_counted = 1, counted = 1, status = 'submitted' where id = i; perform pg_temp.be('fm'); return i; end $f$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$
declare d text; n int;
  g constant text := $g$if not (mgr or coalesce(clinic_finance.allowed('review'), false)) then raise exception 'المراجعة للحسابات فقط' using errcode = '42501'; end if;$g$;
begin
  if to_regprocedure('clinic_finance.treasury_officer()') is not null then raise exception 'سبق تطبيق هذا الملف'; end if;
  if to_regprocedure('public.clinic_finance_review_shift(uuid,text)') is null or to_regprocedure('public.clinic_review_inbox()') is null
     or to_regprocedure('public.clinic_finance_arrival_void_review(text,jsonb,uuid)') is null
     or to_regprocedure('clinic_finance.shift_cash(uuid)') is null or to_regprocedure('clinic_finance.lock_day()') is null
     or to_regclass('clinic_finance.intermediate_registers') is null or to_regclass('public.admin_extra_roles') is null then
    raise exception 'طبّق أولًا «رد فلوس الوصول» (20261218473000) والخزينة الوسيطة'; end if;
  -- section 3 repeats the rules of this function for the officer: refused when it is not the text reviewed (main, 1/1/2027)
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'public.clinic_finance_review_shift(uuid,text)'::regprocedure) <> 'aeb153de864352ede10be16681a9f9ba' then raise exception 'تغيّر نص clinic_finance_review_shift عن النسخة المراجَعة'; end if;
  d := pg_get_functiondef('public.clinic_finance_arrival_void_review(text,jsonb,uuid)'::regprocedure);
  n := (length(d) - length(replace(d, g, ''))) / length(g);
  if n <> 1 then raise exception 'تغيّرت نقطة الربط في clinic_finance_arrival_void_review (% مرة، md5 %)', n, md5(d); end if;
end $$;

create table clinic_finance.treasury_officer_saved(name text primary key, def text not null);
revoke all on clinic_finance.treasury_officer_saved from public, anon, authenticated;
insert into clinic_finance.treasury_officer_saved values
  ('arrival_void_review', pg_get_functiondef('public.clinic_finance_arrival_void_review(text,jsonb,uuid)'::regprocedure)),
  ('extra_roles_check', (select pg_get_constraintdef(oid) from pg_constraint
                          where conrelid = 'public.admin_extra_roles'::regclass and conname = 'admin_extra_roles_role_check'));

-- 1. the key (extra roles only; rebuilt from the LIVE list + treasury_officer, so no live key is dropped)
do $$
declare d text; vals text[];
begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'public.admin_extra_roles'::regclass and conname = 'admin_extra_roles_role_check';
  if d is null then raise exception 'admin_extra_roles_role_check غير موجود'; end if;
  if d ~ '''\{[^}]*\}''' then vals := string_to_array(substring(d from '''\{([^}]*)\}'''), ',');
  else select array_agg(distinct m[1] order by m[1]) into vals from regexp_matches(d, '''([a-z_]+)''', 'g') m; end if;
  if not 'page_manager' = any(vals) then raise exception 'تعريف admin_extra_roles_role_check غير متوقع: %', d; end if;
  vals := array(select distinct x from unnest(vals || array['treasury_officer']) x order by 1);
  execute 'alter table public.admin_extra_roles drop constraint admin_extra_roles_role_check';
  execute format('alter table public.admin_extra_roles add constraint admin_extra_roles_role_check check (role = any (%L::text[]))', vals);
end $$;

-- 2. the predicate (used ONLY by the three places below)
create function clinic_finance.treasury_officer() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null
     and exists (select 1 from public.admins a where a.id = public.my_admin_id() and a.active)
     and exists (select 1 from public.admin_extra_roles e where e.admin_id = public.my_admin_id() and e.role = 'treasury_officer')
$$;
revoke all on function clinic_finance.treasury_officer() from public, anon, authenticated;

-- a shift she may review: submitted, on a 'collection' register that is not an intermediate drawer and not a platform custody, not hers,
-- in a branch she may see
create function clinic_finance.treasury_officer_shift_ok(p_shift uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare ok boolean; reg uuid;
begin
  select s.status = 'submitted' and s.cashier_id is distinct from public.my_admin_id() and r.treasury_kind = 'collection'
         and not coalesce(s.is_main, false)
         and not exists (select 1 from clinic_finance.intermediate_registers ir where ir.register_id = r.id), r.id
    into ok, reg
    from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = p_shift;
  if not coalesce(ok, false) then return false; end if;
  if to_regclass('clinic_finance.platform_custody') is not null then
    execute 'select not exists (select 1 from clinic_finance.platform_custody where register_id = $1)' into ok using reg;
    if not coalesce(ok, false) then return false; end if;
  end if;
  if to_regprocedure('clinic_finance.in_branches(uuid,uuid[])') is not null and to_regprocedure('clinic_finance.visible_branches()') is not null
     and exists (select 1 from pg_attribute where attrelid = 'clinic_finance.shifts'::regclass and attname = 'branch_id' and not attisdropped) then
    execute 'select clinic_finance.in_branches(s.branch_id, clinic_finance.visible_branches()) from clinic_finance.shifts s where s.id = $1'
      into ok using p_shift;
  end if;
  return coalesce(ok, false);
end $$;
revoke all on function clinic_finance.treasury_officer_shift_ok(uuid) from public, anon, authenticated;

-- 3. (a) shift review: wrapper by rename; FM / GM / super admin keep the old body untouched
alter function public.clinic_finance_review_shift(uuid, text) set schema clinic_finance;
alter function clinic_finance.clinic_finance_review_shift(uuid, text) rename to review_shift_before_officer;
revoke all on function clinic_finance.review_shift_before_officer(uuid, text) from public, anon, authenticated;

create function public.clinic_finance_review_shift(p_shift uuid, p_note text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
-- treasury_officer wrapper
declare me uuid := public.my_admin_id(); s clinic_finance.shifts%rowtype;
begin
  if clinic_finance.allowed('review') or not clinic_finance.treasury_officer() then
    return clinic_finance.review_shift_before_officer(p_shift, p_note);
  end if;
  perform clinic_finance.lock_day();
  select * into s from clinic_finance.shifts where id = p_shift for update;
  if found and s.status = 'reviewed' and s.reviewed_by = me and s.review_note = trim(p_note) then return p_shift; end if;
  if not found or s.status <> 'submitted' then raise exception 'الوردية غير جاهزة للمراجعة'; end if;
  if s.cashier_id = me then raise exception 'لا يمكن مراجعة ورديتك بنفسك'; end if;
  if not clinic_finance.treasury_officer_shift_ok(p_shift) then
    raise exception 'مراجعة هذه الوردية للمدير المالي (ليست خزنة تحصيل في فرعك)' using errcode = '42501'; end if;
  if length(trim(coalesce(p_note, ''))) < 3 then raise exception 'سجل نتيجة المراجعة حتى عند وجود فرق'; end if;
  update clinic_finance.shifts set status = 'reviewed', review_note = trim(p_note), reviewed_by = me, reviewed_at = now() where id = p_shift;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  values (me, 'shift_reviewed', p_shift, jsonb_build_object('difference', s.counted - clinic_finance.shift_cash(p_shift), 'note', trim(p_note),
                                                            'by', 'treasury_officer'));
  return p_shift;
end $$;
revoke all on function public.clinic_finance_review_shift(uuid, text) from public, anon;
grant execute on function public.clinic_finance_review_shift(uuid, text) to authenticated;

-- 4. (b) «راجعت» on an arrival void + the per-cashier read (approve / reject keep their own `if not mgr` check)
do $$ begin
  execute replace(pg_get_functiondef('public.clinic_finance_arrival_void_review(text,jsonb,uuid)'::regprocedure),
    $g$if not (mgr or coalesce(clinic_finance.allowed('review'), false)) then raise exception 'المراجعة للحسابات فقط' using errcode = '42501'; end if;$g$,
    $h$if not (mgr or coalesce(clinic_finance.allowed('review'), false) or (p_action in ('reviewed', 'cashiers') and clinic_finance.treasury_officer())) then raise exception 'المراجعة للحسابات فقط' using errcode = '42501'; end if;$h$);
end $$;

-- 5. (c) «للمراجعة اليوم» rows for her (wrapper by rename; read only)
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_officer;
revoke all on function clinic_finance.review_inbox_before_officer() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- treasury_officer wrapper
declare r jsonb := clinic_finance.review_inbox_before_officer(); me uuid := public.my_admin_id(); sh jsonb := '[]'::jsonb; av jsonb := '[]'::jsonb;
  ids text[]; n_sh int; n_av int;
begin
  if me is null or not coalesce((r->>'visible')::boolean, false) or clinic_finance.allowed('review') or not clinic_finance.treasury_officer() then
    return r; end if;
  begin
    ids := array(select e->>'id' from jsonb_array_elements(coalesce(r->'shifts', '[]'::jsonb)) e);
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', s.id, 'register', rg.name, 'cashier', coalesce(nullif(trim(a.name), ''), a.email), 'closed_at', s.closed_at,
             'counted', s.counted, 'expected', round(clinic_finance.shift_cash(s.id), 2),
             'difference', round(coalesce(s.counted, 0) - clinic_finance.shift_cash(s.id), 2), 'mine', false,
             'rpc', 'clinic_finance_review_shift', 'action', null, 'target_id', s.id, 'workspace_id', null,
             'by_treasury_officer', true) order by s.closed_at), '[]'::jsonb)
      into sh
      from clinic_finance.shifts s join clinic_finance.registers rg on rg.id = s.register_id
      left join public.admins a on a.id = s.cashier_id
     where s.status = 'submitted' and not (s.id::text = any(ids)) and clinic_finance.treasury_officer_shift_ok(s.id);
  exception when others then sh := '[]'::jsonb;
  end;
  begin
    ids := array(select e->>'id' from jsonb_array_elements(coalesce(r->'requests', '[]'::jsonb)) e where e->>'source' = 'arrival_void');
    select coalesce(jsonb_agg(jsonb_build_object('source', 'arrival_void', 'kind', 'arrival_void', 'id', av_.id, 'status', av_.status,
             'amount', av_.amount, 'reason_code', av_.reason_code, 'reason', av_.reason_text, 'at', av_.created_at,
             'visit_id', av_.visit_id, 'shift_id', av_.shift_id, 'cashier_id', av_.cashier_id,
             'by', (select a.name from public.admins a where a.id = av_.cashier_id), 'doctor_saw', false,
             'late', (av_.created_at at time zone 'Africa/Cairo')::date < (now() at time zone 'Africa/Cairo')::date,
             'cashier_today', (select jsonb_build_object('count', count(*), 'amount', coalesce(sum(t.amount), 0))
                                 from clinic_reception.arrival_voids t where t.cashier_id = av_.cashier_id and t.status = 'done'
                                  and (t.created_at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date),
             'mine', false, 'actions', '["reviewed"]'::jsonb, 'approve_blocked', null, 'note_required', false,
             'rpc', 'clinic_finance_arrival_void_review', 'action', 'reviewed') order by av_.created_at), '[]'::jsonb)
      into av
      from clinic_reception.arrival_voids av_ join clinic_reception.workspaces w_ on w_.id = av_.workspace_id and w_.mode = 'live' and clinic_finance.in_branches(w_.branch_id, clinic_finance.visible_branches())
     where av_.status = 'done' and av_.reviewed_at is null and av_.cashier_id <> me and not (av_.id::text = any(ids));
  exception when others then av := '[]'::jsonb;
  end;
  n_sh := jsonb_array_length(sh); n_av := jsonb_array_length(av);
  if n_sh + n_av = 0 then return r; end if;
  r := jsonb_set(r, '{shifts}', coalesce(r->'shifts', '[]'::jsonb) || sh);
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || av);
  r := jsonb_set(r, '{can_review}', 'true'::jsonb);
  r := jsonb_set(r, '{counts,shifts}', to_jsonb(coalesce((r#>>'{counts,shifts}')::int, 0) + n_sh));
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n_av));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n_sh + n_av));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- system-supervisor write wall (#1605): the new tables get the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

do $t$
declare of_uid uuid; of_id uuid; fm_uid uuid; fm_id uuid; oth uuid; ws uuid; rsh uuid; vv uuid[] := '{}'; pp uuid[] := '{}';
  sh uuid; mn uuid; im uuid; fm_sh uuid; av_o uuid; av_m uuid; av_p uuid;
  e0 text; e1 text; e2 text; e3 text; e4 text; e5 text; e6 text; e7 text; e8 text; e9 text; e10 text; e11 text; key_err text;
  ib0 jsonb; ib1 jsonb; r_ok uuid; rv jsonb; cs jsonb; r_fm uuid; st text; rby uuid; aud jsonb; avr uuid; n0 int; n1 int; n2 int; n3 int;
  br uuid; far uuid := gen_random_uuid(); reg uuid; own uuid; x uuid; i int;
begin
  of_id := pg_temp.w('officer'); fm_id := pg_temp.w('fm'); oth := pg_temp.w('cash'); select u into of_uid from _w where k = 'officer'; select u into fm_uid from _w where k = 'fm';
  insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'to-' || left(u::text, 8) || '@invalid.test', now(), now() from _w;
  insert into public.admins(id, user_id, email, name, role, active) select id, u, 'to-' || left(u::text, 8) || '@invalid.test', nm, case k when 'officer' then 'accountant' when 'fm' then 'financial_manager' when 'cashmain' then 'financial_manager' else 'reception' end, true from _w;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) select id, 'accounting', true, true, true, false from _w where k in ('officer', 'fm', 'cashmain') on conflict do nothing;
  select w.id, coalesce(w.branch_id, public.default_branch_id()) into ws, br from clinic_reception.workspaces w where w.mode = 'live' order by w.created_at limit 1;
  insert into public.inventory_branches(id, name) values (far, 'TO ' || far);
  insert into public.admin_branches(admin_id, branch_id) select id, case k when 'cashmain' then far else br end from _w on conflict do nothing;
  insert into public.admin_active_branch(admin_id, branch_id) select id, case k when 'cashmain' then far else br end from _w on conflict (admin_id) do update set branch_id = excluded.branch_id;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) select ws, id, array['view', 'book', 'collect'] from _w where k in ('officer', 'cash') on conflict do nothing;
  perform pg_temp.be('fm');
  -- the reception shift the returns belong to is opened by its own screen; the drawer shift behind it is the one she reviews
  reg := pg_temp.drawer('collection', br, 'cash'); perform pg_temp.be('cash'); execute 'set local role authenticated';
  perform public.clinic_booking_shift('open', jsonb_build_object('register_id', reg), gen_random_uuid()); execute 'reset role'; perform pg_temp.be('fm');
  perform clinic_reception.sync_native_links(ws);
  select id into sh from clinic_finance.shifts where register_id = reg; select id into rsh from clinic_reception.shifts where finance_shift_id = sh;
  for i in 1..3 loop
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-TO-' || left(gen_random_uuid()::text, 8), 'مريض تجربة خزنة', '010' || lpad((floor(random() * 100000000))::bigint::text, 8, '0'), fm_id) returning id into x; pp := pp || x;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, source, created_by)
      select ws, pp[i], (select p.id from clinic_reception.providers p where p.workspace_id = ws and p.active order by p.id limit 1), (select v.id from clinic_reception.services v where v.workspace_id = ws and v.active order by v.id limit 1),
             now() - interval '30 days' + i * interval '41 minutes', now() - interval '30 days' + i * interval '41 minutes' + interval '5 minutes', 'completed', 'reception', fm_id returning id into x;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, x, pp[i], 'open', fm_id, now() - interval '30 days') returning id into x; vv := vv || x;
  end loop;
  update clinic_finance.shifts set ended_at = now(), closed_at = now(), end_counted = 1, counted = 1, status = 'submitted' where id = sh;
  own := pg_temp.waiting(pg_temp.drawer('collection', br, 'officer'), 'officer', br); im := pg_temp.waiting(pg_temp.drawer('intermediate', br, 'cashint'), 'cashint', br); mn := pg_temp.waiting(pg_temp.drawer('main', far, 'cashmain'), 'cashmain', far);
  insert into _r(step, ok, detail) values ('00 fixture: five invented people, four drawers, three patients', sh is not null and rsh is not null and array_length(vv, 1) = 3
    and (select count(*) from clinic_finance.shifts where id in (sh, own, im, mn) and status = 'submitted') = 4, 'ok');
  insert into clinic_reception.arrival_voids(workspace_id, visit_id, patient_id, payment_ids, amount, shift_id, cashier_id, reason_code, status, token, done_at)
  values (ws, vv[1], pp[1], '{}', 1, rsh, oth, 'doctor_late', 'done', gen_random_uuid(), now()) returning id into av_o;
  insert into clinic_reception.arrival_voids(workspace_id, visit_id, patient_id, payment_ids, amount, shift_id, cashier_id, reason_code, status, token, done_at)
  values (ws, vv[2], pp[2], '{}', 1, rsh, of_id, 'doctor_late', 'done', gen_random_uuid(), now()) returning id into av_m;
  insert into clinic_reception.arrival_voids(workspace_id, visit_id, patient_id, payment_ids, amount, shift_id, cashier_id, reason_code, status, token)
  values (ws, vv[3], pp[3], '{}', 1, rsh, oth, 'could_not_wait', 'pending', gen_random_uuid()) returning id into av_p;

  -- ===== 1. the same account WITHOUT the key
  perform set_config('request.jwt.claims', jsonb_build_object('sub', of_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', of_uid::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_review_shift(sh, 'dry-run review'); e0 := 'ACCEPTED'; exception when others then e0 := sqlerrm; end;
  begin perform public.clinic_finance_arrival_void_review('reviewed', jsonb_build_object('id', av_o), gen_random_uuid()); e1 := 'ACCEPTED';
  exception when others then e1 := sqlerrm; end;
  begin ib0 := public.clinic_review_inbox(); exception when others then ib0 := jsonb_build_object('error', sqlerrm); end;
  execute 'reset role';
  select count(*) into n0 from jsonb_array_elements(coalesce(ib0->'shifts', '[]'::jsonb)) e where coalesce((e->>'by_treasury_officer')::boolean, false);
  select count(*) into n1 from jsonb_array_elements(coalesce(ib0->'requests', '[]'::jsonb)) e where e->>'source' = 'arrival_void';
  insert into _r(step, ok, detail) values ('01 without the key: shift review refused', e0 <> 'ACCEPTED', e0);
  insert into _r(step, ok, detail) values ('02 without the key: «راجعت» refused', e1 <> 'ACCEPTED', e1);
  insert into _r(step, ok, detail) values ('03 without the key: the inbox adds nothing', n0 = 0 and n1 = 0 and not (ib0 ? 'error'),
    'officer shift rows=' || n0 || ' arrival rows=' || n1 || coalesce(' err=' || (ib0->>'error'), ''));

  -- ===== 2. the key (this transaction only)
  begin insert into public.admin_extra_roles(admin_id, role) values (of_id, 'treasury_officer'); exception when others then key_err := sqlerrm; end;
  insert into _r(step, ok, detail) values ('04 the key is accepted as an extra role', key_err is null, coalesce(key_err, 'added'));
  if key_err is not null then return; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', of_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', of_uid::text, true);
  execute 'set local role authenticated';
  begin ib1 := public.clinic_review_inbox(); exception when others then ib1 := jsonb_build_object('error', sqlerrm); end;
  begin perform public.clinic_finance_review_shift(own, 'dry-run review'); e2 := 'ACCEPTED'; exception when others then e2 := sqlerrm; end;
  if mn is not null then begin perform public.clinic_finance_review_shift(mn, 'dry-run review'); e3 := 'ACCEPTED'; exception when others then e3 := sqlerrm; end; end if;
  if im is not null then begin perform public.clinic_finance_review_shift(im, 'dry-run review'); e4 := 'ACCEPTED'; exception when others then e4 := sqlerrm; end; end if;
  begin perform public.clinic_finance_review_shift(sh, 'x'); e5 := 'ACCEPTED'; exception when others then e5 := sqlerrm; end;
  begin r_ok := public.clinic_finance_review_shift(sh, 'dry-run review'); exception when others then e6 := sqlerrm; end;
  begin rv := public.clinic_finance_arrival_void_review('reviewed', jsonb_build_object('id', av_o, 'note', 'dry-run'), gen_random_uuid());
  exception when others then e7 := sqlerrm; end;
  begin perform public.clinic_finance_arrival_void_review('reviewed', jsonb_build_object('id', av_m), gen_random_uuid()); e8 := 'ACCEPTED';
  exception when others then e8 := sqlerrm; end;
  begin perform public.clinic_finance_arrival_void_review('approve', jsonb_build_object('id', av_p, 'note', 'dry-run'), gen_random_uuid()); e9 := 'ACCEPTED';
  exception when others then e9 := sqlerrm; end;
  begin perform public.clinic_finance_arrival_void_review('reject', jsonb_build_object('id', av_p, 'note', 'dry-run'), gen_random_uuid()); e11 := 'ACCEPTED';
  exception when others then e11 := sqlerrm; end;
  begin cs := public.clinic_finance_arrival_void_review('cashiers', jsonb_build_object('days', 1), null); exception when others then e10 := sqlerrm; end;
  execute 'reset role';

  select count(*) into n2 from jsonb_array_elements(coalesce(ib1->'shifts', '[]'::jsonb)) e where e->>'id' = sh::text and e->>'rpc' = 'clinic_finance_review_shift';
  select count(*) filter (where e->>'id' = av_o::text and e->'actions' = '["reviewed"]'::jsonb),
         count(*) filter (where e->>'id' in (av_m::text, av_p::text))
    into n1, n3 from jsonb_array_elements(coalesce(ib1->'requests', '[]'::jsonb)) e where e->>'source' = 'arrival_void';
  insert into _r(step, ok, detail) values ('05 inbox: the collection shift + the other employee''s return; not hers, not the waiting one',
    n2 = 1 and n1 = 1 and n3 = 0 and coalesce((ib1->>'can_review')::boolean, false),
    'shift=' || n2 || ' return=' || n1 || ' hers/waiting=' || n3 || ' can_review=' || coalesce(ib1->>'can_review', '-') || coalesce(' err=' || (ib1->>'error'), ''));
  insert into _r(step, ok, detail) values ('06 her own shift refused', e2 like '%ورديتك%', e2);
  insert into _r(step, ok, detail) values ('07 main-treasury shift refused', mn is null or e3 like '%للمدير المالي%', coalesce(e3, 'SKIPPED: no main shift'));
  insert into _r(step, ok, detail) values ('08 intermediate-drawer shift refused', im is null or e4 like '%للمدير المالي%', coalesce(e4, 'SKIPPED: no intermediate shift'));
  insert into _r(step, ok, detail) values ('09 a note under 3 characters refused', e5 like '%سجل نتيجة المراجعة%', e5);
  select status, reviewed_by into st, rby from clinic_finance.shifts where id = sh;
  select detail into aud from clinic_finance.audit where action = 'shift_reviewed' and entity_id = sh order by created_at desc limit 1;
  insert into _r(step, ok, detail) values ('10 she reviews the collection shift (audit by treasury_officer)',
    e6 is null and r_ok = sh and st = 'reviewed' and rby = of_id and aud->>'by' = 'treasury_officer',
    coalesce(e6, 'status=' || coalesce(st, '-') || ' audit_by=' || coalesce(aud->>'by', '-')));
  select reviewed_by into avr from clinic_reception.arrival_voids where id = av_o;
  insert into _r(step, ok, detail) values ('11 «راجعت» on another employee''s return', e7 is null and rv->>'status' = 'reviewed' and avr = of_id, coalesce(e7, rv::text));
  insert into _r(step, ok, detail) values ('12 «راجعت» on her own return refused', e8 like '%لا يراجع الموظف عمليته%', e8);
  insert into _r(step, ok, detail) values ('13 approve refused, the request still waiting', e9 like '%المراجعة للحسابات فقط%'
    and (select status from clinic_reception.arrival_voids where id = av_p) = 'pending', e9);
  insert into _r(step, ok, detail) values ('14 reject refused', e11 like '%المراجعة للحسابات فقط%', e11);
  insert into _r(step, ok, detail) values ('15 per-cashier read', e10 is null and (cs->>'days')::int = 1, coalesce(e10, 'cashiers=' || jsonb_array_length(cs->'cashiers')));

  -- ===== 3. the FM path is the old body
  fm_sh := im;
  if fm_sh is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', fm_uid::text, true);
    execute 'set local role authenticated';
    begin r_fm := public.clinic_finance_review_shift(fm_sh, 'dry-run review'); exception when others then e0 := sqlerrm; r_fm := null; end;
    execute 'reset role';
    select detail into aud from clinic_finance.audit where action = 'shift_reviewed' and entity_id = fm_sh order by created_at desc limit 1;
    insert into _r(step, ok, detail) values ('16 FM reviews a main / intermediate shift (old body, no treasury_officer mark)',
      r_fm = fm_sh and not (aud ? 'by'), case when r_fm is null then e0 else 'ok' end);
  else
    insert into _r(step, ok, detail) values ('16 FM path', true, 'SKIPPED: no main / intermediate shift that is not the FM''s');
  end if;
end $t$;

insert into _r(step, ok, detail) select '16b what was in the books before is untouched: ledger, journal, drawers, open shifts; nobody real has the role', pg_temp.books() = b
  and not exists (select 1 from public.admin_extra_roles e where e.role = 'treasury_officer' and e.admin_id <> pg_temp.w('officer')), b || ' -> ' || pg_temp.books() from _books;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.treasury_officer()') is null or to_regclass('clinic_finance.treasury_officer_saved') is null
     or to_regprocedure('clinic_finance.review_shift_before_officer(uuid,text)') is null
     or to_regprocedure('clinic_finance.review_inbox_before_officer()') is null then
    raise exception 'ملف «مسئول الخزنة» (20270103306000) غير مطبّق'; end if;
end $$;

delete from public.admin_extra_roles where role = 'treasury_officer';

drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_officer() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

drop function public.clinic_finance_review_shift(uuid, text);
alter function clinic_finance.review_shift_before_officer(uuid, text) rename to clinic_finance_review_shift;
alter function clinic_finance.clinic_finance_review_shift(uuid, text) set schema public;
revoke all on function public.clinic_finance_review_shift(uuid, text) from public, anon;
grant execute on function public.clinic_finance_review_shift(uuid, text) to authenticated;

do $$ begin
  execute (select def from clinic_finance.treasury_officer_saved where name = 'arrival_void_review');
  execute 'alter table public.admin_extra_roles drop constraint admin_extra_roles_role_check';
  execute 'alter table public.admin_extra_roles add constraint admin_extra_roles_role_check '
          || (select def from clinic_finance.treasury_officer_saved where name = 'extra_roles_check');
end $$;

drop function clinic_finance.treasury_officer_shift_ok(uuid);
drop function clinic_finance.treasury_officer();
drop table clinic_finance.treasury_officer_saved;
-- <<< rollback <<<

do $c$
declare m record; now_h text;
begin
  for m in select * from _md5 order by name loop
    now_h := case m.name
      when 'review_shift' then md5(pg_get_functiondef('public.clinic_finance_review_shift(uuid,text)'::regprocedure))
      when 'review_shift_acl' then (select coalesce(array_to_string(array(select x::text from unnest(proacl) x order by 1), ' '), 'default') from pg_proc where oid = 'public.clinic_finance_review_shift(uuid,text)'::regprocedure)
      when 'inbox' then md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure))
      when 'inbox_acl' then (select coalesce(array_to_string(array(select x::text from unnest(proacl) x order by 1), ' '), 'default') from pg_proc where oid = 'public.clinic_review_inbox()'::regprocedure)
      when 'av_review' then md5(pg_get_functiondef('public.clinic_finance_arrival_void_review(text,jsonb,uuid)'::regprocedure))
      when 'av_review_acl' then (select coalesce(array_to_string(array(select x::text from unnest(proacl) x order by 1), ' '), 'default') from pg_proc where oid = 'public.clinic_finance_arrival_void_review(text,jsonb,uuid)'::regprocedure)
      when 'extra_check' then md5((select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'public.admin_extra_roles'::regclass and conname = 'admin_extra_roles_role_check'))
    end;
    insert into _r(step, ok, detail) values ('17 rollback: ' || m.name || ' back', now_h is not distinct from m.h, case when now_h is not distinct from m.h then 'same' else m.h || ' → ' || coalesce(now_h, 'missing') end);
  end loop;
  insert into _r(step, ok, detail) values ('18 rollback: key removed, added functions gone',
    not exists (select 1 from public.admin_extra_roles where role = 'treasury_officer')
    and to_regprocedure('clinic_finance.treasury_officer()') is null and to_regprocedure('clinic_finance.treasury_officer_shift_ok(uuid)') is null
    and to_regprocedure('clinic_finance.review_shift_before_officer(uuid,text)') is null and to_regclass('clinic_finance.treasury_officer_saved') is null, 'checked');
end $c$;

insert into _r(step, ok, detail) select '99 all', bool_and(ok is true) and not bool_or(detail like 'SKIPPED%'), count(*) filter (where ok is not true) || ' failed' from _r;
select step, ok, detail from _r order by n;
rollback;
