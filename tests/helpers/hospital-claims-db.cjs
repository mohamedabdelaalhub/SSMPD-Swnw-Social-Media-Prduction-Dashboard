// PGlite for the approvals and claims: everything the bill stands on (hospital-bill-db.cjs, real migrations), then the file of this module. Every person, payer, price and number is invented.
// boot({ upTo: 0|1, open: true }). People as in the bill, and: 32 the office of medical approvals · 30 the medical reviewer of the claims.
const fs = require('fs'), B = require('./hospital-bill-db.cjs'), { ZM, id, mig, PAPERS } = B, { JPG } = require('./hospital-db.cjs'), DIR = 'supabase/migrations/';
const FILES = fs.readdirSync(DIR).filter(f => /^20270103\d+_hospital_claims/.test(f)).sort(), PIC = { mime: 'image/jpeg', b64: JPG };
async function boot({ upTo = FILES.length, open = false } = {}) {
  const db = await B.boot({ open, answers: !!B.ANSWERS }); for (const f of FILES.slice(0, upTo)) await db.exec(db.T(mig(f)));
  db.C = (a, p) => db.rpc('hospital_claims_act', { p_branch: ZM, p_action: a, p: p || {} }); db.cb = () => db.rpc('hospital_claims', { p_branch: ZM }); db.c1 = (k, i) => db.rpc('hospital_claims_one', { p_branch: ZM, p_kind: k, p_id: i });
  db.cset = (a, p) => db.rpc('hospital_claims_setup_act', { p_branch: ZM, p_action: a, p: p || {} });
  db.cby = async (n, a, p) => { await db.me(n); return (await db.C(a, p)).one; };
  // the whole way out of a patient, by the bill's own functions: order, closings, bill, what is left, permit, gate → he left
  db.wayOut = async stay => {
    await db.by(24, 'order', stay, { reason: 'improved', doctor: 'د. تجريبي 1', report: true }).catch(e => { if (!/من قبل/.test(e.message)) throw e; }); for (const [n, part] of [[25, 'nursing'], [26, 'pharmacy'], [27, 'stores']]) await db.by(n, 'close', stay, { part, none: true }).catch(e => { if (!/من قبل/.test(e.message)) throw e; });
    await db.me(21); let o = await db.b1(stay); o = await db.by(21, 'issue', stay, { total: o.draft.total }); const z = o.payments.find(p => p.state === 'waiting');
    if (z) await db.by(23, 'collect', stay, { payment: z.id, received: String(z.amount), method: 'cash', receipt: 'تجريبي ' + o.bill.no, safe: 'main' }); o = await db.by(22, 'permit', stay, PAPERS); await db.gate(stay, o.permit.no); return o; };
  if (open) { await db.exec(`update hospital_claims.branches set claims_on = true where branch_id = '${ZM}'`); await db.me(1); await db.cset('assign', { duty: 'theatre_approvals', admin_id: id(32) }); await db.cset('assign', { duty: 'claim_reviewer', admin_id: id(30) }); }
  return db;
}
const TERMS = { needs: ['admission', 'operations', 'implants'], price_list: '', share: '', cap: '', class_id: '', fee: '', alert_percent: '80', send_days: '7', reply_hours: '48', pay_days: '30' };
module.exports = { ...B, boot, FILES, PIC, TERMS };
