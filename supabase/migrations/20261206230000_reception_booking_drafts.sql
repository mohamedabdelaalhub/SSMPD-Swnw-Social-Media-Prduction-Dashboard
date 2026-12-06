-- Owner 2026-12-06 (approved mockup docs/ui-references/mockups/booking-wizard.html, «تمام للكل — طبق بالترتيب»):
-- «استكمل لاحقاً» in the 4-step booking saves a BOOKING DRAFT (the patient + the step reached + what was typed) so the booking can be
-- finished later from «حجوزات مش مكتملة» on the reception screen.
--   * a draft does NOT hold the slot — nothing is booked until «سجّل الحجز» (the normal clinic_reception_command book / walk_in);
--   * every reception employee of the workspace sees every draft (shift handover) with the name of who started it;
--   * a draft is deleted by itself 24 hours after it was started (expired rows are removed on every call; list never returns them).
-- Only the booking-form values are kept (no medical data beyond what the booking form already holds), capped at 32 KB.
-- Everything goes through public.clinic_reception_booking_draft(workspace, action, payload); no direct table access.
-- Rollback: supabase/rollbacks/20261206230000_reception_booking_drafts.rollback.sql
begin;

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

commit;
