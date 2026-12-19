-- Live dry-run of 20261219380000_inbox_finance_2b (finance batch 2b in «للمراجعة النهاردة») — ONE transaction ending in ROLLBACK: nothing kept.
-- Actors are THROWAWAY rows (rolled back): a super_admin (decides every one of the ten) and a page_manager (no finance access). Nothing
-- else is written. Checks: the body applies; as the super admin every pending row of the ten tables is listed with its source, id, rpc and
-- action (count per source = the table's pending count, with the same filters as the RPC); no row is the super admin's
-- own; the orange count grows by exactly the new rows; nothing new for the page_manager; the previous body still answers the same as before;
-- the rollback block (verbatim) restores the previous inbox. No names printed.
begin;
set local statement_timeout = '60s';
create temp table f3_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table f3_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare su uuid := gen_random_uuid(); pu uuid := gen_random_uuid(); sa uuid; pa uuid;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (su, 'authenticated', 'authenticated', 'f3-su-dryrun-' || left(su::text, 8) || '@invalid.test', now(), now()),
    (pu, 'authenticated', 'authenticated', 'f3-pg-dryrun-' || left(pu::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (su, 'f3-su-dryrun-' || left(su::text, 8) || '@invalid.test', 'تجربة مراجعة (rollback)', 'super_admin', true),
    (pu, 'f3-pg-dryrun-' || left(pu::text, 8) || '@invalid.test', 'تجربة صفحات (rollback)', 'page_manager', true);
  select id into sa from public.admins where user_id = su;
  select id into pa from public.admins where user_id = pu;
  insert into f3_ctx values ('sa', sa), ('su', su), ('pa', pa), ('pu', pu),
    ('inbox_md5', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)));
end $pre$;
-- the old inbox as the super admin, before the change (claims set as the owner, then role authenticated)
do $old$
declare v jsonb; su text := (select vv from f3_ctx where kk = 'su');
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  insert into f3_ctx values ('old_n', jsonb_array_length(coalesce(v->'requests', '[]'::jsonb))), ('old_c', coalesce(v#>>'{counts,requests}', '0'));
end $old$;
-- >>> body >>>
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_fin2b;
revoke all on function clinic_finance.review_inbox_before_fin2b() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_finance_2b wrapper
declare r jsonb := clinic_finance.review_inbox_before_fin2b(); me uuid := public.my_admin_id();
  sup boolean := false; rev boolean; cr boolean; ec boolean := false; own boolean := false; part jsonb := '[]'::jsonb; x jsonb; n int;
  today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin execute 'select public.is_supervisor()' into sup; exception when others then sup := false; end;
  if coalesce(sup, false) then return r; end if;
  rev := coalesce(clinic_finance.allowed('review'), false);
  cr  := coalesce(clinic_finance.allowed('create'), false);
  begin ec := coalesce(clinic_finance.ec_can(), false); exception when others then ec := false; end;
  begin own := coalesce(clinic_finance.is_owner_override(), false); exception when others then own := false; end;
  if rev and cr then
    begin
      if not exists (select 1 from clinic_finance.manual_batches where kind = 'opening' and status = 'approved') then
        select coalesce(jsonb_agg(jsonb_build_object('source', 'legacy_asset', 'kind', 'legacy_asset', 'id', la.id,
                 'amount', (la.payload->>'amount')::numeric, 'subject', la.subject, 'reference', la.reference,
                 'accumulated', la.payload->>'accumulated', 'months', la.payload->>'months', 'reason', la.payload->>'note',
                 'at', la.created_at, 'by', (select a.name from public.admins a where a.id = la.created_by), 'mine', la.created_by = me,
                 'approve_blocked', case when exists (select 1 from clinic_finance.business_requests br where br.kind = 'asset'
                                           and br.status = 'approved' and br.subject = la.subject)
                                         then 'الأصل متسجّل من قبل — ارفض الطلب' end,
                 'note_required', true, 'rpc', 'clinic_finance_legacy_asset', 'action', 'review') order by la.created_at), '[]'::jsonb)
          into x
          from clinic_finance.legacy_assets la where la.status = 'pending';
        part := part || x;
      end if;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'pos_settlement', 'kind', 'pos_settlement', 'id', ps.id,
               'amount', ps.gross, 'fee', ps.fee, 'net', ps.gross - ps.fee, 'reference', ps.reference,
               'at', ps.created_at, 'by', (select a.name from public.admins a where a.id = ps.created_by), 'mine', ps.created_by = me,
               'approve_blocked', case when ps.gross > (select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l where l.account = '1114')
                                       then 'التسوية أكبر من رصيد وسيط البطاقات — ارفضها' end,
               'note_required', true, 'rpc', 'clinic_finance_bank_command', 'action', 'pos_review') order by ps.created_at), '[]'::jsonb)
        into x
        from clinic_finance.pos_settlements ps where ps.status = 'pending';
      part := part || x;
    exception when others then null; end;
  end if;
  if rev and (cr or public.has_role('reception')) then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'advance_refund', 'kind', ad.method, 'id', u.id,
               'amount', u.amount, 'reference', u.reference, 'reason', u.payload->>'note', 'method', ad.method,
               'at', u.created_at, 'by', (select a.name from public.admins a where a.id = u.created_by), 'mine', u.created_by = me,
               'approve_blocked', case
                 when u.amount > clinic_finance.advance_available(ad.id, u.id) then 'المقدم المتاح اتغيّر من وقت الطلب — ارفضه'
                 when ad.method = 'cash' and not exists (select 1 from clinic_finance.shifts s2 where s2.id = u.shift_id and s2.status = 'open')
                   then 'الوردية اتقفلت — ارفضه واعمل طلب جديد' end,
               'note_required', true, 'rpc', 'clinic_booking_command', 'action', 'refund_review') order by u.created_at), '[]'::jsonb)
        into x
        from clinic_finance.advance_uses u join clinic_finance.advances ad on ad.id = u.advance_id
       where u.kind = 'refund' and u.status = 'pending';
      part := part || x;
    exception when others then null; end;
  end if;
  if ec then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'ec_post', 'kind', 'ec_post', 'id', b.id,
               'amount', b.total, 'rows', cardinality(b.row_ids), 'center_total', b.center_total, 'partner_total', b.partner_total,
               'at', b.created_at, 'by', (select a.name from public.admins a where a.id = b.created_by), 'mine', b.created_by = me,
               'approve_blocked', null, 'note_required', false, 'rpc', 'clinic_finance_expenses_claims', 'action', 'post_review') order by b.created_at), '[]'::jsonb)
        into x
        from clinic_finance.ec_post_batches b where b.status = 'pending';
      part := part || x;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'ec_claim_pay', 'kind', cp.method, 'id', cp.id,
               'amount', cp.amount, 'party', coalesce(pt.name, cp.party), 'month', cp.month, 'claim_no', cp.claim_no,
               'claim_amount', cp.claim_amount, 'method', cp.method, 'reference', cp.reference, 'reason', cp.note,
               'at', cp.created_at, 'by', (select a.name from public.admins a where a.id = cp.created_by), 'mine', cp.created_by = me,
               'approve_blocked', case
                 when exists (select 1 from clinic_finance.platform_audits au where au.party = cp.party and au.status = 'pending'
                                and au.from_month <= cp.month and au.to_month >= cp.month)
                   then 'فيه مراجعة منصة مستنية للشهر ده — اعتمدها أو ارفضها الأول'
                 when cp.method = 'cash' and not exists (select 1 from clinic_finance.shifts s2 join clinic_finance.registers rg on rg.id = s2.register_id
                                where rg.treasury_kind = 'main' and s2.status = 'open' and s2.ended_at is null)
                   then 'مفيش وردية مفتوحة للخزينة الرئيسية' end,
               'note_required', false, 'rpc', 'clinic_finance_expenses_claims', 'action', 'claim_pay_review') order by cp.created_at), '[]'::jsonb)
        into x
        from clinic_finance.ec_claim_payments cp left join clinic_finance.month_end_parties pt on pt.key = cp.party
       where cp.status = 'pending';
      part := part || x;
    exception when others then null; end;
  end if;
  if rev then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'own_case_retro', 'kind', 'own_case_retro', 'id', q.id,
               'amount', null, 'rate', q.rate, 'doctor', c.doctor_name, 'effective_from', q.effective_from, 'reason', q.reason,
               'at', q.requested_at, 'by', (select a.name from public.admins a where a.id = q.requested_by),
               'mine', q.requested_by = me and not own,
               'approve_blocked', case
                 when c.status <> 'active' or c.fee_kind <> 'percent' or c.own_patient_rate is not null then 'العقد اتغيّر من وقت الطلب — ارفضه'
                 when q.effective_from < date_trunc('month', today)::date then 'الطلب أقدم من أول الشهر ده — ارفضه واعمل طلب جديد' end,
               'note_required', true, 'rpc', 'clinic_finance_own_case_retro', 'action', 'review') order by q.requested_at), '[]'::jsonb)
        into x
        from clinic_finance.own_case_rate_retro q join clinic_finance.doctor_contracts c on c.id = q.contract_id
       where q.status = 'pending';
      part := part || x;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'doctor_contract', 'kind', case when c.supersedes is null then 'new' else 'revision' end, 'id', c.id,
               'amount', null, 'rate', c.rate, 'fee_kind', c.fee_kind, 'fixed_amount', c.fixed_amount, 'doctor', c.doctor_name,
               'scope', c.service_scope, 'valid_from', c.valid_from, 'valid_to', c.valid_to, 'reference', c.reference,
               'at', c.created_at, 'by', (select a.name from public.admins a where a.id = c.created_by),
               'mine', c.created_by = me and not own,
               'approve_blocked', case
                 when c.supersedes is not null and not exists (select 1 from clinic_finance.doctor_contracts o where o.id = c.supersedes and o.status = 'active')
                   then 'العقد الأصلي لم يعد معتمدًا — ارفض التعديل'
                 when c.supersedes is not null and c.valid_from <= today then 'تاريخ سريان التعديل مضى — ارفضه واعمل تعديلًا جديدًا'
                 when c.supersedes is null and exists (select 1 from clinic_finance.doctor_contracts o where o.doctor_key = c.doctor_key
                        and o.service_scope = c.service_scope and o.status = 'active' and o.valid_from <= c.valid_to and o.valid_to >= c.valid_from)
                   then 'فترة العقد تتداخل مع عقد معتمد — ارفضه' end,
               'note_required', true, 'rpc', 'clinic_finance_doctor_command', 'action', 'contract_review') order by c.created_at), '[]'::jsonb)
        into x
        from clinic_finance.doctor_contracts c where c.status = 'pending';
      part := part || x;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'journal_correction', 'kind', 'journal_correction', 'id', jc.id,
               'amount', (select sum((li->>'debit')::numeric) from clinic_finance.manual_batches rb2, jsonb_array_elements(rb2.payload->'lines') li
                           where rb2.id = jc.replacement_batch),
               'entry', e.description, 'reference', rb.reference, 'reason', rb.note,
               'at', jc.created_at, 'by', (select a.name from public.admins a where a.id = jc.created_by), 'mine', jc.created_by = me,
               'approve_blocked', null, 'note_required', true, 'rpc', 'clinic_finance_ledger_command', 'action', 'correction_review') order by jc.created_at), '[]'::jsonb)
        into x
        from clinic_finance.journal_corrections jc
        left join clinic_finance.entries e on e.id = jc.entry_id left join clinic_finance.manual_batches rb on rb.id = jc.replacement_batch
       where jc.status = 'pending';
      part := part || x;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'manual_batch', 'kind', mb.kind, 'id', mb.id,
               'amount', (select sum((li->>'debit')::numeric) from jsonb_array_elements(mb.payload->'lines') li),
               'reference', mb.reference, 'reason', mb.note,
               'at', mb.created_at, 'by', (select a.name from public.admins a where a.id = mb.created_by), 'mine', mb.created_by = me,
               'approve_blocked', case when mb.kind = 'opening' and (exists (select 1 from clinic_finance.legacy_assets la where la.status = 'pending')
                                         or exists (select 1 from clinic_finance.advances ad where ad.status = 'pending' and ad.payload->>'legacy' = 'true'))
                                       then 'راجع استيراد الأصول والمقدمات القديمة قبل اعتماد الافتتاح العام' end,
               'note_required', true, 'rpc', 'clinic_finance_manual_command', 'action', 'review') order by mb.created_at), '[]'::jsonb)
        into x
        from clinic_finance.manual_batches mb
       where mb.status = 'pending'
         and not exists (select 1 from clinic_finance.journal_corrections jc where jc.reverse_batch = mb.id or jc.replacement_batch = mb.id);
      part := part || x;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'insurance_action', 'kind', ia.kind, 'id', ia.id,
               'amount', ia.amount, 'insurer', ic.insurer, 'claim', ic.reference, 'reference', ia.reference, 'reason', ia.reason,
               'at', ia.created_at, 'by', (select a.name from public.admins a where a.id = ia.created_by), 'mine', ia.created_by = me,
               'approve_blocked', case when ia.kind not in ('correction', 'resubmit') and ia.amount > clinic_finance.claim_due(ia.claim_id)
                                       then 'المبلغ أكبر من الرصيد الحالي للمطالبة — ارفضه' end,
               'note_required', true, 'rpc', 'clinic_finance_insurance_review', 'action', 'review') order by ia.created_at), '[]'::jsonb)
        into x
        from clinic_finance.insurance_actions ia left join clinic_finance.insurance_claims ic on ic.id = ia.claim_id
       where ia.status = 'pending';
      part := part || x;
    exception when others then null; end;
  end if;
  if jsonb_array_length(part) = 0 then return r; end if;
  select count(*) into n from jsonb_array_elements(part) e where not coalesce((e->>'mine')::boolean, false);
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part);
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< body <<<
insert into f3_res(chk, ok, detail) values ('00 body applied', to_regprocedure('clinic_finance.review_inbox_before_fin2b()') is not null, '');
do $chk$
declare su text := (select vv from f3_ctx where kk = 'su'); pu text := (select vv from f3_ctx where kk = 'pu');
  v jsonb; vp jsonb; src text; got int; want int; bad int; ok_all boolean := true; det text := ''; n_new int; mine_n int; c_new int;
  srcs text[] := array['legacy_asset', 'advance_refund', 'ec_post', 'ec_claim_pay', 'own_case_retro', 'doctor_contract', 'journal_correction',
    'manual_batch', 'pos_settlement', 'insurance_action'];
  q text[] := array[
    'select case when exists (select 1 from clinic_finance.manual_batches where kind = ''opening'' and status = ''approved'') then 0 else (select count(*) from clinic_finance.legacy_assets where status = ''pending'') end',
    'select count(*) from clinic_finance.advance_uses u join clinic_finance.advances ad on ad.id = u.advance_id where u.kind = ''refund'' and u.status = ''pending''',
    'select count(*) from clinic_finance.ec_post_batches where status = ''pending''',
    'select count(*) from clinic_finance.ec_claim_payments where status = ''pending''',
    'select count(*) from clinic_finance.own_case_rate_retro q join clinic_finance.doctor_contracts c on c.id = q.contract_id where q.status = ''pending''',
    'select count(*) from clinic_finance.doctor_contracts where status = ''pending''',
    'select count(*) from clinic_finance.journal_corrections where status = ''pending''',
    'select count(*) from clinic_finance.manual_batches mb where mb.status = ''pending'' and not exists (select 1 from clinic_finance.journal_corrections jc where jc.reverse_batch = mb.id or jc.replacement_batch = mb.id)',
    'select count(*) from clinic_finance.pos_settlements where status = ''pending''',
    'select count(*) from clinic_finance.insurance_actions where status = ''pending'''];
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pu, true);
  execute 'set local role authenticated';
  vp := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  for i in 1 .. array_length(srcs, 1) loop
    src := srcs[i];
    begin execute q[i] into want; exception when others then want := 0; end;
    select count(*) into got from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e where e->>'source' = src;
    det := det || src || ' ' || got || '/' || want || '; ';
    if got <> want then ok_all := false; end if;
  end loop;
  insert into f3_res(chk, ok, detail) values ('01 super admin sees every pending row of the ten', ok_all, det);
  select count(*) into bad from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e
   where e->>'source' = any(srcs) and (e->>'id' is null or e->>'rpc' is null or e->>'action' is null or e->>'mine' is null);
  insert into f3_res(chk, ok, detail) values ('02 every new row carries id + rpc + action + mine', bad = 0, bad || ' bad');
  select count(*), count(*) filter (where (e->>'mine')::boolean) into n_new, mine_n
    from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e where e->>'source' = any(srcs);
  c_new := coalesce((v#>>'{counts,requests}')::int, 0);
  insert into f3_res(chk, ok, detail) values ('03 list and orange count grow by the new rows',
    jsonb_array_length(coalesce(v->'requests', '[]'::jsonb)) = (select vv::int from f3_ctx where kk = 'old_n') + n_new
    and c_new = (select vv::int from f3_ctx where kk = 'old_c') + n_new - mine_n and mine_n = 0,
    'new=' || n_new || ' mine=' || mine_n || ' count ' || (select vv from f3_ctx where kk = 'old_c') || '→' || c_new);
  select count(*) into bad from jsonb_array_elements(coalesce(vp->'requests', '[]'::jsonb)) e where e->>'source' = any(srcs);
  insert into f3_res(chk, ok, detail) values ('04 nothing new for the page_manager', bad = 0, bad || ' rows');
end $chk$;
-- ===== seeded rows (Main 10's ask): one throwaway pending row of each of the ten kinds, made by a throwaway financial_manager (maker),
-- then REJECTED by the throwaway super_admin (checker) through the rpc/action/arguments the inbox button sends. Approval is not attempted
-- here: every approve path posts real ledger lines against live claims / contracts / bank balances. Existing ids are reused only as
-- foreign keys (an expenses-claims source row, a doctor contract, a journal entry, an insurance claim); nothing about them is printed.
-- legacy_asset: when the opening is already approved its RPC refuses every action and the inbox hides it — checked as hidden instead.
do $seed$
declare mu uuid := gen_random_uuid(); ma uuid; x uuid; y uuid; z uuid; k text; note text := ''; n_ok int := 0;
  ln jsonb := '[{"account":"1112","debit":1,"credit":0},{"account":"1111","debit":0,"credit":1}]'::jsonb;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (mu, 'authenticated', 'authenticated', 'f3-fm-dryrun-' || left(mu::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (mu, 'f3-fm-dryrun-' || left(mu::text, 8) || '@invalid.test', 'تجربة مالية (rollback)', 'financial_manager', true);
  select id into ma from public.admins where user_id = mu;
  insert into f3_ctx values ('ma', ma), ('mu', mu),
    ('legacy_hidden', exists (select 1 from clinic_finance.manual_batches where kind = 'opening' and status = 'approved')::text);
  foreach k in array array['legacy_asset', 'pos_settlement', 'advance_refund', 'ec_post', 'ec_claim_pay', 'own_case_retro', 'doctor_contract',
                           'journal_correction', 'manual_batch', 'insurance_action'] loop
    begin
      x := null;
      if k = 'legacy_asset' then
        insert into clinic_finance.legacy_assets(subject, reference, payload, created_by, token)
          values ('f3-dryrun-' || left(gen_random_uuid()::text, 8), 'f3-dryrun-' || gen_random_uuid(),
                  jsonb_build_object('amount', 1, 'accumulated', 0, 'months', 12, 'note', 'تجربة اختبار (rollback)'), ma, gen_random_uuid()) returning id into x;
      elsif k = 'pos_settlement' then
        insert into clinic_finance.pos_settlements(reference, gross, fee, created_by, token, payload)
          values ('f3-dryrun-' || gen_random_uuid(), 1, 0, ma, gen_random_uuid(), '{}'::jsonb) returning id into x;
      elsif k = 'advance_refund' then
        insert into clinic_finance.advances(patient_ref, amount, method, reference, payload, created_by, token, status)
          values ('f3-dryrun', 1, 'bank', 'f3-dryrun-' || gen_random_uuid(), '{}'::jsonb, ma, gen_random_uuid(), 'received') returning id into y;
        insert into clinic_finance.advance_uses(advance_id, kind, amount, reference, payload, created_by, token, status)
          values (y, 'refund', 1, 'f3-dryrun-' || gen_random_uuid(), jsonb_build_object('note', 'تجربة اختبار (rollback)'), ma, gen_random_uuid(), 'pending')
          returning id into x;
      elsif k = 'ec_post' then
        insert into clinic_finance.ec_post_batches(row_ids, total, created_by, token)
          values (array[gen_random_uuid()], 1, ma, gen_random_uuid()) returning id into x;
      elsif k = 'ec_claim_pay' then
        select r.id into y from clinic_finance.ec_source_rows r order by r.id limit 1;
        if y is null then raise exception 'no expenses-claims source row on this database'; end if;
        insert into clinic_finance.ec_claim_payments(claim_row_id, party, month, claim_no, claim_amount, amount, method, reference, note, created_by, token)
          values (y, 'vezeeta', date '2001-01-01', 'f3-dryrun', 0, 1, 'bank', 'f3-dryrun', 'تجربة اختبار (rollback)', ma, gen_random_uuid()) returning id into x;
      elsif k = 'own_case_retro' then
        select c.id into y from clinic_finance.doctor_contracts c
         where not exists (select 1 from clinic_finance.own_case_rate_retro q where q.contract_id = c.id and q.status in ('pending', 'approved'))
         order by (c.status = 'active') desc, c.created_at desc limit 1;
        if y is null then raise exception 'no doctor contract free for a retro request'; end if;
        insert into clinic_finance.own_case_rate_retro(contract_id, doctor_key, rate, effective_from, reason, requested_by, token)
          select y, c.doctor_key, 1, date_trunc('month', (now() at time zone 'Africa/Cairo'))::date, 'تجربة اختبار (rollback)', ma, gen_random_uuid()
            from clinic_finance.doctor_contracts c where c.id = y returning id into x;
      elsif k = 'doctor_contract' then
        insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction,
                                                    refund_policy, reference, payload, created_by, token)
          values ('f3-dryrun-' || left(gen_random_uuid()::text, 8), 'تجربة (rollback)', 'f3-dryrun', date '2099-01-01', date '2099-12-31', 1, 'performed',
                  'service', 'none', 'proportional_revenue', 'f3-dryrun-' || gen_random_uuid(), '{}'::jsonb, ma, gen_random_uuid()) returning id into x;
      elsif k = 'journal_correction' then
        select e.id into z from clinic_finance.entries e
         where not exists (select 1 from clinic_finance.journal_corrections j where j.entry_id = e.id and j.status in ('pending', 'approved'))
           and not exists (select 1 from clinic_finance.manual_batches b where b.kind = 'reversal' and b.payload->>'entry_id' = e.id::text and b.status in ('pending', 'approved'))
         order by e.created_at desc limit 1;
        if z is null then raise exception 'no journal entry free for a correction'; end if;
        insert into clinic_finance.manual_batches(kind, reference, note, payload, created_by, token)
          values ('reversal', 'f3-dryrun-' || gen_random_uuid(), 'تجربة اختبار (rollback)', jsonb_build_object('entry_id', z, 'lines', ln), ma, gen_random_uuid()) returning id into y;
        insert into clinic_finance.manual_batches(kind, reference, note, payload, created_by, token)
          values ('correction', 'f3-dryrun-' || gen_random_uuid(), 'تجربة اختبار (rollback)', jsonb_build_object('lines', ln), ma, gen_random_uuid()) returning id into x;
        insert into clinic_finance.journal_corrections(entry_id, reverse_batch, replacement_batch, created_by)
          values (z, y, x, ma) returning id into x;
      elsif k = 'manual_batch' then
        insert into clinic_finance.manual_batches(kind, reference, note, payload, created_by, token)
          values ('correction', 'f3-dryrun-' || gen_random_uuid(), 'تجربة اختبار (rollback)', jsonb_build_object('lines', ln), ma, gen_random_uuid()) returning id into x;
      elsif k = 'insurance_action' then
        select c.id into y from clinic_finance.insurance_claims c order by c.id limit 1;
        if y is null then raise exception 'no insurance claim on this database'; end if;
        insert into clinic_finance.insurance_actions(claim_id, kind, amount, reference, reason, created_by, token, payload)
          values (y, 'correction', 1, 'f3-dryrun', 'تجربة اختبار (rollback)', ma, gen_random_uuid(), '{}'::jsonb) returning id into x;
      end if;
      insert into f3_ctx values ('id_' || k, x); n_ok := n_ok + 1;
    exception when others then note := note || k || ': ' || left(sqlerrm, 90) || '; '; end;
  end loop;
  insert into f3_res(chk, ok, detail) values ('06 ten throwaway pending rows seeded (maker = throwaway financial_manager)', n_ok = 10,
    n_ok || '/10 ' || coalesce(nullif(note, ''), 'ok'));
end $seed$;
do $seen$
declare su text := (select vv from f3_ctx where kk = 'su'); mu text := (select vv from f3_ctx where kk = 'mu'); pu text := (select vv from f3_ctx where kk = 'pu');
  hid boolean := (select vv from f3_ctx where kk = 'legacy_hidden') = 'true';
  v jsonb; vm jsonb; vp jsonb; e jsonb; k text; ok1 boolean := true; ok2 boolean := true; ok3 boolean := true; d1 text := ''; d2 text := ''; d3 text := '';
  ks text[] := array['legacy_asset', 'pos_settlement', 'advance_refund', 'ec_post', 'ec_claim_pay', 'own_case_retro', 'doctor_contract',
                     'journal_correction', 'manual_batch', 'insurance_action'];
  rpcs text[] := array['clinic_finance_legacy_asset', 'clinic_finance_bank_command', 'clinic_booking_command', 'clinic_finance_expenses_claims',
                       'clinic_finance_expenses_claims', 'clinic_finance_own_case_retro', 'clinic_finance_doctor_command', 'clinic_finance_ledger_command',
                       'clinic_finance_manual_command', 'clinic_finance_insurance_review'];
  acts text[] := array['review', 'pos_review', 'refund_review', 'post_review', 'claim_pay_review', 'review', 'contract_review', 'correction_review',
                       'review', 'review'];
  ids jsonb := (select coalesce(jsonb_object_agg(substr(kk, 4), vv), '{}'::jsonb) from f3_ctx where kk like 'id\_%');
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mu, true);
  execute 'set local role authenticated';
  vm := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pu, true);
  execute 'set local role authenticated';
  vp := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  for i in 1 .. array_length(ks, 1) loop
    k := ks[i];
    if ids->>k is null then continue; end if;
    e := null;
    select q into e from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q where q->>'source' = k and q->>'id' = ids->>k;
    if k = 'legacy_asset' and hid then
      if e is not null then ok1 := false; d1 := d1 || k || ' listed although the opening is approved; ';
      else d1 := d1 || k || ' hidden (opening approved) ok; '; end if;
    elsif e is null or e->>'rpc' <> rpcs[i] or e->>'action' <> acts[i] or coalesce((e->>'mine')::boolean, true) then
      ok1 := false; d1 := d1 || k || ' ' || coalesce(e->>'rpc', 'missing') || '/' || coalesce(e->>'action', '-') || ' mine=' || coalesce(e->>'mine', '-') || '; ';
    else d1 := d1 || k || ' ok; '; end if;
    e := null;
    select q into e from jsonb_array_elements(coalesce(vm->'requests', '[]'::jsonb)) q where q->>'source' = k and q->>'id' = ids->>k;
    if e is not null and not coalesce((e->>'mine')::boolean, false) then ok2 := false; d2 := d2 || k || ' decidable by maker; '; end if;
    if exists (select 1 from jsonb_array_elements(coalesce(vp->'requests', '[]'::jsonb)) q where q->>'id' = ids->>k) then
      ok3 := false; d3 := d3 || k || '; '; end if;
  end loop;
  insert into f3_ctx values ('c_chk', coalesce(v#>>'{counts,requests}', '0'));
  insert into f3_res(chk, ok, detail) values ('07 checker sees each seeded row, not mine, with the right rpc/action', ok1, d1);
  insert into f3_res(chk, ok, detail) values ('08 maker never gets a decidable seeded row', ok2, coalesce(nullif(d2, ''), 'ok'));
  insert into f3_res(chk, ok, detail) values ('09 page_manager sees none of the seeded rows', ok3, coalesce(nullif(d3, ''), 'ok'));
end $seen$;
do $decide$
declare su text := (select vv from f3_ctx where kk = 'su'); v jsonb; e jsonb; r text; det text := ''; ok_all boolean := true; n_dec int := 0; gone int; n_after int;
  ids jsonb := (select coalesce(jsonb_object_agg(substr(kk, 4), vv), '{}'::jsonb) from f3_ctx where kk like 'id\_%');
  rows jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  -- the listed seeded rows, decided with exactly the arguments the inbox button sends («رفض» + note)
  select coalesce(jsonb_agg(q), '[]'::jsonb) into rows from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q
   where q->>'id' in (select value from jsonb_each_text(ids)) and q->>'source' in (select key from jsonb_each_text(ids));
  for e in select * from jsonb_array_elements(rows) loop
    begin
      execute 'set local role authenticated';
      if e->>'rpc' = 'clinic_finance_insurance_review' then
        execute 'select public.clinic_finance_insurance_review(p_id => $1, p_approve => false, p_note => $2)' using (e->>'id')::uuid, 'اختبار رفض (rollback)';
      elsif e->>'rpc' = 'clinic_finance_expenses_claims' then
        execute 'select public.clinic_finance_expenses_claims(p_action => $1, p => $2)'
          using e->>'action', jsonb_build_object('id', e->>'id', 'ok', false, 'note', 'اختبار رفض (rollback)');
      else
        execute format('select public.%I(p_action => $1, p_payload => $2, p_token => $3)', e->>'rpc')
          using e->>'action', jsonb_build_object('id', e->>'id', 'approve', false, 'note', 'اختبار رفض (rollback)'), gen_random_uuid();
      end if;
      execute 'reset role';
      r := 'rejected'; n_dec := n_dec + 1;
    exception when others then r := 'refused: ' || left(sqlerrm, 90); ok_all := false; end;
    execute 'reset role';
    det := det || (e->>'source') || ' ' || r || '; ';
  end loop;
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  select count(*) into gone from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q where q->>'id' in (select value from jsonb_each_text(ids));
  n_after := coalesce((v#>>'{counts,requests}')::int, 0);
  insert into f3_res(chk, ok, detail) values ('10 each listed seeded row rejected by its listed rpc as the checker; all gone, count drops by that many',
    ok_all and n_dec = jsonb_array_length(rows) and gone = 0 and n_after = (select vv::int from f3_ctx where kk = 'c_chk') - n_dec,
    det || 'decided ' || n_dec || ' count ' || (select vv from f3_ctx where kk = 'c_chk') || '→' || n_after);
end $decide$;
-- >>> rollback >>>
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_fin2b() set schema public;
alter function public.review_inbox_before_fin2b() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< rollback <<<
insert into f3_res(chk, ok, detail) values ('05 rollback block restores the previous inbox exactly',
  to_regprocedure('clinic_finance.review_inbox_before_fin2b()') is null
  and md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = (select vv from f3_ctx where kk = 'inbox_md5')
  and has_function_privilege('authenticated', 'public.clinic_review_inbox()', 'execute')
  and not has_function_privilege('anon', 'public.clinic_review_inbox()', 'execute'), '');
select chk, ok, detail from f3_res
union all select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from f3_res
order by 1;
rollback;
