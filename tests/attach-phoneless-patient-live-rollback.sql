-- Live dry-run of 20261208140000_attach_phoneless_patient.sql (the booking screen's «اختيار ملف من الأرشيف» for a file with NO phone).
-- ONE transaction ending in ROLLBACK, run as postgres; nothing is kept (the attaches and the audit are rolled back). Output: ONE table —
-- file codes only, no patient names. Every call runs AS A PLAIN reception account (xr_a / xr_e pick), with the real patient_attach.
--   X1 a phoneless archive file, no mobile → refused «رقم موبايل المريض مطلوب» (hint phone_required), nothing attached
--   A1 the same file + a test mobile → the reception's copy has the mobile, the ARCHIVE file is untouched, audit phone_from reception
--   A2 the same token + the same payload → the same answer (idempotent)
--   A3 a file WITH a phone → the original attach (the archive phone on the reception copy)
--   A4 the A1 file booked on the booking screen's own command (clinic_reception_command 'book'), then clinic_reception.sync_native_links
--      (what every booking runs) → the booking is there and the reception copy STILL has the typed mobile (the sync no longer wipes it —
--      the keep_reception_phone trigger of 20261208130000, which must be applied first)
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
-- «اختيار ملف من الأرشيف» for a file with NO phone (live dry-run of #1282, 2026-12-08; main chat 7: «باگ تشغيلي … الشاشة تسأل عن
-- الموبايل في نفس الخطوة»). clinic_reception.patients.phone is NOT NULL, so clinic_reception_command('patient_attach') on an archive file
-- without a phone failed with «null value in column "phone" …» — the booking screen could not book such a patient at all.
--   * patient_attach {patient_id, phone}: when the archive file has no phone, the mobile the member typed (an Egyptian mobile) is used for
--     the RECEPTION's copy only (clinic_reception.patients.phone). The archive file (public.patients) is NOT touched — reception has no
--     right to edit archive files. Same checks as the original attach ('book' access, live workspace, the attach rights, an active file),
--     same idempotency per token (clinic_reception.commands), and the audit row says the mobile came from the reception screen.
--   * without a mobile: «رقم موبايل المريض مطلوب — الملف ده مالوش تليفون» (hint phone_required) instead of the NOT NULL error; the
--     screen asks the mobile in the same step and sends it again.
--   * a file WITH a phone: exactly the original attach (the phone in the payload, if any, is ignored).
--   * needs 20261208130000 (#1282): its trigger keep_reception_phone stops clinic_reception.sync_native_links (runs on every booking)
--     from writing coalesce(archive.phone, '') = '' back over the mobile typed here. Without it the mobile would be wiped at the first
--     booking (live dry-run of #1282, H1) — so this file refuses to apply before it.
-- Rename-wrap: the previous body is kept as clinic_reception.command_before_attach_phone (revoked). Nothing removed.
-- Rollback: supabase/rollbacks/20261208140000_attach_phoneless_patient.rollback.sql
-- Live dry-run (rolled back): tests/attach-phoneless-patient-live-rollback.sql
do $$ begin
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null then raise exception 'clinic_reception_command مش موجود'; end if;
  if to_regprocedure('clinic_reception.command_before_attach_phone(uuid,text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from pg_trigger where tgname = 'keep_reception_phone' and tgrelid = 'clinic_reception.patients'::regclass and not tgisinternal) then
    raise exception 'طبّق 20261208130000 الأول (trigger keep_reception_phone)'; end if;
end $$;

alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_attach_phone;
alter function public.command_before_attach_phone(uuid, text, jsonb, uuid) set schema clinic_reception;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare person public.patients%rowtype; me uuid; d text; v uuid; outcome jsonb; prev clinic_reception.commands%rowtype;
begin
  if p_action = 'patient_attach' and jsonb_typeof(p_payload) = 'object' then
    begin
      select * into person from public.patients where id = nullif(p_payload->>'patient_id', '')::uuid and status = 'active';
    exception when others then person := null; end;
    if person.id is not null and nullif(btrim(coalesce(person.phone, '')), '') is null then
      -- the checks of the original attach (20261017044739), in the same order
      me := clinic_reception.access(p_workspace, 'book');
      if p_token is null or octet_length(p_payload::text) > 60000 then raise exception 'طلب غير صالح'; end if;
      perform 1 from clinic_reception.workspaces where id = p_workspace for update;
      select * into prev from clinic_reception.commands where workspace_id = p_workspace and actor_id = me and token = p_token;
      if found then
        if prev.action <> p_action or prev.payload is distinct from p_payload then raise exception 'مفتاح إعادة المحاولة مرتبط بطلب آخر'; end if;
        return prev.response;
      end if;
      if not exists (select 1 from clinic_reception.workspaces where id = p_workspace and mode = 'live') then raise exception 'لا تنقل بيانات مرضى حقيقية إلى مساحة التجربة'; end if;
      if not (public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads() or public.has_role('nursing')) then
        raise exception 'لا توجد صلاحية لربط ملف المريض'; end if;
      d := regexp_replace(translate(coalesce(p_payload->>'phone', ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g');
      d := regexp_replace(regexp_replace(d, '^0020', '0'), '^20(?=1\d{9}$)', '0');
      if d !~ '^01[0125]\d{8}$' then raise exception 'رقم موبايل المريض مطلوب — الملف ده مالوش تليفون' using hint = 'phone_required'; end if;
      insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, gender, created_by)
        values (p_workspace, person.id, person.patient_code, person.full_name, d, person.gender, me)
        on conflict (workspace_id, patient_id) do update set file_no = excluded.file_no, name = excluded.name, phone = excluded.phone, gender = excluded.gender
        returning id into v;
      outcome := jsonb_build_object('id', v);
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, p_action, v, jsonb_build_object('archive_patient_id', person.id, 'phone_from', 'reception',
                'note', 'الموبايل اتكتب في الاستقبال — ملف الأرشيف مالوش تليفون (الأرشيف ما اتعدّلش)'));
      insert into clinic_reception.commands values (p_workspace, me, p_token, p_action, p_payload, outcome);
      return outcome;
    end if;
  end if;
  return clinic_reception.command_before_attach_phone(p_workspace, p_action, p_payload, p_token);
end $$;

-- the wrapper gets exactly the privileges of the function it wraps (as 20261202230000 does)
do $$ declare x record; begin
  execute 'revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public, anon, authenticated';
  for x in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.command_before_attach_phone(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_command(uuid,text,jsonb,uuid) to %s', x.privilege_type,
                   case when x.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(x.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.command_before_attach_phone(uuid,text,jsonb,uuid) from public, anon, authenticated';
end $$;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare ws uuid; rec_uid uuid; rec_id uuid; nophone public.patients%rowtype; withphone public.patients%rowtype; k uuid := gen_random_uuid();
  r jsonb; r2 jsonb; r3 jsonb; r4 jsonb; err text; src record; g timestamptz;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.user_id, xr_a.id into rec_uid, rec_id from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if ws is null or rec_uid is null then raise exception 'dry-run: no live workspace or plain reception account'; end if;
  select p.* into nophone from public.patients p where p.status = 'active' and nullif(btrim(coalesce(p.phone, '')), '') is null
     and not exists (select 1 from clinic_reception.patients rp where rp.workspace_id = ws and rp.patient_id = p.id) order by p.id limit 1;
  select p.* into withphone from public.patients p where p.status = 'active' and nullif(btrim(coalesce(p.phone, '')), '') is not null
     and not exists (select 1 from clinic_reception.patients rp where rp.workspace_id = ws and rp.patient_id = p.id) order by p.id limit 1;
  if nophone.id is null or withphone.id is null then raise exception 'dry-run: no phoneless (%) or phone (%) archive file outside the workspace', nophone.id, withphone.id; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);

  set local role authenticated;
  begin r := public.clinic_reception_command(ws, 'patient_attach', jsonb_build_object('patient_id', nophone.id), gen_random_uuid()); err := 'accepted';
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('X1 ' || coalesce(nophone.patient_code, '?') || ' no mobile', 'refused «رقم موبايل المريض مطلوب», not attached',
    err || ' / attached=' || exists (select 1 from clinic_reception.patients where workspace_id = ws and patient_id = nophone.id),
    err like 'رقم موبايل المريض مطلوب%' and not exists (select 1 from clinic_reception.patients where workspace_id = ws and patient_id = nophone.id));

  set local role authenticated;
  begin r := public.clinic_reception_command(ws, 'patient_attach', jsonb_build_object('patient_id', nophone.id, 'phone', '01099999990'), k); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('A1 ' || coalesce(nophone.patient_code, '?') || ' + mobile', 'reception copy has it, archive untouched, audit',
    coalesce(err, 'ok') || ' / reception_phone=' || coalesce((select phone from clinic_reception.patients where id = (r->>'id')::uuid), 'none')
      || ' / archive_phone=' || coalesce(nullif(btrim(coalesce((select phone from public.patients where id = nophone.id), '')), ''), 'empty')
      || ' / audit=' || exists (select 1 from clinic_reception.audit where workspace_id = ws and action = 'patient_attach' and entity_id = (r->>'id')::uuid and detail->>'phone_from' = 'reception'),
    r is not null and (select phone from clinic_reception.patients where id = (r->>'id')::uuid and patient_id = nophone.id) = '01099999990'
      and nullif(btrim(coalesce((select phone from public.patients where id = nophone.id), '')), '') is null
      and exists (select 1 from clinic_reception.audit where workspace_id = ws and action = 'patient_attach' and entity_id = (r->>'id')::uuid and detail->>'phone_from' = 'reception'));

  set local role authenticated;
  begin r2 := public.clinic_reception_command(ws, 'patient_attach', jsonb_build_object('patient_id', nophone.id, 'phone', '01099999990'), k); err := null;
  exception when others then r2 := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('A2 same token again', 'the same answer', coalesce(err, (r2 = r)::text), r2 is not null and r2 = r);

  set local role authenticated;
  begin r3 := public.clinic_reception_command(ws, 'patient_attach', jsonb_build_object('patient_id', withphone.id, 'phone', '01011111111'), gen_random_uuid()); err := null;
  exception when others then r3 := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('A3 ' || coalesce(withphone.patient_code, '?') || ' has a phone', 'the original attach (its own phone)',
    coalesce(err, 'ok') || ' / same_as_archive=' || coalesce(((select phone from clinic_reception.patients where id = (r3->>'id')::uuid) = withphone.phone)::text, 'none'),
    r3 is not null and (select phone from clinic_reception.patients where id = (r3->>'id')::uuid) = withphone.phone);

  -- A4 book the A1 file (the booking screen's own command) + the sync every booking runs → the typed mobile stays
  select a.provider_id, a.service_id, greatest(15, (extract(epoch from a.ends_at - a.starts_at) / 60)::int) m into src
    from clinic_reception.appointments a join clinic_reception.services s on s.id = a.service_id
   where a.workspace_id = ws and s.active
     and exists (select 1 from clinic_reception.availability v where v.workspace_id = ws and v.provider_id = a.provider_id and v.ends_at > now() + interval '2 hours')
   order by a.created_at desc limit 1;
  if src.provider_id is null then raise exception 'dry-run A4: no booking of a doctor with future hours'; end if;
  select gg into g from clinic_reception.availability v, generate_series(v.starts_at, v.ends_at - make_interval(mins => src.m), interval '15 minutes') gg
   where v.workspace_id = ws and v.provider_id = src.provider_id and gg > now() + interval '1 hour'
     and not exists (select 1 from clinic_reception.appointments x where x.provider_id = src.provider_id and x.status not in ('cancelled','no_show')
                       and x.starts_at < gg + make_interval(mins => src.m) and x.ends_at > gg)
   order by gg limit 1;
  if g is null then raise exception 'dry-run A4: no free slot'; end if;
  set local role authenticated;
  begin
    r4 := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', r->>'id', 'provider_id', src.provider_id, 'service_id', src.service_id,
            'starts_at', g, 'source', 'phone', 'source_evidence', 'patient', 'same_day_ok', true, 'confirm_duplicate', true), gen_random_uuid());
    err := null;
  exception when others then r4 := null; err := sqlerrm; end;
  reset role;
  perform clinic_reception.sync_native_links(ws);
  insert into dry values ('A4 ' || coalesce(nophone.patient_code, '?') || ' booked + sync', 'booked, reception copy still has the typed mobile',
    coalesce(err, 'booked=' || exists (select 1 from clinic_reception.appointments a where a.workspace_id = ws and a.patient_id = (r->>'id')::uuid and a.starts_at = g and a.status = 'booked'))
      || ' / reception_phone=' || coalesce((select phone from clinic_reception.patients where id = (r->>'id')::uuid), 'none')
      || ' / archive_phone=' || coalesce(nullif(btrim(coalesce((select phone from public.patients where id = nophone.id), '')), ''), 'empty'),
    err is null and exists (select 1 from clinic_reception.appointments a where a.workspace_id = ws and a.patient_id = (r->>'id')::uuid and a.starts_at = g and a.status = 'booked')
      and (select phone from clinic_reception.patients where id = (r->>'id')::uuid) = '01099999990'
      and nullif(btrim(coalesce((select phone from public.patients where id = nophone.id), '')), '') is null);
end $t$;
select * from dry;
rollback;
