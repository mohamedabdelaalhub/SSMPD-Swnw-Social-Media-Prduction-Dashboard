-- «إشعار بقرار الطلب» (owner 2026-12-05 «ظبط الإشعار باعتماد الطلبات»; Zeina: «ممكن يبقى فيه زي إشعار عشان نعرف إنه تم القبول»).
-- Whoever files a request gets a notice in the existing 🔔 bell (public.personal_home_inbox, same merge pattern as
-- 20261205130000 early leave) the moment it is approved or rejected, with the rejection reason:
--   «طلبك (<النوع> — <الفاتورة / المريض>) اتقبل من <الاسم> — <الساعة>»  /  «… اترفض من <الاسم> — <الساعة>: <السبب>».
-- 1. public.request_decision_notices: one row per decision (recipient = the requester; never the decider deciding their own request).
--    Read by its owner only (RLS); written only by the trigger below. Added to the supabase_realtime publication when it exists,
--    so the bell refreshes live.
-- 2. clinic_reception.request_decision_notify(): ONE never-failing AFTER UPDATE OF status trigger function attached to every
--    request table that exists (clinic_reception.requests [all kinds incl. «الزيارة اتسجلت غلط»], discount_requests,
--    legacy_package_requests, family_legacy_visits, source_fixes, patient_note_requests, follow_up_extensions,
--    pharmacy_purchases; clinic_finance.doctor_payouts [desk payouts → the requester from desk_payouts], drawer_requests).
--    It only reads the row (to_jsonb), so a column a table doesn't have is just empty. Any error is swallowed: a decision
--    never fails because of a notice.
-- 3. The bell: clinic_reception.request_decision_inbox_merge() wraps the inbox chain like early leave; read state is the bell's own
--    public.personal_notice_reads (key «rqd:<id>»), so «تحديد كمقروء» / a click work as for every other notice.
-- 4. public.clinic_reception_decision_notice(p_id): the requester opens one notice (marks it read) → type, subject, decision, who,
--    when, reason, and the booking to open (appointment + day).
-- No money, no permission, no existing behaviour changes. Rollback: supabase/rollbacks/20261205400000_request_decision_notices.rollback.sql
-- Live dry-run (rolled back): tests/request-decision-notices-live-rollback.sql

begin;

do $$ begin
  if to_regclass('public.request_decision_notices') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table public.request_decision_notices (
  id uuid primary key default gen_random_uuid(),
  recipient_admin_id uuid not null references public.admins(id) on delete cascade,
  source text not null,
  source_id uuid not null,
  decision text not null check (decision in ('approved', 'rejected')),
  kind_label text not null,
  subject text,
  decided_by uuid,
  decided_by_name text,
  note text,
  visit_id uuid,
  appointment_id uuid,
  appointment_day date,
  created_at timestamptz not null default now(),
  read_at timestamptz,
  unique (source, source_id, decision)
);
create index request_decision_notices_recipient on public.request_decision_notices (recipient_admin_id, created_at desc);
alter table public.request_decision_notices enable row level security;
revoke all on public.request_decision_notices from public, anon, authenticated;
grant select on public.request_decision_notices to authenticated;
create policy request_decision_notices_own on public.request_decision_notices for select to authenticated
  using (recipient_admin_id = public.my_admin_id());

