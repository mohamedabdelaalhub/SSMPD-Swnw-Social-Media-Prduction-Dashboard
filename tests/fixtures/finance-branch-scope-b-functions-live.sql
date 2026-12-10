CREATE OR REPLACE FUNCTION clinic_finance.account_statement_before_details(p_code text, p_from date, p_to date, p_children boolean DEFAULT true, p_register uuid DEFAULT NULL::uuid, p_offset integer DEFAULT 0, p_limit integer DEFAULT 200, p_asof bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare result jsonb;v_code text:=p_code;cutoff bigint;begin
 perform clinic_finance.require_access('review');
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>3660 or p_offset<0 or p_limit<1 or p_limit>500 then raise exception 'راجع الفترة ورقم الصفحة';end if;
 if p_register is not null then select account_code into v_code from clinic_finance.registers where id=p_register;if not found or v_code is null then raise exception 'الخزينة غير مربوطة بحساب';end if;end if;
 if v_code is null or not exists(select 1 from clinic_finance.accounts where code=v_code) then raise exception 'اختر حسابًا موجودًا';end if;
 select coalesce(max(event_no),0) into cutoff from clinic_finance.entries;cutoff:=least(cutoff,coalesce(p_asof,cutoff));if cutoff<0 then raise exception 'نسخة الكشف غير صالحة';end if;
 with recursive codes(code) as (
 select v_code union select c.code from clinic_finance.account_config c join codes a on c.parent_code=a.code where p_children and p_register is null
 ), opening as (
 select coalesce(sum(l.debit-l.credit),0) amount from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where l.account in(select code from codes) and e.business_date<p_from and e.event_no<=cutoff
 ), movements as (
 select e.id entry_id,e.source_id,e.source,e.event_no,e.business_date,e.description,e.created_by,e.created_at,e.shift_id,l.account,sum(l.debit) debit,sum(l.credit) credit
 from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where l.account in(select code from codes) and e.business_date between p_from and p_to and e.event_no<=cutoff
 group by e.id,l.account
 ), ordered as (
 select m.*,row_number() over(order by business_date,event_no,entry_id,account) serial,
 (select amount from opening)+sum(debit-credit) over(order by business_date,event_no,entry_id,account rows unbounded preceding) balance from movements m
 ), page as (
 select o.*,a.name account_name,ad.name actor_name,r.name register_name,
 coalesce(v.reference,dp.reference,py.reference,inv.reference,req.evidence,mb.reference,tt.reference,o.description) reference,
 coalesce(dp.gross,v.gross) gross,coalesce(dp.withheld,v.withheld) withheld,v.branch,coalesce(v.recipient,dp.doctor_key) recipient,
 coalesce((select string_agg(distinct ac.code||' — '||ac.name,'، ') from clinic_finance.lines z join clinic_finance.accounts ac on ac.code=z.account where z.entry_id=o.entry_id and z.account<>o.account),'') counterpart
 from ordered o join clinic_finance.accounts a on a.code=o.account left join public.admins ad on ad.id=o.created_by
 left join clinic_finance.shifts s on s.id=o.shift_id left join clinic_finance.registers r on r.id=s.register_id
 left join clinic_finance.cash_vouchers v on v.id=o.source_id and o.source in('cash_voucher','cash_voucher_withholding')
 left join clinic_finance.doctor_payouts dp on dp.id=o.source_id and o.source in('doctor_payment','doctor_withholding')
 left join clinic_finance.payments py on py.id=o.source_id and o.source='collection'
 left join clinic_finance.invoices inv on inv.id=o.source_id and o.source='invoice'
 left join clinic_finance.requests req on req.id=o.source_id
 left join clinic_finance.manual_batches mb on mb.id=o.source_id
 left join clinic_finance.treasury_transfers tt on tt.id=o.source_id
 order by o.serial limit p_limit offset p_offset
 )
 select jsonb_build_object('code',v_code,'name',(select name from clinic_finance.accounts where code=v_code),'kind',(select kind from clinic_finance.accounts where code=v_code),'register_id',p_register,'register_name',(select name from clinic_finance.registers where id=p_register),'from',p_from,'to',p_to,'asof',cutoff,'offset',p_offset,'count',(select count(*) from movements),'opening',(select amount from opening),'debit',(select coalesce(sum(debit),0) from movements),'credit',(select coalesce(sum(credit),0) from movements),'closing',(select amount from opening)+(select coalesce(sum(debit-credit),0) from movements),'rows',coalesce((select jsonb_agg(to_jsonb(page) order by serial) from page),'[]')) into result;
 return result;
end $function$
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_account_statement(p_code text, p_from date, p_to date, p_children boolean DEFAULT true, p_register uuid DEFAULT NULL::uuid, p_offset integer DEFAULT 0, p_limit integer DEFAULT 200, p_asof bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare r jsonb; nc jsonb;
begin
  r := clinic_finance.account_statement_before_details(p_code, p_from, p_to, p_children, p_register, p_offset, p_limit, p_asof);   -- access check first
  if public.money_scope() <> 'all' or jsonb_typeof(r) <> 'object' then return r; end if;
  r := jsonb_set(r, '{rows}', coalesce((select jsonb_agg(x || coalesce(clinic_finance.statement_entry_details(nullif(x ->> 'entry_id', '')::uuid), '{}'::jsonb) order by n)
                                         from jsonb_array_elements(coalesce(r -> 'rows', '[]'::jsonb)) with ordinality t(x, n)), '[]'::jsonb));
  if p_register is not null then
    with p as (
      select p.id, p.method, p.amount, p.reference, p.created_at, rp.name patient_name,
             (select string_agg(distinct d ->> 'doctor_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) doctor_names,
             (select string_agg(distinct d ->> 'service_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) service_names
        from clinic_reception.payments p
        join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
        join clinic_reception.shifts rs on rs.id = p.shift_id
        join clinic_finance.shifts fs on fs.id = rs.finance_shift_id
        join clinic_reception.patients rp on rp.id = p.patient_id
       where fs.register_id = p_register and p.method <> 'cash'
         and (p.created_at at time zone 'Africa/Cairo')::date between p_from and p_to)
    select jsonb_build_object(
      'rows', coalesce((select jsonb_agg(jsonb_build_object('created_at', p.created_at, 'payment_method', p.method, 'patient_name', p.patient_name,
                 'doctor_names', p.doctor_names, 'service_names', p.service_names, 'amount', p.amount, 'reference', p.reference) order by p.created_at, p.id)
               from (select * from p order by created_at, id limit 2000) p), '[]'::jsonb),
      'totals', coalesce((select jsonb_object_agg(method, total) from (select method, sum(amount) total from p group by method) t), '{}'::jsonb),
      'total', coalesce((select sum(amount) from p), 0),
      'count', (select count(*) from p))
      into nc;
    r := r || jsonb_build_object('noncash', nc);
  end if;
  return r;
end $function$
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_cash_vouchers(p_from date, p_to date, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$begin
 perform clinic_finance.require_access('view');if p_from is null or p_to is null or p_to<p_from or p_offset<0 then raise exception 'راجع الفترة';end if;
 return coalesce((select jsonb_agg(to_jsonb(x)) from(select v.*,a.name account_name,s.register_id,r.name register_name,ad.name creator_name,rev.name reviewer_name from clinic_finance.cash_vouchers v join clinic_finance.accounts a on a.code=v.account join clinic_finance.shifts s on s.id=v.shift_id join clinic_finance.registers r on r.id=s.register_id left join public.admins ad on ad.id=v.created_by left join public.admins rev on rev.id=v.reviewed_by where (clinic_finance.allowed('review') or v.created_by=public.my_admin_id()) and (v.created_at at time zone 'Africa/Cairo')::date between p_from and p_to order by v.created_at desc,v.id limit 200 offset p_offset)x),'[]');
end $function$
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_entry_origin(p_entry uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;begin
 perform clinic_finance.require_books();
 select to_jsonb(c)||jsonb_build_object('register_name',r.name,'account_name',a.name,'creator_name',ad.name,'reviewer_name',rev.name) into v from clinic_finance.entries e join clinic_finance.cash_vouchers c on c.id=e.source_id join clinic_finance.accounts a on a.code=c.account join clinic_finance.shifts s on s.id=c.shift_id join clinic_finance.registers r on r.id=s.register_id left join public.admins ad on ad.id=c.created_by left join public.admins rev on rev.id=c.reviewed_by where e.id=p_entry and e.source in('cash_voucher','cash_voucher_withholding');
 if v is not null then return jsonb_build_object('entry_id',p_entry,'reference',v->>'reference','section','requests','note','سند حساب معتمد','voucher',v);end if;
 return clinic_finance.statement_origin_base(p_entry);
end $function$
-- ---
CREATE OR REPLACE FUNCTION clinic_finance.statement_origin_base(p_entry uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare e clinic_finance.entries%rowtype;section text;reference text;
begin perform clinic_finance.require_books();select * into e from clinic_finance.entries where id=p_entry;if not found then raise exception 'القيد غير موجود';end if;
 section:=case when e.source like 'manual_%' then 'manual' when e.source like 'reception_%' then 'reception_services' when e.source in ('invoice','stock_revenue','stock_cost') then 'invoices' when e.source='collection' then 'payments' when e.source like 'doctor_%' then 'doctors' when e.source like 'insurance_%' then 'insurance' when e.source like 'advance_%' then 'advances' when e.source like 'pos_%' then 'bank' when e.source like 'payroll_%' or e.source in ('business_payroll','business_salary_payment','business_advance','business_statutory_payment') then 'payroll' when e.source like 'legacy_asset_%' or e.source in ('business_asset','depreciation') then 'assets' when e.source like 'tax_%' or e.source='business_tax_payment' then 'taxes' when e.source like '%supplier%' or e.source like '%stock_return%' or e.source='inventory_purchase' then 'suppliers' else 'requests' end;
 if section='manual' then select b.reference into reference from clinic_finance.manual_batches b where b.id=e.source_id;
 elsif section='invoices' then select i.reference into reference from clinic_finance.invoices i where i.id=e.source_id;
 elsif section='payments' then select p.reference into reference from clinic_finance.payments p where p.id=e.source_id;
 end if;
 return jsonb_build_object('entry_id',e.id,'source_id',e.source_id,'source',e.source,'section',section,'reference',coalesce(reference,e.description),'note','القيد الأصلي محفوظ. نفّذ الإلغاء أو الاسترداد أو تصحيح العملية من القسم المرتبط بها.');
end $function$
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_entry_people(p_entries uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  -- the same people who can open the statement / the books (clinic_finance.can_view_books: reviewers, and the accountant read-only)
  if public.my_admin_id() is null or not clinic_finance.can_view_books() then raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode = '42501'; end if;
  if p_entries is null or cardinality(p_entries) = 0 then return '{}'::jsonb; end if;
  if cardinality(p_entries) > 1000 then raise exception 'طلب كبير — 1000 حركة بالكتير'; end if;
  return coalesce((
    with e as (select id, source, source_id, created_by from clinic_finance.entries where id = any (p_entries)),
    src as (
      select e.id eid, x.created_by mk, x.reviewed_by ap from e join clinic_finance.doctor_payouts x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.requests x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.supplier_actions x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.month_end_settlements x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.treasury_transfers x on x.id = e.source_id
      union all select e.id, x.created_by, x.decided_by from e join clinic_finance.peer_handovers x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.instapay_deposits x on x.id = e.source_id
      union all select e.id, x.requested_by, x.approved_by from e join clinic_finance.drawer_requests x on x.id = e.source_id
      union all select e.id, x.created_by, coalesce(x.reviewed_by, x.decided_by) from e join clinic_finance.float_moves x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.cash_vouchers x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.business_requests x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.partner_moves x on x.id = e.source_id
      union all select e.id, x.requested_by, x.reviewed_by from e join clinic_finance.employee_debts x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.advance_uses x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.manual_batches x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.pos_settlements x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.ec_claim_payments x on x.id = e.source_id
      union all select e.id, x.settle_by, x.settle_reviewed_by from e join clinic_finance.cash_cases x on x.id = e.source_id
      -- reception movements: the reception journal line, and its request when there is one
      union all select e.id, coalesce(q.created_by, j.actor_id), q.reviewed_by
        from e join clinic_reception.journal j on j.id = e.source_id
        left join clinic_reception.requests q on q.id = nullif(j.dimensions->>'request_id', '')::uuid
       where e.source like 'reception\_%'),
    one as (select distinct on (eid) eid, mk, ap from src order by eid, (ap is null), (mk is null))
    select jsonb_object_agg(e.id::text, jsonb_build_object(
             'made_by', coalesce((select name from public.admins where id = coalesce(o.mk, e.created_by)), 'غير مسجل'),
             'approved_by', case when o.ap is not null and o.ap is distinct from coalesce(o.mk, e.created_by)
                                 then (select name from public.admins where id = o.ap)
                                 when o.eid is not null and o.ap is null and o.mk is not null and o.mk is distinct from e.created_by
                                 then (select name from public.admins where id = e.created_by) end))
      from e left join one o on o.eid = e.id), '{}'::jsonb);
end $function$
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_tax_report(p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := clinic_finance.require_access('view'); rows jsonb;
begin
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 400 then raise exception 'اختار فترة صحيحة (لحد سنة)'; end if;
  with docs as (
    select 'visit_invoice'::text kind, v.id from clinic_reception.visits v join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live'
     where (v.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to and exists (select 1 from clinic_reception.invoices i where i.visit_id = v.id)
    union all select 'finance_invoice', f.id from clinic_finance.invoices f
     where (f.created_at at time zone 'Africa/Cairo')::date between p_from and p_to and not coalesce(f.voided, false)
    union all select 'purchase_invoice', r.id from clinic_finance.supplier_receipts r where r.invoice_date between p_from and p_to)
  select coalesce(jsonb_agg(x order by x->>'date'), '[]'::jsonb) into rows from (
    select clinic_finance.tax_effective(d.kind, (dd.doc->>'date')::timestamptz, t) || dd.doc || jsonb_build_object('doc_kind', d.kind, 'doc_id', d.id) x
      from docs d cross join lateral (select clinic_finance.tax_doc(d.kind, d.id) doc) dd
      left join clinic_finance.invoice_tax_status t on t.doc_kind = d.kind and t.doc_id = d.id where dd.doc is not null) q;
  return jsonb_build_object('from', p_from, 'to', p_to, 'rows', rows, 'can_edit', clinic_finance.allowed('create'), 'can_review', clinic_finance.allowed('review'), 'me', me,
    'settings', (select to_jsonb(s) - 'id' from clinic_finance.tax_settings s),
    'totals', (select jsonb_build_object(
      'tax_count', count(*) filter (where (r->>'is_tax_invoice')::boolean), 'tax_amount', coalesce(sum((r->>'amount')::numeric) filter (where (r->>'is_tax_invoice')::boolean), 0),
      'uploaded_count', count(*) filter (where r->>'portal_status' = 'uploaded'), 'uploaded_amount', coalesce(sum((r->>'amount')::numeric) filter (where r->>'portal_status' = 'uploaded'), 0),
      'pending_count', count(*) filter (where r->>'portal_status' = 'pending'),
      'not_uploaded_count', count(*) filter (where (r->>'is_tax_invoice')::boolean and r->>'portal_status' <> 'uploaded'),
      'not_uploaded_amount', coalesce(sum((r->>'amount')::numeric) filter (where (r->>'is_tax_invoice')::boolean and r->>'portal_status' <> 'uploaded'), 0))
      from jsonb_array_elements(rows) r));
end $function$
