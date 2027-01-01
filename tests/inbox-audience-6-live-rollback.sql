-- Live dry-run of 20261220040000_inbox_audience_6 (wider audience of «للمراجعة النهاردة») — ONE transaction ending in ROLLBACK: nothing kept.
-- Actors are THROWAWAY rows (rolled back): a super_admin, a financial_manager (maker of the seeded rows), and four page_managers:
-- a storekeeper of the central store, an HR officer (has_hr_access), a direct manager (of one throwaway employee) and one with no access.
-- 00 the body applies · 01 the existing audience gets the same answer (keys, requests, counts) (super admin, financial manager) · 02 the no-access user
-- still sees nothing · 03–05 on THROWAWAY pending rows made by the financial manager (a staff supply request in the central store, two overtime
-- requests and one training request of the throwaway employee): the storekeeper sees only inventory rows incl. his supply request; the HR officer
-- sees only HR rows incl. the training + overtime requests, with no money; the direct manager sees only his team's overtime, never the training
-- request (HR-only) · 06 nothing for the no-access user · 07 each decides with exactly the arguments the button sends (all REJECT, so no stock
-- or pay moves), the no-access user is refused · 08 decided rows leave the lists · 09 the rollback block (verbatim) restores both functions
-- exactly and the new roles see nothing again. No names printed.
begin;
set local statement_timeout = '60s';
create temp table a6_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table a6_ctx(kk text primary key, vv text) on commit drop;
create temp table a6_v(who text primary key, v jsonb) on commit drop;
do $pre$
declare u uuid; k text; ma uuid; pm uuid; pe uuid; note text := ''; n_ok int := 0;
begin
  foreach k in array array['su', 'mu', 'sk', 'hr', 'dm', 'np'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (u, 'authenticated', 'authenticated', 'a6-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (u, 'a6-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', 'تجربة (rollback) ' || k,
              case k when 'su' then 'super_admin' when 'mu' then 'financial_manager' else 'page_manager' end, true);
    insert into a6_ctx values (k, u), ('a_' || k, (select id from public.admins where user_id = u));
  end loop;
  ma := (select vv::uuid from a6_ctx where kk = 'a_mu');
  -- the HR grant is a super-admin act (guard_people_price_grants): granted with the throwaway super admin's claims
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', (select vv from a6_ctx where kk = 'su'), 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', (select vv from a6_ctx where kk = 'su'), true);
    update public.admins set has_hr_access = true where id = (select vv::uuid from a6_ctx where kk = 'a_hr');
    n_ok := n_ok + 1;
  exception when others then note := note || 'hr grant: ' || left(sqlerrm, 90) || '; '; end;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  begin
    insert into public.inventory_location_staff(location_id, admin_id, responsibility)
      values ('00000000-0000-4000-8000-000000000001', (select vv::uuid from a6_ctx where kk = 'a_sk'), 'storekeeper');
    n_ok := n_ok + 1;
  exception when others then note := note || 'storekeeper: ' || left(sqlerrm, 90) || '; '; end;
  begin
    insert into clinic_people.people(full_name, admin_id, created_by) values ('مدير تجربة (rollback)', (select vv::uuid from a6_ctx where kk = 'a_dm'), ma) returning id into pm;
    insert into clinic_people.people(full_name, manager_id, created_by) values ('موظف تجربة (rollback)', pm, ma) returning id into pe;
    insert into a6_ctx values ('pm', pm), ('pe', pe);
    n_ok := n_ok + 1;
  exception when others then note := note || 'manager + employee: ' || left(sqlerrm, 90) || '; '; end;
  insert into a6_ctx values ('inbox_md5', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure))),
    ('base_md5', md5(pg_get_functiondef('clinic_reception.review_inbox_before_source_fix()'::regprocedure)));
  insert into a6_res(chk, ok, detail) values ('00a throwaway actors (HR grant, storekeeper, manager + employee)', n_ok = 3, n_ok || '/3 ' || coalesce(nullif(note, ''), 'ok'));
