-- «الفلوس اتسلمت في وردية حد تاني» (owner 2026-12-17: «طيب اللي ما استلمش فلوس وبيقفل خدمة دلوقتي يعمل إيه؟ عايزين زرار إن الفلوس
-- اتسلمت في وردية حد تاني» + «موافق على الشكل والقرارات، ابدأ التنفيذ»; mockup docs/ui-references/mockups/shift-collect-owner.html
-- screens 5–7, PR #1542). Accounting design: Finance 5 (2026-12-17).
--   * CASH only (non-cash has no drawer custody: it is recorded on the presser's own shift by the normal collect with a required,
--     deduplicated reference — that path already exists and is not touched here).
--   * Nothing is ever posted into another person's drawer without her: the presser files a REQUEST against a recent reception shift
--     (last 48 h, not her own). The target cashier answers:
--       - her shift still OPEN → «أيوه استلمتها» runs the EXISTING public.clinic_reception_command 'collect' / 'collect_multi' AS HER,
--         on HER open shift (the command itself requires cashier = caller) — the same posting, receipt and allocation as «حصّل»;
--         the presser and the request id go into the payment note + audit;
--       - her shift already handed over → «أيوه» marks it 'confirmed_closed' and calls clinic_finance.cross_shift_collect_settle(request, finance shift, amount, actor, mode, note, invoice)
--         when Finance has installed it (cash-case settlement b1 / 4119 reclass b2); until then it waits in the accounts queue (b3).
--       - «لأ» (reason) → 'denied': nothing posted, the visit is due again for the presser, the accounts get a notification.
--     Pending > 24 h → the accounts queue: a finance reviewer (clinic_finance.can_review, ≠ presser) decides.
--   * Maker ≠ checker: only the target cashier confirms / denies; the accountant can never be the presser.
--   * One open request per visit. The presser's shift is never touched.
-- New: clinic_reception.cross_shift_collects, public.clinic_reception_cross_shift(ws, action, payload, token), staff_notifications
-- kind 'cross_shift_collect' (constraint extended, previous definition saved). Nothing existing is patched or removed.
-- Rollback: supabase/rollbacks/20261217600000_cross_shift_collect.rollback.sql — live dry-run: tests/cross-shift-collect-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.cross_shift_collects') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null or to_regprocedure('clinic_reception.access(uuid,text)') is null
     or to_regprocedure('clinic_reception.due(uuid)') is null or to_regclass('clinic_reception.shifts') is null
     or to_regclass('public.staff_notifications') is null then
    raise exception 'مكونات الاستقبال / الإشعارات مش موجودة'; end if;
end $$;

create table clinic_reception.cross_shift_saved_defs(name text primary key, def text not null);
alter table clinic_reception.cross_shift_saved_defs enable row level security;
revoke all on clinic_reception.cross_shift_saved_defs from public, anon, authenticated;

-- the bell gets one more kind
do $$ declare d text := (select pg_get_constraintdef(c.oid) from pg_constraint c where c.conname = 'staff_notifications_kind_check'
                           and c.conrelid = 'public.staff_notifications'::regclass);
begin
  if d is null or (length(d) - length(replace(d, '])', ''))) / 2 <> 1 then raise exception 'قيد أنواع الإشعارات اتغيّر — راجع (md5 %)', md5(coalesce(d, '')); end if;
  insert into clinic_reception.cross_shift_saved_defs values ('staff_notifications_kind_check', d);
  alter table public.staff_notifications drop constraint staff_notifications_kind_check;
  execute 'alter table public.staff_notifications add constraint staff_notifications_kind_check ' || replace(d, '])', ', ''cross_shift_collect''::text])');
end $$;

create table clinic_reception.cross_shift_collects(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  visit_id uuid not null references clinic_reception.visits(id),
  patient_id uuid not null references clinic_reception.patients(id),
  amount numeric(14,2) not null check (amount > 0),
  presser_id uuid not null references public.admins(id),
  target_shift_id uuid not null references clinic_reception.shifts(id),
  target_cashier_id uuid not null references public.admins(id),
  note text check (note is null or length(note) <= 300),
  status text not null default 'pending' check (status in ('pending','confirmed','confirmed_closed','denied','settled','refused')),
  decided_by uuid references public.admins(id),
  decided_at timestamptz,
  reason text check (reason is null or length(reason) <= 300),
  outcome jsonb,
  created_at timestamptz not null default now(),
  check (target_cashier_id <> presser_id));
create unique index cross_shift_collects_one_open on clinic_reception.cross_shift_collects(visit_id) where status in ('pending','confirmed_closed');
create index cross_shift_collects_target on clinic_reception.cross_shift_collects(target_cashier_id, status);
alter table clinic_reception.cross_shift_collects enable row level security;
revoke all on clinic_reception.cross_shift_collects from public, anon, authenticated;

create function clinic_reception.cross_shift_notify(p_to uuid, p_title text) returns void
language sql security definer set search_path = pg_catalog, public as $$
  insert into public.staff_notifications(recipient_admin_id, kind, title) values (p_to, 'cross_shift_collect', left(p_title, 200)) $$;
revoke all on function clinic_reception.cross_shift_notify(uuid, text) from public, anon, authenticated;

-- finance reviewers (the accounts): who may decide a stale / handed-over request and who gets the «لأ» alert
create function clinic_reception.cross_shift_accounts() returns setof uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select a.id from public.admins a where a.active and (a.role in ('financial_manager','accountant')
    or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('financial_manager','accountant'))) $$;
