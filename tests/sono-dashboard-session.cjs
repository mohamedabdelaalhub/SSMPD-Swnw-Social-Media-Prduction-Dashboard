// لوحة مؤشرات الاستثمار على السيرفر (/sono-dashboard/): نفس جلسة الداشبورد، ومن غير جلسة تتحوّل لدخول الداشبورد وترجع.
const fs = require('fs'), path = require('path'), vm = require('vm'), assert = require('assert');
const root = path.join(__dirname, '..');
const gate = fs.readFileSync(path.join(root, 'sono-dashboard/ssmpd-session.js'), 'utf8');
function store(init) { const m = new Map(Object.entries(init || {})); return { getItem: k => m.has(k) ? m.get(k) : null, setItem: (k, v) => m.set(k, String(v)), removeItem: k => m.delete(k), m }; }
function runGate(pathname, ls, ss) {
  const replaced = [];
  const ctx = { URL, JSON, Date, Number, String, location: { pathname, search: '', hash: '', replace: u => replaced.push(u) }, localStorage: ls, sessionStorage: ss || store(), SONO_CONFIG: { supabase: { url: 'https://api.swnwclinics.com' } } };
  ctx.window = ctx; vm.runInNewContext(gate, ctx); return { replaced, api: ctx.SSMPDSonoSession };
}
// نفس مفتاح الجلسة الافتراضي اللي الداشبورد الرئيسي بيكتبه (createClient من غير storageKey)
let r = runGate('/sono-dashboard/', store());
assert.equal(r.api.storageKey(), 'sb-api-auth-token');
assert.deepStrictEqual(r.replaced, ['/?next=%2Fsono-dashboard%2F'], 'no session → main dashboard login with next');
// جلسة موجودة (حتى لو الـaccess token خلص، الـrefresh_token كفاية) → مفيش تحويل
r = runGate('/sono-dashboard/', store({ 'sb-api-auth-token': JSON.stringify({ access_token: 'x', refresh_token: 'y', expires_at: 1 }) }));
assert.deepStrictEqual(r.replaced, []);
// مسار GitHub Pages للتطوير
r = runGate('/SSMPD-Swnw-Social-Media-Prduction-Dashboard/sono-dashboard/index.html', store());
assert.deepStrictEqual(r.replaced, ['/SSMPD-Swnw-Social-Media-Prduction-Dashboard/?next=%2Fsono-dashboard%2Findex.html']);
// حماية من اللف: تحويل تاني خلال 20 ثانية مايحصلش
const ss = store(); runGate('/sono-dashboard/', store(), ss); r = runGate('/sono-dashboard/', store(), ss);
assert.deepStrictEqual(r.replaced, [], 'no redirect loop');
// الداشبورد الرئيسي يرجّع للوحة بعد الدخول — للسوبر أدمن والمدير العام بس، ولمسار جوه /sono-dashboard/ بس
const app = fs.readFileSync(path.join(root, 'assets/js/app.js'), 'utf8');
const fnSrc = app.match(/function returnToSubDashboard\(\) \{[\s\S]*?\n  \}\n/)[0];
assert(/currentUser = session\.user;\s*if \(returnToSubDashboard\(\)\) return;\s*return window\.SSMPDAuth\.loadCurrentAdmin/.test(app), 'boot returns to the panel before loading the main admins row (investor-only accounts are not signed out)');
function ret(search, _role, pathname) {
  const replaced = [];
  const ctx = { URLSearchParams, location: { search, pathname: pathname || '/', replace: u => replaced.push(u) }, window: {} };
  const out = vm.runInNewContext(fnSrc + ';returnToSubDashboard()', ctx); return { out, replaced };
}
assert.deepStrictEqual(ret('?next=%2Fsono-dashboard%2F', 'super_admin'), { out: true, replaced: ['/sono-dashboard/'] });
assert.deepStrictEqual(ret('?next=/sono-dashboard/', 'general_manager', '/index.html'), { out: true, replaced: ['/sono-dashboard/'] });
assert.deepStrictEqual(ret('?next=/sono-dashboard/', null, '/SSMPD-Swnw-Social-Media-Prduction-Dashboard/').replaced, ['/SSMPD-Swnw-Social-Media-Prduction-Dashboard/sono-dashboard/'], 'access is decided by the panel itself');
for (const bad of ['?next=https://evil.example/', '?next=//evil.example/sono-dashboard/', '?next=/sono-dashboard/../x', '?next=/other/', '?next=/sono-dashboard//evil.example', ''])
  assert.deepStrictEqual(ret(bad, 'super_admin').replaced, [], 'rejects ' + bad);
// الزرار والبحث بيشاوروا على السيرفر مش GitHub Pages
assert(/href="sono-dashboard\/"/.test(app) && !/mohamedabdelaalhub\.github\.io\/sono-dashboard/.test(app));
// اللوحة نفسها: البوابة بعد config.js، زرار رجوع، ومفيش خروج من الجلسة المشتركة لحساب مش مصرّح له
const idx = fs.readFileSync(path.join(root, 'sono-dashboard/index.html'), 'utf8');
assert(idx.indexOf('src="ssmpd-session.js') > idx.indexOf('src="config.js') && idx.indexOf('src="ssmpd-session.js') < idx.indexOf('src="assets/js/auth.js'));
assert(/id="btnBackDash" href="\.\.\/"/.test(idx) && /id="backDashLanding"/.test(idx), 'back to dashboard on header and landing (rule 10)');
const sauth = fs.readFileSync(path.join(root, 'sono-dashboard/assets/js/auth.js'), 'utf8');
assert(/if \(!root\.SSMPDSonoSession\) await c\.auth\.signOut\(\);/.test(sauth));
assert(!/storageKey/.test(sauth), 'panel must keep the default supabase-js storage key');
console.log('sono-dashboard-session: OK');
