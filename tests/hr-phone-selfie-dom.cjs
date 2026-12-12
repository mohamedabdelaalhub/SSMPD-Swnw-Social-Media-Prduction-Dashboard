// ci:fast
// «حضور بالموبايل» + selfie + archive (owner 2026-12-07; migration 20261207450000; rules 8/9/10/12; help hr-phone-attendance +
// hr-phone-attendance-archive), jsdom with a mocked supabase (rpc + storage.upload + storage.createSignedUrl), each new button pressed
// with the role that uses it:
//   - nurse (switched on): «سجّل حضور» opens the camera window (✕ and «إلغاء» send nothing) → «صوّر وسجّل حضور» → photo ≤640px
//     JPEG 0.7 uploaded to hr-phone-selfies/<person_id>/<day>/<uuid>.jpg (upsert false) → 'punch' with that selfie_path → «اتسجل
//     حضورك» + «بصورة سيلفي»; camera refused → the attempt is still sent without a photo and «لازم صورة سيلفي» shows; «سجلي» →
//     'my_archive' only (no employee search / filter), photos through 120 s signed URLs, photo opens larger with ✕;
//   - HR: «أرشيف الحضور بالموبايل» → 'archive' (type-to-search folded Arabic sent to the server, employee / result / date filters,
//     «عرض أكتر» paging, «بدون صورة», refused reason shown), photo ✕, Esc closes the photo only, ✕ closes the archive;
//   - reception (not switched on, not HR): no card, no archive entry (the server refuses 'admin' / 'archive');
//   English digits only. The RPC is proven on PostgreSQL by tests/hr-phone-selfie-sql.cjs and live by
//   tests/hr-phone-selfie-live-rollback.sql; Chromium with a fake camera in tests/hr-phone-attendance-dom.cjs.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const ROOT = path.resolve(__dirname, '..'), SRC = fs.readFileSync(path.join(ROOT, 'assets/js/hr/hr-phone-attendance.js'), 'utf8');
const tick = (w, n) => new Promise((r) => w.setTimeout(r, n || 0));
async function until(w, f, what) { for (let i = 0; i < 200; i++) { if (f()) return; await tick(w, 5); } throw Error('timeout: ' + what); }
const PATH_RE = /^P1\/\d{4}-\d{2}-\d{2}\/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.jpg$/;

