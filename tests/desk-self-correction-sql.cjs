// ci:fast
// «الموظف يصلّح غلطته بنفسه» — migration 20261224140000. PGlite with the real reception/finance functions, live workspace, a collection drawer
// under a main treasury (the drawer that may only collect), roles: reception (own / colleague), financial_manager.
const fs = require('fs'), assert = require('node:assert/strict'), boot = require('./helpers/reception-bridge.cjs'), { randomUUID } = require('crypto');
(async () => {
  const b = await boot([]); const { db, as, owner, call, id } = b;
  const mig = n => fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find(x => x.startsWith(n)), 'utf8');
  const has = async s => !!(await db.query('select to_regprocedure($1) r', [s])).rows[0].r;
  await db.exec('reset role');
  await db.exec(`create schema if not exists storage; create table if not exists storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
    create table if not exists storage.objects(bucket_id text,name text,owner uuid); alter table storage.objects enable row level security;
    create schema if not exists auth; create or replace function auth.uid() returns uuid language sql stable as $f$select public.my_admin_id()$f$;
    create or replace function storage.foldername(n text) returns text[] language sql immutable as $f$select string_to_array(n,'/')$f$;`);
  for (const n of ['20261119030000', '20261115240000', '20261116130000']) await db.exec(mig(n));
  if (!(await has('clinic_finance.cash_line_guard()'))) for (const n of ['20261017212113', '20261018205000', '20261019001000']) await db.exec(mig(n));
  if (!(await has('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)'))) await db.exec(mig('20261116150000'));
  await db.exec(mig('20261129230000')); await db.exec(mig('20261120230000'));
  // 20261126010000's line in post(): a shift expense may leave a drawer that only collects
  await db.exec(`do $x$ declare d text := pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure); n text := replace(d, $a$p_source<>'deposit'$a$, $b$p_source<>'deposit' and p_source<>'shift_expense'$b$);
    begin if n = d then raise exception 'post() anchor'; end if; execute n; end $x$`);
  if (!(await has('public.clinic_review_inbox()'))) await db.exec(`create function public.clinic_review_inbox() returns jsonb language sql stable security definer as $f$
    select jsonb_build_object('visible', true, 'requests', '[]'::jsonb, 'counts', jsonb_build_object('requests', 0, 'total', 0))$f$; grant execute on function public.clinic_review_inbox() to authenticated;`);
  // the system-supervisor shape: the public movements function is a thin shell, the body lives in ro_inner
  await db.exec(`create schema ro_inner; alter function public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid) set schema ro_inner;
    create function public.clinic_finance_shift_movements(p_shift uuid default null,p_from date default null,p_to date default null,p_cashier uuid default null,p_register uuid default null) returns jsonb
      language sql stable security definer as $f$ select ro_inner.clinic_finance_shift_movements($1,$2,$3,$4,$5) $f$; grant execute on function public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid) to authenticated;`);
  const defs = async () => (await db.query(`select p.oid::regprocedure::text s, md5(pg_get_functiondef(p.oid)) h from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname in ('public','clinic_finance','clinic_reception','ro_inner') and p.prokind='f' order by 1`)).rows;
  const before = await defs();
  const M = mig('20261224140000'); await db.exec(M);
  await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');

  await owner("insert into admins(id,name,role) values($1,'Rec2','reception')", [id(8)]);
  await owner("insert into clinic_reception.settings(id) values(true) on conflict do nothing"); await owner("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");
  const ws = (await owner("insert into clinic_reception.workspaces(name,mode,owner_id) values('live','live',$1) returning id", [id(1)]))[0].id;
  for (const m of [4, 8]) await owner("insert into clinic_reception.members(workspace_id,admin_id,capabilities) values($1,$2,$3)", [ws, id(m), ['book', 'collect', 'view']]);
  for (const c of ['900001', '911111']) { await owner("insert into clinic_finance.accounts(code,name,kind) values($1,'safe','asset')", [c]); await owner('insert into clinic_finance.account_config(code,is_system,is_postable) values($1,false,true)', [c]); }
  const main = (await owner("insert into clinic_finance.registers(name,petty_limit,created_by,treasury_kind,account_code,assigned_to) values('main',0,$1,'main','900001',$1) returning id", [id(1)]))[0].id;
  const freg = (await owner("insert into clinic_finance.registers(name,petty_limit,created_by,treasury_kind,account_code,assigned_to,parent_register_id) values('desk',0,$1,'collection','911111',$2,$3) returning id", [id(1), id(4), main]))[0].id;
  await owner('update clinic_finance.registers set shift_expense_allowance=1000,shift_expense_max=1000 where id=$1', [freg]);
  const fsh = (await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book) values($1,$2,gen_random_uuid(),0) returning id", [freg, id(4)]))[0].id;
  const rreg = (await owner("insert into clinic_reception.registers(workspace_id,name,direction) values($1,'desk','receive') returning id", [ws]))[0].id;
  const rsh = (await owner("insert into clinic_reception.shifts(workspace_id,register_id,cashier_id,status,finance_shift_id) values($1,$2,$3,'open',$4) returning id", [ws, rreg, id(4), fsh]))[0].id;
  const cash = async () => +(await owner('select clinic_finance.shift_cash($1) c', [fsh]))[0].c;
  const prov = (await owner("insert into clinic_reception.providers(workspace_id,name,department,branch) values($1,'د. تجريبي','عيادة','فرع') returning id", [ws]))[0].id;
  const svc = (await owner("insert into clinic_reception.services(workspace_id,code,name,department,price,minutes) values($1,'K1','كشف تجريبي','عيادة',600,15) returning id", [ws]))[0].id;
  const pat = (await owner("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,'F-T1','مريضة تجريبية','01000000000',$2) returning id", [ws, id(1)]))[0].id;
  const ap = (await owner("insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,starts_at,ends_at,status,created_by) values($1,$2,$3,$4,now(),now()+interval '15 min','arrived',$5) returning id", [ws, pat, prov, svc, id(4)]))[0].id;
  const visit = (await owner("insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,opened_by) values($1,$2,$3,$4) returning id", [ws, ap, pat, id(4)]))[0].id;
  const inv = async n => (await owner("insert into clinic_reception.invoices(workspace_id,patient_id,visit_id,kind,amount,description) values($1,$2,$3,'service',$4,'كشف تجريبي') returning id", [ws, pat, visit, n]))[0].id;
  const due = async i => +(await owner('select clinic_reception.due($1) d', [i]))[0].d;
  const pay = async r => (await owner('select * from clinic_reception.payments where id=$1', [r]))[0];
  const cmd = (a, p) => call('clinic_reception_command', [ws, a, p, randomUUID()]);
  const fix = (a, p, t = randomUUID()) => call('clinic_reception_self_fix', [ws, a, p, t]);
  const balanced = async () => assert.equal((await owner('select entry_id from clinic_finance.lines group by entry_id having sum(debit-credit)<>0')).length, 0);
  const collect = async (i, amount, method = 'cash', ref = 'R-' + randomUUID().slice(0, 8)) => { await as(4);
    if (method !== 'cash') await call('clinic_reception_payment_proof', [ws, ref, `${ws}/${id(4)}/${ref}.jpg`]);
    const r = await cmd('collect', { patient_id: pat, method, amount: String(amount), reference: ref, invoice_id: i, ...(['cash', 'pos'].includes(method) ? { shift_id: rsh } : {}) }); return r.id || r; };

  // 1) typed 60, the patient paid 650 for a 600 visit
  const i1 = await inv(600), p1 = await collect(i1, 60); assert.equal(await cash(), 60);
  await as(4); const mine = await fix('mine', {}, null); assert.equal(mine.receipts.length, 1); assert.equal(mine.shift_id, fsh);
  const t1 = randomUUID(); const f1 = await fix('amount', { id: p1, amount: '650', reason: 'كتبت 60 بدل 650' }, t1);
  assert.equal(+f1.settled, 540); assert.equal(+f1.credit, 50);
  assert.equal(await due(i1), 0); assert.equal(await cash(), 650); assert.equal(+(await pay(p1)).amount, 650); assert.equal(+(await pay(p1)).credit_amount, 50);
  await as(4); assert.equal((await fix('amount', { id: p1, amount: '650', reason: 'كتبت 60 بدل 650' }, t1)).replayed, true); assert.equal(await cash(), 650, 'pressed twice = once');
  await as(4); await assert.rejects(() => fix('amount', { id: randomUUID(), amount: '650', reason: 'كتبت 60 بدل 650' }, t1), /مستخدم في تصليح تاني/);
  await as(4); await assert.rejects(() => fix('amount', { id: p1, amount: '100', reason: 'تقليل المبلغ' }), /محتاج موافقة الحسابات/);
  await as(4); await assert.rejects(() => fix('amount', { id: p1, amount: '700', reason: '' }), /اكتب سبب التصليح/);
  await as(8); await assert.rejects(() => fix('amount', { id: p1, amount: '700', reason: 'إيصال زميلي' }), /انت اللي حصّلته/);
  await balanced();

  // 2) payment method on a drawer that may only collect
  const i2 = await inv(300), p2 = await collect(i2, 300); await as(4);
  await assert.rejects(() => fix('method', { id: p2, method: 'instapay', reference: 'IP-777', reason: 'المريض حوّل إنستا' }), /ارفع صورة/);
  await as(4); await call('clinic_reception_payment_proof', [ws, 'IP-777', `${ws}/${id(4)}/ip.jpg`]);
  const c2 = await cash(); await as(4); await fix('method', { id: p2, method: 'instapay', reference: 'IP-777', reason: 'المريض حوّل إنستا' });
  assert.equal(await cash(), c2 - 300, 'the cash was never in the drawer'); assert.equal((await pay(p2)).method, 'instapay'); assert.match((await pay(p2)).proof_path, /ip\.jpg$/);
  assert.equal((await owner("select reviewed_by from clinic_reception.requests where kind='method_fix' and subject_id=$1", [p2]))[0].reviewed_by, null, 'nobody is named as an approver');
  // an InstaPay receipt has no drawer until it is corrected to cash
  const i3 = await inv(200), p3 = await collect(i3, 200, 'instapay', 'IP-888'); assert.equal((await pay(p3)).shift_id, null); const c3 = await cash();
  await as(4); await fix('method', { id: p3, method: 'cash', reason: 'المريض دفع كاش فعلاً' }); assert.equal(await cash(), c3 + 200); assert.equal((await pay(p3)).shift_id, rsh);
  await balanced();

  // 3) undo a shift expense
  await owner("insert into storage.objects(bucket_id,name) values('shift-expense-receipts',$1)", [id(4) + '/r.jpg']); const c4 = await cash(); await as(4);
  const e1 = await call('clinic_finance_shift_expense', ['spend', { shift_id: fsh, item: 'cleaning', amount: '200', reason: 'مناديل', receipt_path: id(4) + '/r.jpg', token: randomUUID() }]);
  assert.equal(await cash(), c4 - 200); await as(4); assert.equal((await fix('mine', {}, null)).expenses.length, 1);
  await as(8); await assert.rejects(() => fix('expense', { id: e1.id, reason: 'مصروف زميلي' }), /سجّلته بنفسك/);
  await as(4); await fix('expense', { id: e1.id, reason: 'اتسجل مرتين' }); assert.equal(await cash(), c4);
  assert.equal(+(await owner('select clinic_finance.shift_expense_spent($1) s', [fsh]))[0].s, 0, 'the allowance is back');
  await as(4); await assert.rejects(() => fix('expense', { id: e1.id, reason: 'اتسجل مرتين' }), /مش متسجل كفلوس خرجت/);
  await as(4); const mv = await call('clinic_finance_shift_movements', [fsh, null, null, null, null]); assert.ok(!mv.movements.some(r => r.direction === 'out' && Math.abs(+r.amount) === 200), 'the undone expense is not listed as money out');
  await balanced();

  // 4) the accounts review afterwards; nobody reviews his own
  await as(3); const box = await call('clinic_review_inbox', []); const rows = box.requests.filter(r => r.source === 'self_fix'); assert.equal(rows.length, 4); assert.equal(box.counts.total, 4);
  await as(4); await assert.rejects(() => call('clinic_finance_self_fix_review', [f1.id, 'تمام']), /للحسابات فقط/);
  await assert.rejects(() => db.query('select * from clinic_finance.self_fixes'), /permission denied/);
  await db.exec('reset role'); const RB = fs.readFileSync('supabase/rollbacks/20261224140000_desk_self_correction.rollback.sql', 'utf8');
  await assert.rejects(() => db.exec(RB), /لسه ما اتراجعتش/); await db.exec('rollback');
  for (const r of rows) { await as(3); await call('clinic_finance_self_fix_review', [r.id, null]); }
  await as(3); assert.equal((await call('clinic_review_inbox', [])).requests.length, 0);

  // 5) after the hand-over: nothing
  await owner('update clinic_finance.shifts set ended_at=now() where id=$1', [fsh]);
  await as(4); await assert.rejects(() => fix('amount', { id: p1, amount: '900', reason: 'بعد التسليم' }), /اتسلّمت/);
  await as(4); await assert.rejects(() => fix('method', { id: p1, method: 'pos', reference: 'V-12', reason: 'بعد التسليم' }), /اتسلّمت/);

  await db.exec('reset role'); await db.exec(RB); assert.deepEqual(await defs(), before, 'exact rollback');
  console.log('desk-self-correction-sql ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
