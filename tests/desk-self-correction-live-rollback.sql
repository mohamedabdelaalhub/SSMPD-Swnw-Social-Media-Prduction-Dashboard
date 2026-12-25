-- LIVE dry-run of 20261224140000_desk_self_correction — everything ROLLS BACK. As postgres. No names, invented amounts.
-- A throwaway cashier with a throwaway drawer, a second cashier and a throwaway finance manager (@invalid.test); every step through the RPC the screen calls.
-- ONLY AFTER CLOSING: it holds the finance day lock until its rollback (the last row prints the seconds).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.fh(o oid) returns text language sql as $f$   -- the body and who may run it
  select md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(a.grantee::text || a.privilege_type, ',' order by a.grantee::text, a.privilege_type) from aclexplode(p.proacl) a), '') from pg_proc p where p.oid = o $f$;
create temp table _before on commit drop as select p.oid, pg_temp.fh(p.oid) h, p.oid::regprocedure::text sig
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_finance', 'clinic_reception', 'public', 'ro_inner') and p.prokind = 'f' and p.proname !~ '^ro_';
create function pg_temp.rpc(p_who uuid, p_sql text, p_action text, p jsonb, p_token uuid, p_ws uuid default null) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p_action, p, p_token, p_ws;
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;

-- >>> body >>>
do $$
declare f text;
begin
  if to_regclass('clinic_finance.self_fixes') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach f in array array['clinic_finance.cash_line_guard()', 'public.clinic_review_inbox()',
      'clinic_reception.method_account(text)', 'clinic_reception.check_money_reference(uuid,text,text,text,uuid)', 'clinic_reception.due(uuid)',
      'clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)', 'clinic_finance.lock_day()', 'public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)'] loop
    if to_regprocedure(f) is null then raise exception 'ناقص: % — طبّق الملفات الأقدم الأول', f; end if;
  end loop;
end $$;

create table clinic_finance.self_fixes (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid references clinic_reception.workspaces(id),
  kind text not null check (kind in ('method', 'amount', 'expense')),
  subject_id uuid not null,                       -- the receipt, or the expense request
  request_id uuid,                                -- the correction row in clinic_reception.requests (method / amount)
  shift_id uuid references clinic_finance.shifts(id),
  amount numeric(14,2) not null check (amount > 0),
  detail jsonb not null default '{}',
  reason text not null check (length(btrim(reason)) between 5 and 300),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  token uuid not null,
  reviewed_by uuid references public.admins(id),
  reviewed_at timestamptz,
  review_note text,
  unique (created_by, token),
  check (reviewed_by is distinct from created_by));
create index self_fixes_open on clinic_finance.self_fixes(created_at) where reviewed_at is null;
create index self_fixes_subject on clinic_finance.self_fixes(subject_id);
alter table clinic_finance.self_fixes enable row level security;
revoke all on clinic_finance.self_fixes from public, anon, authenticated;

create table clinic_finance.self_fix_saved_defs (name text primary key, def text not null);
alter table clinic_finance.self_fix_saved_defs enable row level security;
revoke all on clinic_finance.self_fix_saved_defs from public, anon, authenticated;

-- the cash line a method correction may take out of a drawer: a real correction of a cash receipt, on that drawer's shift, for that amount
create function clinic_finance.method_fix_ok(p_journal uuid, p_shift uuid, p_amount numeric) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.journal j
                   join clinic_reception.requests q on q.id = j.source_id and q.workspace_id = j.workspace_id
                   join clinic_reception.payments p on p.id = q.subject_id
                   join clinic_reception.shifts rs on rs.id = p.shift_id
                  where j.id = p_journal and j.source = 'method_fix' and q.kind = 'method_fix' and q.status in ('pending', 'approved')
                    and p.method = 'cash' and rs.status = 'open' and rs.finance_shift_id = p_shift and (p_amount is null or p.amount = p_amount))
