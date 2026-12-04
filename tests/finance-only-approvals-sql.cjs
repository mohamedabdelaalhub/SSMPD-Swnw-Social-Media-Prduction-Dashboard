// ci:fast
// «اقفل الموافقات على المالي» (owner 2026-11-29) — migration 20261129240000. PGlite with the real review chain, live workspace:
// for EVERY money kind, a reception member WITH the workspace 'review' capability is refused on approve AND reject
// («القرار ده للمدير المالي أو الإدارة بس»); the requester is refused; the financial manager decides (reject shown — it needs no
// real subject); stock kinds (waste / transfer_loss) keep the old rule. Re-apply guard + rollback restore.
const fs = require('fs'), assert = require('node:assert/strict'), boot = require('./helpers/reception-bridge.cjs'), { randomUUID } = require('crypto');
const MONEY = ['refund', 'service_void', 'method_fix', 'credit_note', 'package_cancel', 'doctor_payout', 'supplier_payout', 'expense', 'fund',
  'claim_correction', 'claim_submit', 'claim_contractual', 'claim_loss', 'claim_payment'];
(async () => {
  const b = await boot([]); const { db, as, owner, call, id } = b;
  const mig = n => fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find(x => x.startsWith(n)), 'utf8');
  try {
    await db.exec('reset role');
    for (const n of ['20261115240000', '20261116130000']) await db.exec(mig(n));
    const M = mig('20261129240000'); await db.exec(M);
    await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
    await owner("insert into admins(id,name,role) values($1,'Rec2','reception')", [id(8)]);
    await owner("insert into clinic_reception.settings(id) values(true) on conflict do nothing"); await owner("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");
    const ws = (await owner("insert into clinic_reception.workspaces(name,mode,owner_id) values('live','live',$1) returning id", [id(1)]))[0].id;
    await owner("insert into clinic_reception.members(workspace_id,admin_id,capabilities) values($1,$2,$3)", [ws, id(4), ['book', 'collect', 'view', 'review']]);
    await owner("insert into clinic_reception.members(workspace_id,admin_id,capabilities) values($1,$2,$3)", [ws, id(8), ['book', 'collect', 'view', 'review']]);
    // harness note: the FM's workspace review right comes from clinic_finance.allowed('review') on live; here it is the capability
    await owner("insert into clinic_reception.members(workspace_id,admin_id,capabilities) values($1,$2,$3)", [ws, id(3), ['view', 'review']]);
    const cmd = (a, p) => call('clinic_reception_command', [ws, a, p, randomUUID()]);
    const mk = async kind => { await db.exec('reset role'); await db.exec("set session_replication_role = replica");   // bare pending rows: the gate runs before any kind check
      const r = (await db.query("insert into clinic_reception.requests(workspace_id,kind,subject_id,amount,payload,reason,evidence,created_by) values($1,$2,gen_random_uuid(),10,'{}','اختبار','x',$3) returning id", [ws, kind, id(4)])).rows[0].id;
      await db.exec("set session_replication_role = origin"); return r; };
    const status = async r => (await owner('select status from clinic_reception.requests where id=$1', [r]))[0].status;
    for (const kind of MONEY) {
      const r = await mk(kind);
      await as(8); await assert.rejects(() => cmd('request_review', { id: r, approve: true, note: 'تمام' }), /للمدير المالي أو الإدارة بس/, kind + ': reception with review → approve refused');
      await as(8); await assert.rejects(() => cmd('request_review', { id: r, approve: false, note: 'لأ' }), /للمدير المالي أو الإدارة بس/, kind + ': reception with review → reject refused');
      await as(4); await assert.rejects(() => cmd('request_review', { id: r, approve: false, note: 'لأ' }), /للمدير المالي|مراجع/, kind + ': requester refused');
      assert.equal(await status(r), 'pending', kind + ': still pending');
      await as(3); await cmd('request_review', { id: r, approve: false, note: 'راجعت — مرفوض' });
      assert.equal(await status(r), 'rejected', kind + ': financial manager decides');
    }
    // stock kinds keep the previous rule (not money / receipt / invoice)
    for (const kind of ['waste', 'transfer_loss']) {
      const r = await mk(kind); await as(8);
      try { await cmd('request_review', { id: r, approve: false, note: 'مرفوض للاختبار' }); } catch (e) { assert.doesNotMatch(String(e.message), /للمدير المالي أو الإدارة بس/, kind + ' not gated'); }
    }
    // rollback restores the old chain
    await db.exec('reset role'); await db.exec(fs.readFileSync('supabase/rollbacks/20261129240000_finance_only_money_approvals.rollback.sql', 'utf8'));
    const r2 = await mk('refund'); await as(8); await cmd('request_review', { id: r2, approve: false, note: 'مرفوض للاختبار' });
    assert.equal(await status(r2), 'rejected', 'after rollback the old workspace-review rule is back');
    console.log('PASS finance-only approvals: ' + MONEY.length + ' money kinds — reception with workspace review refused (approve + reject), requester refused, FM decides; waste/transfer_loss unchanged; re-apply guard; rollback restores.');
  } finally { await db.close(); }
})().catch(e => { console.error(e); process.exit(1); });
