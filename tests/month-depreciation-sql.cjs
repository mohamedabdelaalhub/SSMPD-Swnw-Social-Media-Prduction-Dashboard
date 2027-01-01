// ci:fast
// 20261222180000 «إهلاك الشهر» (owner 2026-12-22 «موافق ابدأ البناء») on the live business command / post / branch-stamp bodies:
//   a) preview: due / late / not started / finished / waiting alone, by month and branch; future month and other roles refused;
//   b) send: numbers must match what was on screen, one pending batch per month, same token = same batch;
//   c) maker ≠ approver, accountant can't decide, reject needs a reason, resend after reject;
//   d) approval: one request row + one balanced entry (Dr 5221 / Cr 1291) per asset, same amounts as the single path to the last month;
//   e) a month never repeats — against a posted batch, a pending single request, and a single request after the batch;
//   f) an asset that changed after sending → approval refused and nothing posted;
//   g) the older month goes first, then its assets join the new month; h) branches; i) closing the period; j) inbox; k) list of 200;
//   l) 340 assets well inside the 8 s statement limit; m) re-run refused, exact rollback, refused with a pending / approved batch.
const fs = require('fs'), assert = require('node:assert/strict'), { boot, ZM, SONO, SA, FM, ACC, ZACC, REC, SA2 } = require('./fixtures/month-depreciation.cjs');
const MIG = fs.readFileSync('supabase/migrations/20261222180000_month_depreciation.sql', 'utf8'), RB = fs.readFileSync('supabase/rollbacks/20261222180000_month_depreciation.rollback.sql', 'utf8');
const cut = (s, a, z) => s.slice(s.indexOf(a) + a.length, s.indexOf(z));
const names = l => l.map(x => x.name).sort();
(async () => {
  const LIVE = fs.readFileSync('tests/month-depreciation-live-rollback.sql', 'utf8');
  assert.equal(cut(LIVE, '-- >>> body >>>\n', '-- <<< body <<<'), cut(MIG, 'tests/month-depreciation-live-rollback.sql) >>>\n', '-- <<< body <<<'), 'the live dry-run carries the exact body');
  assert.match(LIVE.trim(), /rollback;$/);

  const f = await boot({ mig: false }), { db, call, cmd, inbox, rows, one, mon, asset, tok } = f;
  const defs = async () => JSON.stringify(await rows(`select oid::regprocedure::text f, pg_get_functiondef(oid) d, proacl::text a from pg_proc where oid in ('public.clinic_review_inbox()'::regprocedure, 'clinic_finance.manual_snapshot_base(date,date,integer)'::regprocedure) order by 1`));
  const before = await defs();
  await db.exec(MIG);
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const M = await mon(0), P1 = await mon(-1), P2 = await mon(-2), N1 = await mon(1);
  const send = async (who, month, over = {}) => { const v = await call(who, 'preview', { month }); return call(who, 'send', { month, token: tok(), total: v.total, count: v.count, ...over }); };
  const entries = () => one(`select count(*)::int from clinic_finance.entries where source = 'depreciation'`);

  // a) nothing to post
  let v = await call(ACC, 'preview', {});
  assert.deepEqual([v.month, v.total, v.count, v.assets, v.branch], [M, 0, 0, [], null]);
  await assert.rejects(send(ACC, M), /مفيش أصول عليها إهلاك/);
  await db.exec(`update clinic_finance.business_requests set status='rejected' where kind='asset'`); // the H3 fixture's empty asset, if any
  const A = await asset('جهاز أ', 10000, 0, 36, P1, { type: 'أجهزة' });            // late this month
  const B = await asset('جهاز ب', 1000, 100, 7, M, { type: 'أجهزة' });             // 128.57
  const C = await asset('كرسي', 100, 0, 3, M, { type: 'عفش', elapsed: 0 });        // 33.33 → last 33.34
  const D = await asset('كمبيوتر', 600, 0, 6, P2, { elapsed: 6, accumulated: 600 }); // finished
  const E = await asset('جهاز جديد', 900, 0, 9, N1);                                // not started
  const L = await asset('شاشة', 1000, 0, 3, P2, { type: 'أجهزة', elapsed: 2, accumulated: 666.66 }); // last month: 333.34
  const G = await asset('طابعة', 1200, 0, 12, M);                                   // waits alone
  const Z = await asset('جهاز زمزم', 500, 0, 5, M, { branch: ZM });
  const g = await cmd(ACC, 'request', { kind: 'depreciation', subject: 'أصل', asset_id: G, month: M, reference: 'S-1', note: 'إهلاك منفرد' }, tok());
  v = await call(ACC, 'preview', { month: M.slice(0, 7) });
  assert.deepEqual(names(v.assets), ['جهاز ب', 'شاشة', 'كرسي']); assert.equal(v.total, 495.24); assert.equal(v.count, 3);
  assert.deepEqual(v.late, [{ name: 'جهاز أ', month: P1 }]);
  assert.deepEqual(v.skipped.map(x => [x.name, x.why]), [['جهاز جديد', 'later'], ['طابعة', 'single']]);
  assert.deepEqual(names(v.finished), ['كمبيوتر']); assert.equal(v.can_send, true);
  assert.equal(v.assets.find(x => x.name === 'كرسي').type, 'عفش');
  await assert.rejects(call(ACC, 'preview', { month: N1 }), /لسه ماجاش/); await assert.rejects(call(ACC, 'preview', { month: '2026-13' }), /اختار الشهر/);
  for (const who of [REC, null]) for (const a of ['preview', 'send', 'batch', 'review']) await assert.rejects(call(who, a, { month: M, id: tok(), approve: true }), /صلاحية/);
  await assert.rejects(call(ACC, 'x'), /إجراء غير معروف/);

  // b) send
  await assert.rejects(send(ACC, M, { total: 495.25 }), /الأرقام اتغيّرت/); await assert.rejects(send(ACC, M, { count: 4 }), /الأرقام اتغيّرت/); await assert.rejects(send(ACC, M, { token: 'x' }), /رقم العملية/);
  const t1 = tok(), b1 = await send(ACC, M, { token: t1 });
  assert.equal(b1.status, 'pending'); assert.equal((await send(ACC, M, { token: t1 })).id, b1.id, 'same token = same batch');
  await assert.rejects(send(FM, M), /متبعت قبل كده/); assert.equal(await entries(), 0);
  assert.equal(await one(`select count(*)::int from clinic_finance.depreciation_batches`), 1);

  // j) inbox
  let ib = await inbox(FM); assert.equal(ib.requests.length, 1); assert.equal(ib.counts.requests, 1); assert.equal(ib.counts.total, 1);
  assert.deepEqual([ib.requests[0].source, ib.requests[0].amount, ib.requests[0].count, ib.requests[0].mine, ib.requests[0].approve_blocked], ['month_depreciation', 495.24, 3, false, null]);
  assert.equal((await inbox(ACC)).requests.length, 0, 'not a reviewer');

  // c) who decides
  let d = await call(ACC, 'batch', { id: b1.id }); assert.equal(d.mine, true); assert.equal(d.can_decide, false); assert.equal(d.assets.length, 3); assert.equal(d.late.length, 1);
  assert.equal((await call(FM, 'batch', { id: b1.id })).can_decide, true);
  await assert.rejects(call(ACC, 'review', { id: b1.id, approve: true }), /صلاحية/);
  await assert.rejects(call(FM, 'review', { id: b1.id, approve: false, note: ' ' }), /سبب الرفض/); await assert.rejects(call(FM, 'review', { id: b1.id }), /اعتماد أو رفض/);
  assert.equal((await call(FM, 'review', { id: b1.id, approve: false, note: 'راجع التكلفة' })).status, 'rejected');
  await assert.rejects(call(FM, 'review', { id: b1.id, approve: true }), /اتقرر فيه/);
  assert.equal(await entries(), 0); assert.equal((await inbox(FM)).requests.length, 0);
  v = await call(ACC, 'preview', { month: M }); assert.equal(v.batches[0].note, 'راجع التكلفة'); assert.equal(v.count, 3, 'a rejected month can be sent again');
  const own = await send(FM, M); ib = await inbox(FM); assert.equal(ib.requests[0].mine, true); assert.equal(ib.counts.requests, 0);
  await assert.rejects(call(FM, 'review', { id: own.id, approve: true }), /حد تاني/); await assert.rejects(call(FM, 'review', { id: own.id, approve: false, note: 'رفض' }), /حد تاني/);

  // f) changed after sending: a single request for one asset, then its approval, then a changed cost
  const s = await cmd(ACC, 'request', { kind: 'depreciation', subject: 'أصل', asset_id: B, month: M, reference: 'S-2', note: 'إهلاك منفرد' }, tok());
  assert.match((await inbox(SA)).requests[0].approve_blocked, /جهاز ب.*لوحده ومستني/); await assert.rejects(call(SA, 'review', { id: own.id, approve: true }), /مفيش أي أصل نزل/);
  await cmd(FM, 'review', { id: s, approve: true, note: 'تمام' });
  assert.match((await call(SA, 'batch', { id: own.id })).blocked, /جهاز ب.*نزل لوحده/); await assert.rejects(call(SA, 'review', { id: own.id, approve: true }), /نزل لوحده/);
  assert.equal(await entries(), 1, 'only the single one'); await call(SA, 'review', { id: own.id, approve: false, note: 'يتبعت من جديد' });
  const b3 = await send(ACC, M); assert.equal(b3.count, 2);
  await db.exec(`update clinic_finance.business_requests set amount = 200 where id = '${C}'`);
  await assert.rejects(call(FM, 'review', { id: b3.id, approve: true }), /«كرسي» اتغيّرت/); assert.equal(await entries(), 1);
  await db.exec(`update clinic_finance.business_requests set amount = 100 where id = '${C}'`);

  // i) closing the period waits for the batch
  await assert.rejects(f.as(FM, `select public.clinic_finance_close_period((now() at time zone 'Africa/Cairo')::date)`), /إهلاك شهر مستني/);
  await assert.rejects(db.exec(RB), /الرجوع ممنوع/); await db.exec('rollback');

  // d) approve
  assert.equal((await call(FM, 'review', { id: b3.id, approve: true })).status, 'approved'); assert.equal(await entries(), 3);
  const posted = await rows(`select b.subject, b.amount::float a, b.created_by, b.reviewed_by, b.payload->>'month' m, b.reference, e.description, e.branch_id, sum(l.debit) filter (where l.account = '5221')::float dr, sum(l.credit) filter (where l.account = '1291')::float cr, count(l.*)::int n
    from clinic_finance.business_requests b join clinic_finance.entries e on e.source = 'depreciation' and e.source_id = b.id join clinic_finance.lines l on l.entry_id = e.id
    where b.payload->>'batch_id' = $1 group by b.id, e.id order by b.subject`, [b3.id]);
  assert.deepEqual(posted.map(x => [x.subject, x.a, x.dr, x.cr, x.n, x.m, x.created_by, x.reviewed_by, x.branch_id]), [['شاشة', 333.34, 333.34, 333.34, 2, M, ACC, FM, SONO], ['كرسي', 33.33, 33.33, 33.33, 2, M, ACC, FM, SONO]]);
  assert.equal(posted[0].description, 'إهلاك شاشة ' + M, 'same description as the single path');
  v = await call(ACC, 'preview', { month: M }); assert.equal(v.count, 0); assert.deepEqual(v.posted, { count: 3, total: 495.24 }); assert.equal(v.batches[0].status, 'approved');
  await assert.rejects(send(ACC, M), /مفيش أصول/); await assert.rejects(call(FM, 'review', { id: b3.id, approve: true }), /اتقرر فيه/);

  // e) no repeat through the single path either
  await assert.rejects(cmd(ACC, 'request', { kind: 'depreciation', subject: 'أصل', asset_id: C, month: M, reference: 'S-3', note: 'تكرار' }, tok()));
  await assert.rejects(db.query(`insert into clinic_finance.business_requests(kind,subject,reference,amount,payload,created_by,token,branch_id) values('depreciation','x','x',1,$1::jsonb,$2,gen_random_uuid(),$3)`, [JSON.stringify({ asset_id: C, month: M }), ACC, SONO]), /finance_depreciation_month/);
  await cmd(FM, 'review', { id: g, approve: false, note: 'مع الشهر' });

  // g) the older month first, then the new one
  let old = await call(ACC, 'preview', { month: P1 }); assert.deepEqual(names(old.assets), ['جهاز أ']); assert.equal(old.total, 277.78);
  const bo = await send(ACC, P1); assert.equal((await call(ACC, 'preview', { month: M })).late.length, 1, 'still late while it waits');
  await call(FM, 'review', { id: bo.id, approve: true });
  v = await call(ACC, 'preview', { month: M }); assert.deepEqual(names(v.assets), ['جهاز أ', 'طابعة']); assert.equal(v.late.length, 0);

  // h) branches
  v = await call(ZACC, 'preview', { month: M }); assert.deepEqual(names(v.assets), ['جهاز زمزم']); assert.equal(v.branch, 'زمزم');
  const bz = await send(ZACC, M); await assert.rejects(call(ACC, 'batch', { id: bz.id }), /مش من فروعك/);
  assert.equal((await call(FM, 'batch', { id: bz.id })).branch, 'زمزم'); await call(FM, 'review', { id: bz.id, approve: true });
  assert.equal(await one(`select count(*)::int from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source = 'depreciation' and e.branch_id = '${ZM}' and l.branch_id = '${ZM}'`), 2);
  assert.equal(await one(`select coalesce(nullif(current_setting('clinic_finance.entry_branch', true), ''), '-')`), '-', 'the branch setting is cleared');

  // k) the request list keeps the other requests, not the batch rows
  const list = (await f.as(FM, `select clinic_finance.manual_snapshot_base(current_date, current_date, 0) v`))[0].v.business_requests;
  assert.ok(!list.some(x => x.payload.batch_id)); assert.ok(list.some(x => x.kind === 'depreciation' && x.id === s)); assert.ok(list.some(x => x.kind === 'asset'));

  // closed day: nothing is sent or approved
  const bl = await send(ACC, M); await db.exec(`alter table clinic_finance.periods disable trigger all; insert into clinic_finance.periods values ((now() at time zone 'Africa/Cairo')::date, '${SA}')`);
  await assert.rejects(call(FM, 'review', { id: bl.id, approve: true }), /مقفلة/); await db.exec(`delete from clinic_finance.periods; alter table clinic_finance.periods enable trigger all`);
  await call(FM, 'review', { id: bl.id, approve: false, note: 'تجربة' });
  await assert.rejects(db.exec(RB), /الرجوع ممنوع/); await db.exec('rollback');

  // d) month by month to the end = the single path, amount by amount (twin assets, old start so every month is open)
  { const h = await boot(), start = await h.mon(-9), specs = [[1000, 0, 7], [100, 0, 3], [999.99, 33.33, 9], [5, 0, 8], [777.77, 77.7, 1]], solo = [], many = [];
    for (const [i, x] of specs.entries()) { solo.push(await h.asset('منفرد ' + i, ...x, start, { branch: ZM })); many.push(await h.asset('جماعي ' + i, ...x, start)); }
    for (let k = -9; k <= 0; k++) { const m = await h.mon(k), p = await h.call(ACC, 'preview', { month: m }); if (!p.count) continue;
      const b = await h.call(ACC, 'send', { month: m, token: h.tok(), total: p.total, count: p.count }); await h.call(FM, 'review', { id: b.id, approve: true });
      for (const [i, a] of solo.entries()) if (k + 9 < specs[i][2]) await h.cmd(FM, 'review', { id: await h.cmd(ZACC, 'request', { kind: 'depreciation', subject: 'أصل', asset_id: a, month: m, reference: 'T' + i + k, note: 'شهر منفرد' }, h.tok()), approve: true, note: 'تمام' }); }
    const get = ids => h.rows(`select array_position($1::text[], payload->>'asset_id') i, payload->>'month' m, amount::float a from clinic_finance.business_requests where kind='depreciation' and status='approved' and payload->>'asset_id' = any($1::text[]) order by 1, 2`, [ids]);
    const [a, b] = [await get(solo), await get(many)]; assert.equal(a.length, 28); assert.deepEqual(b, a, 'same months, same amounts');
    for (const [i, x] of specs.entries()) assert.equal(Math.round(b.filter(r => r.i === i + 1).reduce((t, r) => t + r.a, 0) * 100), Math.round((x[0] - x[1]) * 100), 'fully depreciated to the residual');
    assert.deepEqual((await h.call(ACC, 'preview', { month: await h.mon(0) })).finished.length, 5); }

  // l) 340 assets
  { const h = await boot({ mig: false }); await h.db.exec(`update clinic_finance.business_requests set status='rejected'`);
    await h.db.exec(MIG); const m = await h.mon(0); for (let i = 0; i < 340; i++) await h.asset('أصل ' + i, 1000 + i, 0, 60, m, { type: 'نوع ' + i % 7 });
    const p = await h.call(ACC, 'preview', { month: m }); assert.equal(p.count, 340); const t0 = Date.now();
    const b = await h.call(ACC, 'send', { month: m, token: h.tok(), total: p.total, count: 340 }), t1 = Date.now(); await h.call(SA2, 'review', { id: b.id, approve: true }); const t2 = Date.now();
    assert.equal(await h.one(`select count(*)::int from clinic_finance.entries where source='depreciation'`), 340);
    console.log('340 assets: send ' + (t1 - t0) + ' ms, approve ' + (t2 - t1) + ' ms'); assert.ok(t2 - t1 < 5000, 'approval inside the limit'); }

  // m) exact rollback after a rejected batch only
  { const h = await boot(); await h.asset('أصل', 100, 0, 3, await h.mon(0)); const p = await h.call(ACC, 'preview'); const b = await h.call(ACC, 'send', { month: p.month, token: h.tok(), total: p.total, count: p.count });
    await h.call(FM, 'review', { id: b.id, approve: false, note: 'تجربة' }); await h.db.exec(RB);
    const after = JSON.stringify(await h.rows(`select oid::regprocedure::text f, pg_get_functiondef(oid) d, proacl::text a from pg_proc where oid in ('public.clinic_review_inbox()'::regprocedure, 'clinic_finance.manual_snapshot_base(date,date,integer)'::regprocedure) order by 1`));
    assert.equal(after, before, 'bodies and grants as before'); assert.equal(await h.one(`select to_regclass('clinic_finance.depreciation_batches') is null and to_regprocedure('public.clinic_finance_month_depreciation(text,jsonb)') is null`), true);
    await h.db.exec(MIG); }

  // n) the live dry-run file runs here as written and keeps nothing
  { const h = await boot({ mig: false }); await h.db.exec(`create schema auth; create table auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);
      alter table public.admins add column user_id uuid, add column email text, alter column id set default gen_random_uuid(); update public.admins set user_id = id;
      create or replace function public.my_admin_id() returns uuid language sql stable as $$ select coalesce((select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid), nullif(current_setting('test.me', true), '')::uuid) $$;`);
    const out = (await h.db.exec(LIVE)).find(r => r.fields.some(x => x.name === 'chk')).rows; if (process.env.SHOW) console.table(out);
    for (const r of out) assert.equal(r.ok, true, r.chk + ': ' + r.detail); assert.equal(out.length, 23);
    assert.equal(await h.one(`select to_regclass('clinic_finance.depreciation_batches') is null`), true, 'nothing kept'); }
  console.log('month depreciation SQL: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