$$;
revoke all on function clinic_finance.method_fix_ok(uuid, uuid, numeric) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ anchored patches
do $$
declare x text[]; f regprocedure; d text; mv text; n int;
begin
  -- the movements body moved under wrappers more than once: find the one function that still holds the anchor
  select count(*), min(p.oid::regprocedure::text) into n, mv from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname in ('public', 'clinic_finance', 'ro_inner') and p.proname like '%shift_movements%' and position('where e.source not like ''reception\_%''' in p.prosrc) > 0;
  if n <> 1 then raise exception 'حركة الوردية: نقطة الربط موجودة % مرة', n; end if;
  foreach x slice 1 in array array[
    array['clinic_finance.cash_line_guard()', 'and e.source<>''shift_expense''',
          'and not (e.source=''reception_method_fix'' and clinic_finance.method_fix_ok(e.source_id,e.shift_id,new.credit)) and e.source<>''shift_expense'''],
    array[mv, 'where e.source not like ''reception\_%''',
          'where e.source <> ''shift_expense_undo'' and not (e.source = ''shift_expense'' and exists (select 1 from clinic_finance.entries un where un.source = ''shift_expense_undo'' and un.source_id = e.source_id)) and e.source not like ''reception\_%''']
  ] loop
    f := x[1]::regprocedure; d := pg_get_functiondef(f);
    if length(d) - length(replace(d, x[2], '')) <> length(x[2]) then raise exception 'نقطة الربط في % اتغيّرت (md5 %)', x[1], md5(d); end if;
    insert into clinic_finance.self_fix_saved_defs values (f::text, d);
    execute replace(d, x[2], x[3]);
  end loop;
end $$;