end $pre$;
create function pg_temp.a6_as(k text) returns jsonb language plpgsql as $f$
declare u text := (select vv from a6_ctx where kk = k); v jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
  begin v := public.clinic_review_inbox(); exception when others then v := jsonb_build_object('error', left(sqlerrm, 120)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
insert into a6_v select 'old_' || k, pg_temp.a6_as(k) from unnest(array['su', 'mu', 'sk', 'hr', 'dm', 'np']) k;
-- >>> body >>>
-- who may see the narrow inbox (never raises)
create function clinic_finance.inbox_narrow_member() returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); ok boolean := false;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then return false; end if;
  begin execute 'select clinic_people.manage()' into ok; exception when others then ok := false; end;
  if coalesce(ok, false) then return true; end if;
  begin
    execute 'select exists (select 1 from clinic_people.people p join clinic_people.people m on m.id = p.manager_id
                             where m.admin_id = $1 and m.status <> ''ended'' and p.status <> ''ended'' and p.admin_id is distinct from $1)'
      into ok using me;
  exception when others then ok := false; end;
  if coalesce(ok, false) then return true; end if;
  begin
    execute 'select exists (select 1 from public.inventory_location_staff s join public.inventory_locations l on l.id = s.location_id and l.active
                             where s.admin_id = $1 and s.responsibility in (''storekeeper'', ''manager''))'
      into ok using me;
  exception when others then ok := false; end;
  return coalesce(ok, false);
end $$;
revoke all on function clinic_finance.inbox_narrow_member() from public, anon, authenticated;

-- (2) the base: one block before its own gate
do $patch$
declare d text := pg_get_functiondef('clinic_reception.review_inbox_before_source_fix()'::regprocedure);
  a text := 'if not (fin_view or fin_review or desk or rx) then';
  b text := E'if not (fin_view or fin_review or desk or rx) and clinic_finance.inbox_narrow_member() then -- inbox_audience_6\n'
         || E'    return jsonb_build_object(''visible'', true, ''narrow'', true, ''requests'', ''[]''::jsonb, ''shifts'', ''[]''::jsonb, ''handovers'', ''[]''::jsonb,\n'
         || E'                              ''open_shifts'', ''[]''::jsonb, ''counts'', jsonb_build_object(''requests'', 0, ''total'', 0));\n'
         || E'  end if; -- inbox_audience_6 end\n  ';
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في أساس الصندوق مش موجودة مرة واحدة بالظبط'; end if;
  if position('inbox_audience_6' in d) > 0 then raise exception 'الأساس متعدّل قبل كده'; end if;
  execute replace(d, a, b || a);
end $patch$;

-- (3) the outer wrapper: narrow → inventory / HR rows only
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_aud6;
revoke all on function clinic_finance.review_inbox_before_aud6() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_audience_6 wrapper
declare r jsonb := clinic_finance.review_inbox_before_aud6(); sal boolean := false; keep jsonb; n int;
  srcs text[] := array['inv_supply', 'inv_request', 'inv_transfer', 'inv_count', 'inv_import',
                       'hr_request', 'hr_mission', 'hr_attendance', 'hr_overtime', 'hr_swap',
                       'hr_pay_adjustment', 'hr_pay_rule', 'hr_leave_return', 'hr_offboarding', 'staff_commit'];
  money text[] := array['amount', 'guaranteed_minimum', 'late_minute', 'overtime_hour', 'absence_day', 'on_him', 'to_him'];
begin
  if not coalesce((r->>'narrow')::boolean, false) then return r; end if;
  begin execute 'select clinic_people.salary_visible()' into sal; exception when others then sal := false; end;
  select coalesce(jsonb_agg(case when coalesce(sal, false) or e->>'source' like 'inv\_%' then e
                                 else (e - money) || jsonb_build_object('amount', null) end), '[]'::jsonb)
    into keep
    from jsonb_array_elements(case when jsonb_typeof(r->'requests') = 'array' then r->'requests' else '[]'::jsonb end) e
   where e->>'source' = any(srcs);
  select count(*) into n from jsonb_array_elements(keep) e where not coalesce((e->>'mine')::boolean, false);
  return jsonb_build_object('visible', true, 'narrow', true, 'can_review', false, 'requests', keep, 'shifts', '[]'::jsonb, 'handovers', '[]'::jsonb,
                            'open_shifts', '[]'::jsonb, 'counts', jsonb_build_object('requests', n, 'total', n));
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< body <<<
insert into a6_res(chk, ok, detail) values ('00 body applied', to_regprocedure('clinic_finance.review_inbox_before_aud6()') is not null
  and position('inbox_audience_6' in pg_get_functiondef('clinic_reception.review_inbox_before_source_fix()'::regprocedure)) > 0, '');
