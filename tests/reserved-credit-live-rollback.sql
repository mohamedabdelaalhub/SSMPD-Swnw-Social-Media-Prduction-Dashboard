-- Live dry-run of 20261226030000_reserved_credit (nothing stays: begin … rollback). Throwaway person, drawer and patient only.
-- Expected: rows 1–8 all t. It takes the finance day lock for a moment: run it after closing.
begin;
set local lock_timeout = '5s';
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create function pg_temp.fh(o oid) returns text language sql as $$ select md5(pg_get_functiondef(o)) || coalesce((select string_agg(a::text, ',' order by a::text) from unnest(p.proacl) a), '') from pg_proc p where p.oid = o $$;
create temp table _before on commit drop as select p.oid, p.oid::regprocedure::text sig, pg_temp.fh(p.oid) h from pg_proc p join pg_namespace s on s.oid = p.pronamespace
  where s.nspname in ('clinic_reception', 'clinic_finance', 'public', 'ro_inner') and p.prokind = 'f';
-- one call as a signed-in person; its own savepoint, the role always comes back
create function pg_temp.rpc(p_admin uuid, p_action text, p_payload jsonb, p_ws uuid, p_kind text) returns jsonb language plpgsql as $$
declare r jsonb; h text; m text; home text := current_user; u uuid; begin
  select user_id into u from public.admins where id = p_admin;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u::text, true);
  begin
    execute 'set local role authenticated';
    r := case p_kind when 'desk' then to_jsonb(public.clinic_reception_command(p_ws, p_action, p_payload, gen_random_uuid()))
                     when 'cancel' then public.clinic_reception_cancel_refund(p_ws, p_action, p_payload, gen_random_uuid())
                     else to_jsonb(public.clinic_booking_shift(p_action, p_payload, gen_random_uuid())) end;
    perform set_config('role', home, true);
  exception when others then get stacked diagnostics h = pg_exception_hint, m = message_text; r := jsonb_build_object('error', m, 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return r;
end $$;
-- >>> body >>>
do $$
declare d text; n int; x text[];
  todo constant text[] := array[
    -- «استخدام رصيد المريض» by hand reads the same number the automatic one reads: the balance less what waits to go back to the patient
    array['clinic_reception.payment_operation(uuid,text,jsonb,uuid)', $a$credit:=-clinic_reception.balance(p_workspace,'2150','patient_id',i.patient_id::text);$a$,
      $b$credit:=clinic_reception.credit_free(p_workspace,i.patient_id);
  if amount>credit and amount<=-clinic_reception.balance(p_workspace,'2150','patient_id',i.patient_id::text) then raise exception 'المتاح من رصيد المريض % ج.م بس — الباقي محجوز لاسترداد لسه ما خلصش',to_char(credit,'FM999999990.00') using hint='credit_reserved';end if;$b$],
    -- approving a separate «استرداد» request does not take the money that waits for the machine number of «إلغاء واسترداد»
    array['clinic_reception.financial_review_operation(uuid,jsonb,uuid)', $a$raise exception 'الاسترداد يتجاوز الإيصال أو الرصيد المستحق للمريض';end if;$a$,
      $b$raise exception 'الاسترداد يتجاوز الإيصال أو الرصيد المستحق للمريض';end if;
  if v_amount> -clinic_reception.balance(p_workspace,'2150','patient_id',patient::text)-coalesce((select sum(w.amount) from clinic_reception.cancel_refunds w where w.workspace_id=p_workspace and w.patient_id=patient and w.status='awaiting_machine'),0) then raise exception 'الفلوس دي محجوزة لـ«إلغاء واسترداد» مستني رقم عملية الماكينة — خلّصه أو سيبها رصيد الأول' using hint='credit_reserved';end if;$b$]];
begin
  if to_regprocedure('clinic_reception.credit_free_before_cancel_refund(uuid,uuid)') is null then raise exception 'ناقص: 20261222110000 — طبّق الملفات الأقدم الأول'; end if;
  foreach x slice 1 in array todo loop
    d := pg_get_functiondef(x[1]::regprocedure);
    if position('credit_reserved' in d) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    n := (length(d) - length(replace(d, x[2], ''))) / length(x[2]);
    if n <> 1 then raise exception 'نقطة الربط في % موجودة % مرة بدل واحدة', x[1], n; end if;
    execute replace(d, x[2], x[3]);
  end loop;
end $$;
-- <<< body <<<
insert into _r(step, ok, detail) select '1 exactly two functions changed, their rights did not',
  (select count(*) from _before b join pg_proc p on p.oid = b.oid where pg_temp.fh(p.oid) <> b.h) = 2 and not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null),
  (select string_agg(b.sig, ', ') from _before b join pg_proc p on p.oid = b.oid where pg_temp.fh(p.oid) <> b.h);
