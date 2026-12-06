-- Live rollback test for 20261206230000_reception_booking_drafts.sql («استكمل لاحقاً» / «حجوزات مش مكتملة»). SELF-CONTAINED:
-- run the WHOLE file as postgres on the live server BEFORE the migration is applied (the migration body is pasted below
-- byte-for-byte without its own begin/commit — tests/reception-booking-drafts-live-file.cjs keeps them identical). One transaction,
-- ends with ROLLBACK: nothing is kept. Actors are picked with the docs/LIVE-TESTS.md snippet. Every check prints NOTICE 'PASS …' or
-- 'FAIL …', and the last NOTICE is the overall «PASS all …» / «FAIL n …».
begin;

-- >>> migration body (supabase/migrations/20261206230000_reception_booking_drafts.sql, verbatim, without begin/commit) >>>

do $$ begin
  if to_regprocedure('clinic_reception.access(uuid,text)') is null then raise exception 'مكونات الاستقبال غير موجودة'; end if;
  if to_regclass('clinic_reception.booking_drafts') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.booking_drafts (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id) on delete cascade,
  patient_id uuid references clinic_reception.patients(id) on delete cascade,
  patient_label text check (patient_label is null or length(patient_label) <= 160),
  step int not null default 1 check (step between 1 and 4),
  payload jsonb not null default '{}'::jsonb check (jsonb_typeof(payload) = 'object' and pg_column_size(payload) <= 32768),
  created_by uuid not null references public.admins(id),
  updated_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '24 hours'
);
create index booking_drafts_ws_idx on clinic_reception.booking_drafts(workspace_id, expires_at);
alter table clinic_reception.booking_drafts enable row level security;
revoke all on clinic_reception.booking_drafts from public, anon, authenticated;

create function public.clinic_reception_booking_draft(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  me uuid; did uuid := nullif(p_payload->>'id','')::uuid; pid uuid := nullif(p_payload->>'patient_id','')::uuid;
  v_step int := coalesce(nullif(p_payload->>'step','')::int, 1);
  v_label text := nullif(left(trim(coalesce(p_payload->>'patient_label','')), 160), '');
  v_values jsonb := coalesce(p_payload->'values', '{}'::jsonb); d clinic_reception.booking_drafts%rowtype;
begin
  me := clinic_reception.access(p_workspace, 'book');
  delete from clinic_reception.booking_drafts where expires_at <= now();

  if p_action = 'list' then
    return coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'patient_id', b.patient_id, 'patient_label', b.patient_label,
        'step', b.step, 'values', b.payload, 'created_by', b.created_by, 'created_by_name', a.name, 'updated_by_name', u.name,
        'created_at', b.created_at, 'updated_at', b.updated_at, 'expires_at', b.expires_at) order by b.updated_at desc)
      from clinic_reception.booking_drafts b left join public.admins a on a.id = b.created_by left join public.admins u on u.id = b.updated_by
      where b.workspace_id = p_workspace), '[]'::jsonb);

  elsif p_action = 'save' then
    if v_step not between 1 and 4 then raise exception 'رقم الخطوة غلط'; end if;
    if jsonb_typeof(v_values) <> 'object' then raise exception 'بيانات المسودة غلط'; end if;
    if pg_column_size(v_values) > 32768 then raise exception 'المسودة أكبر من المسموح'; end if;
    if pid is not null and not exists (select 1 from clinic_reception.patients where id = pid and workspace_id = p_workspace) then
      raise exception 'المريض خارج المساحة'; end if;
    if did is null then
      insert into clinic_reception.booking_drafts(workspace_id, patient_id, patient_label, step, payload, created_by, updated_by)
      values (p_workspace, pid, v_label, v_step, v_values, me, me) returning * into d;
    else
      update clinic_reception.booking_drafts set patient_id = pid, patient_label = v_label, step = v_step, payload = v_values,
        updated_by = me, updated_at = now()
       where id = did and workspace_id = p_workspace returning * into d;
      if d.id is null then raise exception 'المسودة دي مش موجودة (يمكن اتمسحت بعد 24 ساعة أو اتسجّل الحجز)'; end if;
    end if;
    return jsonb_build_object('id', d.id, 'step', d.step, 'expires_at', d.expires_at);

  elsif p_action = 'delete' then
    if did is null then raise exception 'اختار المسودة'; end if;
    delete from clinic_reception.booking_drafts where id = did and workspace_id = p_workspace;
    return jsonb_build_object('id', did, 'deleted', true);

  else
    raise exception 'إجراء غير معروف';
  end if;
