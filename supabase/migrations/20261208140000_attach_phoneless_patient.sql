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