revoke all on function clinic_reception.cross_shift_accounts() from public, anon, authenticated;

-- Finance 5's settlement (b1 cash case / b2 4119 reclass; it also writes the reception payment + allocation, source 'cross_shift',
-- so 1122 is credited once). Called only after this file's own role / maker ≠ checker checks; dynamic so this file applies before it.
create function clinic_reception.cross_shift_settle(r clinic_reception.cross_shift_collects, p_actor uuid, p_mode text, p_note text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare res jsonb; fin uuid; inv uuid;
begin
  select s.finance_shift_id into fin from clinic_reception.shifts s where s.id = r.target_shift_id;
  select i.id into inv from clinic_reception.invoices i where i.visit_id = r.visit_id and clinic_reception.due(i.id) > 0 order by i.created_at limit 1;
  execute 'select clinic_finance.cross_shift_collect_settle($1, $2, $3, $4, $5, $6, $7)' into res
    using r.id, fin, r.amount, p_actor, coalesce(p_mode, 'auto'), p_note, inv;
  return coalesce(res, '{}'::jsonb);
end $$;
revoke all on function clinic_reception.cross_shift_settle(clinic_reception.cross_shift_collects, uuid, text, text) from public, anon, authenticated;

create function public.clinic_reception_cross_shift(p_workspace uuid, p_action text, p_payload jsonb default '{}', p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r clinic_reception.cross_shift_collects%rowtype; sh clinic_reception.shifts%rowtype;
  v clinic_reception.visits%rowtype; amt numeric; owed numeric; inv uuid[]; res jsonb; pt clinic_reception.patients%rowtype;
  accounts boolean; who text; a uuid;
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  p_payload := coalesce(p_payload, '{}'::jsonb);
  accounts := me in (select clinic_reception.cross_shift_accounts()) or public.has_role('super_admin') or public.has_role('general_manager');

  if p_action = 'shifts' then   -- recent reception shifts (48 h), not mine — for the picker
    perform clinic_reception.access(p_workspace, 'collect');
    return coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'cashier_id', s.cashier_id, 'cashier', ad.name, 'status', s.status,
             'opened_at', s.opened_at, 'closed_at', s.closed_at) order by s.opened_at desc)
      from clinic_reception.shifts s join public.admins ad on ad.id = s.cashier_id
     where s.workspace_id = p_workspace and s.cashier_id <> me and s.opened_at > now() - interval '48 hours'), '[]'::jsonb);
  end if;

  if p_action = 'list' then     -- what waits for me (as the target cashier), what I filed, and — for the accounts — the queue
    perform clinic_reception.access(p_workspace, 'view');
    return jsonb_build_object(
      'for_me', coalesce((select jsonb_agg(to_jsonb(x) || jsonb_build_object('presser', (select name from public.admins where id = x.presser_id),
                 'file_no', (select file_no from clinic_reception.patients where id = x.patient_id)) order by x.created_at)
                 from clinic_reception.cross_shift_collects x where x.workspace_id = p_workspace and x.target_cashier_id = me and x.status = 'pending'), '[]'::jsonb),
      'mine', coalesce((select jsonb_agg(to_jsonb(x) || jsonb_build_object('cashier', (select name from public.admins where id = x.target_cashier_id)) order by x.created_at desc)
                 from clinic_reception.cross_shift_collects x where x.workspace_id = p_workspace and x.presser_id = me and x.created_at > now() - interval '7 days'), '[]'::jsonb),
      'visits', coalesce((select jsonb_object_agg(x.visit_id, jsonb_build_object('status', x.status, 'cashier', (select name from public.admins where id = x.target_cashier_id), 'amount', x.amount))
                 from clinic_reception.cross_shift_collects x where x.workspace_id = p_workspace and x.status in ('pending','confirmed','confirmed_closed','settled')
                   and x.created_at > now() - interval '7 days'), '{}'::jsonb),
      'queue', case when accounts then coalesce((select jsonb_agg(to_jsonb(x) || jsonb_build_object('presser', (select name from public.admins where id = x.presser_id),
                 'cashier', (select name from public.admins where id = x.target_cashier_id)) order by x.created_at)
                 from clinic_reception.cross_shift_collects x where x.workspace_id = p_workspace
                  and (x.status = 'confirmed_closed' or (x.status = 'pending' and x.created_at < now() - interval '24 hours'))), '[]'::jsonb) else '[]'::jsonb end);
  end if;

  if p_action = 'request' then
    perform clinic_reception.access(p_workspace, 'collect');
    if coalesce(p_payload->>'method', 'cash') <> 'cash' then
      raise exception 'الطريقة دي مش كاش — سجّلها على ورديتك بـ«حصّل» مع رقم العملية' using hint = 'non_cash'; end if;
    select * into v from clinic_reception.visits where id = nullif(p_payload->>'visit_id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'اختار الزيارة'; end if;
    select * into sh from clinic_reception.shifts where id = nullif(p_payload->>'shift_id', '')::uuid and workspace_id = p_workspace;
    if not found or sh.opened_at < now() - interval '48 hours' then raise exception 'اختار وردية من آخر 48 ساعة'; end if;
    if sh.cashier_id = me then raise exception 'دي ورديتك إنت — دوس «حصّل» عادي'; end if;
    amt := round(coalesce(nullif(p_payload->>'amount', '')::numeric, 0), 2);
    owed := coalesce((select sum(greatest(clinic_reception.due(i.id), 0)) from clinic_reception.invoices i where i.visit_id = v.id), 0)
          + coalesce((select sum(o.price * o.quantity * (1 - o.discount / 100)) from clinic_reception.orders o where o.visit_id = v.id and o.status = 'ordered'), 0);
    if amt <= 0 or amt > round(owed, 2) then raise exception 'المبلغ لازم يكون أكبر من صفر ومش أكتر من المطلوب على الزيارة (% ج)', round(owed, 2); end if;
    if exists (select 1 from clinic_reception.cross_shift_collects where visit_id = v.id and status in ('pending','confirmed_closed')) then
      raise exception 'فيه طلب لسه مستني تأكيد على الزيارة دي'; end if;
    insert into clinic_reception.cross_shift_collects(workspace_id, visit_id, patient_id, amount, presser_id, target_shift_id, target_cashier_id, note)
      values (p_workspace, v.id, v.patient_id, amt, me, sh.id, sh.cashier_id, nullif(trim(coalesce(p_payload->>'note', '')), '')) returning * into r;
    select * into pt from clinic_reception.patients where id = v.patient_id;
    perform clinic_reception.cross_shift_notify(sh.cashier_id, 'تحصيل على ورديتك ' || amt || ' ج كاش — ملف ' || coalesce(pt.file_no, '') || ' — أكّد «أيوه استلمتها» أو «لأ»');
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'cross_shift_request', r.id, to_jsonb(r));
    return jsonb_build_object('id', r.id, 'status', r.status, 'shift_open', sh.status = 'open');
  end if;

  if p_action in ('confirm', 'deny') then
    select * into r from clinic_reception.cross_shift_collects where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'الطلب مش موجود'; end if;
    if r.target_cashier_id <> me then raise exception 'صاحبة الوردية بس هي اللي ترد' using errcode = '42501'; end if;
    if r.status <> 'pending' then return jsonb_build_object('id', r.id, 'status', r.status); end if;
    if p_action = 'deny' then
      if length(trim(coalesce(p_payload->>'reason', ''))) < 3 then raise exception 'اكتب السبب'; end if;
      update clinic_reception.cross_shift_collects set status = 'denied', decided_by = me, decided_at = now(), reason = trim(p_payload->>'reason') where id = r.id;
      perform clinic_reception.cross_shift_notify(r.presser_id, 'وردية زميلتك قالت «لأ» على ' || r.amount || ' ج — حصّلها من المريض');
      for a in select clinic_reception.cross_shift_accounts() loop
        perform clinic_reception.cross_shift_notify(a, 'تنبيه: تحصيل على وردية تانية اترفض (' || r.amount || ' ج) — راجع الوردية');
      end loop;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'cross_shift_deny', r.id, jsonb_build_object('reason', p_payload->>'reason'));
      return jsonb_build_object('id', r.id, 'status', 'denied');
    end if;
    select * into sh from clinic_reception.shifts where id = r.target_shift_id;
    if sh.status = 'open' then
      -- her own normal collect, on her own open shift (the command checks cashier = caller)
      select array_agg(i.id order by i.created_at) into inv from clinic_reception.invoices i where i.visit_id = r.visit_id and clinic_reception.due(i.id) > 0;
      res := public.clinic_reception_command(p_workspace,
        case when coalesce(array_length(inv, 1), 0) > 1 then 'collect_multi' else 'collect' end,
        jsonb_strip_nulls(jsonb_build_object('patient_id', r.patient_id, 'amount', r.amount, 'method', 'cash', 'shift_id', sh.id,
          'reference', 'وردية-' || left(r.id::text, 8),
          'invoice_id', case when coalesce(array_length(inv, 1), 0) = 1 then inv[1] end,
          'invoice_ids', case when coalesce(array_length(inv, 1), 0) > 1 then to_jsonb(inv[1:10]) end,
          'note', 'اتحصلت في ورديتي — سجّلها ' || (select name from public.admins where id = r.presser_id))),
        r.id);
      update clinic_reception.cross_shift_collects set status = 'confirmed', decided_by = me, decided_at = now(), outcome = res where id = r.id;
      perform clinic_reception.cross_shift_notify(r.presser_id, 'اتأكدت ✓ — ' || r.amount || ' ج اتسجلت على وردية زميلتك');
    else
      update clinic_reception.cross_shift_collects set status = 'confirmed_closed', decided_by = me, decided_at = now() where id = r.id;
      if to_regprocedure('clinic_finance.cross_shift_collect_settle(uuid,uuid,numeric,uuid,text,text,uuid)') is not null then
        res := clinic_reception.cross_shift_settle(r, me, 'auto', null);
        if coalesce((res->>'ok')::boolean, false) then
          update clinic_reception.cross_shift_collects set status = 'settled', outcome = res where id = r.id;
        else
          update clinic_reception.cross_shift_collects set outcome = res where id = r.id;
          for a in select clinic_reception.cross_shift_accounts() loop
            perform clinic_reception.cross_shift_notify(a, 'تحصيل اتأكد على وردية اتسلّمت (' || r.amount || ' ج.م) — محتاج قرار الحسابات');
          end loop;
        end if;
      else
        for a in select clinic_reception.cross_shift_accounts() loop
          perform clinic_reception.cross_shift_notify(a, 'تحصيل اتأكد على وردية اتسلّمت (' || r.amount || ' ج) — محتاج تسوية من الحسابات');
        end loop;
      end if;
    end if;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'cross_shift_confirm', r.id, coalesce(res, '{}'::jsonb));
    select * into r from clinic_reception.cross_shift_collects where id = r.id;
    return jsonb_build_object('id', r.id, 'status', r.status);
  end if;

  if p_action = 'decide' then   -- the accounts: a stale pending one or a confirmed one on a handed-over shift
    if not accounts then raise exception 'القرار للحسابات' using errcode = '42501'; end if;
    select * into r from clinic_reception.cross_shift_collects where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'الطلب مش موجود'; end if;
    if r.presser_id = me then raise exception 'مينفعش تقرر في طلب انت اللي قدّمته' using errcode = '42501'; end if;
    if not (r.status = 'confirmed_closed' or (r.status = 'pending' and r.created_at < now() - interval '24 hours')) then
      raise exception 'الطلب ده لسه مع صاحبة الوردية'; end if;
    if coalesce((p_payload->>'approve')::boolean, false) then
      if to_regprocedure('clinic_finance.cross_shift_collect_settle(uuid,uuid,numeric,uuid,text,text,uuid)') is null then
        raise exception 'تسوية الحسابات لسه مش متركبة — سوّيها من «تسوية فروق الخزن»'; end if;
      res := clinic_reception.cross_shift_settle(r, me, coalesce(nullif(p_payload->>'mode', ''), 'auto'), nullif(trim(coalesce(p_payload->>'note','')), ''));
      if not coalesce((res->>'ok')::boolean, false) then
        raise exception 'التسوية الأوتوماتيك مش ممكنة: % — اختار b1 أو b2 أو ارفض', coalesce(res->>'reason', '-'); end if;
      update clinic_reception.cross_shift_collects set status = 'settled', decided_by = me, decided_at = now(), outcome = res, reason = nullif(trim(coalesce(p_payload->>'note','')), '') where id = r.id;
    else
      if length(trim(coalesce(p_payload->>'note', ''))) < 3 then raise exception 'اكتب السبب'; end if;
      update clinic_reception.cross_shift_collects set status = 'refused', decided_by = me, decided_at = now(), reason = trim(p_payload->>'note') where id = r.id;
      perform clinic_reception.cross_shift_notify(r.presser_id, 'الحسابات رفضت تحصيل ' || r.amount || ' ج على وردية تانية — حصّلها من المريض');
    end if;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'cross_shift_decide', r.id, p_payload);
    select * into r from clinic_reception.cross_shift_collects where id = r.id;
    return jsonb_build_object('id', r.id, 'status', r.status);
  end if;

  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_cross_shift(uuid, text, jsonb, uuid) from public, anon, authenticated;
grant execute on function public.clinic_reception_cross_shift(uuid, text, jsonb, uuid) to authenticated;
commit;
