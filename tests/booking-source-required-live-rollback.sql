-- Live dry-run for 20261202210000_booking_source_required.sql. ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept.
-- Output: ONE table (step, expected, actual, ok) — no patient names. Independent of 20261202200000 (uses masa_source_group from
-- 20261201250000, already live); both can be applied in either order. Helper reads run as postgres; each role calls RPCs only.
-- Rule 9: each button's RPC is run AS THE ROLE that uses it:
--   B1 Mazen (reception) books with no source on the live workspace → refused «اختار مصدر الحجز الأول»
--   L1 Mazen opens «زيارات مصدرها غير معروف» (list) → counts
--   R1 Mazen «تصحيح المصدر» on the newest listed visit → pending
--   I1 a financial manager's inbox lists it (source 'source_fix')
--   A1 the financial manager approves → appointments.source changed, the visit's invoices total unchanged
--   X1 Mazen cannot approve his own request
begin;
set local lock_timeout = '5s';
create temp table bsr_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on bsr_live to authenticated; grant usage on sequence bsr_live_n_seq to authenticated;
-- >>> BEGIN migration body <<<
-- «مصدر الحجز إجباري» + «تصحيح المصدر» (owner 2026-12-02 «موافق على التصور، ابدأ نفّذ البند 2 و3»;
-- mockup docs/ui-references/mockups/booking-source-required.html, cards 1-5).
-- 1) public.clinic_reception_command (rename-wrap; previous kept as clinic_reception.command_before_source_required):
--    a manual 'book' / 'walk_in' on the LIVE workspace with no source or 'unknown' is refused («اختار مصدر الحجز الأول…»,
--    hint source_required). Not refused: calls made from inside another database function (auto booking from Masa / the agent,
--    follow-up bookings, agent arrivals — detected from the call stack), the auto-booking system account, the trial workspace,
--    and every other action (reschedule / overbook … unchanged).
-- 2) clinic_reception.source_fixes + public.clinic_reception_source_fix(workspace, action, payload) — changes ONLY
--    appointments.source (and the attribution row's source if one exists). Invoices, payments, doctor fees, journal: untouched.
--      (p_workspace null → the live workspace)
--      'list'    {from?, to?, q?, filter?: all|suggested|pending}  access 'view' → started visits (a visit exists) whose source is
--                still 'unknown' (default from 2026-11-01), with the Masa suggestion (masa_source_group of the linked Masa booking),
--                the pending request, an open «إلغاء الزيارة» (service_void) on the same visit, and counts. ≤ 500 rows.
--      'request' {appointment_id, source, reason ≥ 3}            access 'book' → one pending request per appointment.
--      'cancel'  {id}                                            the requester (or a finance reviewer) withdraws a pending one.
--      'approve' {id, note?} / 'reject' {id, note ≥ 3}           clinic_finance.allowed('review') (المدير المالي / الإدارة) and
--                                                                maker ≠ checker. Approve re-checks the source did not change since.
--    Every step → clinic_reception.audit ('source_fix_requested' / _approved / _rejected / _cancelled).
-- 3) public.clinic_review_inbox (rename-wrap; previous kept as clinic_reception.review_inbox_before_source_fix): finance reviewers
--    also get the pending source fixes as requests (source 'source_fix'), counted like the others.
-- Rollback: supabase/rollbacks/20261202210000_booking_source_required.rollback.sql
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null or to_regprocedure('public.clinic_review_inbox()') is null
     or to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('clinic_finance.allowed(text)') is null
     or to_regprocedure('clinic_reception.cairo_day(timestamptz)') is null or to_regclass('clinic_reception.auto_book_settings') is null
     or to_regprocedure('clinic_reception.masa_source_group(int,text)') is null or to_regclass('clinic_reception.requests') is null then
    raise exception 'مكونات الاستقبال / الموافقات غير موجودة';
  end if;
  if to_regprocedure('clinic_reception.command_before_source_required(uuid,text,jsonb,uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- ---------- 1) source required for a manual booking ----------
alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_source_required;
alter function public.command_before_source_required(uuid, text, jsonb, uuid) set schema clinic_reception;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare ctx text; src text;
begin
  if p_action in ('book', 'walk_in') then
    src := nullif(btrim(coalesce(p_payload->>'source', '')), '');
    if src is null or src = 'unknown' then
      get diagnostics ctx = pg_context;
      -- only a call straight from the screen (one function frame: this one; an ad-hoc DO block counts as the screen);
      -- auto booking / follow-ups / agent arrivals call it from inside another function and keep working
      if (select count(*) from regexp_split_to_table(coalesce(ctx, ''), E'\n') ln where ln ~ 'function ' and ln !~ 'inline_code_block') <= 1
         and exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace and w.mode = 'live')
         and public.my_admin_id() is distinct from (select s.system_admin_id from clinic_reception.auto_book_settings s where s.id limit 1) then
        raise exception 'اختار مصدر الحجز الأول — المريض جه منين؟ (لو مش عارف اسأل المريض)' using hint = 'source_required';
      end if;
    end if;
  end if;
  return clinic_reception.command_before_source_required(p_workspace, p_action, p_payload, p_token);
