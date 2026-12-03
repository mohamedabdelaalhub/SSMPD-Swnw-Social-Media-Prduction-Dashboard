-- «الدفع قبل أو بعد الخدمة» (Dr. Dina: «الدفع ميبقاش مربوط بإنهاء الخدمة»; mockup docs/ui-references/mockups/pay-before-after-service.html;
-- owner 2026-12-03 «موافق، أوتوماتيك، وخدمة العملاء تتابع» + «مفيش حد، وتفضل رصيد له»). راجعت قرارات المالك.
-- What already existed and is NOT changed: «تسجيل تحصيل» for a patient with no invoice puts the money on the patient's credit
-- (Dr cash/bank / Cr 2150, in the collector's open shift); «إنهاء الزيارة» does not need the visit to be paid (the rest stays on 1122);
-- «استخدام رصيد المريض» (credit_apply, Dr 2150 / Cr 1122); doctor fee at execution; refunds by request + a second reviewer.
--   * AUTO credit at «تنفيذ»: a deferred constraint trigger on clinic_reception.invoices (service invoices of an order) uses the
--     patient's free credit (2150 balance minus pending refund requests on his receipts) on the new invoice at the end of the same
--     transaction — exactly the manual credit_apply posting (allocation source 'credit', Dr 2150 / Cr 1122), so every execution path
--     (execute, execute_many, «إنهاء الزيارة» auto-execute) is covered. Not a collection: no shift cash, no receipt. Package
--     allocations / insurance shares run first (due() is read at commit). Never blocks an execution (warning only).
--     Audit: clinic_reception.audit 'credit_auto_apply'.
--   * «الباقي يتأجل» at visit close: clinic_reception.owed_follow_ups (one open row per visit: expected pay date, follower = an
--     active customer-service account, note, contacts) + owed_follow_up_events. No limit, no approval (owner). Nothing moves money.
--   * public.clinic_reception_owed(workspace, action, payload):
--       followers                         customer-service accounts for the picker          (reception «view»)
--       visit_due  {visit_id|appointment_id} what is still owed on that visit              (reception «view»)
--       list       {scope: open|today|late|mine|paid}  rows with the LIVE remaining amount (reception «view»)
--       defer      {visit_id|appointment_id, due_on, follower_id, note?}                     (reception «execute» or «book»)
--       contact    {id, outcome: answered|no_answer|promised, promised_on?, note?}           (reception «execute» or «book»)
--     Paying is the normal «حصّل» (collect / collect_multi) by whoever has an open shift that day; a row whose remaining is 0
--     shows under «اتدفعت».
-- Rollback: supabase/rollbacks/20261203100000_pay_before_after_service.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.invoices') is null or to_regclass('clinic_reception.allocations') is null
     or to_regprocedure('clinic_reception.due(uuid)') is null
     or to_regprocedure('clinic_reception.balance(uuid,text,text,text)') is null
     or to_regprocedure('clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null
     or to_regprocedure('clinic_reception.access(uuid,text)') is null
     or to_regprocedure('clinic_reception.follow_up_can_change(uuid)') is null then
    raise exception 'طبّق ملفات الاستقبال والمتابعات (20261121120000) الأول'; end if;
  if to_regclass('clinic_reception.owed_follow_ups') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- ── 1) free patient credit + auto use at «تنفيذ» ──
create function clinic_reception.credit_free(p_workspace uuid, p_patient uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, round(-clinic_reception.balance(p_workspace, '2150', 'patient_id', p_patient::text)
    - coalesce((select sum(r.amount) from clinic_reception.requests r join clinic_reception.payments p on p.id = r.subject_id
                 where r.workspace_id = p_workspace and r.kind = 'refund' and r.status = 'pending' and p.patient_id = p_patient), 0), 2))
$$;
revoke all on function clinic_reception.credit_free(uuid, uuid) from public, anon, authenticated;

create function clinic_reception.auto_credit_apply() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare i clinic_reception.invoices%rowtype; amt numeric; v uuid; me uuid := public.my_admin_id();
begin
  begin
    select * into i from clinic_reception.invoices where id = new.id for update;
    if not found or i.kind <> 'service' or i.order_id is null then return null; end if;
    amt := round(least(clinic_reception.due(i.id), clinic_reception.credit_free(i.workspace_id, i.patient_id)), 2);
    if amt is null or amt <= 0 then return null; end if;
    insert into clinic_reception.allocations(workspace_id, invoice_id, source, amount) values (i.workspace_id, i.id, 'credit', amt) returning id into v;
    perform clinic_reception.post(i.workspace_id, 'credit_apply', v, 'استخدام رصيد المريض تلقائيًا عند التنفيذ', '2150', '1122', amt,
                                  jsonb_build_object('patient_id', i.patient_id, 'invoice_id', i.id));
    if me is not null then
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (i.workspace_id, me, 'credit_auto_apply', i.id, jsonb_build_object('amount', amt, 'allocation_id', v, 'order_id', i.order_id));
    end if;
  exception when others then
    raise warning 'auto credit skipped for invoice %: %', new.id, sqlerrm;   -- never block an execution
  end;
  return null;
end $$;
revoke all on function clinic_reception.auto_credit_apply() from public, anon, authenticated;

create constraint trigger invoices_auto_credit after insert on clinic_reception.invoices
  deferrable initially deferred for each row execute function clinic_reception.auto_credit_apply();

-- ── 2) «الباقي يتأجل» + follow-up by customer service ──
create table clinic_reception.owed_follow_ups(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  patient_id uuid not null references clinic_reception.patients(id),
  visit_id uuid not null references clinic_reception.visits(id),
  amount numeric(14,2) not null check (amount > 0),
  due_on date not null,
  follower_id uuid not null references public.admins(id),
  note text check (note is null or length(note) <= 300),
  status text not null default 'open' check (status in ('open', 'closed')),
  contacts int not null default 0,
  last_contact_at timestamptz,
  last_outcome text,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index owed_follow_ups_visit_open on clinic_reception.owed_follow_ups(visit_id) where status = 'open';
create index owed_follow_ups_ws_idx on clinic_reception.owed_follow_ups(workspace_id, status, due_on);
create table clinic_reception.owed_follow_up_events(
  id bigserial primary key,
  follow_up_id uuid not null references clinic_reception.owed_follow_ups(id) on delete cascade,
  kind text not null check (kind in ('deferred', 'redeferred', 'contact')),
  outcome text check (outcome is null or outcome in ('answered', 'no_answer', 'promised')),
  promised_on date,
  note text,
  actor_id uuid references public.admins(id),
  at timestamptz not null default now()
);
alter table clinic_reception.owed_follow_ups enable row level security;
alter table clinic_reception.owed_follow_up_events enable row level security;
revoke all on clinic_reception.owed_follow_ups, clinic_reception.owed_follow_up_events from public, anon, authenticated;

-- what is still owed on one visit (patient share of its invoices)
create function clinic_reception.visit_owed(p_visit uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(greatest(clinic_reception.due(i.id), 0)), 0) from clinic_reception.invoices i where i.visit_id = p_visit
$$;
revoke all on function clinic_reception.visit_owed(uuid) from public, anon, authenticated;

create function clinic_reception.owed_follower_ok(p_admin uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.admins a where a.id = p_admin and a.active
                  and (a.role = 'customer_service' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'customer_service')))