-- «الاسم · رقم الملف» of a reception patient
create function clinic_reception.decision_patient_label(p uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select nullif(concat_ws(' · ', nullif(rp.name, ''), nullif(rp.file_no, '')), '') from clinic_reception.patients rp where rp.id = p
$$;
revoke all on function clinic_reception.decision_patient_label(uuid) from public, anon, authenticated;

create function clinic_reception.request_decision_notify() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb := to_jsonb(new); o jsonb := to_jsonb(old); st text := r->>'status'; tbl text := tg_table_schema || '.' || tg_table_name;
  who uuid; dec uuid; label text; subj text; v_visit uuid; v_appt uuid; v_day date; v_note text; v_pat uuid; inv record; x text;
begin
  begin
    if st is null or st is not distinct from (o->>'status') or st not in ('approved', 'rejected') then return new; end if;
    dec := coalesce(nullif(r->>'reviewed_by', '')::uuid, nullif(r->>'decided_by', '')::uuid,
                    case when st = 'approved' then nullif(r->>'approved_by', '')::uuid else nullif(r->>'rejected_by', '')::uuid end,
                    public.my_admin_id());
    v_note := nullif(btrim(coalesce(r->>'review_note', r->>'decision_note', '')), '');
    if tbl = 'clinic_reception.requests' then
      who := nullif(r->>'created_by', '')::uuid;
      x := r->>'kind';
      label := case
        when x = 'service_void' and coalesce((r->'payload'->>'visit_void')::boolean, false) then 'الزيارة اتسجلت غلط'
        when x = 'service_void' then 'إلغاء خدمة اتدخلت بالغلط'
        when x = 'credit_note' then 'مرتجع / إشعار دائن'
        when x = 'refund' then 'استرداد فلوس'
        when x = 'method_fix' then 'تصحيح طريقة الدفع'
        when x = 'receipt_amount_fix' then 'تصحيح مبلغ الإيصال'
        when x = 'package_cancel' then 'إيقاف وتسوية باكج'
        when x = 'doctor_payout' then 'صرف للدكتور'
        when x = 'supplier_payout' then 'صرف لمورد'
        when x = 'expense' then 'مصروف'
        when x = 'fund' then 'تمويل'
        when x = 'waste' then 'هالك'
        when x = 'transfer_loss' then 'فرق تحويل'
        when x like 'claim%' then 'مطالبة جهة'
        else 'طلب ' || coalesce(x, '') end;
      v_visit := nullif(r->'payload'->>'visit_id', '')::uuid;
      v_appt := nullif(r->'payload'->>'appointment_id', '')::uuid;
      select to_jsonb(i) j into inv from clinic_reception.invoices i where i.id = nullif(r->>'subject_id', '')::uuid;
      if found then
        subj := case when inv.j->>'invoice_no' is not null then 'فاتورة RX-' || (inv.j->>'invoice_no') else 'فاتورة' end;
        v_visit := coalesce(v_visit, nullif(inv.j->>'visit_id', '')::uuid); v_pat := nullif(inv.j->>'patient_id', '')::uuid;
      elsif x in ('method_fix', 'receipt_amount_fix') then
        select 'إيصال ' || coalesce(p.receipt_no, ''), p.patient_id into subj, v_pat from clinic_reception.payments p where p.id = nullif(r->>'subject_id', '')::uuid;
      elsif x = 'package_cancel' then
        select k.name, k.patient_id into subj, v_pat from clinic_reception.packages k where k.id = nullif(r->>'subject_id', '')::uuid;
      end if;
      if nullif(r->>'amount', '') is not null and x not in ('service_void') then subj := concat_ws(' — ', subj, to_char((r->>'amount')::numeric, 'FM999999990.00') || ' ج'); end if;
    elsif tbl = 'clinic_reception.discount_requests' then
      who := nullif(r->>'created_by', '')::uuid;
      label := 'خصم ' || coalesce(to_char((r->>'percent')::numeric, 'FM990.##'), '') || '%';
      select o2.snapshot->>'name', o2.visit_id, v.patient_id into subj, v_visit, v_pat
        from clinic_reception.orders o2 left join clinic_reception.visits v on v.id = o2.visit_id where o2.id = nullif(r->>'order_id', '')::uuid;
    elsif tbl = 'clinic_reception.legacy_package_requests' then
      who := nullif(r->>'created_by', '')::uuid; label := 'باكج مدفوع قبل السيستم'; v_pat := nullif(r->>'patient_id', '')::uuid;
    elsif tbl = 'clinic_reception.family_legacy_visits' then
      who := nullif(r->>'created_by', '')::uuid; label := 'زيارات كارت العيلة القديمة'; v_pat := nullif(r->>'patient_id', '')::uuid;
    elsif tbl = 'clinic_reception.source_fixes' then
      who := nullif(r->>'requested_by', '')::uuid; label := 'تصحيح مصدر الحجز';
      v_appt := nullif(r->>'appointment_id', '')::uuid; v_visit := nullif(r->>'visit_id', '')::uuid;
    elsif tbl = 'clinic_reception.patient_note_requests' then
      who := nullif(r->>'requested_by', '')::uuid; label := 'تعديل ملاحظة المريض'; v_pat := nullif(r->>'patient_id', '')::uuid;
    elsif tbl = 'clinic_reception.follow_up_extensions' then
      who := nullif(r->>'requested_by', '')::uuid; label := 'مدّ صلاحية المتابعة';
    elsif tbl = 'clinic_reception.pharmacy_purchases' then
      who := nullif(r->>'created_by', '')::uuid; label := 'شراء من برا'; v_visit := nullif(r->>'visit_id', '')::uuid;
    elsif tbl = 'clinic_finance.doctor_payouts' then
      execute 'select requested_by, provider_id from clinic_finance.desk_payouts where payout_id = $1' into who, v_pat using new.id;
      if who is null then return new; end if;   -- only desk payouts filed from the reception
      label := 'صرف حساب الدكتور';
      select pr.name into subj from clinic_reception.providers pr where pr.id = v_pat; v_pat := null;
      if nullif(coalesce(r->>'gross', r->>'amount'), '') is not null then subj := concat_ws(' — ', subj, to_char(coalesce(r->>'gross', r->>'amount')::numeric, 'FM999999990.00') || ' ج'); end if;
    elsif tbl = 'clinic_finance.drawer_requests' then
      who := nullif(r->>'requested_by', '')::uuid; label := 'صرف من الدرج';
      if nullif(r->>'amount', '') is not null then subj := to_char((r->>'amount')::numeric, 'FM999999990.00') || ' ج'; end if;
    else
      return new;
    end if;
    if who is null or who = dec then return new; end if;
    if v_visit is not null then
      select coalesce(v_appt, v.appointment_id), coalesce(v_pat, v.patient_id) into v_appt, v_pat from clinic_reception.visits v where v.id = v_visit;
    end if;
    if v_appt is not null then
      select (a.starts_at at time zone 'Africa/Cairo')::date, coalesce(v_pat, a.patient_id) into v_day, v_pat from clinic_reception.appointments a where a.id = v_appt;
    end if;
    subj := nullif(concat_ws(' — ', nullif(subj, ''), clinic_reception.decision_patient_label(v_pat)), '');
    insert into public.request_decision_notices(recipient_admin_id, source, source_id, decision, kind_label, subject, decided_by, decided_by_name,
                                                note, visit_id, appointment_id, appointment_day)
    values (who, tbl, new.id, st, label, subj, dec, (select a.name from public.admins a where a.id = dec), v_note, v_visit, v_appt, v_day)
    on conflict (source, source_id, decision) do nothing;
  exception when others then
    raise warning 'request_decision_notify skipped: %', sqlerrm;
  end;
  return new;
end $$;
revoke all on function clinic_reception.request_decision_notify() from public, anon, authenticated;

do $$ declare t text; begin
  foreach t in array array['clinic_reception.requests', 'clinic_reception.discount_requests', 'clinic_reception.legacy_package_requests',
                            'clinic_reception.family_legacy_visits', 'clinic_reception.source_fixes', 'clinic_reception.patient_note_requests',
                            'clinic_reception.follow_up_extensions', 'clinic_reception.pharmacy_purchases', 'clinic_finance.doctor_payouts',
                            'clinic_finance.drawer_requests'] loop
    if to_regclass(t) is not null then
      execute format('create trigger trg_request_decision_notify after update of status on %s for each row execute function clinic_reception.request_decision_notify()', t);
    end if;
  end loop;
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    execute 'alter publication supabase_realtime add table public.request_decision_notices';
  end if;
end $$;

-- the notice text (one place, used by the bell and by the window)
create function clinic_reception.decision_message(n public.request_decision_notices) returns text
language sql stable set search_path = pg_catalog, public as $$
  select 'طلبك (' || n.kind_label || coalesce(' — ' || n.subject, '') || ') '
         || case when n.decision = 'approved' then 'اتقبل' else 'اترفض' end
         || coalesce(' من ' || n.decided_by_name, '')
         || ' — ' || to_char(n.created_at at time zone 'Africa/Cairo', 'HH24:MI')
         || case when n.decision = 'rejected' then ': ' || coalesce(n.note, 'من غير سبب مكتوب') else '' end
$$;
revoke all on function clinic_reception.decision_message(public.request_decision_notices) from public, anon, authenticated;

-- the bell
create function clinic_reception.request_decision_notices_feed() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); out_rows jsonb; reads boolean := to_regclass('public.personal_notice_reads') is not null; rd text[] := '{}';
begin
  if me is null then return '[]'::jsonb; end if;
  if reads then execute 'select coalesce(array_agg(notice_key), ''{}'') from public.personal_notice_reads where admin_id = $1 and notice_key like ''rqd:%''' into rd using me; end if;
  select coalesce(jsonb_agg(jsonb_build_object('key', 'rqd:' || n.id, 'type', 'rq_decision', 'id', n.id::text, 'at', n.created_at,
           'native_read', false, 'message', clinic_reception.decision_message(n),
           'read', n.read_at is not null or ('rqd:' || n.id) = any(rd)) order by n.created_at desc), '[]'::jsonb)
    into out_rows
    from (select * from public.request_decision_notices where recipient_admin_id = me
            and created_at > now() - interval '14 days' order by created_at desc limit 50) n;
  return out_rows;