insert into _r(step, ok, detail) select '2 info: refunds waiting for a machine number now, and patients among them whose balance is already below it', true,
  count(*) || ' / ' || count(*) filter (where x.amount > -clinic_reception.balance(x.workspace_id, '2150', 'patient_id', x.patient_id::text)) from clinic_reception.cancel_refunds x where x.status = 'awaiting_machine';

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; ws uuid; br uuid; main uuid; reg uuid := gen_random_uuid(); u uuid := gen_random_uuid(); u2 uuid := gen_random_uuid(); me uuid; boss uuid;
  acct text; r1 uuid; svc record; prov uuid; pt uuid; a uuid; va uuid; vb uuid; oa uuid; ob uuid; ib uuid; share numeric; v jsonb; w jsonb; x jsonb; pay uuid; ref text := 'RSV-' || substr(md5(random()::text), 1, 8);
begin
begin
  select id, clinic_finance.ws_branch(id) into ws, br from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into main from clinic_finance.registers where treasury_kind = 'main' and branch_id = br order by created_at limit 1;
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', ref || '-a@invalid.test', now(), now()), (u2, 'authenticated', 'authenticated', ref || '-b@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, ref || '-a@invalid.test', 'تجربة رصيد (rollback)', 'reception', true) returning id into me;
  insert into public.admins(user_id, email, name, role, active) values (u2, ref || '-b@invalid.test', 'تجربة اعتماد (rollback)', 'super_admin', true) returning id into boss;
  insert into public.admin_branches(admin_id, branch_id) values (me, br), (boss, br) on conflict do nothing;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, me, array['view', 'book', 'execute', 'collect']), (ws, boss, array['view', 'review']) on conflict do nothing;
  at := 'drawer';
  loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts z where z.code = acct); end loop;
  insert into clinic_finance.accounts(code, name, kind) values (acct, 'RSV dry-run (rollback)', 'asset');
  insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
    values (reg, 'RSV dry-run (rollback) ' || reg, 0, me, 'collection', acct, me, main, br);
  v := pg_temp.rpc(me, 'open', jsonb_build_object('register_id', reg), ws, 'shift'); if v ? 'error' then raise exception 'open: %', v->>'error'; end if;
  perform clinic_reception.sync_native_links(ws);
  select s.id into r1 from clinic_reception.shifts s join clinic_finance.shifts f on f.id = s.finance_shift_id where f.register_id = reg;
  at := 'visits';
  select s.* into svc from clinic_reception.services s where s.workspace_id = ws and s.active and s.price > 0 and not coalesce(s.placeholder, false) order by s.price desc, s.id limit 1;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws, 'تجربة (rollback)', 'تجربة', 'تجربة') returning id into prov;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-' || ref, 'مريض تجربة — يتلغي', '', me) returning id into pt;
  for i in 1..2 loop
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, prov, svc.id, now() - interval '30 days' + i * interval '40 minutes', now() - interval '30 days' + i * interval '40 minutes' + interval '10 minutes', 'arrived', me) returning id into a;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, a, pt, 'open', me, now()) returning id into vb;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, snapshot, created_by) values (ws, vb, svc.id, prov, 1, 400, to_jsonb(svc), me) returning id into ob;
    if i = 1 then va := vb; oa := ob; end if;
  end loop;
  share := clinic_reception.order_patient_estimate(oa);
  at := 'collect and cancel';
  insert into clinic_reception.payment_proofs(workspace_id, admin_id, reference, path) values (ws, me, ref || '-1', 'dry-run/' || gen_random_uuid());
  -- visit B is out of the way while A is cancelled: only A's money is in question
  update clinic_reception.orders set status = 'cancelled' where id = ob;
  v := pg_temp.rpc(me, 'collect', jsonb_build_object('patient_id', pt, 'visit_id', va, 'method', 'pos', 'amount', share::text, 'reference', ref || '-1', 'shift_id', r1), ws, 'desk'); pay := (v->>'id')::uuid;
  w := pg_temp.rpc(me, 'submit', jsonb_build_object('visit_id', va, 'order_ids', jsonb_build_array(oa), 'settle', 'pos', 'reason_code', 'changed_mind'), ws, 'cancel');
  res := res || jsonb_build_array(jsonb_build_array('3 a card payment is cancelled and waits for the machine number; the books still hold the money', w->>'status' = 'awaiting_machine' and clinic_reception.credit_free(ws, pt) = 0
    and -clinic_reception.balance(ws, '2150', 'patient_id', pt::text) = share, concat_ws(' / ', v->>'error', w->>'error', w->>'status')));
  at := 'invoice B';
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description) values (ws, pt, vb, ob, 'service', share, 'تجربة — يتلغي') returning id into ib;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u::text, true);
  set constraints clinic_reception.invoices_auto_credit immediate; set constraints clinic_reception.invoices_auto_credit deferred;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  v := pg_temp.rpc(me, 'credit_apply', jsonb_build_object('invoice_id', ib, 'patient_id', pt, 'amount', share::text), ws, 'desk');
  res := res || jsonb_build_array(jsonb_build_array('4 «استخدام رصيد المريض» does not take the reserved money', v->>'hint' = 'credit_reserved' and clinic_reception.due(ib) = share, coalesce(v->>'error', 'WENT THROUGH')));
  at := 'refund request';
  v := pg_temp.rpc(me, 'request', jsonb_build_object('kind', 'refund', 'subject_id', pay, 'amount', share::text, 'reason', 'استرداد تجربة', 'evidence', 'تجربة', 'reference', ref || '-R', 'shift_id', r1), ws, 'desk');
  if v ? 'error' then res := res || jsonb_build_array(jsonb_build_array('5 a separate refund request on the same receipt is refused at the desk', true, v->>'error'));
  else
    w := pg_temp.rpc(boss, 'request_review', jsonb_build_object('id', v->>'id', 'approve', true, 'note', 'dry-run'), ws, 'desk');
    x := pg_temp.rpc(boss, 'request_review', jsonb_build_object('id', v->>'id', 'approve', false, 'note', 'dry-run'), ws, 'desk');
    res := res || jsonb_build_array(jsonb_build_array('5 a separate refund of the same money cannot be approved; refusing it works', w->>'hint' = 'credit_reserved' and not x ? 'error', concat_ws(' / ', coalesce(w->>'error', 'WENT THROUGH'), x->>'error')));
  end if;
  at := 'finish';
  v := pg_temp.rpc(me, 'finish', jsonb_build_object('id', (select id from clinic_reception.cancel_refunds where visit_id = va), 'op', 'void', 'reference', ref || '-VOID'), ws, 'cancel');
  res := res || jsonb_build_array(jsonb_build_array('6 the machine number is accepted and the refund is posted once', v->>'status' = 'done' and clinic_reception.balance(ws, '2150', 'patient_id', pt::text) = 0, coalesce(v->>'error', v->>'status')));
  at := 'free credit';
  v := pg_temp.rpc(me, 'collect', jsonb_build_object('patient_id', pt, 'method', 'cash', 'amount', share::text, 'reference', ref || '-2', 'shift_id', r1), ws, 'desk');
  w := pg_temp.rpc(me, 'credit_apply', jsonb_build_object('invoice_id', ib, 'patient_id', pt, 'amount', share::text), ws, 'desk');
  res := res || jsonb_build_array(jsonb_build_array('7 free credit is used as always', not w ? 'error' and clinic_reception.due(ib) = 0, concat_ws(' / ', v->>'error', w->>'error', clinic_reception.due(ib))));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z.x->>0, coalesce((z.x->>1)::boolean, false), z.x->>2 from jsonb_array_elements(res) with ordinality z(x, o) order by o;
