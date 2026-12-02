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
assert(/if \(returnToSubDashboard\(\)\) return;\s*renderShell\(\);/.test(app), 'boot checks next before rendering the shell');
function ret(search, role, pathname) {
  const replaced = [];
  const ctx = { URLSearchParams, location: { search, pathname: pathname || '/', replace: u => replaced.push(u) }, window: { SSMPDAuth: { currentAdmin: role && { role } }, SSMPDRoles: { isSuperAdmin: a => a.role === 'super_admin' } } };
  const out = vm.runInNewContext(fnSrc + ';returnToSubDashboard()', ctx); return { out, replaced };
}
assert.deepStrictEqual(ret('?next=%2Fsono-dashboard%2F', 'super_admin'), { out: true, replaced: ['/sono-dashboard/'] });
assert.deepStrictEqual(ret('?next=/sono-dashboard/', 'general_manager', '/index.html'), { out: true, replaced: ['/sono-dashboard/'] });
assert.deepStrictEqual(ret('?next=/sono-dashboard/', 'reception').replaced, [], 'other roles stay on the dashboard');
for (const bad of ['?next=https://evil.example/', '?next=//evil.example/sono-dashboard/', '?next=/sono-dashboard/../x', '?next=/other/', '?next=/sono-dashboard//evil.example', ''])
  assert.deepStrictEqual(ret(bad, 'super_admin').replaced, [], 'rejects ' + bad);
// الزرار والبحث بيشاوروا على السيرفر مش GitHub Pages
assert(/href="sono-dashboard\/"/.test(app) && !/mohamedabdelaalhub\.github\.io\/sono-dashboard/.test(app));
console.log('sono-dashboard-session: OK');
