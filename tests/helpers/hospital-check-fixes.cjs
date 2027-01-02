// The hospital's check fixes (2027-01-01) over every real hospital, laboratory, case-file and final-bill migration on PGlite (the last three went to main first). boot(['lab_age_before_result', …]) applies those of the fixes, in order, after
// the modules. up/down = one of them; same() = its functions, tables and constraints read before and after the way back. Every person, price and number is invented.
const assert = require('node:assert/strict'), fs = require('fs'), C = require('./case-file-db.cjs'), L = require('./lab-rad-db.cjs'), BILL = ['20270102110000_hospital_bill_base.sql', '20270102120000_hospital_bill_leaving.sql'], DIR = 'supabase/migrations/';
const FIX = fs.readdirSync(DIR).filter(f => f >= "20270104425000_" && f < "20270104510000_").sort(), file = n => FIX.find(f => f.endsWith('_' + n + '.sql'));
const shape = async db => JSON.stringify([
  await db.q(`select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname not in ('pg_catalog', 'information_schema') order by 1`),
  await db.q(`select table_schema, table_name, column_name, data_type, column_default from information_schema.columns where table_schema not in ('pg_catalog', 'information_schema') order by 1, 2, 3`),
  await db.q(`select conrelid::regclass::text t, conname, pg_get_constraintdef(oid) d from pg_constraint where connamespace::regnamespace::text not in ('pg_catalog', 'information_schema') order by 1, 2`),
  await db.q(`select tgrelid::regclass::text t, tgname from pg_trigger where not tgisinternal order by 1, 2`)]);
