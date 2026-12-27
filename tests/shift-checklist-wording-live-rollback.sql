-- Live dry-run of 20261219200000_shift_checklist_cases_wording — ONE transaction ending in ROLLBACK (nothing kept).
-- On top of live phases 1 + 3: the 'cases' task is «تسجيل وصول المرضى»; as a plain RECEPTION member of a LIVE workspace the card
-- answers and its 'cases' row carries the new sub-line, which matches the employee's own visits today; promo and the other sources
-- still answer; authenticated cannot call the internal eval. Output: one table + «999 all checks» (counts only, no patient data).
begin;
set local statement_timeout = '120s';
create temp table sc_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table sc_ctx(k text primary key, v text) on commit drop;
do $pre$
declare cu uuid; mg uuid; nu uuid;
begin
  select xr_a.user_id into cu from public.admins xr_a
    join clinic_reception.members m on m.admin_id = xr_a.id join clinic_reception.workspaces w on w.id = m.workspace_id and w.mode = 'live'
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','owner'))
   order by xr_a.created_at limit 1;
  select a.user_id into mg from public.admins a where a.active and a.user_id is not null and a.role in ('super_admin','general_manager') order by a.created_at limit 1;
  select a.user_id into nu from public.admins a where a.active and a.user_id is not null and a.role not in ('reception','customer_service','super_admin','general_manager')
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('reception','customer_service','super_admin','general_manager','owner'))
   order by a.created_at limit 1;
  insert into sc_ctx values ('cu', cu), ('mg', mg), ('nu', nu);
  insert into sc_res(chk, ok, detail) values ('00 fixture (plain reception of a live workspace + a manager + an account with neither role)',
    cu is not null and mg is not null and nu is not null, '');
end $pre$;

-- >>> body >>>
do $g$ begin
  if to_regprocedure('public.shift_checklist_eval_p1(text,date,uuid)') is null or to_regprocedure('public.promo_counts(date)') is null then
    raise exception 'طبّق 20261218900000 و20261218910000 أولًا'; end if;
end $g$;

update public.shift_checklist_tasks set title = 'تسجيل وصول المرضى', updated_at = now()
 where source = 'cases' and title = 'تسجيل الحالات';

create or replace function public.shift_checklist_eval(p_source text, p_day date, p_admin uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c jsonb; n int; s int;
begin
  if p_source = 'cases' then
    select count(*) into n from clinic_reception.visits v
      join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live' and not coalesce(w.training, false)
     where v.opened_by = p_admin and clinic_reception.business_day(v.opened_at) = p_day;
    return jsonb_build_object('done', n > 0,
      'sub', case when n > 0 then n || ' مريض سُجِّل وصوله' else 'لم يُسجَّل وصول أي مريض بعد — تُعلَّم تلقائيًا عند أول «وصل»' end);
  end if;
  if p_source <> 'promo' then return public.shift_checklist_eval_p1(p_source, p_day, p_admin); end if;
  c := public.promo_counts(p_day); n := (c->>'n')::int; s := (c->>'sent')::int;
  return jsonb_build_object('done', n = 0 or s >= n,
    'sub', case when n = 0 then 'لا توجد أرقام في قائمة اليوم'
                when not (c->>'ready')::boolean and s < n then 'نص الرسالة لم يكتمل بعد'
                else s || ' من ' || n || ' رسالة اليوم' end);
end $$;

revoke all on function public.shift_checklist_eval(text, date, uuid) from public, anon, authenticated;
-- <<< body <<<

create function pg_temp.sc_as(u uuid, q text) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  perform set_config('role', 'authenticated', true);
  execute q into r;
  perform set_config('role', 'postgres', true); return r;
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 140)); end $f$;
do $chk$
declare cu uuid := (select v from sc_ctx where k = 'cu'); me uuid; r jsonb; e jsonb; n int; d date := clinic_reception.business_day(now());
begin
  me := (select id from public.admins where user_id = cu);
  insert into sc_res(chk, ok, detail) values ('01 the cases task is «تسجيل وصول المرضى» (no «تسجيل الحالات» left)',
    exists (select 1 from public.shift_checklist_tasks where source = 'cases' and title = 'تسجيل وصول المرضى')
    and not exists (select 1 from public.shift_checklist_tasks where source = 'cases' and title = 'تسجيل الحالات'),
    (select string_agg(list || ': ' || title, ' | ') from public.shift_checklist_tasks where source = 'cases'));
  r := pg_temp.sc_as(cu, 'select public.shift_checklist_mine()');
  insert into sc_res(chk, ok, detail) values ('02 reception: the card answers with the new row',
    (r->>'show')::boolean and exists (select 1 from jsonb_array_elements(r->'tasks') t where t->>'title' = 'تسجيل وصول المرضى'
      and (t->>'sub' like '% مريض سُجِّل وصوله' or t->>'sub' like 'لم يُسجَّل وصول أي مريض بعد%')),
    coalesce(r->>'error', (select t->>'sub' from jsonb_array_elements(r->'tasks') t where t->>'title' = 'تسجيل وصول المرضى')));
  select count(*) into n from clinic_reception.visits v join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live' and not coalesce(w.training, false)
   where v.opened_by = me and clinic_reception.business_day(v.opened_at) = d;
  e := public.shift_checklist_eval('cases', d, me);
  insert into sc_res(chk, ok, detail) values ('03 the sub-line matches the employee''s own arrivals today',
    (e->>'done')::boolean = (n > 0) and e->>'sub' = case when n > 0 then n || ' مريض سُجِّل وصوله' else 'لم يُسجَّل وصول أي مريض بعد — تُعلَّم تلقائيًا عند أول «وصل»' end,
    'visits ' || n || ' · ' || (e->>'sub'));
  e := public.shift_checklist_eval('promo', d, me);
  insert into sc_res(chk, ok, detail) values ('04 promo source as before', e ? 'done' and e->>'sub' is not null, e->>'sub');
  e := public.shift_checklist_eval('archive', d, me);
  insert into sc_res(chk, ok, detail) values ('05 other sources as before (archive)', e ? 'done' and e->>'sub' is not null, e->>'sub');
  insert into sc_res(chk, ok, detail) values ('06 grants: authenticated cannot call the internal eval',
    not has_function_privilege('authenticated', 'public.shift_checklist_eval(text,date,uuid)', 'execute')
    and not has_function_privilege('anon', 'public.shift_checklist_eval(text,date,uuid)', 'execute'), '');
end $chk$;

insert into sc_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where ok) || '/' || count(*) from sc_res;
select n, ok, chk, detail from sc_res order by n;
rollback;