end $$;
revoke all on function public.clinic_reception_booking_draft(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_booking_draft(uuid, text, jsonb) to authenticated;

-- <<< end of migration body <<<

do $$
declare
  w uuid; rec_admin uuid; rec_uid uuid; oth_admin uuid; oth_uid uuid; pat uuid; r jsonb; l jsonb; did uuid;
  n_app0 int; n_app1 int; n_hold0 int; n_hold1 int; fails int := 0; err text;
begin
  select xr_w.id into w from clinic_reception.workspaces xr_w where xr_w.mode = 'live' order by xr_w.created_at, xr_w.id limit 1;
  if w is null then raise exception 'no live reception workspace'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role (+ «book» in the live workspace)
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and exists (select 1 from clinic_reception.members xr_m where xr_m.workspace_id = w and xr_m.admin_id = xr_a.id and 'book' = any(xr_m.capabilities))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): a NON-reception role (page_manager / designer), no privileged extra role, not a reception member
  select xr_a.id, xr_a.user_id into oth_admin, oth_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role in ('page_manager','designer') and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and not exists (select 1 from clinic_reception.members xr_m where xr_m.workspace_id = w and xr_m.admin_id = xr_a.id)
   order by xr_a.created_at, xr_a.id
   limit 1;
  if oth_admin is null then raise exception 'no plain non-reception account to test with'; end if;
  select xr_p.id into pat from clinic_reception.patients xr_p where xr_p.workspace_id = w order by xr_p.created_at desc, xr_p.id limit 1;
  select count(*) into n_app0 from clinic_reception.appointments xr_ap where xr_ap.workspace_id = w;
  select count(*) into n_hold0 from clinic_reception.appointments xr_ap where xr_ap.workspace_id = w and xr_ap.status in ('booked','arrived');

  -- 1) the reception member saves → lists → (no booking made) → deletes
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', rec_uid::text, true);
    execute 'set local role authenticated';
    r := public.clinic_reception_booking_draft(w, 'save', jsonb_build_object('patient_id', pat, 'patient_label', 'live rollback test', 'step', 2,
      'values', jsonb_build_object('source', 'phone', 'payer_kind', 'cash')));
    did := (r->>'id')::uuid;
    l := public.clinic_reception_booking_draft(w, 'list', '{}'::jsonb);
    execute 'reset role';
    if exists (select 1 from jsonb_array_elements(l) xr_x where (xr_x->>'id')::uuid = did and xr_x->>'step' = '2') then
      raise notice 'PASS save + list: the reception member sees the draft at step 2 (started by %)', (select xr_x->>'created_by_name' from jsonb_array_elements(l) xr_x where (xr_x->>'id')::uuid = did);
    else fails := fails + 1; raise notice 'FAIL save + list: draft % not listed', did; end if;
    if ((r->>'expires_at')::timestamptz - now()) between interval '23 hours 59 minutes' and interval '24 hours 1 minute' then
      raise notice 'PASS expiry: 24 hours after start (%)', r->>'expires_at';
    else fails := fails + 1; raise notice 'FAIL expiry: %', r->>'expires_at'; end if;
    select count(*) into n_app1 from clinic_reception.appointments xr_ap where xr_ap.workspace_id = w;
    select count(*) into n_hold1 from clinic_reception.appointments xr_ap where xr_ap.workspace_id = w and xr_ap.status in ('booked','arrived');
    if n_app1 = n_app0 and n_hold1 = n_hold0 then raise notice 'PASS no slot hold: appointments % → %, booked/arrived % → %', n_app0, n_app1, n_hold0, n_hold1;
    else fails := fails + 1; raise notice 'FAIL a draft changed appointments: % → %, booked/arrived % → %', n_app0, n_app1, n_hold0, n_hold1; end if;
    execute 'set local role authenticated';
    perform public.clinic_reception_booking_draft(w, 'delete', jsonb_build_object('id', did));
    l := public.clinic_reception_booking_draft(w, 'list', '{}'::jsonb);
    execute 'reset role';
    if not exists (select 1 from jsonb_array_elements(l) xr_x where (xr_x->>'id')::uuid = did) and not exists (select 1 from clinic_reception.booking_drafts xr_d where xr_d.id = did) then
      raise notice 'PASS delete: the draft is gone';
    else fails := fails + 1; raise notice 'FAIL delete: draft % still there', did; end if;
  exception when others then execute 'reset role'; fails := fails + 1; raise notice 'FAIL reception member save/list/delete: %', sqlerrm; end;

  -- 2) expired drafts are removed by the next call
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', rec_uid::text, true);
    execute 'set local role authenticated';
    r := public.clinic_reception_booking_draft(w, 'save', jsonb_build_object('patient_label', 'live rollback expiry', 'step', 1, 'values', '{}'::jsonb));
    execute 'reset role';
    did := (r->>'id')::uuid;
    update clinic_reception.booking_drafts set expires_at = now() - interval '1 minute' where id = did;
    execute 'set local role authenticated';
    l := public.clinic_reception_booking_draft(w, 'list', '{}'::jsonb);
    execute 'reset role';
    if not exists (select 1 from clinic_reception.booking_drafts xr_d where xr_d.id = did) then raise notice 'PASS expired draft removed on the next call';
    else fails := fails + 1; raise notice 'FAIL expired draft still stored'; end if;
  exception when others then execute 'reset role'; fails := fails + 1; raise notice 'FAIL expiry cleanup: %', sqlerrm; end;

  -- 3) a non-reception role is refused (save and list), and nobody reads the table directly
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', oth_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', oth_uid::text, true);
    execute 'set local role authenticated';
    begin
      perform public.clinic_reception_booking_draft(w, 'save', jsonb_build_object('patient_label', 'should be refused', 'step', 1, 'values', '{}'::jsonb));
      err := null;
    exception when others then err := sqlerrm; end;
    execute 'reset role';
    if err is not null then raise notice 'PASS non-reception save refused: %', err; else fails := fails + 1; raise notice 'FAIL non-reception account could save a draft'; end if;
    execute 'set local role authenticated';
    begin perform public.clinic_reception_booking_draft(w, 'list', '{}'::jsonb); err := null; exception when others then err := sqlerrm; end;
    execute 'reset role';
    if err is not null then raise notice 'PASS non-reception list refused: %', err; else fails := fails + 1; raise notice 'FAIL non-reception account could list drafts'; end if;
    execute 'set local role authenticated';
    begin perform 1 from clinic_reception.booking_drafts limit 1; err := null; exception when others then err := sqlerrm; end;
    execute 'reset role';
    if err is not null then raise notice 'PASS direct table read refused'; else fails := fails + 1; raise notice 'FAIL the table is readable directly'; end if;
  exception when others then execute 'reset role'; fails := fails + 1; raise notice 'FAIL non-reception checks: %', sqlerrm; end;

  if fails = 0 then raise notice 'PASS all booking-draft live checks (reception %, other %)', rec_admin, oth_admin;
  else raise notice 'FAIL % booking-draft live check(s)', fails; end if;
end $$;

rollback;