end $$;

-- the wrapper gets exactly the privileges of the function it wraps
do $$ declare r record; begin
  execute 'revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public, anon, authenticated';
  for r in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.command_before_source_required(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_command(uuid,text,jsonb,uuid) to %s', r.privilege_type,
                   case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.command_before_source_required(uuid,text,jsonb,uuid) from public, anon, authenticated';
end $$;

-- ---------- 2) «تصحيح المصدر» ----------
create table clinic_reception.source_fixes(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  appointment_id uuid not null references clinic_reception.appointments(id),
  visit_id uuid references clinic_reception.visits(id),
  old_source text not null,
  new_source text not null check (length(new_source) between 2 and 40 and new_source <> 'unknown'),
  reason text not null check (length(reason) between 3 and 300),
  suggestion text,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  requested_by uuid not null references public.admins(id),
  requested_at timestamptz not null default now(),
  decided_by uuid references public.admins(id),
  decided_at timestamptz,
  decision_note text check (length(decision_note) <= 300));
create unique index source_fixes_one_pending on clinic_reception.source_fixes(appointment_id) where status = 'pending';
create index source_fixes_ws_status on clinic_reception.source_fixes(workspace_id, status);
alter table clinic_reception.source_fixes enable row level security;
revoke all on clinic_reception.source_fixes from public, anon, authenticated;

