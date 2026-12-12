// ci:fast
// «تراخيص الأطباء» screens (assets/js/hr/hr-licences.js, migration 20261210950000) — jsdom, rules 9 / 10 / 12, with each role's server answer:
//   - HR in a doctor file: «+ تسجيل الترخيص» → the window (✕, إلغاء, Esc all close it); the box «مش مكتوب عليه تاريخ انتهاء» empties and
//     locks the date; no date and no box → the message, nothing sent; a photo is uploaded to «hr-licences/<person>/<uuid>.jpg» first, then
//     hr_licences('save') with that path; a server refusal shows in the window and keeps it open; «تعديل» sends licence_id; «تجديد» → 'renew';
//   - the branch manager's file card: no buttons except the photo; the doctor's own file («ترخيصي»): read-only + «ابعت الصورة»; a non-doctor
//     file: no card; a refused read: no card;
//   - the HR section «التراخيص»: 4 counters, search by typing (Arabic letters folded), branch + state filters, the right action per row;
//   - the 🔔 notice window: ✕ and «قفل» close it, «افتح شاشة التراخيص» only when allowed and it runs the callback;
//   - «محتاج متابعتك»: one red row for the expired / soon doctors.
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const SRC = fs.readFileSync('assets/js/hr/hr-licences.js', 'utf8'), TODAY = fs.readFileSync('assets/js/hr/hr-today-inbox.js', 'utf8');
const D1 = '11111111-1111-4111-8111-111111111111', D2 = '22222222-2222-4222-8222-222222222222', SONO = 's-1', ZM = 'z-2';
const tick = () => new Promise(r => setTimeout(r, 0));
(async () => {
  const dom = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window, d = w.document, calls = [], uploads = [], opened = [];
  let role = 'hr', refuse = null, licence = null;
  const doctors = () => [
    { person_id: D1, code: 'EMP-1', full_name: 'طبيبة تجربة أولى', department: 'الباطنة', branch_id: SONO, branch_name: 'الفرع الرئيسي', state: 'expired', can_edit: role === 'hr',
      licence: { id: 'L1', number: 'MOH-1', issuer: 'وزارة الصحة', issued_on: '2020-01-01', expires_on: '2026-11-20', no_expiry: false, state: 'expired', days_left: -20, file_path: D1 + '/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa.jpg' } },
    { person_id: D2, code: 'EMP-2', full_name: 'طبيب تجربة تاني', department: 'العظام', branch_id: ZM, branch_name: 'زمزم', state: 'missing', can_edit: role === 'hr', licence: null }];
  w.SSMPDDb = { client: {
    rpc: async (fn, args) => {
      calls.push([fn, JSON.parse(JSON.stringify(args))]);
      if (refuse) { const m = refuse; refuse = null; return { error: { message: m } }; }
      if (fn === 'hr_licence_notice') return { data: { own: role === 'doc', full_name: 'طبيبة تجربة أولى', person_id: D1, current: true, can_open_board: role !== 'doc', licence: doctors()[0].licence } };
      const a = args.p_action, p = args.p_payload;
      if (a === 'board') return { data: { today: '2026-12-10', can_edit: role === 'hr', all_branches: role === 'hr', branches: role === 'hr' ? [{ id: SONO, name: 'الفرع الرئيسي' }, { id: ZM, name: 'زمزم' }] : [{ id: SONO, name: 'الفرع الرئيسي' }],
        doctors: role === 'hr' ? doctors() : doctors().slice(0, 1), counts: role === 'hr' ? { expired: 1, soon: 0, ok: 0, missing: 1 } : { expired: 1, soon: 0, ok: 0, missing: 0 } } };
      if (a === 'person') { if (p.person_id === 'emp') return { data: { is_doctor: false } }; if (p.person_id === 'bad') return { error: { message: 'مش مسموحلك' } };
        return { data: { person_id: p.person_id, is_doctor: true, full_name: 'طبيب تجربة تاني', can_edit: role === 'hr', state: licence ? licence.state : 'missing', licence, older: [], log: licence ? [{ action: 'add', at: '2026-12-10T10:00:00Z', by: 'موارد', number: licence.number, expires_on: licence.expires_on, no_expiry: licence.no_expiry }] : [] } }; }
      if (a === 'mine') return { data: role === 'doc' ? { person_id: D1, is_doctor: true, full_name: 'طبيبة تجربة أولى', can_edit: false, state: 'soon', licence: { id: 'L1', number: 'MOH-1', issuer: 'وزارة الصحة', expires_on: '2027-01-05', no_expiry: false, state: 'soon', days_left: 26 }, older: [], log: [] } : { is_doctor: false } };
      if (a === 'save' || a === 'renew') { licence = { id: 'L9', number: p.number, issuer: p.issuer, issued_on: p.issued_on || null, expires_on: p.expires_on || null, no_expiry: p.no_expiry, state: p.no_expiry ? 'no_expiry' : 'valid', days_left: p.no_expiry ? null : 300, file_path: p.file_path || null };
        return { data: { person_id: p.person_id, is_doctor: true, state: licence.state, licence, log: [], older: [] } }; }
      throw Error('unexpected ' + a);
    },
    storage: { from: b => ({ upload: async (path, file, o) => { uploads.push([b, path, o.contentType]); return { data: { path } }; },
      createSignedUrl: async (path, s) => ({ data: { signedUrl: 'https://x.test/' + path + '?s=' + s } }) }) } } };
  w.open = (u) => opened.push(u); w.alert = m => { throw Error('alert: ' + m); };
  w.eval(SRC); w.eval(TODAY);
  const L = w.SSMPDHrLicences, $ = s => d.querySelector(s), $$ = s => [...d.querySelectorAll(s)];
  const detail = (person) => { const el = d.createElement('div'); el.className = 'wp-detail'; el.innerHTML = '<div class="wp-facts">..</div>' + (person ? '<button data-wp="edit" data-id="' + person + '">تعديل الملف</button>' : ''); d.body.append(el); return el; };
  const settle = async () => { for (let i = 0; i < 6; i++) await tick(); };
  const modalOpen = () => !!$('[data-hl-modal]');

  // HR, a doctor without a licence
  let det = detail(D2); await settle();
  let card = det.querySelector('[data-hl-card]'); assert.ok(card && !card.hidden, 'card shown');
  assert.match(card.textContent, /ترخيص مزاولة المهنة/); assert.match(card.textContent, /ناقص/);
  card.querySelector('[data-hl-add]').click(); assert.ok(modalOpen());
  $('[data-hl-modal] .hl-x').click(); assert.ok(!modalOpen(), '✕ closes');
  card.querySelector('[data-hl-add]').click(); $('[data-hl-modal] .hl-acts [data-hl-close]').click(); assert.ok(!modalOpen(), 'إلغاء closes');
  card.querySelector('[data-hl-add]').click(); d.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape' })); assert.ok(!modalOpen(), 'Esc closes');
  card.querySelector('[data-hl-add]').click();
  let f = $('[data-hl-modal] form'); f.elements.number.value = 'MOH-2021-08812';
  const n0 = calls.length; f.querySelector('[data-hl-save]').click(); await settle();
  assert.match($('[data-hl-err]').textContent, /مش مكتوب عليه تاريخ انتهاء/); assert.equal(calls.length, n0, 'nothing sent without a date or the box');
  f.elements.expires_on.value = '2027-01-05'; f.elements.no_expiry.checked = true; f.elements.no_expiry.dispatchEvent(new w.Event('change'));
  assert.equal(f.elements.expires_on.disabled, true); assert.equal(f.elements.expires_on.value, '');
  const file = new w.File(['x'], 'licence.jpg', { type: 'image/jpeg' }); Object.defineProperty(f.elements.file, 'files', { value: [file] });
  refuse = 'تسجيل التراخيص للموارد البشرية بس';
  f.querySelector('[data-hl-save]').click(); await settle();
  assert.ok(modalOpen(), 'refusal keeps the window'); assert.match($('[data-hl-err]').textContent, /للموارد البشرية بس/);
  f.querySelector('[data-hl-save]').click(); await settle();
  assert.ok(!modalOpen(), 'saved → closed');
  const save = calls.filter(c => c[1].p_action === 'save').pop()[1].p_payload;
  assert.equal(uploads.length, 2); assert.equal(uploads[1][0], 'hr-licences'); assert.match(uploads[1][1], new RegExp('^' + D2 + '/[0-9a-f-]{36}\\.jpg$'));
  assert.equal(save.file_path, uploads[1][1]); assert.equal(save.no_expiry, true); assert.equal(save.expires_on, ''); assert.equal(save.number, 'MOH-2021-08812'); assert.equal(save.licence_id, undefined);
  card = det.querySelector('[data-hl-card]'); assert.match(card.textContent, /من غير تاريخ انتهاء/); assert.match(card.textContent, /سجل التغييرات/);
  card.querySelector('[data-hl-photo]').click(); await settle(); assert.match(opened.pop(), /hr-licences|x\.test/);
  card.querySelector('[data-hl-edit]').click(); f = $('[data-hl-modal] form');
  assert.equal(f.elements.no_expiry.checked, true); assert.match($('[data-hl-modal]').textContent, /فيه صورة مرفوعة/);
  f.elements.no_expiry.checked = false; f.elements.no_expiry.dispatchEvent(new w.Event('change')); f.elements.expires_on.value = '2029-02-28';
  f.querySelector('[data-hl-save]').click(); await settle();
  let last = calls.filter(c => c[1].p_action === 'save').pop()[1].p_payload;
  assert.equal(last.licence_id, 'L9'); assert.equal(last.expires_on, '2029-02-28'); assert.equal(last.no_expiry, false); assert.equal(last.file_path, uploads[1][1], 'photo kept');
  card = det.querySelector('[data-hl-card]'); card.querySelector('[data-hl-renew]').click(); f = $('[data-hl-modal] form');
  assert.match($('[data-hl-modal]').textContent, /الترخيص القديم هيتحفظ في السجل/); assert.equal(f.elements.number.value, '', 'renew starts empty');
  f.elements.number.value = 'MOH-2026-1'; f.elements.expires_on.value = '2031-01-01'; f.querySelector('[data-hl-save]').click(); await settle();
  last = calls.filter(c => c[1].p_action === 'renew').pop()[1].p_payload; assert.equal(last.licence_id, 'L9'); assert.equal(last.number, 'MOH-2026-1');
  det.remove();

  // branch manager: no edit buttons; non-doctor and refused: no card
  role = 'gm'; det = detail(D2); await settle(); card = det.querySelector('[data-hl-card]');
  assert.ok(card); assert.equal(card.querySelectorAll('[data-hl-add],[data-hl-edit],[data-hl-renew]').length, 0);
  det.remove(); det = detail('emp'); await settle(); assert.equal(det.querySelector('[data-hl-card]'), null, 'not a doctor');
  det.remove(); det = detail('bad'); await settle(); assert.equal(det.querySelector('[data-hl-card]'), null, 'refused read');
  det.remove();
  // the doctor's own file
  role = 'doc'; det = detail(null); await settle(); card = det.querySelector('[data-hl-card]');
  assert.match(card.textContent, /ترخيصي/); assert.match(card.textContent, /باقي 26 يوم/); assert.match(card.textContent, /ابعت الصورة للموارد البشرية/);
  assert.equal(card.querySelectorAll('button').length, 0, 'read-only');
  det.remove(); role = 'acc'; det = detail(null); await settle(); assert.equal(det.querySelector('[data-hl-card]'), null); det.remove();

  // HR board
  role = 'hr'; licence = null; const shell = d.createElement('section'); d.body.append(shell); L.mount(shell, true); await settle();
  const board = shell.querySelector('[data-hl-board]'); assert.match(board.textContent, /منتهي/); assert.match(board.textContent, /طبيب من غير ترخيص متسجل/);
  assert.equal($$('[data-hl-row]').length, 2);
  assert.ok(board.querySelector(`[data-hl-row="${D1}"] [data-hl-act="renew"]`)); assert.ok(board.querySelector(`[data-hl-row="${D2}"] [data-hl-act="add"]`));
  const q = board.querySelector('[data-hl-q]'); q.value = 'طبيبه'; q.dispatchEvent(new w.Event('input'));
  assert.deepEqual($$('[data-hl-row]').map(r => r.dataset.hlRow), [D1], 'typing search folds ة/ه');
  q.value = 'MOH-1'; q.dispatchEvent(new w.Event('input')); assert.deepEqual($$('[data-hl-row]').map(r => r.dataset.hlRow), [D1], 'by licence number');
  q.value = ''; q.dispatchEvent(new w.Event('input'));
  const bs = board.querySelector('[data-hl-branch]'); bs.value = ZM; bs.dispatchEvent(new w.Event('change')); assert.deepEqual($$('[data-hl-row]').map(r => r.dataset.hlRow), [D2]);
  bs.value = ''; bs.dispatchEvent(new w.Event('change'));
  const ss = board.querySelector('[data-hl-state-f]'); ss.value = 'missing'; ss.dispatchEvent(new w.Event('change')); assert.deepEqual($$('[data-hl-row]').map(r => r.dataset.hlRow), [D2]);
  ss.value = ''; ss.dispatchEvent(new w.Event('change'));
  board.querySelector(`[data-hl-row="${D1}"] [data-hl-act="photo"]`).click(); await settle(); assert.ok(opened.pop());
  board.querySelector(`[data-hl-row="${D2}"] [data-hl-act="add"]`).click(); assert.match($('[data-hl-modal]').textContent, /تسجيل ترخيص — طبيب تجربة تاني/);
  $('[data-hl-modal] .hl-x').click(); assert.ok(!modalOpen());
  board.querySelector(`[data-hl-row="${D1}"] [data-hl-act="renew"]`).click(); assert.match($('[data-hl-modal]').textContent, /تجديد ترخيص — طبيبة تجربة أولى/);
  $('[data-hl-modal] .hl-x').click(); shell.remove();
  role = 'gm'; const shell2 = d.createElement('section'); d.body.append(shell2); L.mount(shell2, true); await settle();
  assert.equal(shell2.querySelectorAll('[data-hl-act="add"],[data-hl-act="edit"],[data-hl-act="renew"]').length, 0, 'manager: no edit');
  assert.equal(shell2.querySelector('[data-hl-branch]'), null, 'one branch → no branch filter'); assert.match(shell2.textContent, /في فرعك/); shell2.remove();
  const shell3 = d.createElement('section'); d.body.append(shell3); L.mount(shell3, false); assert.equal(shell3.children.length, 0, 'inactive section stays empty'); shell3.remove();

  // 🔔 notice
  let went = 0; await L.openNotice('L1', () => { went++; }); assert.match($('[data-hl-modal]').textContent, /ده تنبيه بس — الجدولة شغالة عادي/);
  $('[data-hl-go]').click(); assert.equal(went, 1); assert.ok(!modalOpen());
  await L.openNotice('L1', () => { went++; }); $('[data-hl-modal] .hl-acts [data-hl-close]').click(); assert.ok(!modalOpen(), 'قفل closes');
  await L.openNotice('L1', null); assert.equal($('[data-hl-go]'), null, 'no tab → no board button'); $('[data-hl-modal] .hl-x').click(); assert.ok(!modalOpen());
  role = 'doc'; await L.openNotice('L1', () => {}); assert.equal($('[data-hl-go]'), null); assert.match($('[data-hl-modal]').textContent, /ترخيصك/); $('[data-hl-modal] .hl-x').click();

  // «محتاج متابعتك»
  role = 'hr'; const home = d.createElement('div'); d.body.append(home); let picked = null;
  await w.SSMPDHRToday.mount(home, { people: [], requests: [], attendance: [] }, { me: 'x', month: '2026-12', open: x => { picked = x; } });
  const row = home.querySelector('[data-hrn-row="licences"]'); assert.ok(row, 'licence row'); assert.ok(row.classList.contains('is-red'));
  assert.match(row.textContent, /طبيبة تجربة أولى · منتهي/); row.querySelector('[data-hrn-go]').click(); assert.equal(picked.sec, 'licences');
  console.log('hr-doctor-licences-dom: PASS');
})().catch(e => { console.error(e); process.exit(1); });