end $$;
create function clinic_reception.request_decision_inbox_merge(base jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare extra jsonb; all_rows jsonb; unread integer;
begin
  begin extra := clinic_reception.request_decision_notices_feed(); exception when others then return base; end;
  if base is null or jsonb_typeof(base->'notices') <> 'array' or extra is null or jsonb_array_length(extra) = 0 then return base; end if;
  with all_notices as (select value n from jsonb_array_elements(base->'notices') union all select value from jsonb_array_elements(extra)),
  latest as (select n from all_notices order by (n->>'at')::timestamptz desc limit 80)
  select coalesce(jsonb_agg(n order by (n->>'at')::timestamptz desc), '[]'), count(*) filter (where not coalesce((n->>'read')::boolean, false)) into all_rows, unread from latest;
  return base || jsonb_build_object('notices', all_rows, 'unread', unread,
    'limited', coalesce((base->>'limited')::boolean, false) or jsonb_array_length(base->'notices') + jsonb_array_length(extra) > 80);
end $$;
revoke all on function clinic_reception.request_decision_notices_feed(), clinic_reception.request_decision_inbox_merge(jsonb) from public, anon, authenticated;
do $$ begin
  if to_regclass('public.personal_notice_reads') is null then raise notice 'personal home inbox not installed: no request-decision notices'; return; end if;
  if to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null then
    alter function clinic_finance.home_inbox_before_unread_daily() rename to home_inbox_before_request_decisions;
    execute $f$create function clinic_finance.home_inbox_before_unread_daily() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select clinic_reception.request_decision_inbox_merge(clinic_finance.home_inbox_before_request_decisions())'$f$;
    revoke all on function clinic_finance.home_inbox_before_unread_daily(), clinic_finance.home_inbox_before_request_decisions() from public, anon, authenticated;
  elsif to_regprocedure('public.personal_home_inbox()') is not null then
    alter function public.personal_home_inbox() rename to home_inbox_before_request_decisions;
    alter function public.home_inbox_before_request_decisions() set schema clinic_finance;
    execute $f$create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select clinic_reception.request_decision_inbox_merge(clinic_finance.home_inbox_before_request_decisions())'$f$;
    revoke all on function public.personal_home_inbox(), clinic_finance.home_inbox_before_request_decisions() from public, anon, authenticated;
    grant execute on function public.personal_home_inbox() to authenticated;
  else raise notice 'personal home inbox not installed: no request-decision notices'; end if;
end $$;

-- open one notice (own only) — marks it read
create function public.clinic_reception_decision_notice(p_id uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); n public.request_decision_notices;
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  update public.request_decision_notices set read_at = coalesce(read_at, now()) where id = p_id and recipient_admin_id = me returning * into n;
  if not found then raise exception 'الإشعار ده مش ليك أو مش موجود' using errcode = '42501'; end if;
  if to_regclass('public.personal_notice_reads') is not null then
    execute 'insert into public.personal_notice_reads(admin_id, notice_key) values ($1, $2) on conflict do nothing' using me, 'rqd:' || n.id;
  end if;
  return jsonb_build_object('id', n.id, 'decision', n.decision, 'kind', n.kind_label, 'subject', n.subject, 'by', n.decided_by_name,
    'at', n.created_at, 'note', n.note, 'message', clinic_reception.decision_message(n),
    'visit_id', n.visit_id, 'appointment_id', n.appointment_id, 'day', n.appointment_day);
end $$;
revoke all on function public.clinic_reception_decision_notice(uuid) from public, anon;
grant execute on function public.clinic_reception_decision_notice(uuid) to authenticated;

commit;