-- ------------------------------------------------------------------------------------------------ the desk
create function public.clinic_reception_self_fix(p_workspace uuid, p_action text, p_payload jsonb default '{}', p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; p jsonb := coalesce(p_payload, '{}'); why text; prev clinic_finance.self_fixes%rowtype; w clinic_reception.workspaces%rowtype;
  rs clinic_reception.shifts%rowtype; fs clinic_finance.shifts%rowtype; pay clinic_reception.payments%rowtype; pf clinic_reception.payment_proofs%rowtype;
  q clinic_finance.requests%rowtype; inv record; v_new text; ref text; v_to numeric; diff numeric; rest numeric; take numeric; alloc uuid;
  req uuid; fix uuid := gen_random_uuid(); ent uuid; entry_new uuid; acc_old text; acc_new text; dims jsonb; settled numeric := 0; det jsonb;
begin
  me := public.my_admin_id();
  if me is null or not exists (select 1 from public.admins a where a.id = me and a.active) then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  if p_action is null or p_action not in ('mine', 'method', 'amount', 'expense') then raise exception 'إجراء غير معروف'; end if;
  if p_action <> 'expense' or p_workspace is not null then
    perform clinic_reception.access(p_workspace, 'collect');
    select * into w from clinic_reception.workspaces where id = p_workspace;
    if w.mode is distinct from 'live' then raise exception 'التصليح الفوري في المساحة الفعلية بس'; end if;
  end if;

  if p_action = 'mine' then
    select s.* into fs from clinic_finance.shifts s where s.cashier_id = me and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;
    select s.* into rs from clinic_reception.shifts s where s.workspace_id = p_workspace and s.cashier_id = me and s.status = 'open' and s.finance_shift_id = fs.id limit 1;
    return jsonb_build_object('shift_id', fs.id,
      'receipts', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'receipt_no', x.receipt_no, 'method', x.method, 'amount', x.amount, 'at', x.created_at,
              'package', x.package_id is not null) order by x.created_at desc)
            from clinic_reception.payments x where rs.id is not null and x.workspace_id = p_workspace and x.created_by = me
              and (x.shift_id = rs.id or (x.shift_id is null and x.created_at >= rs.opened_at))
              and not exists (select 1 from clinic_reception.requests r where r.workspace_id = p_workspace and r.subject_id = x.id
                                and ((r.kind = 'refund' and r.status in ('pending', 'approved')) or (r.kind in ('method_fix', 'receipt_amount_fix') and r.status = 'pending')))), '[]'),
      'expenses', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'item', r.payload->>'item_label', 'amount', r.amount, 'reason', r.reason, 'at', r.created_at) order by r.created_at desc)
            from clinic_finance.requests r where r.shift_id = fs.id and r.created_by = me and r.payload->>'source' = 'shift_allowance' and r.status = 'approved'
              and coalesce(r.post_review, 'pending') = 'pending'), '[]'));
  end if;

  if p_token is null then raise exception 'ناقص مفتاح العملية'; end if;
  perform clinic_finance.lock_day();
  select * into prev from clinic_finance.self_fixes z where z.created_by = me and z.token = p_token;
  if found then
    if prev.kind <> p_action or prev.subject_id::text is distinct from p->>'id' then raise exception 'مفتاح العملية مستخدم في تصليح تاني'; end if;
    return prev.detail || jsonb_build_object('id', prev.id, 'replayed', true);
  end if;
  why := btrim(coalesce(p->>'reason', ''));
  if length(why) not between 5 and 300 then raise exception 'اكتب سبب التصليح (5 حروف على الأقل)' using hint = 'reason'; end if;

  if p_action = 'expense' then
    select * into q from clinic_finance.requests r where r.id = nullif(p->>'id', '')::uuid and r.payload->>'source' = 'shift_allowance' for update;
    if not found or q.created_by <> me then raise exception 'اختار مصروف سجّلته بنفسك' using errcode = '42501'; end if;
    select * into fs from clinic_finance.shifts s where s.id = q.shift_id for update;
    if fs.cashier_id <> me or fs.status <> 'open' or fs.ended_at is not null then
      raise exception 'الوردية اتسلّمت — التصليح بعد التسليم من الحسابات' using hint = 'shift_over'; end if;
    if q.status <> 'approved' then raise exception 'المصروف ده مش متسجل كفلوس خرجت (ملغي أو مستني موافقة)'; end if;
    if coalesce(q.post_review, 'pending') <> 'pending' then raise exception 'الحسابات راجعت المصروف ده خلاص — كلّمهم' using hint = 'reviewed'; end if;
    select e.id into ent from clinic_finance.entries e where e.source = 'shift_expense' and e.source_id = q.id;
    if ent is null then raise exception 'قيد المصروف مش موجود — كلّم الحسابات'; end if;
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
      values ('shift_expense_undo', q.id, left('إلغاء مصروف اتسجل غلط — ' || coalesce(q.payload->>'item_label', ''), 300), q.shift_id, me) returning id into entry_new;
    insert into clinic_finance.lines(entry_id, account, debit, credit)
      select entry_new, l.account, l.credit, l.debit from clinic_finance.lines l where l.entry_id = ent order by l.credit desc;
    det := jsonb_build_object('item', q.payload->>'item_label', 'expense_reason', q.reason, 'amount', q.amount);
    update clinic_finance.requests set status = 'rejected', post_review = null, review_note = left('اتلغى من اللي سجّله — ' || why, 300),
           payload = payload || jsonb_build_object('undone', jsonb_build_object('by', me, 'at', now(), 'reason', why)) where id = q.id;
    insert into clinic_finance.self_fixes(id, workspace_id, kind, subject_id, shift_id, amount, detail, reason, created_by, token)
      values (fix, p_workspace, 'expense', q.id, q.shift_id, q.amount, det, why, me, p_token);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'self_fix_expense', q.id, det || jsonb_build_object('fix', fix, 'reason', why));
    return det || jsonb_build_object('id', fix);
  end if;

  -- a receipt of mine, in my shift that is still open
  select * into pay from clinic_reception.payments x where x.id = nullif(p->>'id', '')::uuid and x.workspace_id = p_workspace for update;
  if not found or pay.created_by <> me then raise exception 'اختار إيصال انت اللي حصّلته' using errcode = '42501'; end if;
  select * into rs from clinic_reception.shifts s where s.workspace_id = p_workspace and s.cashier_id = me and s.status = 'open'
     and (s.id = pay.shift_id or (pay.shift_id is null and s.opened_at <= pay.created_at)) order by s.opened_at desc limit 1 for update;
  if found then select * into fs from clinic_finance.shifts s where s.id = rs.finance_shift_id for update; end if;
  if rs.id is null or fs.id is null or fs.status <> 'open' or fs.ended_at is not null then
    raise exception 'الوردية اتسلّمت — التصليح بعد التسليم من الحسابات' using hint = 'shift_over'; end if;

  if p_action = 'method' then
    v_new := p->>'method'; ref := btrim(coalesce(p->>'reference', '')); acc_old := clinic_reception.method_account(pay.method); acc_new := clinic_reception.method_account(v_new);
    if acc_new is null or v_new = pay.method then raise exception 'اختار طريقة الدفع الصحيحة (مختلفة عن المسجلة)'; end if;
    if v_new = 'cash' then ref := 'كاش من الدرج — ' || coalesce(pay.receipt_no, pay.id::text);
    else
      if length(ref) < 3 then raise exception 'اكتب رقم العملية من إيصال الماكينة أو رسالة التحويل' using hint = 'reference'; end if;
      select * into pf from clinic_reception.payment_proofs x where x.workspace_id = p_workspace and x.admin_id = me and x.reference = ref and x.payment_id is null
         and x.created_at > now() - interval '12 hours' order by x.created_at desc limit 1 for update;
      if not found then raise exception 'ارفع صورة إيصال الماكينة أو التحويل الأول' using hint = 'proof'; end if;
    end if;
    perform clinic_reception.check_money_reference(p_workspace, v_new, ref, 'in', pay.id);
    -- an InstaPay / transfer receipt carries no drawer; cash and card do
    if pay.shift_id is null and v_new in ('cash', 'pos') then update clinic_reception.payments set shift_id = rs.id where id = pay.id; pay.shift_id := rs.id; end if;
    insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, status, created_by, review_note)
      values (p_workspace, 'method_fix', pay.id, pay.amount, jsonb_build_object('method', v_new, 'reference', ref, 'self_fix', true), why, coalesce(pay.receipt_no, 'إيصال'), 'approved', me,
              'تصليح فوري من اللي حصّل — للمراجعة بعده') returning id into req;
    dims := jsonb_build_object('patient_id', pay.patient_id, 'payment_id', pay.id, 'request_id', req, 'shift_id', pay.shift_id, 'method_from', pay.method, 'method_to', v_new);
    if acc_new <> acc_old then
      perform clinic_reception.post(p_workspace, 'method_fix', req, 'تصحيح طريقة السداد لإيصال تحصيل', acc_new, acc_old, pay.amount, dims);
    end if;
    update clinic_reception.payments set method = v_new, reference = ref, proof_path = coalesce(pf.path, proof_path) where id = pay.id;
    if pf.id is not null then update clinic_reception.payment_proofs set payment_id = pay.id where id = pf.id; end if;
    det := jsonb_build_object('receipt_no', pay.receipt_no, 'method_from', pay.method, 'method_to', v_new, 'amount', pay.amount, 'proof', pf.path);
    diff := pay.amount;
  else
    if coalesce(p->>'amount', '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then raise exception 'اكتب المبلغ اللي المريض دفعه فعلاً' using hint = 'amount'; end if;
    v_to := (p->>'amount')::numeric; diff := v_to - pay.amount;
    if diff < 0 then raise exception 'تقليل مبلغ إيصال محتاج موافقة الحسابات' using hint = 'needs_approval'; end if;
    insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, status, created_by, review_note)
      values (p_workspace, 'receipt_amount_fix', pay.id, diff, jsonb_build_object('amount_to', v_to::text, 'remaining', 'due', 'self_fix', true), why, coalesce(pay.receipt_no, 'إيصال'), 'approved', me,
              'تصليح فوري من اللي حصّل — للمراجعة بعده') returning id into req;
    acc_old := clinic_reception.method_account(pay.method); rest := diff;
    dims := jsonb_build_object('patient_id', pay.patient_id, 'payment_id', pay.id, 'request_id', req, 'shift_id', case when pay.method in ('cash', 'pos') then pay.shift_id end,
      'amount_from', pay.amount, 'amount_to', v_to, 'receipt_no', pay.receipt_no, 'method', pay.method);
    for inv in select i.id, i.patient_id, clinic_reception.due(i.id) due from clinic_reception.invoices i
                where i.workspace_id = p_workspace and i.package_id is null
                  and i.id in (select a.invoice_id from clinic_reception.allocations a where a.payment_id = pay.id and a.source = 'payment') order by i.created_at, i.id for update of i loop
      exit when rest <= 0;
      take := least(rest, inv.due);
      if take > 0 then
        insert into clinic_reception.allocations(workspace_id, invoice_id, payment_id, source, amount) values (p_workspace, inv.id, pay.id, 'payment', take) returning id into alloc;
        perform clinic_reception.post(p_workspace, 'receipt_amount_fix_due', alloc, 'تصحيح مبلغ إيصال — باقي الزيارة اتدفع', acc_old, '1122', take,
          dims || jsonb_build_object('invoice_id', inv.id, 'patient_id', inv.patient_id));
        rest := rest - take; settled := settled + take;
      end if;
    end loop;
    if rest > 0 then
      perform clinic_reception.post(p_workspace, 'receipt_amount_fix', req, 'تصحيح مبلغ إيصال — المريض دفع أكتر من المكتوب (رصيد للمريض)', acc_old, '2150', rest, dims);
    end if;
    update clinic_reception.payments set amount = v_to, credit_amount = credit_amount + rest where id = pay.id;
    det := jsonb_build_object('receipt_no', pay.receipt_no, 'method', pay.method, 'amount_from', pay.amount, 'amount_to', v_to, 'settled', settled, 'credit', rest);
  end if;
  insert into clinic_finance.self_fixes(id, workspace_id, kind, subject_id, request_id, shift_id, amount, detail, reason, created_by, token)
    values (fix, p_workspace, p_action, pay.id, req, fs.id, diff, det, why, me, p_token);
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, me, 'self_fix_' || p_action, pay.id, det || jsonb_build_object('fix', fix, 'request', req, 'reason', why));
  return det || jsonb_build_object('id', fix);
