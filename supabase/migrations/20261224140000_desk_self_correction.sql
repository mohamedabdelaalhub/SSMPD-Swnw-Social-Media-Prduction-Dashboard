-- «الموظف يصلّح غلطته بنفسه» (owner 2026-12-24, relayed by the main chat): a desk employee corrects his OWN mistake in his OWN open shift, at once,
-- with a written reason and no approval; the financial manager reviews afterwards. Approval stays for: money that goes out after a performed
-- service, lowering a collected amount, and anything after the shift was handed over — none of those paths is touched.
-- New: public.clinic_reception_self_fix(workspace, action, payload, token)
--   'mine'     what I may correct now: my receipts and my shift expenses of my open shift
--   'method'   a receipt's payment method. To a non-cash method the photo of the machine slip / transfer is required (the same
--              payment_proofs row a collection needs), otherwise it is refused.
--   'amount'   the receipt says LESS than the patient paid → raise it. The extra first settles what is still due on the invoices this receipt
--              already pays, the rest is the patient's credit. Lowering is refused (the accounts approve that).
--   'expense'  undo a shift expense that was entered by mistake: the money goes back into the drawer's book with a reversing entry.
-- Every correction = one row in clinic_finance.self_fixes + audit + «للمراجعة النهاردة» (source 'self_fix') until somebody else presses «راجعت»
--   (public.clinic_finance_self_fix_review). reviewed_by on the underlying request stays empty: nobody is named as an approver.
-- Existing bodies changed (each old one is saved in clinic_finance.self_fix_saved_defs):
--   clinic_finance.cash_line_guard          one more door: source 'reception_method_fix' of a real method correction, same shift and amount.
--                                           Without it a cash → card correction was refused on a collection drawer even after approval.
--   the body of clinic_finance_shift_movements  an undone expense and its reversal are both left out of «money out»
--   public.clinic_review_inbox              wrapper by rename (old → clinic_finance.review_inbox_before_self_fix)
-- Unchanged on purpose: clinic_reception.correction_role_gate — a reception-only login still cannot FILE these requests (status 'pending').
-- Rollback: supabase/rollbacks/20261224140000_desk_self_correction.rollback.sql — Live dry-run: tests/desk-self-correction-live-rollback.sql
begin;
set local lock_timeout = '5s';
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
notify pgrst, 'reload schema';
commit;
