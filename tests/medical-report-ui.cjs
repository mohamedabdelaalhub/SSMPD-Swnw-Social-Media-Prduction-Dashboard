// ci:fast
// «التقرير الطبي» v2 (owner 2026-12-15) — patient-medical-report.js: who may approve / edit / print (the same rules as the SQL guard),
// the file names, the A4 pagination (between lines, signature kept with the last lines), the document per language, the form's
// buttons for reception vs an approver, and the list (approve shown to approvers only; print / PDF locked until approved).
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('jsdom');
const SRC = fs.readFileSync('assets/js/patients/patient-medical-report.js', 'utf8');
function load(me, ctx, opts) {
  opts = opts || {};
  const dom = new JSDOM('<!doctype html><html dir="rtl"><body></body></html>', { url: 'https://dash.example/app/', runScripts: 'outside-only' });
  const w = dom.window, calls = { rpc: [], save: [], toast: [] };
  w.SSMPDToast = { show: (m, k) => calls.toast.push([m, k]) };
  w.SSMPDRoles = { hasRole: (a, r) => !!a && (a.role === r || (a.extra_roles || []).includes(r)) };
  w.SSMPDAuth = { currentAdmin: me };
  w.SSMPDDb = {
    client: { rpc: (name, args) => { calls.rpc.push([name, args]); if (name === 'medical_report_context') return Promise.resolve(opts.ctxError ? { error: new Error('no fn') } : { data: ctx }); return Promise.resolve({ data: { status: 'approved' } }); } },
    saveMedicalReport: (pid, patch) => { calls.save.push(patch); return Promise.resolve(Object.assign({ id: 'new' }, patch)); }
  };
  w.open = () => null;
  w.eval(SRC);
  return { w, MR: w.SSMPDMedicalReport, calls, doc: w.document };
}
const plain = x => JSON.parse(JSON.stringify(x)); // values made in the page's realm
const tick = () => new Promise(r => setTimeout(r, 0));
(async () => {
  const reception = { id: 'rec', role: 'reception' }, doctor = { id: 'doc', role: 'sono_doctor' }, gm = { id: 'gm', role: 'general_manager' };
  const arcRec = { id: 'cs', role: 'customer_service', has_archive_reception_access: true }, nurse = { id: 'n', role: 'nursing' };
  const ctxRec = { can_write: true, approve_all: false, full_archive: false, my_doctor_keys: [], doctors: [{ key: 'DR-1', name: 'د. يحيى زكريا', specialty: 'مخ وأعصاب' }, { key: 'DR-2', name: 'د. دينا حسني', specialty: 'جلدية' }], en: { 'DR-1': { name_en: 'Dr. Yehia Zakaria', specialty_en: 'Neurology' } } };
  const ctxDoc = Object.assign({}, ctxRec, { my_doctor_keys: ['DR-1'] }), ctxGm = Object.assign({}, ctxRec, { approve_all: true, full_archive: true });
  const { MR } = load(reception, ctxRec);

  // ---- who may do what ----
  assert.equal(MR.canWriteClient(reception), true); assert.equal(MR.canWriteClient(arcRec), true); assert.equal(MR.canWriteClient(doctor), true);
  assert.equal(MR.canWriteClient(gm), true); assert.equal(MR.canWriteClient(nurse), false); assert.equal(MR.canWriteClient(null), false);
  const pend = { id: 'a', status: 'pending', doctor_key: 'DR-1', created_by: 'rec' }, appr = { id: 'b', status: 'approved', doctor_key: 'DR-1', created_by: 'rec' }, legacy = { id: 'c', doctor_name: 'د.دينا حسني' };
  assert.equal(MR.isApproved(legacy), true, 'old reports (no status) are approved');
  assert.equal(MR.createStatus(ctxRec, 'DR-1'), 'pending'); assert.equal(MR.createStatus(ctxDoc, 'DR-1'), 'approved');
  assert.equal(MR.createStatus(ctxDoc, 'DR-2'), 'pending', 'a doctor writing for another doctor waits for that doctor');
  assert.equal(MR.createStatus(ctxGm, null), 'approved');
  assert.equal(MR.canApprove(ctxRec, pend), false); assert.equal(MR.canApprove(ctxDoc, pend), true); assert.equal(MR.canApprove(ctxGm, pend), true);
  assert.equal(MR.canEdit(ctxRec, pend, reception), true, 'own pending report');
  assert.equal(MR.canEdit(ctxRec, Object.assign({}, pend, { created_by: 'other' }), reception), false, 'not someone else\'s');
  assert.equal(MR.canEdit(ctxRec, appr, reception), false, 'not after approval');
  assert.equal(MR.canEdit(ctxDoc, appr, doctor), true); assert.equal(MR.canEdit(ctxGm, appr, gm), true);
  assert.equal(MR.canPrint(ctxRec, pend), false, 'reception: print / PDF after approval only'); assert.equal(MR.canPrint(ctxRec, appr), true);
  assert.equal(MR.canPrint(ctxDoc, pend), true, 'the approver previews the draft (watermarked)'); assert.equal(MR.canPrint(ctxRec, legacy), true);
  assert.equal(MR.canDelete(ctxRec), false); assert.equal(MR.canDelete(ctxGm), true);
  assert.equal(MR.statusLabel(pend), 'مستني اعتماد'); assert.equal(MR.statusLabel(appr), 'معتمد');
  const cc = MR.clientCtx(gm); assert.equal(cc.approve_all, true); assert.equal(cc.full_archive, true);
  assert.equal(MR.clientCtx(reception).approve_all, false);

  // ---- file names ----
  const pt = { full_name: 'تجربة جديدة اختبار', age: 40 };
  const base = { report_date: '2026-12-15', doctor_name: 'د. يحيى زكريا', doctor_name_en: 'Dr. Yehia Zakaria', specialty: 'مخ وأعصاب', specialty_en: 'Neurology', body_text: 'نص', body_text_en: 'Text' };
  assert.equal(MR.fileName(Object.assign({}, base, { language: 'ar' }), pt), 'تقرير طبي - تجربة جديدة اختبار - د. يحيى زكريا - 2026-12-15.pdf');
  assert.equal(MR.fileName(Object.assign({}, base, { language: 'en' }), pt), 'Medical Report - تجربة جديدة اختبار - Dr. Yehia Zakaria - 2026-12-15.pdf');
  assert.equal(MR.fileName(Object.assign({}, base, { language: 'both' }), pt), 'تقرير طبي (عربي وإنجليزي) - تجربة جديدة اختبار - د. يحيى زكريا - 2026-12-15.pdf');
  assert.equal(MR.fileName({ report_date: '2026-01-05T10:00:00Z', doctor_name: 'د/ أحمد: "س"' }, { full_name: 'a/b' }), 'تقرير طبي - a-b - د- أحمد- -س- - 2026-01-05.pdf', 'unsafe characters replaced');
  assert.equal(MR.fileName(Object.assign({}, base, { language: 'en', doctor_name_en: '' }), pt), 'Medical Report - تجربة جديدة اختبار - د. يحيى زكريا - 2026-12-15.pdf', 'no English name → the Arabic one');
  assert.equal(MR.baseName(Object.assign({}, base, { language: 'ar' }), pt), 'تقرير طبي - تجربة جديدة اختبار - د. يحيى زكريا - 2026-12-15', 'the print window title');
  assert.equal(MR.dateAr('2026-12-15'), '15 ديسمبر 2026'); assert.equal(MR.dateEn('2026-12-15'), '15 December 2026');

  // ---- the document ----
  const ar = MR.docHtml(Object.assign({}, base, { language: 'ar' }), pt);
  assert.match(ar, /تقرير طبي - مخ وأعصاب/); assert.doesNotMatch(ar, /Medical Report/, 'no English subtitle on the Arabic report');
  assert.match(ar, /الطبيب المعالج/); assert.match(ar, /التوقيع/); assert.doesNotMatch(ar, /المدير الطبي/);
  assert.match(ar, /<b>العمر:<\/b> 40 سنة/);
  const en = MR.docHtml(Object.assign({}, base, { language: 'en' }), pt);
  assert.match(en, /Medical Report - Neurology/); assert.match(en, /Sincerely,/); assert.match(en, /Treating physician/); assert.match(en, /Signature/);
  assert.match(en, /Dr\. Yehia Zakaria/); assert.doesNotMatch(en, /تقرير طبي -/);
  const both = MR.docHtml(Object.assign({}, base, { language: 'both' }), pt);
  assert.ok(both.indexOf('تقرير طبي - ') < both.indexOf('<hr') && both.indexOf('<hr') < both.indexOf('Medical Report'), 'Arabic, divider, English');
  assert.equal((both.match(/class="ln"/g) || []).length, 1, 'both: the Arabic block has no signature line');
  assert.match(MR.docHtml({ body_text: '<script>x</script>' }, pt), /&lt;script&gt;/, 'escaped');
  const css = MR.pageCss();
  assert.match(css, /@page\{size:A4;margin:0\}/); assert.match(css, /https:\/\/dash\.example\/app\/assets\/fonts\/Hiragino-W8\.woff2/, 'fonts from the same site');
  assert.doesNotMatch(css, /github\.io/); assert.match(css, /font-weight:800;src:url\('https:\/\/dash\.example\/app\/assets\/fonts\/Hiragino-W8/);
  assert.match(css, /\.lt\{direction:ltr;font:600 /, 'English body W6'); assert.match(css, /\.lt h1\{font-weight:800/, 'English title W8');
  assert.match(css, /\.ar \.sign\{direction:rtl;margin-left:0;margin-right:auto\}/, 'Arabic signature on the left');
  assert.match(css, /\.lt \.sign\{margin-left:auto;margin-right:0\}/, 'English signature on the right');
  assert.match(css, /#f15a22/i);

  // ---- pagination ----
  const mm = MR.MM, L = 9 * mm; // a 9mm line pitch, 6mm of ink
  const lines = n => Array.from({ length: n }, (_, i) => ({ top: 30 * mm + i * L, bottom: 30 * mm + i * L + 6 * mm, keep: '' }));
  const head = [{ top: 0, bottom: 15 * mm, keep: 'next' }, { top: 18 * mm, bottom: 24 * mm, keep: 'next' }];
  const short = head.concat(lines(5), [{ top: 80 * mm, bottom: 110 * mm, keep: 'prev' }]);
  assert.deepEqual(plain(MR.paginate(short, 112 * mm).map(p => [Math.round(p.start), Math.round(p.end)])), [[0, Math.round(112 * mm)]], 'one page');
  const longBoxes = head.concat(lines(30)), lastLine = longBoxes[longBoxes.length - 1];
  const sign = { top: lastLine.bottom + 4 * mm, bottom: lastLine.bottom + 34 * mm, keep: 'prev' };
  const all = longBoxes.concat([sign]), total = sign.bottom + 2 * mm;
  const pages = MR.paginate(all, total);
  assert.equal(pages.length, 2);
  assert.ok(pages[0].end - pages[0].start <= MR.CAP_FIRST * mm + 0.01, 'page 1 within 192mm');
  pages.forEach((p, i) => {
    for (const b of all) assert.ok(!(b.top < p.end - 0.01 && b.bottom > p.end + 0.01) || i === pages.length - 1, 'no line cut at ' + p.end);
  });
  const signPage = pages.findIndex(p => sign.top >= p.start && sign.bottom <= p.end);
  assert.ok(signPage >= 0 && lastLine.top >= pages[signPage].start, 'the signature sits with the last line');
  // signature exactly at the page edge → carried with the last line onto the next page
  const fit = head.concat(lines(17)); const ll = fit[fit.length - 1];
  const sg = { top: ll.bottom + 2 * mm, bottom: ll.bottom + 40 * mm, keep: 'prev' };
  const p2 = MR.paginate(fit.concat([sg]), sg.bottom);
  assert.equal(p2.length, 2); assert.ok(p2[1].start <= ll.top && p2[1].start >= fit[fit.length - 2].bottom, 'last line moves with the signature');
  const tall = Array.from({ length: 120 }, (_, i) => ({ top: i * L, bottom: i * L + 6 * mm, keep: '' }));
  const pt3 = MR.paginate(tall, 120 * L);
  pt3.forEach((p, i) => assert.ok(p.end - p.start <= (i ? MR.CAP_NEXT : MR.CAP_FIRST) * mm + 0.01, 'page ' + i + ' height'));
  const html = MR.pagesHtml(Object.assign({}, base, { language: 'ar', status: 'pending' }), pt, pages);
  assert.equal((html.match(/class="mr-page/g) || []).length, 2); assert.equal((html.match(/report-letterhead-header\.jpg/g) || []).length, 2, 'letterhead on every page');
  assert.match(html, /صفحة 1 من 2/); assert.match(html, /صفحة 2 من 2/); assert.equal((html.match(/تابع تقرير طبي · تجربة جديدة اختبار · 15 ديسمبر 2026/g) || []).length, 1, 'continuation on page 2 only');
  assert.match(html, /class="wm">مسودة/, 'draft watermark');
  const htmlEn = MR.pagesHtml(Object.assign({}, base, { language: 'en', status: 'approved' }), pt, pages);
  assert.match(htmlEn, /Page 2 of 2/); assert.match(htmlEn, /Medical Report \(continued\)/); assert.doesNotMatch(htmlEn, /مسودة/);

  // ---- tile ----
  const ti = MR.tileInfo([{ report_date: '2026-12-15', status: 'pending' }, { report_date: '2026-11-01', status: 'approved' }, { report_date: '2026-10-01' }]);
  assert.equal(ti.value, '3 تقارير'); assert.match(ti.sub, /واحد مستني اعتماد · آخر تقرير 15 ديسمبر/);
  assert.equal(MR.tileInfo([]).value, 'لسه مفيش');

  // ---- the form: reception gets one button, and the report goes pending ----
  {
    const t = load(reception, ctxRec), patient = { id: 'p1', full_name: 'تجربة', age: 40 };
    await t.MR.openForm(patient, null, () => {}); await tick();
    const root = t.doc.querySelector('.mr-modal'); assert.ok(root, 'form open');
    assert.ok(root.querySelector('.modal-close'), '✕');
    let acts = [...root.querySelectorAll('[data-mr-act]')].map(b => b.textContent);
    assert.deepEqual(acts, ['حفظ وإرسال للاعتماد'], 'reception: send for approval only, no print');
    const sel = root.querySelector('#mr-doctor'); sel.value = 'DR-1'; sel.dispatchEvent(new t.w.Event('change'));
    assert.equal(root.querySelector('#mr-specialty').value, 'مخ وأعصاب', 'specialty from the doctor');
    assert.equal(root.querySelector('#mr-doctor-en').value, 'Dr. Yehia Zakaria', 'English name prefilled');
    root.querySelector('#mr-body').value = 'نص التقرير';
    root.querySelector('[data-mr-act]').click(); await tick(); await tick();
    assert.equal(t.calls.save.length, 1); assert.equal(t.calls.save[0].status, 'pending'); assert.equal(t.calls.save[0].doctor_key, 'DR-1');
    assert.equal(t.calls.save[0].doctor_name, 'د. يحيى زكريا'); assert.equal(t.calls.save[0].language, 'ar');
  }
  // the doctor: his own key preselected, three buttons, English needs English text
  {
    const t = load(doctor, ctxDoc), patient = { id: 'p1', full_name: 'تجربة' };
    await t.MR.openForm(patient, null, () => {}); await tick();
    const root = t.doc.querySelector('.mr-modal');
    assert.equal(root.querySelector('#mr-doctor').value, 'DR-1', 'the logged-in doctor preselected');
    assert.deepEqual([...root.querySelectorAll('[data-mr-act]')].map(b => b.textContent), ['حفظ', 'حفظ وطباعة', 'حفظ وتحميل PDF']);
    root.querySelector('input[name="mr-lang"][value="en"]').checked = true; root.querySelector('input[name="mr-lang"][value="en"]').dispatchEvent(new t.w.Event('change'));
    assert.equal(root.querySelector('[data-mr-ar]').hidden, true); assert.equal(root.querySelector('[data-mr-en]').hidden, false);
    root.querySelector('[data-mr-act="save"]').click(); await tick();
    assert.equal(t.calls.save.length, 0); assert.match(t.calls.toast.pop()[0], /بالإنجليزي/);
    root.querySelector('#mr-body-en').value = 'Report'; root.querySelector('[data-mr-act="save"]').click(); await tick(); await tick();
    assert.equal(t.calls.save[0].status, 'approved'); assert.equal(t.calls.save[0].language, 'en');
    // choosing another doctor's name → it waits for that doctor
    await t.MR.openForm(patient, null, () => {}); await tick();
    const r2 = t.doc.querySelectorAll('.mr-modal')[0]; const s2 = r2.querySelector('#mr-doctor'); s2.value = 'DR-2'; s2.dispatchEvent(new t.w.Event('change'));
    assert.deepEqual([...r2.querySelectorAll('[data-mr-act]')].map(b => b.textContent), ['حفظ وإرسال للاعتماد']);
  }
  // reception cannot open an approved report for editing
  {
    const t = load(reception, ctxRec);
    await t.MR.openForm({ id: 'p1', full_name: 'x' }, appr, () => {}); await tick();
    assert.equal(t.doc.querySelector('.mr-modal'), null); assert.match(t.calls.toast.pop()[0], /اتعتمد/);
  }
  // no server function yet → the old form (fallback)
  {
    const t = load(reception, ctxRec, { ctxError: true }); let fb = 0;
    await t.MR.openForm({ id: 'p1', full_name: 'x' }, null, () => {}, { fallback: () => fb++ }); assert.equal(fb, 1);
  }
  // ---- the list ----
  {
    const t = load(reception, ctxRec), reports = [pend, appr];
    await t.MR.openList({ id: 'p1', full_name: 'x' }, reports, () => {}); await tick();
    const rows = [...t.doc.querySelectorAll('.mr-row')];
    assert.equal(rows.length, 2); assert.equal(t.doc.querySelector('[data-act="approve"]'), null, 'reception never approves');
    const pr = rows.find(r => /مستني اعتماد/.test(r.textContent));
    assert.equal(pr.querySelector('[data-act="print"]').disabled, true); assert.equal(pr.querySelector('[data-act="pdf"]').disabled, true);
    assert.ok(pr.querySelector('[data-act="edit"]'), 'own pending report: edit');
    const ar_ = rows.find(r => /معتمد/.test(r.textContent) && !/مستني/.test(r.textContent));
    assert.equal(ar_.querySelector('[data-act="print"]').disabled, false); assert.equal(ar_.querySelector('[data-act="edit"]'), null);
    assert.ok(t.doc.querySelector('[data-act="new"]'), '+ تقرير طبي جديد');
  }
  {
    const t = load(doctor, ctxDoc); let reloaded = 0;
    await t.MR.openList({ id: 'p1', full_name: 'x' }, [pend], () => reloaded++); await tick();
    const btn = t.doc.querySelector('[data-act="approve"]'); assert.ok(btn, 'the doctor approves his report');
    btn.click(); await tick(); await tick();
    assert.deepEqual(plain(t.calls.rpc.filter(c => c[0] === 'medical_report_approve')[0][1]), { p_id: 'a' }); assert.equal(reloaded, 1);
  }
  console.log('medical report ui: ok');
})().catch(e => { console.error(e); process.exitCode = 1; });