end $$;
revoke all on function public.clinic_reception_self_fix(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_self_fix(uuid, text, jsonb, uuid) to authenticated;

-- ------------------------------------------------------------------------------------------------ the accounts: «راجعت» after the fact
create function public.clinic_finance_self_fix_review(p_id uuid, p_note text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); x clinic_finance.self_fixes%rowtype;
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  if not (public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin') or coalesce(clinic_finance.allowed('review'), false)) then
    raise exception 'المراجعة للحسابات فقط' using errcode = '42501'; end if;
  select * into x from clinic_finance.self_fixes z where z.id = p_id for update;
  if not found then raise exception 'التصليح غير موجود'; end if;
  if x.created_by = me then raise exception 'لا يراجع الموظف تصليحه' using errcode = '42501'; end if;
  if x.reviewed_at is null then
    update clinic_finance.self_fixes set reviewed_by = me, reviewed_at = now(), review_note = left(nullif(btrim(coalesce(p_note, '')), ''), 300) where id = x.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'self_fix_reviewed', x.id, jsonb_build_object('kind', x.kind, 'subject', x.subject_id, 'note', p_note));
  end if;
  return jsonb_build_object('status', 'reviewed', 'id', x.id);
end $$;
revoke all on function public.clinic_finance_self_fix_review(uuid, text) from public, anon;
grant execute on function public.clinic_finance_self_fix_review(uuid, text) to authenticated;

alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_self_fix;
revoke all on function clinic_finance.review_inbox_before_self_fix() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- self_fix wrapper
declare r jsonb := clinic_finance.review_inbox_before_self_fix(); me uuid := public.my_admin_id(); x jsonb; n int; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin
    if not (public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin') or coalesce(clinic_finance.allowed('review'), false)) then return r; end if;
    select coalesce(jsonb_agg(jsonb_build_object('source', 'self_fix', 'kind', 'self_fix', 'fix', z.kind, 'id', z.id, 'amount', z.amount, 'detail', z.detail, 'reason', z.reason,
             'at', z.created_at, 'shift_id', z.shift_id, 'by', a.name, 'mine', z.created_by = me, 'late', (z.created_at at time zone 'Africa/Cairo')::date < today,
             'actions', '["reviewed"]'::jsonb, 'note_required', false, 'rpc', 'clinic_finance_self_fix_review', 'action', 'reviewed') order by z.created_at), '[]'::jsonb)
      into x from clinic_finance.self_fixes z join public.admins a on a.id = z.created_by where z.reviewed_at is null;
    if jsonb_array_length(x) = 0 then return r; end if;
    select count(*) into n from jsonb_array_elements(x) e where not (e->>'mine')::boolean;
    r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || x);
    r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
    r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  exception when others then null;
  end;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- system-supervisor write wall: the new tables get the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

insert into _r(step, ok, detail) select '1 only the drawer guard and the shift movements changed; the inbox is wrapped',
    (select count(*) from _before b join pg_proc p on p.oid = b.oid where pg_temp.fh(p.oid) <> b.h and p.proname not like 'review_inbox_before_self_fix') = 2
    and position('self_fix wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) > 0,
    (select string_agg(b.sig, ', ') from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h);

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; ws uuid; br uuid; main uuid; who uuid[] := '{}'; reg uuid := gen_random_uuid(); u uuid; us uuid[] := '{}'; g uuid; i int; acct text; s1 uuid; r1 uuid;
  svc uuid; prov uuid; pt uuid; ap uuid; vi uuid; inv1 uuid; inv2 uuid; pay1 uuid; pay2 uuid; exp1 uuid; tok uuid := gen_random_uuid(); fix1 uuid; v jsonb; w jsonb; x jsonb; y jsonb; ev text; n int; m int; c numeric;
  shift_ constant text := 'select to_jsonb(public.clinic_booking_shift($1, $2, $3)) where $4 is null';
  desk constant text := 'select to_jsonb(public.clinic_reception_command($4, $1, $2, $3))';
  spend constant text := 'select public.clinic_finance_shift_expense($1, $2) where $3 is null and $4 is null';
  fixc constant text := 'select public.clinic_reception_self_fix($4, $1, $2, $3)';
  proof constant text := 'select public.clinic_reception_payment_proof($4, $1, $2->>''path'') where $3 is null';
  revw constant text := 'select public.clinic_finance_self_fix_review(($2->>''id'')::uuid, $1) where $3 is null and $4 is null';
  inbox constant text := 'select public.clinic_review_inbox() where $1 is null and $2 is null and $3 is null and $4 is null';
begin
begin
  select id, clinic_finance.ws_branch(id) into ws, br from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into main from clinic_finance.registers where treasury_kind = 'main' and branch_id = br order by created_at limit 1;
  for i in 1..3 loop
    u := gen_random_uuid(); us := us || u;
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'dsc-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'dsc-' || left(u::text, 8) || '@invalid.test', 'تجربة تصليح ' || i || ' (rollback)', (array['reception', 'financial_manager', 'reception'])[i], true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i <> 2 then array['view', 'book', 'execute', 'collect'] else array['view'] end) on conflict do nothing;
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (who[2], 'accounting', true, true, true, false) on conflict do nothing;
  insert into public.admin_active_branch(admin_id, branch_id) values (who[2], br) on conflict (admin_id) do update set branch_id = excluded.branch_id;
  at := 'drawer';
  loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts z where z.code = acct); end loop;
  insert into clinic_finance.accounts(code, name, kind) values (acct, 'DSC dry-run (rollback)', 'asset');
  insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
    values (reg, 'DSC dry-run (rollback) ' || reg, 0, who[2], 'collection', acct, who[1], main, br);
  v := pg_temp.rpc(who[1], shift_, 'open', jsonb_build_object('register_id', reg), gen_random_uuid()); if v ? 'error' then raise exception 'open: %', v->>'error'; end if;
  perform clinic_reception.sync_native_links(ws);
  select id into s1 from clinic_finance.shifts where register_id = reg; select id into r1 from clinic_reception.shifts where finance_shift_id = s1;
  at := 'cash';
  select s.id into svc from clinic_reception.services s where s.workspace_id = ws and s.active order by s.id limit 1;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws, 'تجربة (rollback)', 'تجربة', 'تجربة') returning id into prov;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DSC-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', who[1]) returning id into pt;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (ws, pt, prov, svc, now() - interval '30 days', now() - interval '30 days' + interval '10 minutes', 'completed', who[1]) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, ap, pt, 'open', who[1], now()) returning id into vi;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (ws, pt, vi, 'service', 600, 'تجربة — يتلغي') returning id into inv1;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (ws, pt, vi, 'service', 300, 'تجربة — يتلغي') returning id into inv2;
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', pt, 'invoice_id', inv1, 'method', 'cash', 'amount', '60', 'reference', 'DSC-1', 'shift_id', r1), gen_random_uuid(), ws);
  if v ? 'error' then raise exception 'collect 1: %', v->>'error'; end if; pay1 := (v->>'id')::uuid;
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', pt, 'invoice_id', inv2, 'method', 'cash', 'amount', '300', 'reference', 'DSC-2', 'shift_id', r1), gen_random_uuid(), ws);
  if v ? 'error' then raise exception 'collect 2: %', v->>'error'; end if; pay2 := (v->>'id')::uuid;

  at := '2 amount up';
  v := pg_temp.rpc(who[1], fixc, 'amount', jsonb_build_object('id', pay1, 'amount', '650', 'reason', 'كتبت 60 بدل 650'), tok, ws);
  w := pg_temp.rpc(who[1], fixc, 'amount', jsonb_build_object('id', pay1, 'amount', '650', 'reason', 'كتبت 60 بدل 650'), tok, ws);
  c := clinic_finance.shift_cash(s1); fix1 := (v->>'id')::uuid;
  res := res || jsonb_build_array(jsonb_build_array('2 receipt 60 → 650 at once: the visit is paid, 50 credit, drawer 950; pressed twice = once',
    not v ? 'error' and coalesce((w->>'replayed')::boolean, false) and c = 950 and clinic_reception.due(inv1) = 0
    and (select p.amount = 650 and p.credit_amount = 50 from clinic_reception.payments p where p.id = pay1), concat_ws(' / ', v->>'error', w->>'error', c, clinic_reception.due(inv1))));
  at := '3 refusals';
  v := pg_temp.rpc(who[1], fixc, 'amount', jsonb_build_object('id', pay1, 'amount', '10', 'reason', 'تجربة تقليل'), gen_random_uuid(), ws);
  w := pg_temp.rpc(who[3], fixc, 'amount', jsonb_build_object('id', pay1, 'amount', '700', 'reason', 'إيصال زميل'), gen_random_uuid(), ws);
  x := pg_temp.rpc(who[1], fixc, 'amount', jsonb_build_object('id', pay1, 'amount', '700', 'reason', ''), gen_random_uuid(), ws);
  y := pg_temp.rpc(who[1], fixc, 'method', jsonb_build_object('id', pay2, 'method', 'instapay', 'reference', 'DSC-IP-1', 'reason', 'المريض حوّل إنستا'), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('3 refused: lowering, a colleague''s receipt, no reason, InstaPay without the photo',
    v->>'hint' = 'needs_approval' and w ? 'error' and x->>'hint' = 'reason' and y->>'hint' = 'proof' and clinic_finance.shift_cash(s1) = 950, concat_ws(' / ', v->>'error', w->>'error', x->>'error', y->>'error')));
  at := '4 method';
  v := pg_temp.rpc(who[1], proof, 'DSC-IP-1', jsonb_build_object('path', ws::text || '/' || who[1]::text || '/dsc-dry-run.jpg'), null, ws); if v ? 'error' then raise exception 'proof: %', v->>'error'; end if;
  v := pg_temp.rpc(who[1], fixc, 'method', jsonb_build_object('id', pay2, 'method', 'instapay', 'reference', 'DSC-IP-1', 'reason', 'المريض حوّل إنستا'), gen_random_uuid(), ws);
  c := clinic_finance.shift_cash(s1);
  w := pg_temp.rpc(who[1], fixc, 'method', jsonb_build_object('id', pay2, 'method', 'cash', 'reason', 'رجعت لقيته كاش'), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('4 cash → InstaPay with the photo: drawer 650; back to cash: 950', not v ? 'error' and not w ? 'error' and c = 650 and clinic_finance.shift_cash(s1) = 950, concat_ws(' / ', v->>'error', w->>'error', c, clinic_finance.shift_cash(s1))));
  at := '5 expense';
  ev := us[1]::text || '/dsc-dry-run.jpg'; insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', ev);
  v := pg_temp.rpc(who[1], spend, 'spend', jsonb_build_object('shift_id', s1, 'item', 'cleaning', 'amount', '200', 'reason', 'تجربة مصروف', 'receipt_path', ev, 'token', gen_random_uuid()), null);
  if v ? 'error' then raise exception 'spend: %', v->>'error'; end if; exp1 := (v->>'id')::uuid; c := clinic_finance.shift_cash(s1);
  w := pg_temp.rpc(who[1], fixc, 'expense', jsonb_build_object('id', exp1, 'reason', 'اتسجل مرتين'), gen_random_uuid(), ws);
  x := pg_temp.rpc(who[1], fixc, 'expense', jsonb_build_object('id', exp1, 'reason', 'اتسجل مرتين'), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('5 an expense undone: 200 back in the drawer''s book and in the shift''s allowance; not twice', c = 750 and not w ? 'error' and x ? 'error' and clinic_finance.shift_cash(s1) = 950
    and clinic_finance.shift_expense_spent(s1) = 0, concat_ws(' / ', c, w->>'error', x->>'error')));
  at := '6 review';
  v := pg_temp.rpc(who[2], inbox, null, null, null); select count(*), count(*) filter (where e->>'id' = fix1::text) into n, m from jsonb_array_elements(v->'requests') e where e->>'source' = 'self_fix' and e->>'shift_id' = s1::text;
  w := pg_temp.rpc(who[1], revw, 'راجعت', jsonb_build_object('id', fix1), null); x := pg_temp.rpc(who[2], revw, 'راجعت', jsonb_build_object('id', fix1), null);
  y := pg_temp.rpc(who[2], inbox, null, null, null);
  res := res || jsonb_build_array(jsonb_build_array('6 the finance manager sees the four corrections; the cashier cannot review his own; reviewed → gone from the list',
    n = 4 and m = 1 and w ? 'error' and x->>'status' = 'reviewed' and not exists (select 1 from jsonb_array_elements(y->'requests') e where e->>'id' = fix1::text), concat_ws(' / ', v->>'error', n, w->>'error', x->>'error')));
  at := '7 handed over';
  update clinic_finance.shifts set ended_at = now() where id = s1;
  v := pg_temp.rpc(who[1], fixc, 'amount', jsonb_build_object('id', pay2, 'amount', '400', 'reason', 'بعد التسليم'), gen_random_uuid(), ws);
  select count(*) into n from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.created_by = any(who) group by 1 having sum(l.debit) <> sum(l.credit)) z;
  res := res || jsonb_build_array(jsonb_build_array('7 after the shift ended → refused; every entry balances', v->>'hint' = 'shift_over' and n = 0, concat_ws(' / ', v->>'error', n, 'took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s')));
  update clinic_finance.self_fixes set reviewed_by = who[2], reviewed_at = now() where created_by = who[1];
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z.x->>0, coalesce((z.x->>1)::boolean, false), z.x->>2 from jsonb_array_elements(res) with ordinality z(x, o) order by o;
end $$;

