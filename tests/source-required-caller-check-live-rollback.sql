-- Live dry-run (rolled back) of 20261206660000_source_required_caller_check.sql: the migration body verbatim, then on the LIVE workspace a
-- PLAIN reception account calls public.clinic_reception_command('book') with NO source → must be refused («اختار مصدر الحجز الأول»,
-- hint source_required) — the check fires again behind the later wrappers. Nothing is booked (refused), and ROLLBACK at the end anyway.
begin;
set local lock_timeout = '5s';

do $$
declare a constant text := $a$ln ~ 'function ' and ln !~ 'inline_code_block') <= 1$a$;
  b constant text := $b$ln ~ 'function ' and ln !~ 'inline_code_block' and ln !~ '(clinic_reception_command|command_before_[a-z_]+)\(') = 0$b$;
  f regprocedure; d text; n int;
begin
  if to_regclass('clinic_reception.auto_time_saved_defs') is null then raise exception 'جدول النسخ المحفوظة غير موجود'; end if;
  if exists (select 1 from clinic_reception.auto_time_saved_defs where name = 'source_required_before_caller_check') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'clinic_reception') and p.prosrc like '%' || a || '%';
  if n <> 1 then raise exception 'فحص «مصدر الحجز إجباري» موجود في % دالة بدل واحدة — راجعه قبل التطبيق', n; end if;
  select p.oid::regprocedure into f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'clinic_reception') and p.prosrc like '%' || a || '%';
  d := pg_get_functiondef(f);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نص الفحص اتغيّر في % (md5 %)', f, md5(d); end if;
  insert into clinic_reception.auto_time_saved_defs values ('source_required_before_caller_check', d);
  execute replace(d, a, b);
  raise notice 'source required: caller check patched in %', f;
end $$;

create temp table src(step text, ok boolean, detail text) on commit drop;
grant all on src to authenticated, service_role;
do $$
declare rec_admin uuid; rec_uid uuid; ws uuid; ok boolean := false; msg text := ''; pid uuid; prv uuid; svc uuid;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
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
  -- real ids so no other wrapper refuses first for an unknown patient / doctor / service
  select p.id into pid from clinic_reception.patients p where p.workspace_id = ws order by p.created_at desc limit 1;
  select a.provider_id, a.service_id into prv, svc from clinic_reception.appointments a where a.workspace_id = ws and a.status = 'booked' order by a.created_at desc limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  execute 'set local role authenticated';
  begin
    perform public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pid, 'provider_id', prv, 'service_id', svc,
      'starts_at', date_trunc('hour', now() + interval '40 days')), gen_random_uuid());
    msg := 'NOT refused (booked inside the rolled-back transaction)';
  exception when others then ok := sqlerrm like '%اختار مصدر الحجز الأول%'; msg := sqlerrm;
  end;
  execute 'reset role';
  insert into src values ('1 screen book with no source refused', ok, msg);
end $$;
select step, ok, detail from src order by step;
do $$ begin if exists (select 1 from src where not ok) then raise exception 'source_required caller check live test failed'; end if; end $$;
rollback;
