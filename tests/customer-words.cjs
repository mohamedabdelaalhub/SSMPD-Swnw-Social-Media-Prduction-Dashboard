// ci:fast
// Owner 2026-12-31: «كلمة المريض دي تتقال internal، ما تتقالش للعميل نفسه». The papers handed to the customer and the customer's portal say
// «الاسم», «المبلغ المطلوب», «التوقيع بالاستلام», «المستفيد». A visit with no discount prints no «−0.00» line.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const root = path.join(__dirname, '..'), read = f => fs.readFileSync(path.join(root, f), 'utf8'), words = s => s.replace(/\/\*[\s\S]*?\*\//g, '').replace(/^\s*\/\/.*$/gm, '');
const files = ['assets/js/reception/patient-invoice-print.js', 'assets/js/reception/service-invoice-print.js'].concat(fs.readdirSync(path.join(root, 'patient-portal')).filter(f => /\.js$/.test(f)).map(f => 'patient-portal/' + f));
assert(files.length > 5); for (const f of files) assert.equal((words(read(f)).match(/.{0,20}(المريض|مريض ).{0,20}/) || [''])[0], '', f);
const w = new JSDOM('<body></body>', { runScripts: 'outside-only' }).window; w.eval(read(files[0]));
const doc = discount => w.SSMPDPatientInvoicePrint.documentHtml({ invoice_no: 'INV-1', patient: { name: 'اسم تجريبي', file_no: 'P-1' }, lines: [{ no: 1, service: 'كشف', price: 100, discount, net: 100 - discount }], totals: { net: 100 - discount, paid: 0, due: 100 - discount }, payments: [] });
assert(!/<span>الخصم<\/span>/.test(doc(0)), 'no zero discount line'); assert(/<span>الخصم<\/span><span class="ltr">−/.test(doc(10)), 'a real discount still shows');
console.log('PASS customer papers and portal never say «المريض»; no zero discount line');