-- the reception booking sources a fix may set (the booking form's list)
create function clinic_reception.source_fix_allowed(p text) returns boolean language sql immutable as $$
  select p in ('vezeeta','akshef','clinidu','kafaret','facebook','instagram','whatsapp','phone','walk_in','referral','website','club','syndicate') $$;
create function clinic_reception.source_fix_label(p text) returns text language sql immutable as $$
  select case p when 'vezeeta' then 'فيزيتا' when 'akshef' then 'اكشف' when 'clinidu' then 'كلينيدو' when 'kafaret' then 'كفارة وسلامتك'
    when 'facebook' then 'فيسبوك' when 'instagram' then 'إنستجرام' when 'whatsapp' then 'واتساب' when 'phone' then 'حجز تليفون'
    when 'walk_in' then 'حضور مباشر' when 'referral' then 'ترشيح' when 'website' then 'حجز من الموقع' when 'club' then 'نادي'
    when 'syndicate' then 'نقابة' when 'unknown' then 'غير معروف' else p end $$;
-- what Masa says about the appointment (null when Masa has no method for it)
create function clinic_reception.source_fix_suggest(p_appointment uuid) returns text language sql stable security definer
set search_path = pg_catalog, public as $$
  select case clinic_reception.masa_source_group(m.booking_method_id, m.source_kind)
           when 'vezeeta' then 'vezeeta' when 'akshef' then 'akshef' when 'clinidu' then 'clinidu' when 'clinido' then 'clinidu'
           when 'facebook' then 'facebook' when 'social' then 'facebook' when 'whatsapp' then 'whatsapp' when 'phone' then 'phone'
           when 'website' then 'website' when 'doctor_referral' then 'referral' when 'clinic' then 'walk_in' end
    from clinic_reception.external_bookings e
    join clinic_reception.masa_bookings m on m.official_booking_id = coalesce(nullif(e.official_booking_id, ''), case when e.source = 'masa' then e.external_id end)
   where e.appointment_id = p_appointment and (m.booking_method_id is not null or m.source_kind is not null)
   order by e.updated_at desc nulls last limit 1 $$;
revoke all on function clinic_reception.source_fix_allowed(text) from public, anon, authenticated;
revoke all on function clinic_reception.source_fix_label(text) from public, anon, authenticated;
revoke all on function clinic_reception.source_fix_suggest(uuid) from public, anon, authenticated;

create function public.clinic_reception_source_fix(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; v_from date; v_to date; v_q text; flt text; v_rows jsonb; cnt jsonb; can_req boolean := false; ap clinic_reception.appointments%rowtype; v_visit uuid;
  fx clinic_reception.source_fixes%rowtype; src text; why text; note text; sug text; new_id uuid;
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);
  if p_workspace is null then   -- the screen may not know the workspace: the live one
    select id into p_workspace from clinic_reception.workspaces where mode = 'live' order by id limit 1;
    if p_workspace is null then raise exception 'مساحة الاستقبال الحية مش موجودة'; end if;
  end if;
  if p_action = 'list' then
    me := clinic_reception.access(p_workspace, 'view');
    v_from := coalesce(nullif(p_payload->>'from', '')::date, date '2026-11-01');
    v_to := coalesce(nullif(p_payload->>'to', '')::date, clinic_reception.cairo_day(now()));
    if v_to < v_from or v_to - v_from > 400 then raise exception 'اختار فترة صح'; end if;
    v_q := nullif(btrim(coalesce(p_payload->>'q', '')), '');
    flt := coalesce(nullif(p_payload->>'filter', ''), 'all');
    with base as (
      select a.id, a.starts_at, a.status, v.id visit_id, v.visit_no, p.name patient, p.file_no, pr.name doctor, s.name service,
             (select coalesce(sum(i.amount), 0) from clinic_reception.invoices i where i.visit_id = v.id) amount,
             clinic_reception.source_fix_suggest(a.id) suggestion,
             (select jsonb_build_object('id', x.id, 'source', x.new_source, 'label', clinic_reception.source_fix_label(x.new_source), 'mine', x.requested_by = me)
                from clinic_reception.source_fixes x where x.appointment_id = a.id and x.status = 'pending') pending,
             exists (select 1 from clinic_reception.requests r where r.workspace_id = p_workspace and r.kind = 'service_void' and r.status = 'pending'
                       and (r.payload->>'visit_id' = v.id::text or r.payload->>'appointment_id' = a.id::text)) void_pending
        from clinic_reception.appointments a
        join clinic_reception.visits v on v.appointment_id = a.id
        left join clinic_reception.patients p on p.id = a.patient_id
        left join clinic_reception.providers pr on pr.id = a.provider_id
        left join clinic_reception.services s on s.id = a.service_id
       where a.workspace_id = p_workspace and coalesce(a.source, 'unknown') = 'unknown' and a.status not in ('cancelled', 'no_show')
         and clinic_reception.cairo_day(a.starts_at) between v_from and v_to
         and (v_q is null or p.name ilike '%' || v_q || '%' or p.file_no ilike '%' || v_q || '%' or p.phone ilike '%' || v_q || '%'
              or pr.name ilike '%' || v_q || '%' or v.visit_no::text = v_q))
    select jsonb_build_object('total', count(*), 'suggested', count(*) filter (where suggestion is not null),
                              'pending', count(*) filter (where pending is not null)),
           coalesce((select jsonb_agg(jsonb_build_object('appointment_id', b.id, 'visit_id', b.visit_id, 'visit_no', b.visit_no, 'starts_at', b.starts_at,
                       'status', b.status, 'patient', b.patient, 'file_no', b.file_no, 'doctor', b.doctor, 'service', b.service, 'amount', b.amount,
                       'suggestion', b.suggestion, 'suggestion_label', clinic_reception.source_fix_label(b.suggestion), 'pending', b.pending,
                       'void_pending', b.void_pending) order by b.starts_at desc)
                       from (select * from base b2 where flt = 'all' or (flt = 'suggested' and b2.suggestion is not null)
                                or (flt = 'pending' and b2.pending is not null) order by b2.starts_at desc limit 500) b), '[]'::jsonb)
      into cnt, v_rows from base;
    begin perform clinic_reception.access(p_workspace, 'book'); can_req := true; exception when others then can_req := false; end;
    return jsonb_build_object('from', v_from, 'to', v_to, 'counts', cnt, 'rows', v_rows, 'can_request', can_req, 'can_review', clinic_finance.allowed('review'));
  elsif p_action = 'request' then
    me := clinic_reception.access(p_workspace, 'book');
    src := btrim(coalesce(p_payload->>'source', ''));
    why := btrim(coalesce(p_payload->>'reason', ''));
    if not clinic_reception.source_fix_allowed(src) then raise exception 'اختار المصدر الصح من القايمة' using hint = 'source_required'; end if;
    if length(why) < 3 then raise exception 'اكتب السبب (٣ حروف على الأقل)'; end if;
    select * into ap from clinic_reception.appointments where id = nullif(p_payload->>'appointment_id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'الزيارة مش موجودة'; end if;
    select id into v_visit from clinic_reception.visits where appointment_id = ap.id;
    if v_visit is null then raise exception 'الحجز ده لسه ما بقاش زيارة — عدّل مصدره من «تعديل الحجز»'; end if;
    if ap.status in ('cancelled', 'no_show') then raise exception 'الحجز ده ملغي'; end if;
    if ap.source = src then raise exception 'المصدر ده هو نفس المصدر الحالي'; end if;
    if exists (select 1 from clinic_reception.source_fixes where appointment_id = ap.id and status = 'pending') then
      raise exception 'فيه طلب تصحيح مستني الاعتماد على نفس الزيارة'; end if;
    sug := clinic_reception.source_fix_suggest(ap.id);
    insert into clinic_reception.source_fixes(workspace_id, appointment_id, visit_id, old_source, new_source, reason, suggestion, requested_by)
      values (p_workspace, ap.id, v_visit, coalesce(ap.source, 'unknown'), src, left(why, 300), sug, me) returning id into new_id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'source_fix_requested', ap.id, jsonb_build_object('request', new_id, 'from', coalesce(ap.source, 'unknown'), 'to', src, 'reason', why, 'suggestion', sug));
    return jsonb_build_object('id', new_id, 'status', 'pending');
  elsif p_action in ('approve', 'reject', 'cancel') then
    me := public.my_admin_id();
    if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
    select * into fx from clinic_reception.source_fixes where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'الطلب مش موجود'; end if;
    if fx.status <> 'pending' then raise exception 'الطلب ده اتقرر قبل كده'; end if;
    note := nullif(btrim(coalesce(p_payload->>'note', '')), '');
    if p_action = 'cancel' then
      if fx.requested_by <> me and not clinic_finance.allowed('review') then raise exception 'اللي طلب التصحيح بس اللي يقدر يسحبه' using errcode = '42501'; end if;
      update clinic_reception.source_fixes set status = 'cancelled', decided_by = me, decided_at = now(), decision_note = left(note, 300) where id = fx.id;
    else
      if not clinic_finance.allowed('review') then raise exception 'القرار ده للمدير المالي أو الإدارة بس' using errcode = '42501'; end if;
      if fx.requested_by = me then raise exception 'مينفعش تعتمد طلب إنت اللي طلبته' using errcode = '42501'; end if;
      if p_action = 'reject' then
        if coalesce(length(note), 0) < 3 then raise exception 'اكتب سبب الرفض'; end if;
        update clinic_reception.source_fixes set status = 'rejected', decided_by = me, decided_at = now(), decision_note = left(note, 300) where id = fx.id;
      else
        select * into ap from clinic_reception.appointments where id = fx.appointment_id for update;
        if coalesce(ap.source, 'unknown') <> fx.old_source then
          raise exception 'مصدر الزيارة اتغيّر من وقت الطلب (بقى %) — ارفض الطلب ده', clinic_reception.source_fix_label(ap.source); end if;
        update clinic_reception.appointments set source = fx.new_source where id = ap.id;
        update clinic_reception.attributions set source = fx.new_source where appointment_id = ap.id;
        update clinic_reception.source_fixes set status = 'approved', decided_by = me, decided_at = now(), decision_note = left(note, 300) where id = fx.id;
      end if;
    end if;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'source_fix_' || case p_action when 'approve' then 'approved' when 'reject' then 'rejected' else 'cancelled' end,
              fx.appointment_id, jsonb_build_object('request', fx.id, 'from', fx.old_source, 'to', fx.new_source, 'note', note));
    return jsonb_build_object('id', fx.id, 'status', case p_action when 'approve' then 'approved' when 'reject' then 'rejected' else 'cancelled' end);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_source_fix(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_source_fix(uuid, text, jsonb) to authenticated;

-- ---------- 3) the finance inbox also lists pending source fixes ----------
alter function public.clinic_review_inbox() rename to review_inbox_before_source_fix;
alter function public.review_inbox_before_source_fix() set schema clinic_reception;
revoke all on function clinic_reception.review_inbox_before_source_fix() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := clinic_reception.review_inbox_before_source_fix(); me uuid := public.my_admin_id(); part jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or not clinic_finance.allowed('review') then return r; end if;
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'source_fix', 'id', x.id, 'kind', 'source_fix', 'workspace_id', x.workspace_id,
        'amount', (select coalesce(sum(i.amount), 0) from clinic_reception.invoices i where i.visit_id = x.visit_id),
        'visit_no', v.visit_no, 'patient', p.name, 'doctor', pr.name, 'service', s.name,
        'from', x.old_source, 'to', x.new_source, 'from_label', clinic_reception.source_fix_label(x.old_source),
        'to_label', clinic_reception.source_fix_label(x.new_source), 'suggestion_label', clinic_reception.source_fix_label(x.suggestion),
        'void_pending', exists (select 1 from clinic_reception.requests q where q.workspace_id = x.workspace_id and q.kind = 'service_void' and q.status = 'pending'
                                  and (q.payload->>'visit_id' = x.visit_id::text or q.payload->>'appointment_id' = x.appointment_id::text)),
        'reason', clinic_reception.source_fix_label(x.old_source) || ' ← ' || clinic_reception.source_fix_label(x.new_source) || ' — ' || x.reason,
        'by', coalesce(nullif(trim(ad.name), ''), ad.email), 'at', x.requested_at, 'mine', x.requested_by = me, 'rpc', 'clinic_reception_source_fix')
        order by x.requested_at), '[]'::jsonb)
      into part
      from clinic_reception.source_fixes x
      left join clinic_reception.visits v on v.id = x.visit_id
      left join clinic_reception.appointments a on a.id = x.appointment_id
      left join clinic_reception.patients p on p.id = a.patient_id
      left join clinic_reception.providers pr on pr.id = a.provider_id
      left join clinic_reception.services s on s.id = a.service_id
      left join public.admins ad on ad.id = x.requested_by
     where x.status = 'pending';
  exception when others then part := '[]'::jsonb; end;
  if jsonb_array_length(part) = 0 then return r; end if;
  select count(*) into n from jsonb_array_elements(part) e where not coalesce((e->>'mine')::boolean, false);
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part);
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- >>> END migration body <<<
do $$ declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; fm uuid; ws uuid; err text; l jsonb; rid uuid; ap uuid; inv0 numeric; inv1 numeric;
  r jsonb; s text; inbox jsonb; pid uuid; prv uuid; svc uuid;