insert into a6_v select 'new_' || k, pg_temp.a6_as(k) from unnest(array['su', 'mu', 'np']) k;
insert into a6_res(chk, ok, detail)
select '01 existing audience: same answer (same keys, same requests, same counts — super admin, financial manager)',
  (select bool_and(n.v->'requests' = o.v->'requests' and n.v->'counts' = o.v->'counts'
                   and (select array_agg(x order by x) from jsonb_object_keys(n.v) x) = (select array_agg(x order by x) from jsonb_object_keys(o.v) x))
     from a6_v n join a6_v o on o.who = 'old_' || substr(n.who, 5) where n.who in ('new_su', 'new_mu'))
  and (select v from a6_v where who = 'new_su') ->> 'error' is null and not coalesce(((select v from a6_v where who = 'new_su')->>'narrow')::boolean, false), '';
insert into a6_res(chk, ok, detail)
select '02 the no-access user still sees nothing', not coalesce(((select v from a6_v where who = 'new_np')->>'visible')::boolean, true)
  and not coalesce(((select v from a6_v where who = 'old_np')->>'visible')::boolean, true), coalesce((select v from a6_v where who = 'new_np')->>'error', '');
-- ===== seeded rows (dated 2099; the throwaway employee only)
do $seed$
declare ma uuid := (select vv::uuid from a6_ctx where kk = 'a_mu'); pe uuid := (select vv::uuid from a6_ctx where kk = 'pe');
  item uuid; x uuid; k text; note text := ''; n_ok int := 0;
begin
  select i.id into item from public.inventory_items i where i.active order by i.created_at limit 1;
  foreach k in array array['supply', 'overtime', 'overtime2', 'request'] loop
    begin
      if k = 'supply' then
        if item is null then raise exception 'no active item'; end if;
        insert into public.inventory_requests(request_type, status, requester_id, note, staff_supply, supply_location_id)
          values ('issue', 'pending', ma, 'تجربة اختبار (rollback)', true, '00000000-0000-4000-8000-000000000001') returning id into x;
        insert into public.inventory_request_lines(request_id, item_id, quantity) values (x, item, 1);
      elsif k in ('overtime', 'overtime2') then
        insert into clinic_people.overtime_requests(person_id, day, minutes, reason, created_by)
          values (pe, case k when 'overtime' then date '2099-01-05' else date '2099-01-06' end, 60, 'تجربة اختبار (rollback)', ma) returning id into x;
      else
        insert into clinic_people.requests(person_id, kind, from_date, to_date, units, note, created_by)
          values (pe, 'training', date '2099-01-07', date '2099-01-07', 1, 'تجربة اختبار (rollback)', ma) returning id into x;
      end if;
      insert into a6_ctx values ('id_' || k, x); n_ok := n_ok + 1;
    exception when others then note := note || k || ': ' || left(sqlerrm, 90) || '; '; end;
  end loop;
  insert into a6_res(chk, ok, detail) values ('03a four throwaway pending rows seeded', n_ok = 4, n_ok || '/4 ' || coalesce(nullif(note, ''), 'ok'));
end $seed$;
insert into a6_v select 'seen_' || k, pg_temp.a6_as(k) from unnest(array['sk', 'hr', 'dm', 'np']) k;
do $seen$
declare sk jsonb := (select v from a6_v where who = 'seen_sk'); hr jsonb := (select v from a6_v where who = 'seen_hr');
  dm jsonb := (select v from a6_v where who = 'seen_dm'); np jsonb := (select v from a6_v where who = 'seen_np');
  ids jsonb := (select jsonb_object_agg(substr(kk, 4), vv) from a6_ctx where kk like 'id\_%');
  hrs text[] := array['hr_request', 'hr_mission', 'hr_attendance', 'hr_overtime', 'hr_swap', 'hr_pay_adjustment', 'hr_pay_rule', 'hr_leave_return', 'hr_offboarding', 'staff_commit'];
  bad int; has int; cnt int;
  money text[] := array['amount', 'guaranteed_minimum', 'late_minute', 'overtime_hour', 'absence_day', 'on_him', 'to_him'];