-- >>> rollback >>>
do $$
declare s record; d text;
begin
  if to_regclass('clinic_finance.self_fixes') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.self_fixes where reviewed_at is null) then raise exception 'فيه تصليحات لسه ما اتراجعتش — راجعها الأول'; end if;
  if position('self_fix wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = 0 then
    raise exception 'فيه ملف أحدث فوق «للمراجعة النهاردة» — ارجع عنه الأول'; end if;
  if (select count(*) from clinic_finance.self_fix_saved_defs) <> 2 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for s in select * from clinic_finance.self_fix_saved_defs loop
    d := pg_get_functiondef(s.name::regprocedure);
    d := replace(d, 'and not (e.source=''reception_method_fix'' and clinic_finance.method_fix_ok(e.source_id,e.shift_id,new.credit)) and e.source<>''shift_expense''', 'and e.source<>''shift_expense''');
    d := replace(d, 'where e.source <> ''shift_expense_undo'' and not (e.source = ''shift_expense'' and exists (select 1 from clinic_finance.entries un where un.source = ''shift_expense_undo'' and un.source_id = e.source_id)) and e.source not like ''reception\_%''', 'where e.source not like ''reception\_%''');
    if d is distinct from s.def then raise exception '% اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', s.name; end if;
    execute s.def;
  end loop;
  drop function public.clinic_review_inbox();
  alter function clinic_finance.review_inbox_before_self_fix() rename to clinic_review_inbox;
  alter function clinic_finance.clinic_review_inbox() set schema public;
  revoke all on function public.clinic_review_inbox() from public, anon;
  grant execute on function public.clinic_review_inbox() to authenticated;
  drop function public.clinic_finance_self_fix_review(uuid, text);
  drop function public.clinic_reception_self_fix(uuid, text, jsonb, uuid);
  drop function clinic_finance.method_fix_ok(uuid, uuid, numeric);
  drop table clinic_finance.self_fixes;
  drop table clinic_finance.self_fix_saved_defs;
end $$;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '8 the rollback file puts every function back',
  not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h), null;
select step, ok, detail from _r order by n;
rollback;
