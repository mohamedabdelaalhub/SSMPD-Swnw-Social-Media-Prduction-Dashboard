-- A performed PACKAGE session that is voided goes back to its package (owner 2026-12-22 «موافق ترجع جلسة للباكج»).
-- Before: the void (service_void) cancelled the session, but entitlements.used stayed and the money the package had paid became free
-- patient credit (2150): the patient lost the session and got money the package had already discounted.
-- Now, in the SAME single approval of the financial manager, for a service line that used a package session:
--   * the session is free again: entitlements.used / .recognized and packages.recognized go down by exactly that session;
--   * what was paid for the session itself (the package's money, and money paid on the session's own unpaid part) goes back to the
--     package: Dr 4192 / Cr 2151 — not 2150;
--   * the unpaid part cancels the receivable, as before (Dr 4192 / Cr 1122);
--   * extra materials the patient paid stay his credit, as before (Dr 4192 / Cr 2150). Partly paid → the money counts for the extras first;
--   * the doctor's fee is reversed and an already paid doctor becomes a debt, both by the EXISTING code (unchanged);
--   * «تنازل الطبيب» on that session (20261215170000) is undone with it: its part in the package Dr 2151 / Cr 4190, the price cut back;
--   * a service switched to a package after execution (order_use_package): the price difference already credited is not credited twice.
-- packages.funded moves by what keeps  funded − recognized = the package's money on 2151  true before and after.
-- Package cancelled or expired → the request and the approval stop: «كلّم الحسابات». Same if the numbers do not fit. Nothing is guessed.
-- One place for all paths: every void of an executed service is a 'service_void' request (corrections screen, «إلغاء الزيارة»,
-- «إلغاء واسترداد»), checked at the request and posted at the approval. The sheet «إلغاء واسترداد» now offers it.
-- Twice is impossible: the request needs a 'completed' order, the approval locks it and cancels it, and one pending request per invoice.
-- Going forward only: no earlier void is touched. Nothing removed. Needs 20261222110000.
-- Rollback: supabase/rollbacks/20261222130000_package_session_return.rollback.sql · Live dry-run: tests/package-session-return-live-rollback.sql
begin;
set local lock_timeout = '5s';

-- >>> body (copied verbatim into tests/package-session-return-live-rollback.sql) >>>
do $$ begin
  if to_regclass('clinic_reception.package_return_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])') is null then raise exception 'طبّق 20261222110000 (إلغاء واسترداد) الأول'; end if;
  if to_regprocedure('clinic_reception.correction_impact(uuid,text,uuid,jsonb)') is null or to_regclass('clinic_reception.package_waiver_shares') is null then
    raise exception 'المتطلبات ناقصة: correction_impact / package_waiver_shares'; end if;
end $$;

create table clinic_reception.package_return_saved(name text primary key, def text not null);
alter table clinic_reception.package_return_saved enable row level security;
revoke all on clinic_reception.package_return_saved from public, anon, authenticated;

