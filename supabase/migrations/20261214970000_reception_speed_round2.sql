-- Speed, round 2: reception screen data (owner 2026-12-14 «دوّر عليه» then «جهّزه»: prepare a second speed-up, show before / after; applying
-- needs his own yes). Live read-only profile 2026-12-14 (rolled back): of the ≈ 2.1 s a reception opening takes,
--   - the archive link added to each patient re-checks the reader's archive access and looks the patient up once per patient (435): ≈ 0.27–0.39 s
--     for a reception member; checked once and joined: ≈ 0.005 s, byte-identical result (reception member and owner);
--   - the doctors' allowed services (provider_service_scopes) run the full scope rule (clinic_reception.has_provider_service_scope, 7 layers) on
--     each of the 708 scope rows: ≈ 0.6–1.0 s; 385 of them are already settled by the rule's own first checks (basic service, the doctor's own
--     department, a restricted department where the scope row itself allows it, a unit with no doctor key): ≈ 0.5 s, same result (md5);
--   - the patient / item / register / shift mirror (clinic_reception.sync_native_links) rewrites every row on each opening (435 patients,
--     241 items, 78 shifts with their cash computed twice) though none differ: ≈ 0.1–0.14 s under the workspace lock.
-- Same results, same permissions — three changes:
--   1. Patients' archive link: the reader's archive access is checked once per read, and the linked file is joined, not looked up per patient.
--      Same list, same order, same link (or none) for each patient.
--   2. Doctors' allowed services: a scope row is kept at once when the scope rule's own first checks already allow it (active doctor, the
--      service row the rule itself picks: a basic service, the doctor's own or extra department, or a department where the doctor is
--      restricted — there the scope row itself is what allows it; or a unit with no doctor key); every other row still runs the full rule.
--   3. Mirror: each row is written only when what it would be written with differs (the reception phone kept as its trigger keeps it; an
--      item with a fixed price still gets it), and each shift's cash is computed once. Rows end exactly as before; unchanged rows are left alone.
-- Exact anchored patches (each anchor found once; previous bodies saved).
-- Rollback: supabase/rollbacks/20261214970000_reception_speed_round2.rollback.sql — live dry-run: tests/reception-speed-round2-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.speed2_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.bridge_snapshot(uuid,date,date)') is null or to_regprocedure('clinic_reception.snapshot_before_closures(uuid,date,date)') is null
     or to_regprocedure('clinic_reception.sync_native_links(uuid)') is null or to_regprocedure('clinic_reception.has_provider_service_scope(uuid,text,date)') is null
     or to_regprocedure('clinic_reception.provider_restricted_departments(uuid)') is null or to_regprocedure('clinic_reception.is_basic_service(text,text)') is null
    then raise exception 'دوال الاستقبال ناقصة — راجع الترتيب'; end if;
end $$;

create table clinic_reception.speed2_saved_defs (name text primary key, oid regprocedure not null, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.speed2_saved_defs enable row level security;
revoke all on clinic_reception.speed2_saved_defs from public, anon, authenticated;

create function pg_temp.speed2_patch(p_name text, p_fn regprocedure, p_pairs text[]) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn); n int; i int;
begin
  for i in 1 .. array_length(p_pairs, 1) / 2 loop
    n := (length(d) - length(replace(d, p_pairs[2 * i - 1], ''))) / length(p_pairs[2 * i - 1]);
    if n <> 1 then raise exception 'نقطة التعديل % رقم % في % اتغيرت — لقيتها % مرة', p_name, i, p_fn, n; end if;
  end loop;
  insert into clinic_reception.speed2_saved_defs(name, oid, def) values (p_name, p_fn, d);
  for i in 1 .. array_length(p_pairs, 1) / 2 loop d := replace(d, p_pairs[2 * i - 1], p_pairs[2 * i]); end loop;
  execute d;
end $f$;

