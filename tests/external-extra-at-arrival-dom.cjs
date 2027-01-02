// ci:fast
// The extra of an outside service is a line of its own in «تحصيل عند الوصول» and in the shares window; the lines still add up to what is asked.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const w=new JSDOM('<body></body>',{runScripts:'outside-only',url:'https://x.test/'}).window;
for(const f of ['arrival-collect','reception-collect-share'])w.eval(fs.readFileSync('assets/js/reception/'+f+'.js','utf8'));
const text=h=>{const e=w.document.createElement('div');e.innerHTML=h;return [...e.querySelectorAll('.ac-sum>span,.ac-sum>b,.cs-o,.cs-two')].map(x=>x.textContent.replace(/\s+/g,' ').trim());};
const info=x=>({patient_name:'تجربة',paid:0,credit:0,payer_total:0,patient_total:1150,to_collect:1150,lines:[{name:'خدمة أ',patient:1150,payer:0,external_extra:150}],...x});
let t=text(w.SSMPDArrivalCollect._t.linesHtml(info()));assert.deepEqual(t.slice(2,6),['خدمة أ','1,000','خدمة خارجية (مبلغ إضافي)','150']);assert.match(t.join('|'),/1,150/);
t=text(w.SSMPDArrivalCollect._t.linesHtml(info({to_collect:1000,lines:[{name:'خدمة أ',patient:1000}]})));assert.equal(t.some(x=>/خارجية/.test(x)),false,'no extra, no line');
t=text(w.SSMPDCollectShare._t.top(info({payer_total:450,patient_total:200,lines:[{name:'خدمة ب',patient:200,payer:450,payer_mode:'letter',external_extra:150}]})));assert.match(t[0],/خدمة ب.*500/);assert.match(t[1],/خدمة خارجية.*150/);
console.log('PASS the extra has its own line');
