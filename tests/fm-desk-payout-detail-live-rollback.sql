-- Live dry-run for 20261209510000_fm_desk_payout_detail.sql («حساب الطبيب» detail for the financial manager). ONE transaction ending in
-- ROLLBACK, run as postgres BEFORE the migration is live. Nothing is kept. The migration body is copied verbatim between the markers
-- (tests/fm-desk-payout-detail-sql.cjs checks it). The same calls run BEFORE and AFTER the body, as real accounts: the first active
-- financial_manager / general_manager / super_admin, a plain reception account and a plain non-approver (designer → page_manager → approver → customer_service → sono_doctor; skipped with a NOTICE if none).
-- Reads only: 'detail' and 'board' read; 'request' is refused by its access check before anything is written (and all is rolled back).
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   FM detail: refused before → ok after;  GM / SA detail: ok before and after;  reception detail: same answer before and after;
--   designer detail: refused before and after;  FM 'request' and 'board': same answer before and after (refused — no «book» access).
begin;
create temp table fmd_res(n serial, phase text, who text, call text, ok boolean, detail text) on commit drop;
select set_config('fmd.phase', 'before', true);

do $c$
declare
  ws uuid; prov uuid; r record; out jsonb; fm uuid; fm_uid uuid; des_admin uuid; des_uid uuid; rec_admin uuid; rec_uid uuid;
  phase text := current_setting('fmd.phase', true);
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select pr.id into prov from clinic_reception.providers pr where pr.workspace_id = ws and pr.active and pr.doctor_key is not null order by pr.id limit 1;
  if ws is null or prov is null then raise exception 'no live workspace / provider to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'designer', signed in, no privileged extra role (no reception access, not an approver)
  select xr_a.id, xr_a.user_id into des_admin, des_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role in ('designer','page_manager','approver','sono_doctor','customer_service') and xr_a.user_id is not null and not coalesce(xr_a.can_approve_doctor_payouts, false)
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception'))
   order by array_position(array['designer','page_manager','approver','customer_service','sono_doctor'], xr_a.role), xr_a.created_at, xr_a.id
   limit 1;
  if des_admin is null then raise notice 'no plain non-approver account (designer/page_manager/approver/customer_service/sono_doctor) — negative row skipped'; end if;
  for r in
    (select 'financial_manager' who, xa.user_id uid from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'financial_manager' order by xa.created_at, xa.id limit 1)
    union all (select 'general_manager', xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'general_manager' order by xa.created_at, xa.id limit 1)
    union all (select 'super_admin', xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1)
    union all select 'reception', rec_uid
    union all select 'designer', des_uid where des_uid is not null
  loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.uid::text, true);
    begin
      out := public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov), null);
      insert into fmd_res(phase, who, call, ok, detail) values (phase, r.who, 'detail', jsonb_typeof(out) = 'object' and out ? 'invoices', 'ok');
    exception when others then insert into fmd_res(phase, who, call, ok, detail) values (phase, r.who, 'detail', false, sqlstate || ' ' || sqlerrm); end;
    if r.who = 'financial_manager' then
      begin
        out := public.clinic_reception_doctor_payout('request', jsonb_build_object('workspace_id', ws, 'provider_id', prov), gen_random_uuid());
        insert into fmd_res(phase, who, call, ok, detail) values (phase, r.who, 'request', true, left(out::text, 120));
      exception when others then insert into fmd_res(phase, who, call, ok, detail) values (phase, r.who, 'request', false, sqlstate || ' ' || sqlerrm); end;
      begin
        out := public.clinic_reception_doctor_payout('board', jsonb_build_object('workspace_id', ws), null);
        insert into fmd_res(phase, who, call, ok, detail) values (phase, r.who, 'board', true, 'ok');
      exception when others then insert into fmd_res(phase, who, call, ok, detail) values (phase, r.who, 'board', false, sqlstate || ' ' || sqlerrm); end;
    end if;
  end loop;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
end $c$;
select set_config('fmd.phase', 'after', true);
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.fm_desk_detail_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.desk_approver()') is null
     or to_regprocedure('clinic_reception.access(uuid,text)') is null then raise exception 'مكونات صرف الديسك مش موجودة'; end if;
end $$;

create table clinic_finance.fm_desk_detail_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.fm_desk_detail_saved_defs enable row level security;
revoke all on clinic_finance.fm_desk_detail_saved_defs from public, anon, authenticated;
insert into clinic_finance.fm_desk_detail_saved_defs(name, def)
  values ('doctor_payout_before_review', pg_get_functiondef('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)'::regprocedure));

do $$
declare
  d text := pg_get_functiondef('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)'::regprocedure);
  a text := E'  elsif p_action = ''detail'' then\n    perform clinic_reception.access(ws, ''book'');\n';
  b text := E'  elsif p_action = ''detail'' then\n    -- 20261209510000: desk approvers (FM / GM / super_admin) may READ the detail without reception «book» access\n'
            || E'    if not clinic_finance.desk_approver() then perform clinic_reception.access(ws, ''book''); end if;\n';
  n int;
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في doctor_payout_before_review اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a, b);
end $$;
notify pgrst, 'reload schema';
-- <<< body <<<