begin
  -- helper reads as postgres (the authenticated role has no direct access to clinic_reception tables)
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select user_id into fm from public.admins where role = 'financial_manager' and active order by id limit 1;
  select a.patient_id, a.provider_id, a.service_id into pid, prv, svc from clinic_reception.appointments a where a.workspace_id = ws order by a.created_at desc limit 1;
  -- as Mazen: only RPCs
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  err := 'no error';
  begin
    perform public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pid, 'provider_id', prv, 'service_id', svc,
      'starts_at', now() + interval '3 days'), gen_random_uuid());
  exception when others then err := sqlerrm; end;
  insert into bsr_live(step, expected, actual, ok) values ('B1 Mazen books with no source (live)', 'refused: اختار مصدر الحجز الأول', err, err like 'اختار مصدر الحجز الأول%');
  l := public.clinic_reception_source_fix(null, 'list', '{}'::jsonb);
  insert into bsr_live(step, expected, actual, ok) values ('L1 Mazen list (from 2026-11-01)', 'counts + can_request', (l->'counts')::text || ' · can_request ' || (l->>'can_request'), (l->>'can_request')::boolean);
  ap := (l#>>'{rows,0,appointment_id}')::uuid;
  if ap is not null then
    r := public.clinic_reception_source_fix(null, 'request', jsonb_build_object('appointment_id', ap, 'source', 'clinidu', 'reason', 'dry-run test'));
    rid := (r->>'id')::uuid;
    insert into bsr_live(step, expected, actual, ok) values ('R1 Mazen requests unknown → clinidu', 'pending', r::text, r->>'status' = 'pending');
    err := 'no error';
    begin perform public.clinic_reception_source_fix(null, 'approve', jsonb_build_object('id', rid)); exception when others then err := sqlerrm; end;
    insert into bsr_live(step, expected, actual, ok) values ('X1 Mazen approves his own request', 'refused', err, err <> 'no error');
  else
    insert into bsr_live(step, expected, actual, ok) values ('R1 request', 'a listed visit', 'no unknown visit listed — skipped', true);
  end if;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  if rid is null then return; end if;
  if fm is null then insert into bsr_live(step, expected, actual, ok) values ('I1/A1', 'an active financial_manager', 'none found', false); return; end if;
  -- as postgres: the visit's invoices total before the decision
  select coalesce(sum(i.amount), 0) into inv0 from clinic_reception.invoices i join clinic_reception.visits v on v.id = i.visit_id where v.appointment_id = ap;
  -- as the financial manager: only RPCs
  perform set_config('request.jwt.claims', json_build_object('sub', fm, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fm::text, true);
  execute 'set local role authenticated';
  inbox := public.clinic_review_inbox();
  insert into bsr_live(step, expected, actual, ok) values ('I1 finance inbox lists the request', 'source_fix item',
    coalesce((select e->>'reason' from jsonb_array_elements(inbox->'requests') e where e->>'source' = 'source_fix' and e->>'id' = rid::text), 'missing'),
    exists (select 1 from jsonb_array_elements(inbox->'requests') e where e->>'source' = 'source_fix' and e->>'id' = rid::text));
  r := public.clinic_reception_source_fix(null, 'approve', jsonb_build_object('id', rid, 'note', 'dry-run'));
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  -- as postgres: the result
  select source into s from clinic_reception.appointments where id = ap;
  select coalesce(sum(i.amount), 0) into inv1 from clinic_reception.invoices i join clinic_reception.visits v on v.id = i.visit_id where v.appointment_id = ap;
  insert into bsr_live(step, expected, actual, ok) values ('A1 approve → source clinidu, invoices unchanged', 'clinidu · ' || inv0, coalesce(s, 'null') || ' · ' || inv1, s = 'clinidu' and inv1 = inv0);
end $$;
select step, expected, actual, ok from bsr_live order by n;
rollback;