begin
  -- 03 storekeeper
  select count(*) filter (where e->>'source' not like 'inv\_%'),
         count(*) filter (where e->>'source' = 'inv_supply' and e->>'id' = ids->>'supply' and e->>'rpc' = 'inventory_supply_process' and not (e->>'mine')::boolean),
         count(*) filter (where not coalesce((e->>'mine')::boolean, false))
    into bad, has, cnt from jsonb_array_elements(coalesce(sk->'requests', '[]'::jsonb)) e;
  insert into a6_res(chk, ok, detail) values ('03 storekeeper: narrow inbox, inventory rows only, his supply request decidable, count = rows',
    (sk->>'visible')::boolean and (sk->>'narrow')::boolean and bad = 0 and has = 1 and (sk#>>'{counts,total}')::int = cnt
    and not (sk ? 'treasury') and sk->'shifts' = '[]'::jsonb and sk->'handovers' = '[]'::jsonb,
    coalesce(sk->>'error', '') || ' other=' || bad || ' has=' || has);
  -- 04 HR officer
  select count(*) filter (where not (e->>'source' = any(hrs))),
         count(*) filter (where (e->>'source' = 'hr_request' and e->>'id' = ids->>'request') or (e->>'source' = 'hr_overtime' and e->>'id' in (ids->>'overtime', ids->>'overtime2'))),
         count(*) filter (where exists (select 1 from unnest(money) m where e ? m and m <> 'amount') or e->>'amount' is not null)
    into bad, has, cnt from jsonb_array_elements(coalesce(hr->'requests', '[]'::jsonb)) e;
  insert into a6_res(chk, ok, detail) values ('04 HR officer: HR rows only (training + 2 overtime seeded), no money',
    (hr->>'visible')::boolean and (hr->>'narrow')::boolean and bad = 0 and has = 3 and cnt = 0, coalesce(hr->>'error', '') || ' other=' || bad || ' has=' || has || ' money=' || cnt);
  -- 05 direct manager
  select count(*) filter (where not (e->>'source' = 'hr_overtime' and e->>'id' in (ids->>'overtime', ids->>'overtime2'))),
         count(*) filter (where e->>'source' = 'hr_overtime' and e->>'id' in (ids->>'overtime', ids->>'overtime2') and not (e->>'mine')::boolean)
    into bad, has from jsonb_array_elements(coalesce(dm->'requests', '[]'::jsonb)) e;
  insert into a6_res(chk, ok, detail) values ('05 direct manager: only his team''s 2 overtime rows (no training request, nothing else)',
    (dm->>'visible')::boolean and bad = 0 and has = 2 and (dm#>>'{counts,total}')::int = 2, coalesce(dm->>'error', '') || ' other=' || bad || ' has=' || has);
  insert into a6_res(chk, ok, detail) values ('06 nothing for the no-access user', not coalesce((np->>'visible')::boolean, true), coalesce(np->>'error', ''));
end $seen$;
-- 07 decisions, as each actor, with the button's arguments (all reject)
create function pg_temp.a6_do(k text, q text) returns text language plpgsql as $f$
declare u text := (select vv from a6_ctx where kk = k); err text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
  begin execute q; exception when others then err := left(sqlerrm, 120); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(err, 'ok');
end $f$;
do $dec$
declare ids jsonb := (select jsonb_object_agg(substr(kk, 4), vv) from a6_ctx where kk like 'id\_%'); r1 text; r2 text; r3 text; r4 text;
begin
  r4 := pg_temp.a6_do('np', format('select public.hr_overtime(%L, %L::jsonb)', 'review', jsonb_build_object('id', ids->>'overtime2', 'approve', false, 'note', 'اختبار رفض (rollback)')));
  r1 := pg_temp.a6_do('sk', format('select public.inventory_supply_process(%L::uuid, %L, %L)', ids->>'supply', 'reject', 'اختبار رفض (rollback)'));
  r2 := pg_temp.a6_do('dm', format('select public.hr_overtime(%L, %L::jsonb)', 'review', jsonb_build_object('id', ids->>'overtime', 'approve', false, 'note', 'اختبار رفض (rollback)')));
  r3 := pg_temp.a6_do('hr', format('select public.hr_command(%L, %L::jsonb)', 'request_review', jsonb_build_object('id', ids->>'request', 'decision', 'rejected', 'review_note', 'اختبار رفض (rollback)')));
  insert into a6_res(chk, ok, detail) values ('07 storekeeper / manager / HR decide (reject); the no-access user is refused',
    r1 = 'ok' and r2 = 'ok' and r3 = 'ok' and r4 <> 'ok'
    and (select status from public.inventory_requests where id = (ids->>'supply')::uuid) = 'rejected'
    and (select status from clinic_people.overtime_requests where id = (ids->>'overtime')::uuid) = 'rejected'
    and (select status from clinic_people.overtime_requests where id = (ids->>'overtime2')::uuid) = 'pending'
    and (select status from clinic_people.requests where id = (ids->>'request')::uuid) = 'rejected',
    'sk=' || r1 || ' dm=' || r2 || ' hr=' || r3 || ' np refused=' || (r4 <> 'ok'));
end $dec$;
insert into a6_v select 'after_' || k, pg_temp.a6_as(k) from unnest(array['sk', 'hr', 'dm']) k;
insert into a6_res(chk, ok, detail)
select '08 decided rows leave the lists (the pending overtime stays)',
  not exists (select 1 from a6_v, jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e where who like 'after\_%'
               and e->>'id' in (select vv from a6_ctx where kk in ('id_supply', 'id_overtime', 'id_request')))
  and exists (select 1 from a6_v, jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e where who = 'after_dm' and e->>'id' = (select vv from a6_ctx where kk = 'id_overtime2')), '';
-- >>> rollback >>>
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_aud6() set schema public;
alter function public.review_inbox_before_aud6() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $unpatch$
declare d text := pg_get_functiondef('clinic_reception.review_inbox_before_source_fix()'::regprocedure);
  a text := 'if not (fin_view or fin_review or desk or rx) then';
  b text := E'if not (fin_view or fin_review or desk or rx) and clinic_finance.inbox_narrow_member() then -- inbox_audience_6\n'
         || E'    return jsonb_build_object(''visible'', true, ''narrow'', true, ''requests'', ''[]''::jsonb, ''shifts'', ''[]''::jsonb, ''handovers'', ''[]''::jsonb,\n'
         || E'                              ''open_shifts'', ''[]''::jsonb, ''counts'', jsonb_build_object(''requests'', 0, ''total'', 0));\n'
         || E'  end if; -- inbox_audience_6 end\n  ';
begin
  if position(b || a in d) = 0 then raise exception 'الأساس مش فيه الإضافة'; end if;
  execute replace(d, b || a, a);
end $unpatch$;
drop function clinic_finance.inbox_narrow_member();
-- <<< rollback <<<
insert into a6_v select 'rb_' || k, pg_temp.a6_as(k) from unnest(array['sk', 'hr', 'dm']) k;
insert into a6_res(chk, ok, detail) values ('09 rollback block restores both functions exactly; the new roles see nothing again',
  to_regprocedure('clinic_finance.review_inbox_before_aud6()') is null and to_regprocedure('clinic_finance.inbox_narrow_member()') is null
  and md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = (select vv from a6_ctx where kk = 'inbox_md5')
  and md5(pg_get_functiondef('clinic_reception.review_inbox_before_source_fix()'::regprocedure)) = (select vv from a6_ctx where kk = 'base_md5')
  and has_function_privilege('authenticated', 'public.clinic_review_inbox()', 'execute')
  and not has_function_privilege('anon', 'public.clinic_review_inbox()', 'execute')
  and not exists (select 1 from a6_v where who like 'rb\_%' and coalesce((v->>'visible')::boolean, false)), '');
select chk, ok, detail from a6_res
union all select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from a6_res
order by 1;
rollback;