do $c$
declare
  ws uuid; prov uuid; r record; out jsonb; fm uuid; fm_uid uuid; des_admin uuid; des_uid uuid; rec_admin uuid; rec_uid uuid;
  phase text := current_setting('fmd.phase', true);
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select pr.id into prov from clinic_reception.providers pr where pr.workspace_id = ws and pr.active and pr.doctor_key is not null order by pr.id limit 1;
  if ws is null or prov is null then raise exception 'no live workspace / provider to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'designer', signed in, no privileged extra role (no reception access, not an approver)
  select xr_a.id, xr_a.user_id into des_admin, des_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role in ('designer','page_manager','approver','sono_doctor','customer_service') and xr_a.user_id is not null and not coalesce(xr_a.can_approve_doctor_payouts, false)
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception'))
   order by array_position(array['designer','page_manager','approver','customer_service','sono_doctor'], xr_a.role), xr_a.created_at, xr_a.id
   limit 1;
  if des_admin is null then raise notice 'no plain non-approver account (designer/page_manager/approver/customer_service/sono_doctor) — negative row skipped'; end if;
  for r in
    (select 'financial_manager' who, xa.user_id uid from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'financial_manager' order by xa.created_at, xa.id limit 1)
    union all (select 'general_manager', xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'general_manager' order by xa.created_at, xa.id limit 1)
    union all (select 'super_admin', xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1)
    union all select 'reception', rec_uid
    union all select 'designer', des_uid where des_uid is not null
  loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.uid::text, true);
    begin
      out := public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov), null);
      insert into fmd_res(phase, who, call, ok, detail) values (phase, r.who, 'detail', jsonb_typeof(out) = 'object' and out ? 'invoices', 'ok');
    exception when others then insert into fmd_res(phase, who, call, ok, detail) values (phase, r.who, 'detail', false, sqlstate || ' ' || sqlerrm); end;
    if r.who = 'financial_manager' then
      begin
        out := public.clinic_reception_doctor_payout('request', jsonb_build_object('workspace_id', ws, 'provider_id', prov), gen_random_uuid());
        insert into fmd_res(phase, who, call, ok, detail) values (phase, r.who, 'request', true, left(out::text, 120));
      exception when others then insert into fmd_res(phase, who, call, ok, detail) values (phase, r.who, 'request', false, sqlstate || ' ' || sqlerrm); end;
      begin
        out := public.clinic_reception_doctor_payout('board', jsonb_build_object('workspace_id', ws), null);
        insert into fmd_res(phase, who, call, ok, detail) values (phase, r.who, 'board', true, 'ok');
      exception when others then insert into fmd_res(phase, who, call, ok, detail) values (phase, r.who, 'board', false, sqlstate || ' ' || sqlerrm); end;
    end if;
  end loop;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
end $c$;
create temp table fmd_out(n serial, step text, ok boolean, detail text) on commit drop;
insert into fmd_out(step, ok, detail)
select x.step, x.ok, x.detail from (
  select 1 o, 'FM detail: refused before, ok after' step,
         coalesce((select not ok from fmd_res where phase = 'before' and who = 'financial_manager' and call = 'detail'), false)
         and coalesce((select ok from fmd_res where phase = 'after' and who = 'financial_manager' and call = 'detail'), false) ok,
         (select string_agg(phase || ': ' || detail, ' | ' order by phase desc) from fmd_res where who = 'financial_manager' and call = 'detail') detail
  union all select 2, 'GM detail ok before and after', coalesce((select bool_and(ok) and count(*) = 2 from fmd_res where who = 'general_manager' and call = 'detail'), false),
         (select string_agg(phase || ': ' || detail, ' | ') from fmd_res where who = 'general_manager' and call = 'detail')
  union all select 3, 'super_admin detail ok before and after', coalesce((select bool_and(ok) and count(*) = 2 from fmd_res where who = 'super_admin' and call = 'detail'), false),
         (select string_agg(phase || ': ' || detail, ' | ') from fmd_res where who = 'super_admin' and call = 'detail')
  union all select 4, 'reception detail unchanged', (select count(distinct ok) = 1 and count(*) = 2 from fmd_res where who = 'reception' and call = 'detail'),
         (select string_agg(phase || ': ' || detail, ' | ') from fmd_res where who = 'reception' and call = 'detail')
  union all select 5, 'designer (no access, not an approver) still refused', (select count(*) = 0 or (count(*) = 2 and not bool_or(ok)) from fmd_res where who = 'designer' and call = 'detail'),
         (select string_agg(phase || ': ' || detail, ' | ') from fmd_res where who = 'designer' and call = 'detail')
  union all select 6, 'FM request: still refused (write gate unchanged)', (select count(*) = 2 and not bool_or(ok) from fmd_res where who = 'financial_manager' and call = 'request'),
         (select string_agg(phase || ': ' || detail, ' | ') from fmd_res where who = 'financial_manager' and call = 'request')
  union all select 7, 'FM board: unchanged', (select count(distinct ok) = 1 and count(*) = 2 from fmd_res where who = 'financial_manager' and call = 'board'),
         (select string_agg(phase || ': ' || detail, ' | ') from fmd_res where who = 'financial_manager' and call = 'board')
) x order by x.o;
select n, step, ok, left(detail, 300) detail from fmd_out order by n;
select bool_and(ok) as all_ok, count(*) as checks from fmd_out;
rollback;