-- 1. patients' archive link
select pg_temp.speed2_patch('patients_archive_link', 'clinic_reception.bridge_snapshot(uuid,date,date)'::regprocedure, array[
  $a$v:=v||jsonb_build_object('patients',(select coalesce(jsonb_agg(x||jsonb_build_object('archive_patient_id',case when public.has_archive_access() or public.has_archive_review_access() then (select p.patient_id from clinic_reception.patients p where p.id=(x->>'id')::uuid and p.workspace_id=p_workspace) end)),'[]') from jsonb_array_elements(v->'patients') x),$a$,
  $b$v:=v||jsonb_build_object('patients',(select coalesce(jsonb_agg(e.x||jsonb_build_object('archive_patient_id',case when acc.ok then p.patient_id end) order by e.n),'[]') from (select public.has_archive_access() or public.has_archive_review_access() ok) acc cross join jsonb_array_elements(v->'patients') with ordinality e(x,n) left join clinic_reception.patients p on p.id=case when acc.ok then (e.x->>'id')::uuid end and p.workspace_id=p_workspace),$b$]);

-- 2. doctors' allowed services: the scope rule's own first checks before the full rule (clinic_reception.provider_serves_code_before_er_nursing:
--    an inactive doctor or an empty code is never allowed; a basic service is; in a restricted department the scope row itself allows it; else the
--    doctor's own or extra department does; a unit with no doctor key is allowed by its scope rows) — every other row runs the full rule as before
select pg_temp.speed2_patch('provider_scopes', 'clinic_reception.snapshot_before_closures(uuid,date,date)'::regprocedure, array[
  E'   join clinic_reception.providers p on p.id=scope.provider_id and p.workspace_id=p_workspace\n   where clinic_reception.has_provider_service_scope(scope.provider_id,scope.service_code,p_from)\n',
  E'   join clinic_reception.providers p on p.id=scope.provider_id and p.workspace_id=p_workspace\n'
  || E'   left join lateral (select s.department,s.name,s.active from clinic_reception.services s where s.workspace_id=p.workspace_id and s.code=scope.service_code order by s.active desc,s.version desc limit 1) sv on true\n'
  || E'   where (p.active and nullif(btrim(coalesce(scope.service_code,\'\')),\'\') is not null and (\n'
  || E'     (sv.department is not null and (p.department=sv.department\n'
  || E'        or (sv.active and clinic_reception.is_basic_service(sv.department,sv.name))\n'
  || E'        or sv.department=any(clinic_reception.provider_restricted_departments(scope.provider_id))\n'
  || E'        or exists(select 1 from clinic_reception.provider_departments pd where pd.provider_id=scope.provider_id and pd.department=sv.department)))\n'
  || E'     or p.doctor_key is null))\n'
  || E'     or clinic_reception.has_provider_service_scope(scope.provider_id,scope.service_code,p_from)\n']);

-- 3. mirror: write only what differs; each shift's cash once
select pg_temp.speed2_patch('native_mirror', 'clinic_reception.sync_native_links(uuid)'::regprocedure, array[
  $a$ update clinic_reception.patients r set file_no=p.patient_code,name=p.full_name,phone=coalesce(p.phone,''),gender=p.gender from public.patients p where r.workspace_id=p_workspace and r.patient_id=p.id;$a$,
  $b$ update clinic_reception.patients r set file_no=p.patient_code,name=p.full_name,phone=coalesce(p.phone,''),gender=p.gender from public.patients p where r.workspace_id=p_workspace and r.patient_id=p.id
  and (r.file_no,r.name,r.phone,r.gender) is distinct from (p.patient_code,p.full_name,case when nullif(btrim(coalesce(p.phone,'')),'') is null and nullif(btrim(coalesce(r.phone,'')),'') is not null then r.phone else coalesce(p.phone,'') end,p.gender);$b$,
  $a$ update clinic_reception.items r set name=i.name,unit=i.base_unit,markup=i.markup_percent,track_expiry=i.track_lots from public.inventory_items i where r.workspace_id=p_workspace and r.inventory_item_id=i.id;$a$,
  $b$ update clinic_reception.items r set name=i.name,unit=i.base_unit,markup=i.markup_percent,track_expiry=i.track_lots from public.inventory_items i where r.workspace_id=p_workspace and r.inventory_item_id=i.id
  and ((r.name,r.unit,r.markup,r.track_expiry) is distinct from (i.name,i.base_unit,i.markup_percent,i.track_lots)
       or (i.pricing_kind='fixed' and i.fixed_sale_price is not null and r.sale_price is distinct from i.fixed_sale_price));$b$,
  $a$ update clinic_reception.registers mapped set name=r.name,direction=r.operation_mode from clinic_finance.registers r where mapped.workspace_id=p_workspace and mapped.finance_register_id=r.id;$a$,
  $b$ update clinic_reception.registers mapped set name=r.name,direction=r.operation_mode from clinic_finance.registers r where mapped.workspace_id=p_workspace and mapped.finance_register_id=r.id
  and (mapped.name,mapped.direction) is distinct from (r.name,r.operation_mode);$b$,
  E' expected=clinic_finance.shift_cash(f.id),\n difference=f.counted-clinic_finance.shift_cash(f.id)\n from clinic_finance.shifts f where mapped.workspace_id=p_workspace and mapped.finance_shift_id=f.id;',
  E' expected=c.cash,\n difference=f.counted-c.cash\n from clinic_finance.shifts f cross join lateral (select clinic_finance.shift_cash(f.id) cash offset 0) c where mapped.workspace_id=p_workspace and mapped.finance_shift_id=f.id\n'
  || E'  and (mapped.status,mapped.closed_at,mapped.counted,mapped.reviewed_by,mapped.review_note,mapped.expected,mapped.difference)\n'
  || E'      is distinct from (f.status,f.closed_at,f.counted,f.reviewed_by,f.review_note,c.cash,f.counted-c.cash);']);
commit;
