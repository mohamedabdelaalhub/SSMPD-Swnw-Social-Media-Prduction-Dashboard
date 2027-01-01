// PGlite for the final bill and the leave permit: everything the case file stands on (case-file-db.cjs, real migrations), then the two files of this module. Every person, price and number is invented.
// boot({ upTo: 0|1|2, open: true, answers: true }). answers = the change of the case file made in the same days (20270102100000) is applied first. ANSWERS is null while that file is not in the tree
// (CASE_FILE_ANSWERS=<its path> tries it from elsewhere), so the tests hold with it and without it. Under the clock every now() is rewritten, so its check of the functions' text is left out.
// People: 1 super admin · 6 financial manager · 21, 22 patient accounts · 23 cash · 24 doctor · 25 nursing · 26 pharmacy · 27 stores · 28 reception of the hospital · 29 guard · 30 nobody · 31 head of patient accounts (only when a test gives it).
const fs = require('fs'), C = require('./case-file-db.cjs'), { ZM, SONO, id, mig } = C, DIR = 'supabase/migrations/';
const FILES = fs.readdirSync(DIR).filter(f => /^20270102\d+_hospital_bill_/.test(f)).sort(), AF = [process.env.CASE_FILE_ANSWERS, DIR + '20270102100000_case_file_answers.sql'].find(f => f && fs.existsSync(f)), ANSWERS = AF ? fs.readFileSync(AF, 'utf8') : null, OPS = '20261231300000_operations_to_account.sql';
const DUTIES = [[24, 'leave_doctor'], [25, 'leave_nursing'], [26, 'leave_pharmacy'], [27, 'leave_stores'], [28, 'hospital_reception']];
async function boot({ upTo = FILES.length, open = false, bearers = true, answers = false } = {}) {
  const db = await C.boot({ clock: true, open: false }); await db.exec(db.T(mig(OPS))); if (answers) await db.exec(db.T(ANSWERS.replace(/-- >>> pins >>>[^]*?-- <<< pins <<<\n/, ''))); for (const f of FILES.slice(0, upTo)) await db.exec(db.T(mig(f)));
  const door = (fn, two) => two ? (a, p) => db.rpc(fn, { p_branch: ZM, p_action: a, p: p || {} }) : x => db.rpc(fn, { p_branch: ZM, ...x });
  db.B = door('hospital_bill_act', true); db.bset = door('hospital_bill_setup_act', true); db.bb = door('hospital_bill'); db.b1 = s => db.rpc('hospital_bill_one', { p_branch: ZM, p_stay: s });
  // as person n, one action on a stay → the patient's screen after it
  db.by = async (n, a, stay, p) => { await db.me(n); return (await db.B(a, { stay, ...p })).one; };
  db.add = async (stay, name, grp, qty, price) => { await db.me(21); await db.board_(); const a = (await db.q(`select id from case_file.accounts where stay_id = '${stay}'`))[0].id, b = await db.act_('manual', { account: a, name, grp, qty: String(qty), price: String(price), bearer: 'coverage', reason: 'سبب تجريبي' }); await db.me(22);
    const l = b.file.lines.filter(x => x.state === 'waiting').pop(); await db.act_('decide', { account: a, line: l.id, ok: true }); return l.id; };
  db.acc = async stay => (await db.q(`select id from case_file.accounts where stay_id = '${stay}'`))[0].id;
  db.gate = async (stay, no, match = true) => { await db.me(29); const q = (await db.q(`select id from hospital.patient_permits where stay_id = '${stay}' and state = 'issued'`))[0]; return db.rpc('hospital_security_act', { p_branch: ZM, p_action: 'exit_check', p: { permit_id: q.id, no, match } }); };
  if (open) {
    await db.at('2026-12-26T08:00');
    await db.exec(`update case_file.branches set case_on = true where branch_id = '${ZM}'; update hospital_bill.branches set bill_on = true where branch_id = '${ZM}'; update hospital.branches set support_on = true where branch_id = '${ZM}'`); await db.me(1);
    await db.admin('service', { service: 'security', on: true }); await db.admin('assign', { duty: 'guard', admin_id: id(29) }); for (const [n, d] of [[21, 'patient_accounts'], [22, 'patient_accounts'], [23, 'hospital_cash']]) await db.setup('assign', { duty: d, admin_id: id(n) });
    for (const [n, d] of DUTIES) await db.bset('assign', { duty: d, admin_id: id(n) }); if (bearers) await db.bset('bill', { service_percent: '12.5', stamp_amount: '20', service_bearer: 'patient', stamp_bearer: 'patient', damaged_return: 'deduct', orders_waiting: 'warn' });
  }
  return db;
}
const PAPERS = { items: { report: 'given', prescription: 'given', advice: 'given', danger: 'given', results: 'given', valuables: 'none' }, taker: 'patient', sig: 'M10 60L40 20L70 80L100 40L130 70' };
module.exports = { ...C, boot, FILES, PAPERS, ANSWERS };