function setup(role, opts) {
  opts = opts || {};
  const dom = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body><main id="home"><div data-phone-att hidden></div></main><div data-settings></div></body></html>',
    { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window, d = w.document, S = { calls: [], uploads: [], signs: [], toasts: [], stops: 0, canvas: [] };
  w.SSMPDToast = { show: (m) => S.toasts.push(m) };
  Object.defineProperty(w.navigator, 'geolocation', { value: { getCurrentPosition: (ok) => ok({ coords: { latitude: 29.9792, longitude: 31.1342, accuracy: 15 } }) } });
  Object.defineProperty(w.navigator, 'mediaDevices', { value: { getUserMedia: (c) => {
    S.gum = c; if (opts.nocam) return Promise.reject(Object.assign(Error('denied'), { name: 'NotAllowedError' }));
    return Promise.resolve({ getTracks: () => [{ stop: () => { S.stops++; } }] });
  } } });
  Object.defineProperty(w.HTMLMediaElement.prototype, 'play', { value: () => Promise.resolve() });
  Object.defineProperty(w.HTMLVideoElement.prototype, 'videoWidth', { get: () => 1280 });
  Object.defineProperty(w.HTMLVideoElement.prototype, 'videoHeight', { get: () => 960 });
  w.HTMLCanvasElement.prototype.getContext = function () { return { drawImage: () => {} }; };
  w.HTMLCanvasElement.prototype.toBlob = function (cb, type, q) { S.canvas.push([this.width, this.height, type, q]); cb(new w.Blob([new Uint8Array(40000)], { type })); };
  const log = []; for (let i = 0; i < 57; i++) log.push({ id: 100 + i, at: new Date(Date.UTC(2026, 11, 6, 6) - i * 36e5).toISOString(), kind: i % 2 ? 'out' : 'in', ok: i % 5 !== 3,
    reason: i % 5 === 3 ? 'إنت على بعد 340 متر من المركز — لازم تكون جوه المركز' : null, person_id: i % 3 ? 'P1' : 'P2', name: i % 3 ? 'شهد مختار' : 'منار موسى',
    code: i % 3 ? 'EMP-000003' : 'EMP-000009', distance_m: 12, selfie_path: i % 7 === 6 ? null : (i % 3 ? 'P1' : 'P2') + '/2026-12-06/p' + i + '.jpg' });
  const today = [], hr = role === 'hr', on = role === 'nursing';
  const err = (m) => ({ data: null, error: { message: m } });
  const fold = (v) => String(v || '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').toLowerCase();
  w.SSMPDDb = { client: {
    storage: { from: (b) => ({
      upload: async (p, blob, o) => { S.uploads.push({ b, p, type: blob.type, size: blob.size, o }); return { data: { path: p }, error: null }; },
      createSignedUrl: async (p, s) => { S.signs.push([b, p, s]); return { data: { signedUrl: 'https://api.test/storage/v1/object/sign/' + b + '/' + p + '?token=t' }, error: null }; } }) },
    rpc: async (n, a) => {
      S.calls.push([a.p_action, JSON.parse(JSON.stringify(a.p_payload))]); const p = a.p_payload || {};
      if (a.p_action === 'status') return { data: on ? { enabled: true, person_id: 'P1', selfie_required: true, network_ok: true, network_label: 'المركز', center_set: true, center_lat: 29.9792, center_lng: 31.1342, radius_m: 100, max_accuracy_m: 100, bound: true, mapped: true, today: today.slice() } : { enabled: false }, error: null };
      if (a.p_action === 'punch') {
        if (!p.selfie_path) return { data: { ok: false, kind: p.kind, selfie_ok: false, reason: 'لازم صورة سيلفي وقت التسجيل — اسمح للمتصفح يستخدم الكاميرا وجرّب تاني' }, error: null };
        const at = '2026-12-07T07:02:00Z'; today.push({ at, kind: p.kind }); return { data: { ok: true, kind: p.kind, at, selfie_ok: true, selfie_path: p.selfie_path }, error: null };
      }
      if (a.p_action === 'my_archive') { if (!on) return err('حسابك مش مربوط بملف موظف'); const rows = log.filter((x) => x.person_id === 'P1'); return { data: { rows: rows.slice(p.offset, p.offset + p.limit), total: rows.length, people: [] }, error: null }; }
      if (!hr) return err(a.p_action === 'archive' ? 'أرشيف الحضور بالموبايل للموارد البشرية والمدير العام' : 'إعداد الحضور بالموبايل للموارد البشرية');
      if (a.p_action === 'admin') return { data: { can_manage: true, settings: {}, networks: [], people: [], refused: [] }, error: null };
      if (a.p_action === 'archive') {
        const rows = log.filter((x) => (!p.q || fold(x.name + ' ' + x.code).includes(fold(p.q))) && (!p.person_id || x.person_id === p.person_id) && (p.result === 'ok' ? x.ok : p.result === 'refused' ? !x.ok : true));
        return { data: { rows: rows.slice(p.offset, p.offset + p.limit), total: rows.length, people: [{ person_id: 'P1', name: 'شهد مختار', code: 'EMP-000003' }, { person_id: 'P2', name: 'منار موسى', code: 'EMP-000009' }] }, error: null };
      }
      return err('إجراء غير معروف');
    } } };
  w.eval(SRC);
  w.SSMPDPhoneAttendance.mountHome(d.getElementById('home'));
  w.SSMPDPhoneAttendance.mount(d.querySelector('[data-settings]'));
  return { w, d, S, q: (s) => d.querySelector(s), qa: (s) => [...d.querySelectorAll(s)] };
}
const click = (w, el) => el.dispatchEvent(new w.MouseEvent('click', { bubbles: true }));
const noArabicDigits = (t, what) => assert(!/[٠-٩]/.test(t), 'English digits ' + what);

(async () => {
  // ---------- nurse: selfie punch ----------
  { const { w, d, S, q, qa } = setup('nursing');
    await until(w, () => q('[data-pa-punch="in"]') && !q('[data-pa-punch="in"]').disabled, 'card ready');
    assert(q('[data-pa-card]').textContent.includes('التسجيل بصورة سيلفي'), 'hint on the card');
    // ✕ on the camera window → nothing sent, camera stopped
    click(w, q('[data-pa-punch="in"]')); await until(w, () => q('.pa-cam [data-pa-shot]'), 'camera window');
    assert.deepEqual(S.gum.video.facingMode, 'user', 'front camera'); assert.equal(S.gum.audio, false, 'no audio');
    const x = q('.pa-cam .pa-head [data-pa-close]'); assert(x && x.textContent === '✕', '✕ on the camera window');
    click(w, x); await until(w, () => !q('.pa-cam'), 'camera closed by ✕');
    assert.equal(S.stops, 1, 'camera stopped'); assert(!S.calls.some((c) => c[0] === 'punch'), '✕ sends nothing');
    // «إلغاء» → same
    click(w, q('[data-pa-punch="in"]')); await until(w, () => q('.pa-cam [data-pa-shot]'), 'camera again');
    click(w, q('.pa-cam .pa-foot [data-pa-close]')); await until(w, () => !q('.pa-cam'), 'camera closed by إلغاء');
    assert(!S.calls.some((c) => c[0] === 'punch') && S.uploads.length === 0, 'إلغاء sends nothing');
    // Esc → same
    click(w, q('[data-pa-punch="in"]')); await until(w, () => q('.pa-cam [data-pa-shot]'), 'camera 3');
    q('.pa-cam').dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); await until(w, () => !q('.pa-cam'), 'Esc');
    // «صوّر وسجّل حضور»
    click(w, q('[data-pa-punch="in"]')); await until(w, () => q('.pa-cam [data-pa-shot]'), 'camera 4');
    assert.equal(q('.pa-cam [data-pa-shot]').textContent, 'صوّر وسجّل حضور', 'shot button text');
    click(w, q('.pa-cam [data-pa-shot]')); await until(w, () => q('[data-pa-card] .pa-res'), 'result');
    assert(!q('.pa-cam') && S.stops === 4, 'camera window closed + stopped');
    assert.deepEqual(S.canvas[0], [640, 480, 'image/jpeg', 0.7], 'shrunk to 640px JPEG 0.7');
    const up = S.uploads[0], pl = S.calls.filter((c) => c[0] === 'punch').pop()[1];
    assert(up.b === 'hr-phone-selfies' && PATH_RE.test(up.p) && up.type === 'image/jpeg' && up.o.upsert === false && up.o.contentType === 'image/jpeg', 'upload to own folder: ' + up.p);
    assert.equal(up.p.split('/')[1], new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date()), 'Cairo day folder');
    assert(pl.kind === 'in' && pl.selfie_path === up.p && pl.lat === 29.9792 && pl.accuracy === 15 && pl.device_key.length >= 16, 'punch with selfie_path');
    const res = q('[data-pa-card]').textContent; assert(res.includes('اتسجل حضورك') && res.includes('بصورة سيلفي'), 'recorded: ' + res);
    click(w, q('[data-pa-again]')); await until(w, () => q('[data-pa-punch="out"]'), 'next is out');
    click(w, q('[data-pa-punch="out"]')); await until(w, () => q('.pa-cam [data-pa-shot]'), 'camera out');
    assert.equal(q('.pa-cam [data-pa-shot]').textContent, 'صوّر وسجّل انصراف', 'out text');
    click(w, q('.pa-cam [data-pa-shot]')); await until(w, () => q('[data-pa-card] .pa-res'), 'out result');
    const pl2 = S.calls.filter((c) => c[0] === 'punch').pop()[1]; assert(pl2.kind === 'out' && PATH_RE.test(pl2.selfie_path) && pl2.selfie_path !== pl.selfie_path, 'new photo per punch');
    click(w, q('[data-pa-again]')); await until(w, () => q('[data-pa-mine]'), 'card back');
    // «سجلي»
    click(w, q('[data-pa-mine]')); await until(w, () => qa('.pa-archive [data-pa-arow]').length === 38, 'my rows');
    const mc = S.calls.filter((c) => c[0] === 'my_archive'); assert(mc.length === 1 && !S.calls.some((c) => c[0] === 'archive'), 'my_archive only');
    assert(/^\d{4}-\d{2}-\d{2}$/.test(mc[0][1].from) && mc[0][1].limit === 50 && mc[0][1].offset === 0 && !('person_id' in mc[0][1]), 'my_archive payload');
    assert(!q('.pa-archive [data-pa-aq]') && !q('.pa-archive [data-pa-aperson]') && !q('.pa-archive [data-pa-ares]'), 'no employee search / filter in سجلي');
    assert(q('.pa-archive .pa-head [data-pa-close]'), '✕ on سجلي');
    await until(w, () => qa('.pa-archive img[data-pa-img]').every((i) => i.src), 'signed photos');
    assert(S.signs.length > 0 && S.signs.every((s) => s[0] === 'hr-phone-selfies' && s[1].startsWith('P1/') && s[2] === 120), '120 s signed URLs, own photos only');
    click(w, q('.pa-archive [data-pa-photo]')); await until(w, () => q('.pa-photo img[data-pa-big]') && q('.pa-photo img').src, 'photo larger');
    assert(q('.pa-photo .pa-head [data-pa-close]'), '✕ on the photo');
    click(w, q('.pa-photo .pa-head [data-pa-close]')); await until(w, () => !q('.pa-photo'), 'photo closed');
    assert(q('.pa-archive'), 'archive still open');
    noArabicDigits(q('.pa-archive').textContent, 'سجلي');
    click(w, q('.pa-archive .pa-head [data-pa-close]')); await until(w, () => !q('.pa-archive'), 'سجلي closed');
    assert(q('[data-pa-entry]').hidden, 'no HR entry for the nurse');
    w.close(); }

  // ---------- nurse: camera refused ----------
  { const { w, q, S } = setup('nursing', { nocam: true });
    await until(w, () => q('[data-pa-punch="in"]') && !q('[data-pa-punch="in"]').disabled, 'card ready');
    click(w, q('[data-pa-punch="in"]')); await until(w, () => q('[data-pa-card] .pa-res'), 'refused');
    const t = q('[data-pa-card]').textContent; assert(t.includes('ما اتسجلش') && t.includes('لازم صورة سيلفي وقت التسجيل'), 'camera refused → refused: ' + t);
    const pl = S.calls.filter((c) => c[0] === 'punch').pop()[1]; assert(!pl.selfie_path && pl.kind === 'in', 'attempt sent without a photo (logged by the server)');
    assert(!q('.pa-cam') && S.uploads.length === 0, 'no camera window, nothing uploaded');
    assert.equal(q('[data-pa-again]').textContent, 'جرّب تاني', 'try again');
    w.close(); }

  // ---------- HR: archive ----------
  { const { w, d, S, q, qa } = setup('hr');
    await until(w, () => !q('[data-pa-entry]').hidden, 'HR entry');
    assert(q('[data-phone-att]').hidden, 'no card for HR (not switched on)');
    const btn = q('[data-pa-archive]'); assert.equal(btn.textContent, 'أرشيف الحضور بالموبايل');
    click(w, btn); await until(w, () => qa('.pa-archive [data-pa-arow]').length === 50, 'first page');
    assert(q('.pa-archive .pa-head [data-pa-close]').textContent === '✕', '✕ on the archive');
    assert(q('.pa-archive [data-pa-acount]').textContent.includes('50 من 57'), 'count');
    assert(qa('.pa-archive [data-pa-aperson] option').length === 3 && q('.pa-archive [data-pa-aperson]').hasAttribute('data-searchable'), 'employee filter (searchable)');
    assert(qa('.pa-archive .pa-nophoto').length > 0 && q('.pa-archive').textContent.includes('اترفضت') && q('.pa-archive').textContent.includes('لازم تكون جوه المركز'), 'no-photo + refused reason');
    assert(q('.pa-archive').textContent.includes('EMP-000009'), 'code shown');
    click(w, q('.pa-archive [data-pa-amore]')); await until(w, () => qa('.pa-archive [data-pa-arow]').length === 57, 'more');
    assert.equal(S.calls.filter((c) => c[0] === 'archive').pop()[1].offset, 50, 'offset sent'); assert(q('.pa-archive [data-pa-amore]').hidden, 'no more');
    // type-to-search (Arabic folded on the server; the box sends what was typed)
    const s = q('.pa-archive [data-pa-aq]'); s.value = 'منار'; s.dispatchEvent(new w.Event('input', { bubbles: true }));
    await until(w, () => qa('.pa-archive [data-pa-arow]').length === 19, 'search');
    assert.equal(S.calls.filter((c) => c[0] === 'archive').pop()[1].q, 'منار', 'q sent');
    const r = q('.pa-archive [data-pa-ares]'); r.value = 'refused'; r.dispatchEvent(new w.Event('change', { bubbles: true }));
    await until(w, () => S.calls.filter((c) => c[0] === 'archive').pop()[1].result === 'refused' && qa('.pa-archive .calm-status.green').length === 0, 'result filter');
    s.value = ''; s.dispatchEvent(new w.Event('input', { bubbles: true })); r.value = 'all'; r.dispatchEvent(new w.Event('change', { bubbles: true }));
    const pe = q('.pa-archive [data-pa-aperson]'); pe.value = 'P1'; pe.dispatchEvent(new w.Event('change', { bubbles: true }));
    await until(w, () => qa('.pa-archive [data-pa-arow]').length === 38, 'person filter');
    const f = q('.pa-archive [data-pa-afrom]'); f.value = '2026-11-01'; f.dispatchEvent(new w.Event('change', { bubbles: true }));
    await until(w, () => S.calls.filter((c) => c[0] === 'archive').pop()[1].from === '2026-11-01', 'date filter');
    const last = S.calls.filter((c) => c[0] === 'archive').pop()[1]; assert(last.person_id === 'P1' && last.result === 'all' && last.q === '' && last.limit === 50, 'payload ' + JSON.stringify(last));
    await until(w, () => qa('.pa-archive img[data-pa-img]').every((i) => i.src), 'signed');
    click(w, q('.pa-archive [data-pa-photo]')); await until(w, () => q('.pa-photo img[data-pa-big]'), 'photo');
    assert(q('.pa-photo img[data-pa-big]').src.includes('token='), 'signed URL on the big photo');
    q('.pa-photo').dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); await until(w, () => !q('.pa-photo'), 'Esc photo');
    assert(q('.pa-archive'), 'Esc closes only the photo');
    click(w, q('.pa-archive [data-pa-photo]')); await until(w, () => q('.pa-photo .pa-head [data-pa-close]'), 'photo 2');
    click(w, q('.pa-photo .pa-head [data-pa-close]')); await until(w, () => !q('.pa-photo'), 'photo ✕');
    assert(!JSON.stringify(S.calls).includes('http'), 'no URLs sent to the server');
    noArabicDigits(q('.pa-archive').textContent, 'archive');
    click(w, q('.pa-archive .pa-head [data-pa-close]')); await until(w, () => !q('.pa-archive'), 'archive closed');
    w.close(); }

  // ---------- reception: nothing ----------
  { const { w, q, S } = setup('reception');
    await until(w, () => S.calls.some((c) => c[0] === 'admin') && S.calls.some((c) => c[0] === 'status'), 'loaded'); await tick(w, 20);
    assert(q('[data-phone-att]').hidden && q('[data-pa-entry]').hidden, 'reception: no card, no archive entry');
    w.close(); }
  console.log('PASS hr phone selfie DOM: camera window (✕ / إلغاء / Esc send nothing, front camera, no audio), «صوّر وسجّل» → 640px JPEG 0.7 in hr-phone-selfies/<person>/<Cairo day>/<uuid>.jpg → punch with selfie_path; camera refused → refused with «لازم صورة سيلفي» (attempt sent, nothing uploaded); «سجلي» own rows + 120 s signed photos + photo ✕; HR archive (search, result, person, dates, «عرض أكتر», no-photo, refused reason, photo ✕ / Esc, ✕); reception sees nothing; English digits.');
})().catch((e) => { console.error(e); process.exit(1); });
