// ci:fast
// Speed checklist item 17 (owner 2026-12-16): the Excel library (SheetJS, about 280 KB gzipped) no longer downloads while the
// dashboard opens. assets/js/xlsx-on-demand.js loads it on the first Excel press, and every Excel button waits for it. Covers assets/js/xlsx-on-demand.js and, through the real «حركات اليوم» Excel button,
// assets/js/finance/finance-day-movements.js (same pattern as the other export buttons):
//   1. nothing is fetched at start or after load; the first ready() requests the same CDN file once (shared) with «بيجهّز ملف Excel…»;
//   2. XLSX missing → pressing «Excel» requests the library, and the .xlsx is written as soon as it arrives (not a CSV);
//   3. the library can't load → the button falls back to CSV exactly as before, and a later press tries again.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { JSDOM } = require('./helpers/page-jsdom.cjs');
const SRC = 'https://cdnjs.cloudflare.com/ajax/libs/xlsx/0.18.5/xlsx.full.min.js';
const tags = d => [...d.querySelectorAll('script')].filter(s => s.src === SRC);
const fakeXlsx = written => ({ utils: { aoa_to_sheet: a => ({ a }), book_new: () => ({}), book_append_sheet: (wb, ws) => { wb.ws = ws; } }, writeFile: (wb, name) => { written.push({ wb, name }); } });

(async () => {
  // 1. loader alone: nothing fetched at start or after the page has loaded; the first ready() fetches once (shared)
  {
    const dom = new JSDOM('<main></main>', { runScripts: 'outside-only', url: 'https://x.test/' }), w = dom.window, d = w.document, toasts = [];
    w.setInterval = () => 0; w.clearInterval = () => {}; w.SSMPDToast = { show: m => toasts.push(m) };
    w.eval(fs.readFileSync('assets/js/xlsx-on-demand.js', 'utf8'));
    assert.equal(tags(d).length, 0, 'nothing downloaded while the dashboard opens');
    w.dispatchEvent(new w.Event('load')); await new Promise(r => setTimeout(r, 30));
    assert.equal(tags(d).length, 0, 'nothing downloaded after it has loaded either (no Excel press)');
    const p1 = w.SSMPDXlsx.ready(), p2 = w.SSMPDXlsx.ready();
    assert.equal(p1, p2, 'one download shared'); assert.equal(tags(d).length, 1, 'the first Excel press fetches it');
    assert.deepEqual(toasts, ['بيجهّز ملف Excel…'], 'a short note while it loads');
    w.XLSX = fakeXlsx([]); tags(d)[0].dispatchEvent(new w.Event('load'));
    assert.equal(await p1, w.XLSX);
    assert.equal(await w.SSMPDXlsx.ready(), w.XLSX, 'resolves at once when it is there'); assert.equal(tags(d).length, 1);
    dom.window.close();
  }
  // 2 + 3. the real «حركات اليوم» Excel button (fixture from tests/finance-day-movements-dom.cjs, up to the mount)
  const src = fs.readFileSync(path.join(__dirname, 'finance-day-movements-dom.cjs'), 'utf8').split('\n');
  const upto = src.findIndex(l => l.includes('w.SSMPDShiftMovements.mount(host'));
  assert(upto > 0, 'fixture found');
  const setup = src.slice(src.findIndex(l => l.startsWith('(async()=>{')) + 1, upto + 1).join('\n')
    .replace("for(const f of ['swnw-print',", "for(const f of ['xlsx-on-demand','swnw-print',");
  const body = `
  const SRC=${JSON.stringify(SRC)},tags=()=>[...doc.querySelectorAll('script')].filter(s=>s.src===SRC),written=[];
  delete w.XLSX;let blob=null;w.URL.createObjectURL=b=>{blob=b;return 'blob:x';};w.URL.revokeObjectURL=()=>{};
  host.querySelector('[data-dm-tab="patients"]').click();await tick();
  // 2. not there yet: the press loads it, then writes the .xlsx
  host.querySelector('[data-dm-excel]').click();
  assert.equal(tags().length,1,'the press asks for the Excel library');assert.equal(written.length,0);assert.equal(blob,null,'no CSV while it loads');
  w.XLSX=(${fakeXlsx.toString()})(written);tags()[0].dispatchEvent(new w.Event('load'));await tick();
  assert.equal(written.length,1,'the .xlsx is written once it arrives');assert(/المرضى\\.xlsx$/.test(written[0].name));assert.equal(written[0].wb.ws.a[0][1],'المريض');
  assert.equal(blob,null,'not a CSV');
  // 3. the library can't load: CSV as before, and a later press tries again
  delete w.XLSX;tags().forEach(t=>t.remove());
  host.querySelector('[data-dm-excel]').click();assert.equal(tags().length,1);
  tags()[0].dispatchEvent(new w.Event('error'));await tick();
  assert(blob&&(await blob.text()).includes('"نصيب الطبيب"'),'falls back to the CSV');
  assert.equal(tags().length,0,'the failed tag is cleared');
  blob=null;host.querySelector('[data-dm-excel]').click();assert.equal(tags().length,1,'a later press tries again');
  assert.deepEqual(errors,[]);d.window.close();
  console.log('PASS Excel on demand: nothing at start or after load, the first press fetches it once; the Excel button waits for it and writes the .xlsx; if it cannot load, CSV as before and the next press retries.');
})().catch(e=>{console.error(e);process.exit(1);});`;
  const code = 'const {JSDOM}=require("./helpers/page-jsdom.cjs"),fs=require("fs"),assert=require("node:assert/strict");\n(async()=>{\n' + setup + '\n' + body;
  const file = path.join(__dirname, '.xlsx-on-demand-run.cjs');
  fs.writeFileSync(file, code);
  try { require(file); } finally { setTimeout(() => { try { fs.unlinkSync(file); } catch (_) {} }, 50); }
})().catch(e => { console.error(e); process.exit(1); });