-- the price difference already credited when an executed service was switched to a package session (0 for every other service)
create function clinic_reception.package_price_diff(p_order uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(l.debit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '4192'
   where j.source = 'package_price_diff' and j.source_id = p_order
$$;
revoke all on function clinic_reception.package_price_diff(uuid) from public, anon, authenticated;

-- how the void of ONE package session is split. The request, the numbers on the screen and the posting all read it from here.
create function clinic_reception.package_session_split(p_invoice uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype; en clinic_reception.entitlements%rowtype; pk clinic_reception.packages%rowtype;
  sh clinic_reception.package_waiver_shares%rowtype; legacy boolean; pkg_paid numeric; extra numeric := 0; val numeric; total numeric; unpaid numeric; paid numeric;
  credit numeric; back numeric; rec numeric; w_inv numeric; w_pkg numeric; w_cut numeric; why text;
begin
  select * into i from clinic_reception.invoices where id = p_invoice and kind = 'service';
  select * into o from clinic_reception.orders where id = i.order_id;
  if i.id is null or o.entitlement_id is null then return null; end if;
  select * into en from clinic_reception.entitlements where id = o.entitlement_id;
  select * into pk from clinic_reception.packages where id = en.package_id;
  select * into sh from clinic_reception.package_waiver_shares where order_id = o.id;
  w_inv := coalesce(sh.invoice_part, 0); w_pkg := coalesce(sh.package_part, 0); w_cut := coalesce(sh.price_cut, 0);
  select coalesce(sum(a.amount), 0) into pkg_paid from clinic_reception.allocations a where a.invoice_id = i.id and a.source = 'package';
  legacy := i.package_id is null;     -- switched to the package after execution: the package covered `pkg_paid`, nothing else is on the invoice
  if legacy then val := pkg_paid;
  else
    select coalesce(sum(l.debit), 0) into extra from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '1122'
     where j.source = 'extra_material' and j.source_id = o.id;
    val := i.amount + w_inv - extra;                                              -- the session's value in the package
    extra := greatest(0, extra - greatest(0, w_inv - (val - pkg_paid)));          -- a waiver larger than the unpaid session came off the extras
  end if;
  total := i.amount - coalesce(i.payer_amount, 0) - clinic_reception.package_price_diff(o.id)
           - coalesce((select sum(q.amount) from clinic_reception.requests q where q.workspace_id = i.workspace_id and q.kind in ('credit_note', 'service_void')
                                                                              and q.subject_id = i.id and q.status = 'approved'), 0);
  unpaid := least(greatest(clinic_reception.due(i.id), 0), greatest(total, 0)); paid := greatest(total, 0) - unpaid;
  credit := least(greatest(paid - pkg_paid, 0), extra); back := paid - credit;
  rec := val - w_inv - w_pkg;                                                     -- what this session holds in packages.recognized
  why := case when pk.status <> 'active' then 'الباكج ده اتلغى — الجلسة ما ترجعش له. كلّم الحسابات'
              when pk.expires_on < (now() at time zone 'Africa/Cairo')::date then 'الباكج ده مدته خلصت — الجلسة ما ترجعش له. كلّم الحسابات'
              when o.status <> 'completed' or total <= 0 then 'الجلسة دي اتلغت قبل كده'
              when en.used < o.quantity or en.recognized < val or pk.recognized < rec or back < w_pkg
                   or pk.funded + back - w_pkg - rec > pk.contract_price + w_inv + w_cut then 'أرقام الباكج مش راكبة على الجلسة دي — كلّم الحسابات' end;
  return jsonb_build_object('ok', why is null, 'why', why, 'package_id', pk.id, 'entitlement_id', en.id, 'package', pk.name, 'quantity', o.quantity, 'value', val,
    'recognized', rec, 'total', total, 'unpaid', unpaid, 'to_package', back, 'to_credit', credit, 'waiver_package', w_pkg, 'waiver_price', w_inv + w_cut);
end $$;
revoke all on function clinic_reception.package_session_split(uuid) from public, anon, authenticated;

-- at the request: stop here (not at the approval) when the session cannot go back, and keep the split the maker saw
create function clinic_reception.package_session_request() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare s jsonb := clinic_reception.package_session_split(new.subject_id);
begin
  if s is null then return new; end if;
  if not (s->>'ok')::boolean then raise exception '%', s->>'why' using hint = 'package'; end if;
  new.amount := (s->>'total')::numeric; new.payload := coalesce(new.payload, '{}'::jsonb) || jsonb_build_object('package_return', s);
  return new;
end $$;
revoke all on function clinic_reception.package_session_request() from public, anon, authenticated;
-- the name sorts after trg_correction_request_check: the general checks and their messages come first
create trigger trg_correction_request_package before insert on clinic_reception.requests for each row when (new.kind = 'service_void')
  execute function clinic_reception.package_session_request();

-- at the approval, before the receivable is cancelled: returns what went back to the package (0 for a service without a package)
create function clinic_reception.package_session_return(p_workspace uuid, p_request uuid, p_invoice uuid, p_me uuid) returns numeric
language plpgsql security definer set search_path = pg_catalog, public as $$
declare i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype; s jsonb; dims jsonb; back numeric; w numeric; rec numeric; pk uuid; en uuid;
begin
  select * into i from clinic_reception.invoices where id = p_invoice and workspace_id = p_workspace;
  select * into o from clinic_reception.orders where id = i.order_id;
  if o.entitlement_id is null then return 0; end if;
  select e.id, e.package_id into en, pk from clinic_reception.entitlements e where e.id = o.entitlement_id for update;
  perform 1 from clinic_reception.packages where id = pk and workspace_id = p_workspace for update;
  s := clinic_reception.package_session_split(p_invoice);
  if not (s->>'ok')::boolean then raise exception '%', s->>'why' using hint = 'package'; end if;
  back := (s->>'to_package')::numeric; w := (s->>'waiver_package')::numeric; rec := (s->>'recognized')::numeric;
  dims := jsonb_build_object('patient_id', i.patient_id, 'invoice_id', i.id, 'order_id', o.id, 'request_id', p_request, 'package_id', pk);
  if back > 0 then perform clinic_reception.post(p_workspace, 'service_void_package', p_request, 'إلغاء جلسة باكج — قيمتها رجعت للباكج', '4192', '2151', back, dims); end if;
  if w > 0 then perform clinic_reception.post(p_workspace, 'service_void_waiver', p_request, 'عكس تنازل الطبيب على جلسة باكج ملغاة', '2151', '4190', w, dims); end if;
  update clinic_reception.entitlements set used = used - o.quantity, recognized = recognized - (s->>'value')::numeric where id = en;
  update clinic_reception.packages set recognized = recognized - rec, funded = funded + back - w - rec, contract_price = contract_price + (s->>'waiver_price')::numeric where id = pk;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, p_me, 'package_session_return', o.id, s || jsonb_build_object('request_id', p_request));
  return back;
end $$;
revoke all on function clinic_reception.package_session_return(uuid, uuid, uuid, uuid) from public, anon, authenticated;

-- in-place patches of the functions as they are on the server today: each anchor must be there exactly once, or nothing is applied
do $patch$
declare f record; d text; x text[]; n int; fn oid;
begin
  for f in select * from (values
    ('approval', 3, array[
      array[$a$if r.amount<>i.amount-coalesce(i.payer_amount,0)-(select$a$, $b$if r.amount<>i.amount-coalesce(i.payer_amount,0)-clinic_reception.package_price_diff(o.id)-(select$b$],
      array[$a$due:=clinic_reception.due(i.id);value:=least(due,r.amount);$a$, $b$fee:=clinic_reception.package_session_return(p_workspace,r.id,i.id,p_me);due:=clinic_reception.due(i.id);value:=least(due,r.amount);$b$],
      array[$a$if r.amount>value then perform clinic_reception.post(p_workspace,'service_void_credit',r.id,'إلغاء خدمة مدخلة بالخطأ — المدفوع رصيد للمريض','4192','2150',r.amount-value,dims);$a$,
            $b$if r.amount>value+fee then perform clinic_reception.post(p_workspace,'service_void_credit',r.id,'إلغاء خدمة مدخلة بالخطأ — المدفوع رصيد للمريض','4192','2150',r.amount-value-fee,dims);$b$]]),
    ('correction_impact', 2, array[
      array[$a$inv_after numeric; amt numeric; m text; lines jsonb := '[]'::jsonb; doc text;$a$, $b$inv_after numeric; amt numeric; m text; lines jsonb := '[]'::jsonb; doc text; pks jsonb;$b$],
      array[$a$inv_before := i.amount - coalesce(i.payer_amount, 0) - credited;$a$, $b$inv_before := i.amount - coalesce(i.payer_amount, 0) - credited;
    if p_kind = 'service_void' then
      inv_before := inv_before - clinic_reception.package_price_diff(o.id); pks := clinic_reception.package_session_split(i.id);
      if not coalesce((pks->>'ok')::boolean, true) then raise exception '%', pks->>'why' using hint = 'package'; end if;
    end if;$b$],
      array[$a$unpaid := least(due, v); credit := v - unpaid;$a$, $b$unpaid := least(due, v); credit := coalesce((pks->>'to_credit')::numeric, v - unpaid);$b$],
      array[$a$    return jsonb_build_object('kind', p_kind, 'invoice_before', inv_before,$a$, $b$    if pks is not null then
      lines := jsonb_insert(jsonb_insert(lines, '{1}', jsonb_build_object('key', 'package', 'label', 'رصيد الباكج', 'change', (pks->>'to_package')::numeric - (pks->>'waiver_package')::numeric)),
                            '{1}', jsonb_build_object('key', 'session', 'label', 'جلسة الباكج', 'note', 'ترجع لباكج «' || coalesce(pks->>'package', '') || '»')); end if;
    return jsonb_build_object('kind', p_kind, 'invoice_before', inv_before,$b$]]),
    ('cancel_refund_state', 2, array[
      array[$a$note text; blocked text;$a$, $b$note text; blocked text; pks jsonb;$b$],
      array[$a$      -- a used package session: its void gives credit but does not return the session to the package (owner's decision pending) → never from here
      if o.entitlement_id is not null then st := 'blocked'; why := 'دي جلسة من باكج — كلّم الحسابات';
      elsif i.id is null$a$, $b$      if i.id is null$b$],
      array[$a$elsif req <= 0 then st := 'blocked'; why := 'قيمتها اتلغت قبل كده'; end if;$a$, $b$elsif req <= 0 then st := 'blocked'; why := 'قيمتها اتلغت قبل كده'; end if;
        -- a used package session goes back to its package; only the extra materials he paid are his money
        pks := clinic_reception.package_session_split(i.id);
        if pks is not null then
          share := (pks->>'to_credit')::numeric; paid := share;
          if st = 'performed' and not (pks->>'ok')::boolean then st := 'blocked'; why := pks->>'why'; end if;
        end if;$b$]]),
    ('cancel_refund', 1, array[
      array[$a$(z.status = 'completed' and z.entitlement_id is null and exists (select 1 from clinic_reception.invoices i where i.order_id = z.id and i.kind = 'service'))$a$,
            $b$(z.status = 'completed' and exists (select 1 from clinic_reception.invoices i where i.order_id = z.id and i.kind = 'service'
                                                      and coalesce((clinic_reception.package_session_split(i.id)->>'ok')::boolean, true)))$b$]]),
    ('day_movements', 1, array[
      array[$a$and jv.source in ('service_void_ar', 'service_void_credit', 'service_void_doctor')),$a$, $b$and jv.source in ('service_void_ar', 'service_void_credit', 'service_void_doctor', 'service_void_package')),
                      'to_package', coalesce((select sum(jl.credit) from clinic_reception.journal jv join clinic_reception.journal_lines jl on jl.entry_id = jv.id and jl.account = '2151'
                                               where jv.workspace_id = q.workspace_id and jv.source = 'service_void_package' and jv.source_id = q.id), 0),$b$]])
  ) t(name, k, steps) loop
    -- by its text, not its name: later files rename the older bodies and the read-only wall keeps the day report's body in another schema
    select count(*), max(p.oid::bigint)::oid into n, fn from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where s.nspname in ('public', 'ro_inner', 'clinic_reception', 'clinic_finance') and p.prokind = 'f' and position(f.steps[f.k][1] in p.prosrc) > 0;
    if n <> 1 then raise exception 'مش لاقي الدالة المطلوبة (%): لقيت %', f.name, n; end if;
    d := pg_get_functiondef(fn);
    insert into clinic_reception.package_return_saved values (f.name, d);
    foreach x slice 1 in array f.steps loop
      if (length(d) - length(replace(d, x[1], ''))) / length(x[1]) <> 1 then raise exception 'نقطة الربط في % اتغيّرت (md5 %): %', fn::regprocedure, md5(pg_get_functiondef(fn)), left(x[1], 70); end if;
      d := replace(d, x[1], x[2]);
    end loop;
    execute d;
  end loop;
end $patch$;
-- system-supervisor write wall (#1605): the new table gets the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

notify pgrst, 'reload schema';
commit;
