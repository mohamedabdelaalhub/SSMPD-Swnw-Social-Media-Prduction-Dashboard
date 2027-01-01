// ci:fast
// patient-checkin.html after 20261216700000: with ?screen=… the phone form and the *_screen RPCs; with ?token=… the booking check-in; with
// NO link the page asks for the screen QR or the booking link (no phone form, no tokenless RPC is ever called).
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const HTML = fs.readFileSync('patient-checkin.html', 'utf8');
const SCRIPT = HTML.slice(HTML.lastIndexOf('<script>') + 8, HTML.lastIndexOf('</script>'));
function page(q) {
  const dom = new JSDOM(HTML.replace(/<script[\s\S]*?<\/script>/g, ''), { url: 'https://x.test/patient-checkin.html' + q, runScripts: 'outside-only' });
  const w = dom.window, calls = [];
  w.supabase = { createClient: () => ({ rpc: (n, a) => { calls.push(n); return Promise.resolve({ data: [], error: null }); } }) };
  w.eval(SCRIPT);
  return { D: w.document, calls };
}
let p = page('');
assert.match(p.D.getElementById('app').textContent, /امسح الكود اللي على شاشة الاستقبال/, 'no link → ask for the QR / booking link');
assert.equal(p.D.querySelector('[data-phone]'), null, 'no phone form without a link');
assert.deepEqual(p.calls, [], 'no RPC without a link');
p = page('?screen=00000000-0000-4000-8000-000000000001');
assert.ok(p.D.querySelector('[data-phone]'), 'screen QR → phone form');
p = page('?token=00000000-0000-4000-8000-000000000002');
assert.ok(p.D.querySelector('[data-direct]'), 'booking link → check-in button');
console.log('patient-checkin-no-link-dom: ok');