// the way there and back on its own database: twice is refused, the way back is exact, and nothing new is open to a client
async function way(name) {
  const db = await C.boot({ answers: true }); for (const x of BILL) await db.exec(C.mig(x)); const f = file(name); for (const x of FIX) if (x < f) await db.exec(C.mig(x));
  const was = await shape(db); await db.exec(C.mig(f)); const now = await shape(db); assert.notEqual(now, was); await assert.rejects(() => db.exec(C.mig(f))); await db.exec('rollback'); assert.equal(await shape(db), now, 'a second time changes nothing');
  await db.exec(C.rollback(f)); assert.equal(await shape(db), was, 'the way back'); await db.exec(C.mig(f)); assert.equal(await shape(db), now);
  const open = await db.q(`select p.oid::regprocedure::text f from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('hospital', 'case_file', 'lab_rad', 'inpatient') and has_function_privilege('authenticated', p.oid, 'execute')`); assert.deepEqual(open, []);
  assert.deepEqual(await db.q(`select p.oid::regprocedure::text f from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('hospital', 'case_file', 'lab_rad', 'inpatient') and has_function_privilege('anon', p.oid, 'execute')`), []);
}
// a hospital at work: a clock, the switches, the operations to the account, then the fixes up to and with `name`
async function boot(name, { on = [], clock = true } = {}) {
  const db = await C.boot({ clock, answers: true }); for (const x of BILL) await db.exec(db.T(C.mig(x))); for (const f of FIX) if (f <= file(name)) await db.exec(db.T(C.mig(f)));
  if (clock) await db.at('2026-12-28T06:00');
  await db.exec(`update hospital.branches set support_on = true where branch_id = '${C.ZM}'; update case_file.branches set case_on = true where branch_id = '${C.ZM}'; update lab_rad.settings set enabled = true where branch_id = '${C.ZM}'`);
  await db.me(1); for (const s of on) await db.admin('service', { service: s, on: true });
  db.call = async (who, fn, action, p) => { await db.me(who); return db.rpc(fn, { p_branch: C.ZM, p_action: action, p }); };
  db.no = async (who, fn, action, p, re) => assert.rejects(() => db.call(who, fn, action, p), re, `${fn} ${action} ${re}`);
  // a choice of 20270104425000, off until somebody makes it: the two of the services by their own screen, the others by hand
  db.choose = async k => k in { kitchen_allergy_doctor: 1, op_both_reason: 1 } ? db.admin('setting', { key: k, value: true }) : db.q(`update ${k === 'range_note_on' ? 'lab_rad.settings' : 'case_file.branches'} set ${k} = true where branch_id = '${C.ZM}'`);
  db.val = async (sql, a) => { const r = (await db.q(sql, a))[0]; return r && Object.values(r)[0]; };
  // the laboratory: 1 opens it · 24 technician · 25 manager · three invented tests; db.t = their ids
  db.lab = async () => { const S = (a, p) => db.call(1, 'lab_rad_setup', a, p); for (const k of ['lab_on', 'radiology_on']) await S('part', { part: k, on: true }); for (const [n, d] of [[24, 'lab_tech'], [25, 'lab_manager'], [26, 'rad_tech'], [27, 'rad_doctor']]) await S('staff_add', { admin_id: C.id(n), duty: d });
    await db.call(1, 'lab_rad_mode', 'mode', { mode: 'inside' }); let v; for (const [kind, lab_unit, name, code] of [['lab', 'chemistry', 'تحليل تجريبي أ', 'F-1'], ['lab', 'chemistry', 'تحليل تجريبي ب', 'F-2'], ['xray', null, 'تصوير تجريبي', 'X-1']]) v = await S('test', { kind, lab_unit, name, code, tube: 'أنبوبة', request_names: '' });
    db.t = Object.fromEntries(v.tests.map(t => [t.code, t.id])); };
  db.ask = async (n, code, o = {}) => { const x = /^X/.test(code), had = (await db.q('select id from lab_rad.orders')).map(r => r.id); await db.call(x ? 26 : 24, x ? 'lab_rad_exam_act' : 'lab_rad_sample_act', 'order', { patient_id: C.patient(n), test_ids: [db.t[code]], source: 'emergency', payer: 'cash', doctor: 'د. تجريبي 1', age_value: '', age_unit: '', sex: '', ...o }); return db.val('select id from lab_rad.orders where not (id = any($1))', [had]); };
  // the operating rooms: 21 admission office · 22 manager · 23 nurse · 28 surgeon · 29 anaesthetist · 30 the payer's answers · 31 duty doctor; a guide of two operations
  db.theatre = async () => {
    for (const [n, d] of [[21, 'admission_office'], [22, 'theatre_manager'], [23, 'theatre_nurse'], [28, 'theatre_surgeon'], [29, 'theatre_anaesthetist'], [30, 'theatre_approvals'], [31, 'duty_doctor']]) await db.give(n, d);
    const O = db.op = (who, a, p) => db.call(who, 'hospital_operations_act', a, p), no = db.noop = (who, a, p, re) => db.no(who, 'hospital_operations_act', a, p, re), sig = 'M10 60L40 20L70 80L100 40L130 70', pic = { mime: 'image/jpeg', b64: require('./hospital-db.cjs').JPG }; let b;
    b = await O(22, 'guide_save', { name: 'عملية تجريبية 1', category: 'متوسطة', minutes: '60', kit: [] }); b = await O(22, 'guide_save', { name: 'عملية تجريبية 2', category: 'كبرى', minutes: '60', kit: [] });
    const G = b.guide.map(g => g.id), rooms = b.rooms.filter(r => r.kind === 'operating_room').map(r => r.id), rec = b.rooms.filter(r => r.kind === 'recovery').map(r => r.id);
    const T = { G, rooms, rec, sig, pic, bk: { guide: G[0], room: rooms[0], minutes: '60', surgeon: 'د. تجريبي 1', anaesthetist: 'د. تجريبي 2', anaesthesia: 'general' } };
    T.book = async (stay, starts, o = {}) => (await O(21, 'book', { ...T.bk, stay, starts, ...o })).op.id; T.see = async (op, who = 23) => { await db.me(who); return db.rpc('hospital_operations', { p_branch: C.ZM, p_op: op }); };
    T.ready = async op => { for (const r of (await T.see(op)).op.ready) if (!r.at) await O(23, 'ready', { op, id: r.id, ok: true }); for (const kind of ['surgery', 'anaesthesia']) await O(23, 'form', { op, kind, who: 'patient', signs: ['patient', 'surgeon', 'anaesthetist'], picture: pic }); };
    T.time = (op, step, o = {}) => O(23, 'time', { op, step, ...o }); T.stage = (op, stage, who, duty, o = {}) => O(who, 'stage', { op, stage, duty, sig, ok: ['0', '1'], ...o });
    // from the room to the recovery and back to the ward, one minute after another, starting at HH:MM of the day
    T.run = async (op, day, h, m, unit) => { const at = () => db.at(`${day}T${String(h).padStart(2, '0')}:${String(m++).padStart(2, '0')}`); await at(); await T.time(op, 'in'); await at(); await T.stage(op, 'in', 29, 'theatre_anaesthetist'); await T.time(op, 'anaesthesia'); await at(); await T.stage(op, 'cut', 28, 'theatre_surgeon', { ok: ['0'], gauze: '5', tools: '5' }); await T.time(op, 'incision'); await at();
      await T.stage(op, 'out', 28, 'theatre_surgeon', { ok: ['0'], gauze: '5', tools: '5', samples: 'none' }); await O(23, 'stage_sign', { op, stage: 'out', duty: 'theatre_nurse', sig }); await at(); await T.time(op, 'end', { next: 'b:' + rec[0] }); await T.time(op, 'recovery'); await at(); await T.time(op, 'back', { unit }); };
    return T; };
  return db;
}
module.exports = { way, boot, file, FIX, assert, ZM: C.ZM, id: C.id, patient: C.patient, pic: require('./hospital-db.cjs').pic, SIG: require('./hospital-db.cjs').SIG };