$$;
revoke all on function clinic_reception.owed_follower_ok(uuid) from public, anon, authenticated;

create function public.clinic_reception_owed(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; today date := (now() at time zone 'Africa/Cairo')::date; vis clinic_reception.visits%rowtype;
  f clinic_reception.owed_follow_ups%rowtype; owed numeric; d date; fol uuid; sc text := coalesce(nullif(p_payload->>'scope', ''), 'open');
  oc text; v_id uuid;
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);
  if p_action in ('followers', 'visit_due', 'list') then
    me := clinic_reception.access(p_workspace, 'view');
  elsif p_action in ('defer', 'contact') then
    me := clinic_reception.follow_up_can_change(p_workspace);
  else
    raise exception 'إجراء غير معروف';
  end if;

  if p_action = 'followers' then
    return jsonb_build_object('rows', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'name', coalesce(nullif(a.name, ''), a.email)) order by a.name)
      from public.admins a where clinic_reception.owed_follower_ok(a.id)), '[]'::jsonb));
  end if;

  if p_action in ('visit_due', 'defer') then
    if nullif(p_payload->>'visit_id', '') is not null then
      select * into vis from clinic_reception.visits where id = (p_payload->>'visit_id')::uuid and workspace_id = p_workspace;
    else
      select * into vis from clinic_reception.visits where appointment_id = nullif(p_payload->>'appointment_id', '')::uuid and workspace_id = p_workspace;
    end if;
    if vis.id is null then
      if p_action = 'visit_due' then return jsonb_build_object('visit_id', null, 'due', 0); end if;
      raise exception 'الزيارة غير موجودة';
    end if;
    owed := clinic_reception.visit_owed(vis.id);
    if p_action = 'visit_due' then
      return jsonb_build_object('visit_id', vis.id, 'patient_id', vis.patient_id, 'visit_status', vis.status, 'due', owed,
        'patient_name', (select name from clinic_reception.patients where id = vis.patient_id),
        'invoice_ids', coalesce((select jsonb_agg(i.id order by i.created_at, i.id) from clinic_reception.invoices i
                                  where i.visit_id = vis.id and clinic_reception.due(i.id) > 0 and i.package_id is null), '[]'::jsonb),
        'follow_up', (select jsonb_build_object('id', o.id, 'due_on', o.due_on, 'follower_id', o.follower_id) from clinic_reception.owed_follow_ups o
                       where o.visit_id = vis.id and o.status = 'open'));
    end if;
    -- defer
    if owed <= 0 then raise exception 'مفيش مبلغ باقي على الزيارة دي'; end if;
    begin d := nullif(p_payload->>'due_on', '')::date; exception when others then d := null; end;
    if d is null or d < today then raise exception 'اختار هيدفع إمتى (النهارده أو بعد كده)'; end if;
    if d > today + 365 then raise exception 'ميعاد الدفع بعيد جدًا (أقصى سنة)'; end if;
    begin fol := nullif(p_payload->>'follower_id', '')::uuid; exception when others then fol := null; end;
    if fol is null or not clinic_reception.owed_follower_ok(fol) then raise exception 'اختار مين من خدمة العملاء يتابع'; end if;
    select * into f from clinic_reception.owed_follow_ups where visit_id = vis.id and status = 'open' for update;
    if found then
      update clinic_reception.owed_follow_ups set amount = owed, due_on = d, follower_id = fol,
             note = coalesce(left(nullif(btrim(p_payload->>'note'), ''), 300), note), updated_at = now() where id = f.id;
      insert into clinic_reception.owed_follow_up_events(follow_up_id, kind, promised_on, note, actor_id)
        values (f.id, 'redeferred', d, left(nullif(btrim(p_payload->>'note'), ''), 300), me);
      return jsonb_build_object('id', f.id, 'due_on', d, 'amount', owed);
    end if;
    insert into clinic_reception.owed_follow_ups(workspace_id, patient_id, visit_id, amount, due_on, follower_id, note, created_by)
      values (p_workspace, vis.patient_id, vis.id, owed, d, fol, left(nullif(btrim(p_payload->>'note'), ''), 300), me) returning id into v_id;
    insert into clinic_reception.owed_follow_up_events(follow_up_id, kind, promised_on, note, actor_id)
      values (v_id, 'deferred', d, left(nullif(btrim(p_payload->>'note'), ''), 300), me);
    return jsonb_build_object('id', v_id, 'due_on', d, 'amount', owed);
  end if;

  if p_action = 'list' then
    return (with x as (
      select o.*, clinic_reception.visit_owed(o.visit_id) remaining from clinic_reception.owed_follow_ups o
       where o.workspace_id = p_workspace and o.status = 'open')
    select jsonb_build_object('today', today, 'me', me,
      'rows', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'patient_id', x.patient_id, 'patient_name', p.name, 'file_no', p.file_no,
          'phone', p.phone, 'visit_id', x.visit_id, 'visit_no', vi.visit_no, 'appointment_id', vi.appointment_id, 'amount', x.amount,
          'remaining', x.remaining, 'due_on', x.due_on, 'days', x.due_on - today, 'age_days', today - (x.created_at at time zone 'Africa/Cairo')::date,
          'follower_id', x.follower_id, 'follower_name', coalesce(nullif(a.name, ''), a.email), 'note', x.note, 'contacts', x.contacts,
          'last_contact_at', x.last_contact_at, 'last_outcome', x.last_outcome,
          'invoice_ids', coalesce((select jsonb_agg(i.id order by i.created_at, i.id) from clinic_reception.invoices i
                                    where i.visit_id = x.visit_id and clinic_reception.due(i.id) > 0 and i.package_id is null), '[]'::jsonb))
          order by x.due_on, p.name)
        from x join clinic_reception.patients p on p.id = x.patient_id join clinic_reception.visits vi on vi.id = x.visit_id
        left join public.admins a on a.id = x.follower_id
        where case sc when 'paid' then x.remaining <= 0 and x.updated_at > now() - interval '60 days'
                      when 'today' then x.remaining > 0 and x.due_on = today
                      when 'late' then x.remaining > 0 and x.due_on < today
                      when 'mine' then x.remaining > 0 and x.follower_id = me
                      else x.remaining > 0 end), '[]'::jsonb),
      'counts', (select jsonb_build_object('open', count(*) filter (where remaining > 0), 'today', count(*) filter (where remaining > 0 and due_on = today),
                   'late', count(*) filter (where remaining > 0 and due_on < today), 'mine', count(*) filter (where remaining > 0 and follower_id = me),
                   'total', coalesce(sum(remaining) filter (where remaining > 0), 0)) from x)));
  end if;

  -- contact
  select * into f from clinic_reception.owed_follow_ups where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace for update;
  if not found then raise exception 'المتابعة غير موجودة'; end if;
  oc := nullif(p_payload->>'outcome', '');
  if oc is null or oc not in ('answered', 'no_answer', 'promised') then raise exception 'اختار نتيجة التواصل'; end if;
  d := null;
  if oc = 'promised' then
    begin d := nullif(p_payload->>'promised_on', '')::date; exception when others then d := null; end;
    if d is null or d < today or d > today + 365 then raise exception 'اختار هيدفع يوم كام'; end if;
  end if;
  update clinic_reception.owed_follow_ups set contacts = contacts + 1, last_contact_at = now(), last_outcome = oc,
         due_on = coalesce(d, due_on), updated_at = now() where id = f.id;
  insert into clinic_reception.owed_follow_up_events(follow_up_id, kind, outcome, promised_on, note, actor_id)
    values (f.id, 'contact', oc, d, left(nullif(btrim(p_payload->>'note'), ''), 300), me);
  return jsonb_build_object('id', f.id, 'ok', true, 'due_on', coalesce(d, f.due_on));
end $$;
revoke all on function public.clinic_reception_owed(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_owed(uuid, text, jsonb) to authenticated;
commit;