end $$;
-- >>> rollback >>>
do $$
declare d text; n int; x text[]; late boolean := false;
  todo constant text[] := array[
    -- «استخدام رصيد المريض» by hand reads the same number the automatic one reads: the balance less what waits to go back to the patient
    array['clinic_reception.payment_operation(uuid,text,jsonb,uuid)', $a$credit:=-clinic_reception.balance(p_workspace,'2150','patient_id',i.patient_id::text);$a$,
      $b$credit:=clinic_reception.credit_free(p_workspace,i.patient_id);
  if amount>credit and amount<=-clinic_reception.balance(p_workspace,'2150','patient_id',i.patient_id::text) then raise exception 'المتاح من رصيد المريض % ج.م بس — الباقي محجوز لاسترداد لسه ما خلصش',to_char(credit,'FM999999990.00') using hint='credit_reserved';end if;$b$],
    -- approving a separate «استرداد» request does not take the money that waits for the machine number of «إلغاء واسترداد»
    array['clinic_reception.financial_review_operation(uuid,jsonb,uuid)', $a$raise exception 'الاسترداد يتجاوز الإيصال أو الرصيد المستحق للمريض';end if;$a$,
      $b$raise exception 'الاسترداد يتجاوز الإيصال أو الرصيد المستحق للمريض';end if;
  if v_amount> -clinic_reception.balance(p_workspace,'2150','patient_id',patient::text)-coalesce((select sum(w.amount) from clinic_reception.cancel_refunds w where w.workspace_id=p_workspace and w.patient_id=patient and w.status='awaiting_machine'),0) then raise exception 'الفلوس دي محجوزة لـ«إلغاء واسترداد» مستني رقم عملية الماكينة — خلّصه أو سيبها رصيد الأول' using hint='credit_reserved';end if;$b$]];
begin
  -- #1792 keeps a copy of these functions: when it was applied after this file its copy has these lines, and its own rollback would bring them back
  if to_regclass('clinic_reception.own_invoice_saved_defs') is not null then
    execute 'select exists (select 1 from clinic_reception.own_invoice_saved_defs where position(''credit_reserved'' in def) > 0)' into late;
    if late then raise exception 'ارجع عن 20261224340000 الأول'; end if;
  end if;
  foreach x slice 1 in array todo loop
    d := pg_get_functiondef(x[1]::regprocedure);
    n := (length(d) - length(replace(d, x[3], ''))) / length(x[3]);
    if n <> 1 then raise exception 'الملف مش متطبق على % (% مرة)', x[1], n; end if;
    execute replace(d, x[3], x[2]);
  end loop;
end $$;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '8 the rollback file puts both functions back',
  not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h), null;
insert into _r(step, ok, detail) select '99 all of them', bool_and(ok is true) and count(*) = 8, count(*)::text from _r;
select step, ok, detail from _r order by n;
rollback;
