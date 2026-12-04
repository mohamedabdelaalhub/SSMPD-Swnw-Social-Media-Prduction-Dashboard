// ci:fast
// «صرف جزء من مستحقات الطبيب» (20261205200000, PGlite): the REAL migration + rollback over stand-ins of the existing payout pieces
// (require_access / allowed, rx_dues computed from desk_payout_rx like the live one, cash_limit, doctor_command('payout') with its
// payable-now cap + own open cash shift, invoice_fully_paid).
//   - 2,450 over three reception invoices (1,000 + 1,500 + 1,500): the first whole, the second 1,450, the third untouched → what stays
//     payable is exactly 50 + 1,500 = 1,550 = payload.partial.remaining; finance invoices are paid whole only (skipped when they do not fit);
//   - refused: more than the ticked invoices, a split that needs a finance invoice cut, cash NET above the shift's available cash (pending
//     cash payouts on that shift are reserved), no cash shift, a role without «create»; the same token replays, a different amount on it
//     is refused; withholding counts: the NET is checked against the cash;
//   - doctor_payout_cash: open shift only; doctor_payout_receipt: lines with fee and part paid, remaining, names; create/review only;
//   - grants, rollback, apply again; the live dry-run carries the exact body and runs as the real roles.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const U = (n) => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon;
    create schema clinic_finance; create schema clinic_reception;
    create table public.admins(id uuid primary key, name text, role text);
    create table public.t_me(id uuid);
    create table clinic_finance.registers(id uuid primary key, name text);
    create table clinic_finance.shifts(id uuid primary key, register_id uuid, cashier_id uuid, status text);
    create table clinic_finance.t_cash(shift_id uuid primary key, amount numeric);
    create table clinic_finance.invoices(id uuid primary key, reference text, description text, voided boolean default false, created_at timestamptz);
    create table clinic_finance.doctor_accruals(doctor_key text, invoice_id uuid, delta numeric);
    create table clinic_finance.doctor_contracts(doctor_key text, doctor_name text, created_at timestamptz default now());
    create table clinic_finance.doctor_payouts(id uuid primary key default gen_random_uuid(), doctor_key text, gross numeric, withheld numeric, method text, shift_id uuid,
      reference text, payload jsonb, created_by uuid, token uuid, created_at timestamptz default now(), status text default 'pending', reviewed_by uuid, reviewed_at timestamptz, unique(created_by, token));
    create table clinic_finance.doctor_payout_invoices(payout_id uuid, invoice_id uuid, doctor_key text, fee numeric, primary key(payout_id, invoice_id));
    create table clinic_finance.desk_payout_rx(payout_id uuid, rx_invoice_id uuid, doctor_key text, fee numeric, primary key(payout_id, rx_invoice_id));
    create table clinic_finance.audit(actor uuid, action text, entity_id uuid, detail jsonb);
    create table clinic_finance.t_payable(doctor_key text primary key, amount numeric);
    create table clinic_reception.providers(id uuid primary key default gen_random_uuid(), doctor_key text, name text, department text);
    create table clinic_reception.orders(id uuid primary key, snapshot jsonb);
    create table clinic_reception.invoices(id uuid primary key, invoice_no bigint, description text, order_id uuid, created_at timestamptz);
    create table clinic_reception.t_fee(invoice_id uuid primary key, doctor_key text, fee numeric, paid boolean default true);
    create function public.me() returns uuid language sql stable as $$ select id from public.t_me limit 1 $$;
    create function clinic_finance.allowed(p text) returns boolean language sql stable as $$
      select exists(select 1 from public.admins a where a.id = public.me() and (a.role in ('financial_manager','general_manager','super_admin','accountant'))) $$;
    create function clinic_finance.require_access(p text) returns uuid language plpgsql as $$
      begin if not clinic_finance.allowed(p) then raise exception 'غير مصرح' using errcode = '42501'; end if; return public.me(); end $$;
    create function clinic_finance.invoice_fully_paid(p uuid) returns boolean language sql stable as $$ select true $$;
    create function clinic_finance.cash_limit(p uuid) returns numeric language sql stable as $$ select coalesce((select amount from clinic_finance.t_cash where shift_id = p), 0) $$;
    create function clinic_finance.desk_rx_fees(p_doctor text) returns table(invoice_id uuid, reference text, description text, amount numeric, fee numeric, created_at timestamptz, paid boolean)
      language sql stable as $$ select i.id, 'RX-' || i.invoice_no, i.description, f.fee, f.fee, i.created_at, f.paid from clinic_reception.t_fee f join clinic_reception.invoices i on i.id = f.invoice_id where f.doctor_key = p_doctor $$;
    create function clinic_finance.rx_dues(p_doctor text) returns table(invoice_id uuid, reference text, created_at timestamptz, fee numeric, left_fee numeric, paid boolean, pending boolean)
      language sql stable as $$
      select r.invoice_id, r.reference, r.created_at, r.fee, r.fee - coalesce((select sum(k.fee) from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts q on q.id = k.payout_id
             where k.doctor_key = p_doctor and k.rx_invoice_id = r.invoice_id and q.status in ('pending','approved')), 0), r.paid, false
        from clinic_finance.desk_rx_fees(p_doctor) r $$;
    create function public.clinic_finance_doctor_payout_invoices(a text, b uuid[], c numeric, d numeric, e text, f uuid, g text, h date, i date, j uuid) returns uuid language sql as $$ select null::uuid $$;
    create function public.clinic_finance_doctor_command(p_action text, p_payload jsonb, p_token uuid) returns uuid language plpgsql security definer as $$
    declare me uuid := clinic_finance.require_access('create'); v uuid; g numeric := (p_payload->>'gross')::numeric; pend numeric;
    begin
      if p_action = 'payout' then
        pend := coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key = p_payload->>'doctor_key' and status = 'pending'), 0);
        if g + pend > (select amount from clinic_finance.t_payable where doctor_key = p_payload->>'doctor_key') then raise exception 'المبلغ يتجاوز المستحق للصرف الآن'; end if;
        if (p_payload->>'withheld')::numeric is distinct from round(g * (p_payload->>'tax_pct')::numeric / 100, 2) + round(g * (p_payload->>'withholding_pct')::numeric / 100, 2) then raise exception 'withheld'; end if;
        if p_payload->>'method' = 'cash' and not exists (select 1 from clinic_finance.shifts where id = (p_payload->>'shift_id')::uuid and status = 'open' and cashier_id = me) then raise exception 'اختر وردية مفتوحة تخصك'; end if;
        insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, shift_id, reference, payload, created_by, token)
          values (p_payload->>'doctor_key', g, (p_payload->>'withheld')::numeric, p_payload->>'method', case when p_payload->>'method' = 'cash' then (p_payload->>'shift_id')::uuid end, p_payload->>'reference', p_payload, me, p_token) returning id into v;
        return v;
      elsif p_action = 'payout_review' then
        update clinic_finance.doctor_payouts set status = 'approved', reviewed_by = me, reviewed_at = now() where id = (p_payload->>'id')::uuid and created_by <> me returning id into v;
        if v is null then raise exception 'لا يمكنك اعتماد طلبك'; end if; return v;
      end if; return null;
    end $$;
    insert into public.admins values ('${U(1)}','محاسب تجربة','accountant'),('${U(2)}','مدير مالي تجربة','financial_manager'),('${U(3)}','استقبال تجربة','reception');
    insert into clinic_finance.registers values ('${U(11)}','خزينة الاستقبال الرئيسية');
    insert into clinic_finance.shifts values ('${U(21)}','${U(11)}','${U(1)}','open'),('${U(22)}','${U(11)}','${U(1)}','submitted');
    insert into clinic_finance.t_cash values ('${U(21)}', 2450);
    insert into clinic_finance.t_payable values ('D1', 100000);
    insert into clinic_finance.doctor_contracts(doctor_key, doctor_name) values ('D1','د. تجربة');
    insert into clinic_reception.providers(doctor_key, name, department) values ('D1','د. تجربة','الباطنة');
    insert into clinic_reception.invoices values ('${U(31)}',1201,'كشف','${U(41)}','2026-12-01'),('${U(32)}',1215,'كشف ومتابعة',null,'2026-12-02'),('${U(33)}',1230,'كشف',null,'2026-12-03');
    insert into clinic_reception.orders values ('${U(41)}','{"name":"كشف باطنة"}');
    insert into clinic_reception.t_fee values ('${U(31)}','D1',1000),('${U(32)}','D1',1500),('${U(33)}','D1',1500);
    insert into clinic_finance.invoices values ('${U(51)}','INV-1','خدمة حسابات',false,'2026-11-30');
    insert into clinic_finance.doctor_accruals values ('D1','${U(51)}',500);
    insert into public.t_me values ('${U(1)}');`);
  const as = (id) => db.exec(`delete from public.t_me; insert into public.t_me values ('${id}')`);
  const M = fs.readFileSync('supabase/migrations/20261205200000_doctor_partial_payout.sql', 'utf8');
  const R = fs.readFileSync('supabase/rollbacks/20261205200000_doctor_partial_payout.rollback.sql', 'utf8');
  await db.exec(M);
  const q = async (sql) => (await db.query(sql)).rows;
  const left = async () => Object.fromEntries((await q(`select reference, left_fee from clinic_finance.rx_dues('D1') order by reference`)).map((r) => [r.reference, Number(r.left_fee)]));
  const partial = (ids, amt, method = 'bank', shift = null, tok = U(900), tax = 0) =>
    db.query(`select public.clinic_finance_doctor_payout_partial('D1', array[${ids.map((i) => `'${i}'::uuid`).join(',')}], ${amt}, ${tax}, 0, '${method}', ${shift ? `'${shift}'` : 'null'}, 'REF-1', '2026-11-01', '2026-12-04', '${tok}') id`).then((r) => r.rows[0].id);
  const err = (p, re, msg) => assert.rejects(p, re, msg);

  // 1) 2,450 over three reception invoices → 1,000 whole + 1,450 of the second; the third untouched; the rest stays payable
  const p1 = await partial([U(31), U(32), U(33)], 2450, 'bank', null, U(901));
  assert.deepEqual((await q(`select rx_invoice_id, fee from clinic_finance.desk_payout_rx where payout_id = '${p1}' order by rx_invoice_id`)).map((r) => [r.rx_invoice_id, Number(r.fee)]), [[U(31), 1000], [U(32), 1450]]);
  const pay1 = (await q(`select gross, payload from clinic_finance.doctor_payouts where id = '${p1}'`))[0];
  assert.equal(Number(pay1.gross), 2450); assert.equal(Number(pay1.payload.partial.selected_total), 4000); assert.equal(Number(pay1.payload.partial.remaining), 1550);
  assert.equal(pay1.payload.partial.cut_invoice, U(32)); assert.equal(Number(pay1.payload.partial.cut_part), 1450);
  assert.deepEqual(pay1.payload.invoice_ids, [U(31), U(32)]); assert.deepEqual(pay1.payload.partial.selected_ids, [U(31), U(32), U(33)]);
  assert.deepEqual(await left(), { 'RX-1201': 0, 'RX-1215': 50, 'RX-1230': 1500 }, 'what stays payable = 50 + 1,500 = the remaining 1,550');
  // replay: same token → same id; same token another amount → refused
  assert.equal(await partial([U(31), U(32), U(33)], 2450, 'bank', null, U(901)), p1, 'same token replays');
  await err(partial([U(31), U(32), U(33)], 2000, 'bank', null, U(901)), /مفتاح طلب مختلف/);
  // approval by the financial manager (maker-checker in doctor_command); the creator cannot
  await err(db.query(`select public.clinic_finance_doctor_command('payout_review', '{"id":"${p1}"}', '${U(902)}')`), /لا يمكنك اعتماد طلبك/);
  await as(U(2)); await db.query(`select public.clinic_finance_doctor_command('payout_review', '{"id":"${p1}"}', '${U(902)}')`); await as(U(1));
  assert.deepEqual(await left(), { 'RX-1201': 0, 'RX-1215': 50, 'RX-1230': 1500 }, 'after approval the rest still payable');
  // receipt
  const rc = (await q(`select public.clinic_finance_doctor_payout_receipt('${p1}') r`))[0].r;
  assert.equal(rc.doctor_name, 'د. تجربة'); assert.equal(rc.department, 'الباطنة'); assert.equal(rc.created_by_name, 'محاسب تجربة'); assert.equal(rc.reviewed_by_name, 'مدير مالي تجربة');
  assert.deepEqual(rc.lines.map((l) => [l.reference, l.service, Number(l.fee), Number(l.paid)]), [['RX-1201', 'كشف باطنة', 1000, 1000], ['RX-1215', 'كشف ومتابعة', 1500, 1450]]);
  assert.equal(Number(rc.partial.remaining), 1550); assert.equal(Number(rc.net), 2450);
  // 2) the remainder of RX-1215 (50) is payable next time
  const p2 = await partial([U(32)], 50, 'bank', null, U(903)); assert.equal(Number((await q(`select fee from clinic_finance.desk_payout_rx where payout_id = '${p2}'`))[0].fee), 50);
  assert.equal((await left())['RX-1215'], 0);
  await err(partial([U(32)], 10, 'bank', null, U(904)), /مشمولة بطلب صرف سابق/, 'nothing left on it');
  // 3) more than the ticked invoices
  await err(partial([U(33)], 1500.01, 'bank', null, U(905)), /أكبر من مجموع الفواتير المحددة/);
  // 4) finance invoices are whole only: 300 over [INV-1 (500)] alone cannot be split; with a reception invoice the finance one is skipped
  await err(partial([U(51)], 300, 'bank', null, U(906)), /فواتير الحسابات بتتصرف كاملة/);
  const p4 = await partial([U(51), U(33)], 300, 'bank', null, U(907));
  assert.equal((await q(`select count(*)::int n from clinic_finance.doctor_payout_invoices where payout_id = '${p4}'`))[0].n, 0, 'INV-1 skipped (stays payable)');
  assert.equal(Number((await q(`select fee from clinic_finance.desk_payout_rx where payout_id = '${p4}'`))[0].fee), 300);
  const p5 = await partial([U(51), U(33)], 900, 'bank', null, U(908));
  assert.equal(Number((await q(`select fee from clinic_finance.doctor_payout_invoices where payout_id = '${p5}'`))[0].fee), 500, 'finance invoice first, whole');
  assert.equal(Number((await q(`select fee from clinic_finance.desk_payout_rx where payout_id = '${p5}'`))[0].fee), 400);
  // 5) cash: available = cash_limit − NET of pending cash payouts on that shift
  const cash = async () => (await q(`select public.clinic_finance_doctor_payout_cash('${U(21)}') r`))[0].r;
  assert.deepEqual([Number((await cash()).cash), Number((await cash()).reserved), Number((await cash()).available), (await cash()).register_name], [2450, 0, 2450, 'خزينة الاستقبال الرئيسية']);
  await err(db.query(`select public.clinic_finance_doctor_payout_cash('${U(22)}')`), /اختر وردية نقدية مفتوحة/, 'closed shift');
  await err(partial([U(33)], 800, 'cash', null, U(909)), /اختر الوردية النقدية/);
  await err(partial([U(33)], 800, 'cash', U(22), U(910)), /اختر وردية نقدية مفتوحة/);
  await db.exec(`update clinic_finance.t_cash set amount = 700`);
  await err(partial([U(33)], 800, 'cash', U(21), U(911)), /المبلغ أكبر من النقدية الموجودة في خزينة الاستقبال الرئيسية \(المتاح 700/);
  const p6 = await partial([U(33)], 700, 'cash', U(21), U(912)); assert.ok(p6);
  assert.equal(Number((await cash()).reserved), 700); assert.equal(Number((await cash()).available), 0, 'pending cash payout reserved');
  await err(partial([U(33)], 1, 'cash', U(21), U(913)), /المتاح 0/);
  // withholding: the NET leaves the drawer — gross 1,000 with 0% is refused at 900 available, with 10% withheld (net 900) it passes
  await db.exec(`insert into clinic_reception.invoices values ('${U(34)}',1240,'جلسة',null,'2026-12-04'); insert into clinic_reception.t_fee values ('${U(34)}','D1',1000)`);
  await db.exec(`update clinic_finance.t_cash set amount = 1600`);   // reserved 700 → available 900
  await err(partial([U(34)], 1000, 'cash', U(21), U(915), 0), /المتاح 900/);
  const p7 = await partial([U(34)], 1000, 'cash', U(21), U(916), 10); assert.ok(p7, 'gross 1,000 with 10% withheld = net 900 ≤ 900');
  assert.equal(Number((await q(`select withheld from clinic_finance.doctor_payouts where id = '${p7}'`))[0].withheld), 100);
  // 6) roles: reception (no create) refused everywhere
  await as(U(3));
  await err(partial([U(33)], 10, 'bank', null, U(917)), /غير مصرح/); await err(db.query(`select public.clinic_finance_doctor_payout_cash('${U(21)}')`), /غير مصرح/);
  await err(db.query(`select public.clinic_finance_doctor_payout_receipt('${p1}')`), /غير مصرح/);
  await as(U(1));
  // grants
  const priv = async (f, r = 'authenticated') => (await q(`select has_function_privilege('${r}', '${f}', 'execute') p`))[0].p;
  assert.equal(await priv('clinic_finance.payout_cash(uuid)'), false);
  for (const f of ['public.clinic_finance_doctor_payout_cash(uuid)', 'public.clinic_finance_doctor_payout_partial(text,uuid[],numeric,numeric,numeric,text,uuid,text,date,date,uuid)', 'public.clinic_finance_doctor_payout_receipt(uuid)']) {
    assert.equal(await priv(f), true, f); assert.equal(await priv(f, 'anon'), false, f + ' anon'); }
  await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(R);
  assert.equal((await q(`select to_regprocedure('public.clinic_finance_doctor_payout_partial(text,uuid[],numeric,numeric,numeric,text,uuid,text,date,date,uuid)') p`))[0].p, null, 'rollback drops');
  assert.deepEqual((await left())['RX-1230'], 1500 - 300 - 400 - 700, 'payouts made stay ordinary payouts after rollback');
  await db.exec(M); assert.ok((await cash()).register_name, 'applies again');
  const LIVE = fs.readFileSync('tests/doctor-partial-payout-live-rollback.sql', 'utf8');
  assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
  for (const r of ['financial_manager', 'general_manager', 'super_admin', 'reception']) assert.match(LIVE, new RegExp("'" + r + "'"));
  assert.match(LIVE, /dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3/); assert.match(LIVE, /\nrollback;\s*$/);
  console.log('doctor-partial-payout-sql: ok');
})().catch((e) => { console.error(e); process.exit(1); });
