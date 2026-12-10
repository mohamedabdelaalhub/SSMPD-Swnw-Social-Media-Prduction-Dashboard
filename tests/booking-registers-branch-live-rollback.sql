-- Live dry-run for 20261210420000_booking_registers_branch.sql («خزينة الاستقبال والحجوزات» registers per branch). ONE transaction ending in
-- ROLLBACK, run as postgres. Nothing is kept. The migration body is copied verbatim between the markers (tests/booking-registers-branch-sql.cjs
-- checks it). Output: ONE table (step, ok, detail) — counts / md5 only. Real accounts: the first active super_admin and a plain reception
-- account (docs/LIVE-TESTS.md snippet).
-- Expected: every ok = true (last row «all checks»): the whole snapshot (last 7 days) byte-identical (md5) for reception and for the owner
-- with «كل الفروع»; reception still gets every (Sono) register; the owner with Zamzam picked gets no register; body patched.
begin;
create temp table br_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table br_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table br_before(label text, sig text, regs int) on commit drop;
do $p$
declare rec_admin uuid; rec_uid uuid; r record; v jsonb;
begin
  insert into br_people select 'super_admin', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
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
  insert into br_people values ('reception', rec_admin, rec_uid);
  if (select count(*) from br_people) <> 2 then raise exception 'no super_admin to test with'; end if;
  for r in select * from br_people loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.user_id::text, true);
    if r.label = 'super_admin' then delete from public.admin_active_branch where admin_id = r.admin_id; end if;
    v := public.clinic_booking_snapshot((now() at time zone 'Africa/Cairo')::date - 7, (now() at time zone 'Africa/Cairo')::date);
    insert into br_before values (r.label, md5(v::text), jsonb_array_length(coalesce(v->'registers', '[]')));
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $p$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.booking_registers_branch_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.can_see_branch(uuid)') is null or to_regprocedure('public.active_branch_id()') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'registers' and column_name = 'branch_id')
    then raise exception 'مكونات الفروع مش موجودة'; end if;
end $$;

create table public.booking_registers_branch_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table public.booking_registers_branch_saved_defs enable row level security;
revoke all on public.booking_registers_branch_saved_defs from public, anon, authenticated;
insert into public.booking_registers_branch_saved_defs(name, def) values
  ('treasury_booking_snapshot_base', pg_get_functiondef('clinic_finance.treasury_booking_snapshot_base(date,date)'::regprocedure));

do $$
declare d text := pg_get_functiondef('clinic_finance.treasury_booking_snapshot_base(date,date)'::regprocedure); n int;
  a text := 'select id,name,operation_mode from clinic_finance.registers)r';
  b text := 'select id,name,operation_mode from clinic_finance.registers where public.my_admin_id() is null or (public.can_see_branch(branch_id) and (public.active_branch_id() is null or branch_id = public.active_branch_id())))r';
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في treasury_booking_snapshot_base اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a, b);
end $$;
-- <<< body <<<
do $t$
declare r record; b br_before%rowtype; v jsonb; total int;
  zm constant uuid := 'b0000000-0000-4000-8000-000000000002';
begin
  select count(*) into total from clinic_finance.registers;
  for r in select * from br_people order by label loop
    select * into b from br_before where label = r.label;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.user_id::text, true);
    v := public.clinic_booking_snapshot((now() at time zone 'Africa/Cairo')::date - 7, (now() at time zone 'Africa/Cairo')::date);
    insert into br_res(step, ok, detail) values (r.label || ': snapshot byte-identical (md5)', md5(v::text) = b.sig, left(md5(v::text), 8) || ' / ' || left(b.sig, 8));
    insert into br_res(step, ok, detail) values (r.label || ': same registers', jsonb_array_length(coalesce(v->'registers', '[]')) = b.regs, jsonb_array_length(coalesce(v->'registers', '[]')) || ' / ' || b.regs || ' (all ' || total || ')');
    if r.label = 'super_admin' then
      insert into public.admin_active_branch(admin_id, branch_id) values (r.admin_id, zm);
      v := public.clinic_booking_snapshot((now() at time zone 'Africa/Cairo')::date - 7, (now() at time zone 'Africa/Cairo')::date);
      insert into br_res(step, ok, detail) values ('owner with Zamzam picked: no Sono register', jsonb_array_length(coalesce(v->'registers', '[]')) = (select count(*) from clinic_finance.registers where branch_id = zm), jsonb_array_length(coalesce(v->'registers', '[]'))::text);
      delete from public.admin_active_branch where admin_id = r.admin_id;
    end if;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into br_res(step, ok, detail) values ('body patched', pg_get_functiondef('clinic_finance.treasury_booking_snapshot_base(date,date)'::regprocedure) like '%can_see_branch(branch_id)%', '');
end $t$;
select n, step, ok, left(detail, 200) detail from br_res
union all select 999, 'all checks', bool_and(ok), count(*) || ' checks' from br_res
order by 1;
rollback;
