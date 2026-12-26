// ci:fast
// 20261224400000 «صفحة المورد»: PGlite with the REAL supplier migrations. The list's total = the sum of supplier_balance and every page's balance = supplier_balance, whatever moved it
// (a refund, a receivable opening, a bounced cheque, a charge, a part-linked payment); ages, credit days and lateness; who may read and write; the new fields with their audit row; the
// private files; nothing existing changed; exact rollback; the live dry-run holds the same body.
const { PGlite } = require('@electric-sql/pglite'), assert = require('node:assert/strict');
const F = require('./fixtures/supplier-page.cjs'), { U, S, IT, read } = F;
const M = read('supabase/migrations/20261224400000_supplier_page.sql'), RB = read('supabase/rollbacks/20261224400000_supplier_page.rollback.sql'), L = read('tests/supplier-page-live-rollback.sql');
const cut = (s, a, b) => s.split('-- >>> ' + a + ' >>>\n')[1].split('-- <<< ' + b + ' <<<')[0];
assert.ok(L.includes('-- >>> body >>>\n' + cut(M, 'body', 'body') + '-- <<< body <<<'), 'live body == migration body');
assert.ok(L.includes('-- >>> rollback >>>\n' + cut(RB, 'rollback', 'rollback') + '-- <<< rollback <<<'), 'live rollback == rollback file'); assert.ok(/\nrollback;\s*$/.test(L));
(async () => {
  const db = await F.stand(new PGlite()), D = F.drawn(); await db.exec(D.sql);
  const one = async (s, a) => (await db.query(s, a || [])).rows[0];
  const defs = `select md5(string_agg(pg_get_functiondef(p.oid), '' order by p.oid::regprocedure::text)) v from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance','public') and p.prokind = 'f'`;
  const before = (await one(defs)).v, money0 = async () => (await one(`select md5(concat((select string_agg(e::text,'') from clinic_finance.supplier_events e),(select string_agg(a::text,'') from clinic_finance.supplier_actions a),(select string_agg(l::text,'') from clinic_finance.lines l))) v`)).v;
  // the live dry-run, as written, on the same data
  { const rows = (await db.exec(L)).find(r => r.fields && r.fields.some(f => f.name === 'chk')).rows; for (const r of rows) assert.equal(r.ok, true, 'live row ' + r.chk + ' — ' + r.detail); assert.equal(rows.length, 21); assert.equal((await one(defs)).v, before); await db.exec(`set request.jwt.claim.sub=''`); }
  await db.exec(M);
  await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const run = async (who, a, p = {}, set = '') => {
    await db.exec(`set t.me='${who}';set t.sup='';set t.other_branch='';${set}set role authenticated`);
    try { return (await db.query('select public.clinic_finance_supplier_page($1,$2::jsonb) v', [a, JSON.stringify(p)])).rows[0].v; } finally { await db.exec('reset role;reset t.sup;reset t.other_branch'); }
  };
  const ACC = U(1), FM = U(2), m1 = await money0(), num = Number;
  // the drawn list
  let R = await run(ACC, 'list'); const by = k => R.suppliers.find(s => s.id === S[k]);
  assert.equal(num(R.owed), 93300); assert.equal(num(R.owed_to_us), 2200);
  assert.deepEqual(['a30', 'a45', 'a99', 'balance'].map(k => num(by('amal')[k])), [15250, 14000, 12000, 41250]);
  assert.deepEqual(['a30', 'a45', 'a99', 'free', 'balance', 'can_link'].map(k => num(by('noor')[k])), [19700, 0, 15000, 5000, 29700, 1]);
  assert.equal(num(by('delta').pending_pay), 6000); assert.equal(num(by('salam').balance), -2200); assert.equal(num(by('care').balance), 0); assert.equal(num(by('care').last_amount), 3100);
  assert.ok(by('noor').refs.includes('4602'), 'an invoice number finds its supplier');
  const sums = async () => {
    R = await run(ACC, 'list'); const t = num((await one('select sum(clinic_finance.supplier_balance(id)) v from public.inventory_suppliers')).v);
    assert.equal(Math.round((num(R.owed) - num(R.owed_to_us)) * 100), Math.round(t * 100), 'the list adds up to the official balances');
    for (const s of R.suppliers) {
      const b = num((await one('select clinic_finance.supplier_balance($1) v', [s.id])).v), p = await run(ACC, 'page', { supplier_id: s.id });
      assert.equal(num(p.balance), b); assert.equal(num(s.balance), b);
      assert.ok(Math.abs(num(p.lines) - num(p.free_total) + num(p.other) - b) < 0.005, 'the parts make the balance'); assert.ok(Math.abs(num(s.lines) - num(s.free) + num(s.other) - b) < 0.005);
      assert.ok(Math.abs(p.other_rows.reduce((t, x) => t + num(x.amount), 0) - num(p.other)) < 0.005, 'what else moved it is listed'); assert.ok(Math.abs(p.open.reduce((t, x) => t + num(x.left), 0) - num(p.lines)) < 0.005);
      assert.ok(!p.other_rows.some(x => x.label === 'فرق مالوش تفصيل'), 'every movement has its line: ' + JSON.stringify(p.other_rows));
    }
  };
  await sums();
  // the drawn page
  let p = await run(ACC, 'page', { supplier_id: S.noor });
  assert.deepEqual(p.open.map(x => [x.reference, x.age, num(x.left), x.due]), [['4602', 46, 15000, null], ['4655', 27, 12400, null], ['4710', 9, 7300, null]]);
  assert.deepEqual([num(p.open[0].returns), num(p.open[0].paid)], [1500, 8000]);
  assert.deepEqual(p.settled.map(x => [x.reference, x.method, x.payments]), [['4518', 'instapay', 1], ['4471', 'bank', 1]]); assert.ok(/^SP-\d{4}-\d{6}$/.test(p.settled[0].no));
  assert.deepEqual(p.free.map(x => [x.kind, num(x.amount), x.can_link, x.method]), [['action', 5000, true, 'cash']]);
  assert.deepEqual(p.payments.map(x => [num(x.amount), x.for, num(x.wht), x.cheque]), [[8000, '4602', 0, '000418'], [9600, '4518', 0, null], [18200, '4471', 182, null]]);
  assert.deepEqual(p.requests.map(x => [x.kind, x.status, num(x.amount), x.for, x.reason]), [['supplier_return', 'pending', 900, '4655', null], ['supplier_payment', 'rejected', 15000, '4602', 'صورة الفاتورة مش مرفقة']]);
  assert.deepEqual(p.returns.map(x => [num(x.amount), x.for]), [[1500, '4602']]); assert.deepEqual(p.cheques.map(x => [x.no, x.status]), [['000418', 'open']]); assert.equal(p.notices[0].no, 'WHT-2026-000012');
  const it = nm => p.items.find(x => x.name.startsWith(nm)); assert.deepEqual([num(it('جوانتي').price), num(it('جوانتي').before)], [142, 135]); assert.equal(it('شاش').before, null);
  assert.deepEqual([p.can_create, p.can_review, p.supplier.can_bank], [true, false, true]); assert.equal(p.can_return, false, 'no store permission → no return'); assert.equal((await run(FM, 'page', { supplier_id: S.noor })).can_return, true);
  // whatever else moves a balance is said, not hidden
  const X = U(601), Y = U(602), Z = U(603); await db.exec(`insert into public.inventory_suppliers(id,name,active) values('${X}','مورد حالات',true),('${Y}','مورد لينا عنده',false),('${Z}','مورد من غير حركة',true);`);
  const i1 = F.invoice(X, 'X-1', 50, [[IT.box, 1, 1000]]), i2 = F.invoice(X, 'X-2', 10, [[IT.box, 1, 700]]), op = F.opening(X, 400, 90, 'payable', 'OB-X'); await db.exec(i1.sql + i2.sql + op.sql);
  await db.exec(F.payment(X, 600, 5, { method: 'cheque', ref: 'شيك 77', links: [[i1.id, 600]], cheque: ['77', 'بنك', 3, 'bounced'] }).sql + F.event(X, 600, 3, 'شيك مرتد — رقم 77 — تجربة'));
  await db.exec(F.payment(X, 250, 20, { ref: 'TRX-OP', links: [[op.id, 150, 'opening']] }).sql + F.event(X, 90, 8, 'مصاريف نقل على المورد') + F.payment(X, 40, 6, { kind: 'supplier_refund', ref: 'RF' }).sql + F.event(X, -120, 7, 'سداد قديم') + F.event(X, 33, 95, 'رصيد افتتاحي'));
  await db.exec(F.opening(Y, 300, 30, 'receivable', 'OB-Y').sql + `insert into clinic_reception.workspaces(id,mode) values('${U(80)}','live'),('${U(81)}','practice');insert into clinic_reception.suppliers(id,workspace_id,name,inventory_supplier_id) values('${U(82)}','${U(80)}','x','${X}'),('${U(83)}','${U(81)}','x','${X}');
    insert into clinic_reception.journal(id,workspace_id,description,dimensions) values('${U(84)}','${U(80)}','مشتريات','{"supplier_id":"${U(82)}"}'),('${U(85)}','${U(81)}','تجربة','{"supplier_id":"${U(83)}"}');insert into clinic_reception.journal_lines(entry_id,account,debit,credit) values('${U(84)}','2111',0,75),('${U(85)}','2111',0,999);`);
  await sums();
  p = await run(ACC, 'page', { supplier_id: X });
  assert.equal(num(p.open.find(x => x.reference === 'X-1').left), 1000, 'a bounced cheque settles nothing'); assert.equal(p.payments.find(x => x.cheque === '77').bounced, true);
  assert.deepEqual(p.free.map(x => [num(x.full), num(x.amount), x.can_link]), [[120, 120, true], [250, 100, false]], 'the unlinked part of a part-linked payment'); assert.equal(num(p.open[0].left), 250, 'the opening balance is a line');
  assert.deepEqual(p.other_rows.map(x => num(x.amount)).sort((a, b) => a - b), [33, 40, 75, 90], 'practice journals never count');
  assert.equal(num(R.owed_to_us), 2500, 'an inactive supplier with a balance is still there'); assert.ok(R.suppliers.some(s => s.id === Z));
  // held: a drawer request that waits, without and with 20261224390000 on the server
  await db.exec(`insert into clinic_finance.drawer_requests(id,kind,supplier_id,amount,reason,requested_by,status) values('${U(701)}','supplier','${S.books}',450,'تجربة','${U(3)}','first_ok')`);
  const drawer = async () => { const q = await run(ACC, 'page', { supplier_id: S.books }); return [q.requests.map(x => [x.kind, x.status, num(x.amount), x.for]), num(q.open[0].left), num(q.open[0].reserved), num((await run(ACC, 'list')).suppliers.find(s => s.id === S.books).pending_pay)]; };
  assert.deepEqual(await drawer(), [[['drawer', 'pending', 450, null]], 3450, 0, 450]);
  await db.exec('begin'); await db.exec(F.DRAWER_NAMES + `insert into clinic_finance.drawer_request_invoices(request_id,receipt_id,ord,amount) values('${U(701)}','${D.inv.b1.id}',1,450);`);
  assert.deepEqual(await drawer(), [[['drawer', 'pending', 450, '90']], 3450, 450, 450], 'held on its invoice, still owed'); await sums();
  await db.exec(`insert into clinic_finance.drawer_request_invoices(request_id,opening_id,ord,amount) values('${U(701)}','${op.id}',2,50)`); assert.equal(num((await run(ACC, 'page', { supplier_id: X })).open.find(x => x.kind === 'opening').left), 250, 'held on the opening balance, still owed');
  await db.exec('rollback');
  // an invoice settled from the platforms' account (entry supplier_platform_offset on the receipt, and the supplier movement that names it)
  await db.exec('begin'); { const z = F.invoice(S.care, 'PLT-1', 18, [[F.IT.box, 700, 1]]), en = U(990); await db.exec(z.sql + `insert into clinic_finance.accounts values('2112','مستحقات منصات الحجز','liability') on conflict do nothing;insert into clinic_finance.entries(id,source,source_id,description) values('${en}','supplier_platform_offset','${z.id}','تجربة');insert into clinic_finance.lines values('${en}','2111',700,0),('${en}','2112',0,700);`);
    assert.deepEqual((await run(ACC, 'page', { supplier_id: S.care })).open.map(x => x.reference), ['PLT-1'], 'the entry alone moves no balance: still open');
    await db.exec(F.event(S.care, -700, 15, 'سداد PLT-1 — قيد ' + en + ' مدين 2111 / دائن 2112')); let c = await run(ACC, 'page', { supplier_id: S.care }), x = c.settled.find(y => y.reference === 'PLT-1');
    assert.deepEqual([c.open.length, c.free.length, num(c.balance), x.platforms, num(x.paid), x.method, x.payments], [0, 0, 0, true, 700, null, 0]); assert.equal(c.settled.find(y => y.reference === '8').platforms, false); await sums();
    // somebody links the movement by hand afterwards: counted once
    await db.exec(`insert into clinic_finance.supplier_payment_invoices(event_id,receipt_id,amount,created_by) select id,'${z.id}',700,'${ACC}' from clinic_finance.supplier_events where description like '%${en}%'`);
    c = await run(ACC, 'page', { supplier_id: S.care }); x = c.settled.find(y => y.reference === 'PLT-1'); assert.deepEqual([c.open.length, num(x.paid), x.platforms, x.payments], [0, 700, false, 1]); await sums(); }
  await db.exec('rollback');
  // who may add suppliers: the store's own right, with the names; a read-only account and everyone else only hear «no»
  for (const who of [ACC, FM]) { const r = await run(who, 'rights'); assert.equal(r.can_add, true); assert.deepEqual(Object.keys(r.suppliers[0]).sort(), ['active', 'id', 'name', 'notes', 'phone']); }
  for (const [who, set] of [[U(3)], [U(4)], [FM, `set t.sup='1';`]]) assert.deepEqual(await run(who, 'rights', {}, set), { can_add: false });
  // who
  await assert.rejects(run(U(3), 'list'), /ليس لديك صلاحية/); await assert.rejects(run(U(4), 'page', { supplier_id: S.noor }), /ليس لديك صلاحية/); await assert.rejects(run(ACC, 'list', {}, `set t.other_branch='1';`), /الفرع الرئيسي/);
  const ro = await run(FM, 'page', { supplier_id: S.noor }, `set t.sup='1';`); assert.deepEqual([ro.can_create, ro.can_review, ro.can_invoice, ro.can_return, ro.supplier.bank], [false, false, false, false, null], 'a read-only account: no button, no bank account');
  assert.equal(await money0() !== m1, true); const m2 = await money0();
  // the new fields
  const a = { supplier_id: S.noor, revision: 0, credit_days: '30', address: ' شارع تجربة ', bank_name: 'بنك تجربة', bank_holder: 'النور', bank_account: 'eg00 0000-1234' };
  for (const [bad, re] of [[{ credit_days: '400' }, /365/], [{ credit_days: '-1' }, /365/], [{ bank_account: 'حساب' }, /رقم الحساب/], [{ revision: 3 }, /عدّل بيانات المورد/], [{ supplier_id: U(999) }, /مش موجود/]]) { await assert.rejects(run(ACC, 'save', { ...a, ...bad }), re); }
  await assert.rejects(run(U(3), 'save', a), /ليس لديك صلاحية/);
  p = await run(ACC, 'save', a); assert.deepEqual([p.supplier.credit_days, p.supplier.address, p.supplier.bank.account, p.supplier.revision], [30, 'شارع تجربة', 'EG0000001234', 1]);
  assert.deepEqual(p.open.map(x => x.late > 0), [true, false, false], '«متأخر» only after the date'); assert.equal(num((await run(ACC, 'list')).suppliers.find(s => s.id === S.noor).late), 15000);
  const au = await one(`select detail from clinic_finance.audit where action='supplier_data_update'`); assert.deepEqual(au.detail.account_end, ['', '1234']); assert.ok(!JSON.stringify(au.detail).includes('EG0000001234'), 'the log never holds the account');
  p = await run(ACC, 'save', { ...a, revision: 1, credit_days: '' }); assert.equal(p.supplier.credit_days, null); assert.equal(p.open[0].due, null);
  // files
  const path = `suppliers/${S.noor}/${ACC}/aaaaaaaa-1.jpg`, put = async (who, nm) => { await db.exec(`set t.me='${who}';set role authenticated`); try { await db.query(`insert into storage.objects(bucket_id,name) values('payment-proofs',$1) returning id`, [nm]); } finally { await db.exec('reset role'); } };
  await assert.rejects(run(ACC, 'file_add', { supplier_id: S.noor, kind: 'contract', path }), /ما اترفعش/);
  await put(ACC, path); await assert.rejects(put(FM, path), /row-level security/); await assert.rejects(put(U(3), `suppliers/${S.noor}/${U(3)}/aaaaaaaa-1.jpg`), /row-level security/); await assert.rejects(put(ACC, `suppliers/${U(999)}/${ACC}/aaaaaaaa-1.jpg`), /row-level security/);
  await assert.rejects(run(ACC, 'file_add', { supplier_id: S.noor, kind: 'invoice', path }), /مش للمورد ده/); await assert.rejects(run(ACC, 'file_add', { supplier_id: S.noor, kind: 'invoice', path, receipt_id: D.inv.a1.id }), /مش للمورد ده/);
  p = await run(ACC, 'file_add', { supplier_id: S.noor, kind: 'invoice', path, receipt_id: D.inv.n3.id, name: 'فاتورة' }); assert.equal(p.files[0].receipt_id, D.inv.n3.id);
  const sees = async who => { await db.exec(`set t.me='${who}';set role authenticated`); try { return (await db.query('select name from storage.objects')).rows.length; } finally { await db.exec('reset role'); } };
  assert.deepEqual([await sees(FM), await sees(U(3)), await sees(U(4))], [1, 0, 0]);
  p = await run(ACC, 'file_remove', { supplier_id: S.noor, id: p.files[0].id }); assert.equal(p.files.length, 0); assert.equal(await sees(FM), 0); assert.equal(num((await one('select count(*) n from clinic_finance.supplier_files')).n), 1, 'kept, only marked');
  assert.deepEqual((await db.query(`select action from clinic_finance.audit order by id`)).rows.map(r => r.action), ['supplier_data_update', 'supplier_data_update', 'supplier_file_create', 'supplier_file_cancel']);
  assert.equal(await money0(), m2, 'no amount moved');
  // nobody reaches the tables or the helpers
  for (const t of ['supplier_profiles', 'supplier_files']) for (const r of ['anon', 'authenticated']) { const x = await one(`select has_table_privilege($1,'clinic_finance.'||$2,'select,insert,update,delete') g,(select relrowsecurity from pg_class where oid=('clinic_finance.'||$2)::regclass) rls`, [r, t]); assert.deepEqual(x, { g: false, rls: true }); }
  assert.equal((await one(`select bool_or(has_function_privilege(r,f,'execute')) v from unnest(array['anon','authenticated']) r,unnest(array['clinic_finance.supplier_page(uuid)','clinic_finance.supplier_list_rows()','clinic_finance.supplier_line_rows()','clinic_finance.supplier_free_rows()','clinic_finance.supplier_offset_rows()','clinic_finance.supplier_page_writer()']) f`)).v, false);
  assert.equal((await one(`select has_function_privilege('anon','public.clinic_finance_supplier_page(text,jsonb)','execute') v`)).v, false);
  // rollback: refused while data is kept, then exact
  await assert.rejects(db.exec(RB), /هتضيع/); await db.exec('rollback'); await db.exec(`set swnw.supplier_page_drop='yes'`); await db.exec(RB);
  assert.equal((await one(defs)).v, before, 'exact rollback'); assert.equal((await one(`select count(*)::int n from pg_policies where policyname like 'supplier_files%'`)).n, 0);
  console.log('supplier-page-sql: PASS'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
