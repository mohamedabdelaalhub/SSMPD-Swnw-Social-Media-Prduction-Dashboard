// ci:fast
// ICD-11 code on the diagnosis field (owner 2026-12-04). The REAL icd11-picker.js + render-patients.js in jsdom, as a DOCTOR
// (archive access, the role that writes prescriptions / lab / radiology requests), with the REAL WHO data file:
//   * search: Arabic (hamza/tashkeel-insensitive), English, code prefix, Arabic digits;
//   * «روشتة جديدة»: typing «سكر» shows code + Arabic + English, click → chip «✓ مربوط بالكود» + text filled, save sends
//     diagnosis + diagnosis_icd_code + diagnosis_icd_release; «تغيير» unlinks; ✕ closes the list; free text saves with null code;
//   * keyboard ↓ + Enter in «طلب تحاليل»; English query fills the English title; editing an old row keeps its code;
//   * emptied diagnosis drops the code; the prints show the code; the modal ✕ closes.
const {JSDOM}=require(require.resolve('jsdom',{paths:[process.env.SSMPD_TEST_MODULES||process.cwd()]})),fs=require('node:fs'),assert=require('node:assert/strict');
const tick=(n=40)=>new Promise(r=>setTimeout(r,n));const read=f=>fs.readFileSync(f,'utf8');
const DATA=JSON.parse(read('assets/data/icd11-mms-2026-01.json'));
(async()=>{
 const dom=new JSDOM('<main id="c"></main>',{url:'https://x.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,errors=[];
 w.addEventListener('error',e=>errors.push(e.message));
 const toasts=[];w.SSMPDToast={show(m,k){toasts.push([m,k]);}};
 w.SSMPDAuth={currentAdmin:{id:'doc1',role:'doctor',roles:['doctor'],active:true,has_archive_access:true}};
 const saved=[];
 const db={client:null};for(const n of ['savePrescription','saveLabRequest','saveRadiologyRequest'])db[n]=async(pid,patch,by)=>{saved.push({n,pid,patch:JSON.parse(JSON.stringify(patch)),by});return {};};
 w.SSMPDDb=new Proxy(db,{get:(t,k)=>k in t?t[k]:async()=>({})});
 let fetched=0;w.fetch=async url=>{fetched++;assert.match(String(url),/^assets\/data\/icd11-mms-2026-01\.json\?v=/);return {ok:true,json:async()=>DATA};};
 w.eval(read('assets/js/roles.js'));w.eval(read('assets/js/icd11-picker.js'));w.eval(read('assets/js/patients/render-patients.js'));
 const I=w.SSMPDIcd11,F=w.SSMPDRenderPatients.clinicalForms;assert.ok(I&&F,'modules loaded');
 const $=s=>w.document.querySelector(s),$$=s=>[...w.document.querySelectorAll(s)];
 const type=async(el,v)=>{el.focus();el.value=v;el.dispatchEvent(new w.Event('input',{bubbles:true}));await tick(220);};
 const key=(el,k)=>el.dispatchEvent(new w.KeyboardEvent('keydown',{key:k,bubbles:true,cancelable:true}));

 // ---- search (real WHO file)
 await I.load();assert.equal(fetched,1,'data file fetched once');
 const codes=q=>I.search(q,8).map(r=>r.code);
 assert.ok(codes('سكر').includes('5A11'),'Arabic «سكر» → 5A11');
 assert.ok(codes('السكري').includes('5A11'),'«السكري» → 5A11');
 assert.equal(codes('BA0')[0],'BA00','code prefix → BA00 first');
 assert.equal(codes('ba00')[0],'BA00','lower-case code');
 assert.equal(codes('اسفل الظهر')[0],'ME84.2','hamza/tashkeel-insensitive (أسفَل) → ME84.2');
 assert.equal(codes('low back')[0],'ME84.2','English');
 assert.equal(codes('٥A11')[0],'5A11','Arabic digits');
 assert.equal(I.search('zzqqxx',8).length,0,'no match → empty');
 const r5=I.find('5A11');assert.equal(r5.title_en,'Type 2 diabetes mellitus');assert.match(r5.title_ar,/سكري/);

 const patient={id:'p1',full_name:'مريض تجربة',age:40};

 // ---- «روشتة جديدة»
 F.prescription(patient,null,()=>{});
 const rx=$('#rx-diagnosis');assert.ok(rx&&rx.dataset.icd11==='1','picker attached to rx-diagnosis');
 await type(rx,'سكر');
 let rows=$$('.icd-row');assert.ok(rows.length>=2,'suggestions shown');
 const row5=rows.find(r=>r.querySelector('.icd-code').textContent==='5A11');assert.ok(row5,'5A11 suggested');
 assert.match(row5.querySelector('.icd-ar').textContent,/سكري/,'Arabic title');assert.equal(row5.querySelector('.icd-en').textContent,'Type 2 diabetes mellitus','English title');
 assert.ok($('[data-icd-free]').textContent.includes('سكر'),'free-text row');assert.ok($('[data-icd-close]'),'✕ on the list');
 $('[data-icd-close]').click();assert.ok($('.icd-sug').hidden,'✕ closes the list');
 await type(rx,'سكر');$$('.icd-row').find(r=>r.querySelector('.icd-code').textContent==='5A11').click();await tick();
 assert.equal(rx.value,r5.title_ar,'text filled with the Arabic title');
 const chip=$('.icd-chip');assert.ok(!chip.hidden&&chip.textContent.includes('5A11')&&chip.textContent.includes('مربوط بالكود'),'chip shows the linked code');
 assert.ok($('.icd-sug').hidden,'list closed after pick');
 rx.value=r5.title_ar+' — غير منتظم';rx.dispatchEvent(new w.Event('input',{bubbles:true}));await tick(220);
 assert.ok($('.icd-sug').hidden,'editing the text keeps the code and does not reopen the list');
 $('#rx-body').value='Metformin 500';$('#rx-save').click();await tick();
 let s=saved.pop();assert.equal(s.n,'savePrescription');assert.equal(s.pid,'p1');
 assert.equal(s.patch.diagnosis,r5.title_ar+' — غير منتظم');assert.equal(s.patch.diagnosis_icd_code,'5A11');assert.equal(s.patch.diagnosis_icd_release,'2026-01');

 // «تغيير» unlinks, free text saves with a null code
 F.prescription(patient,null,()=>{});
 const rx2=$$('#rx-diagnosis').pop();await type(rx2,'سكر');$$('.icd-row')[0].click();await tick();
 $$('[data-icd-change]').pop().click();await tick(220);
 assert.ok($$('.icd-chip').pop().hidden,'«تغيير» removes the chip');
 await type(rx2,'إرهاق عام');$$('[data-icd-free]').pop().click();assert.ok($$('.icd-sug').pop().hidden,'free-text row closes the list');
 $$('#rx-body').pop().value='راحة';$$('#rx-save').pop().click();await tick();
 s=saved.pop();assert.equal(s.patch.diagnosis,'إرهاق عام');assert.equal(s.patch.diagnosis_icd_code,null);assert.equal(s.patch.diagnosis_icd_release,null);
 // modal ✕
 F.prescription(patient,null,()=>{});const before=$$('.modal-backdrop').length;$$('.modal-backdrop').pop().querySelector('.modal-close').click();assert.equal($$('.modal-backdrop').length,before-1,'modal ✕ closes');
 $$('.modal-backdrop').forEach(b=>b.remove());

 // ---- «طلب تحاليل»: code typed, keyboard ↓ + Enter
 F.labRequest(patient,null,()=>{});
 const lr=$('#lr-diagnosis');await type(lr,'BA0');
 rows=$$('.icd-row');assert.equal(rows[0].querySelector('.icd-code').textContent,'BA00');
 key(lr,'ArrowDown');key(lr,'ArrowUp');key(lr,'Enter');await tick();
 assert.ok($('.icd-chip').textContent.includes('BA00'),'Enter picks the active row');
 $('#lr-save').click();await tick();s=saved.pop();assert.equal(s.n,'saveLabRequest');assert.equal(s.patch.diagnosis_icd_code,'BA00');
 $$('.modal-backdrop').forEach(b=>b.remove());

 // ---- «طلب أشعة»: English query fills English; edit keeps old code; emptied text drops it
 F.radiologyRequest(patient,null,()=>{});
 const rr=$('#rr-diagnosis');await type(rr,'low back');$$('.icd-row')[0].click();await tick();
 assert.equal(rr.value,'Low back pain','English query → English title');
 $('#rr-save').click();await tick();s=saved.pop();assert.equal(s.n,'saveRadiologyRequest');assert.equal(s.patch.diagnosis_icd_code,'ME84.2');
 $$('.modal-backdrop').forEach(b=>b.remove());
 F.radiologyRequest(patient,{id:'rr1',diagnosis:'ألم أسفل الظهر',diagnosis_icd_code:'ME84.2',diagnosis_icd_release:'2026-01',items:[]},()=>{});await tick();
 assert.ok($('.icd-chip').textContent.includes('ME84.2'),'edit shows the saved code');
 $('#rr-save').click();await tick();s=saved.pop();assert.equal(s.patch.id,'rr1');assert.equal(s.patch.diagnosis_icd_code,'ME84.2');
 F.radiologyRequest(patient,{id:'rr1',diagnosis:'ألم أسفل الظهر',diagnosis_icd_code:'ME84.2',diagnosis_icd_release:'2026-01',items:[]},()=>{});await tick();
 $('#rr-diagnosis').value='';$('#rr-save').click();await tick();s=saved.pop();assert.equal(s.patch.diagnosis_icd_code,null,'empty diagnosis → no code');
 $$('.modal-backdrop').forEach(b=>b.remove());

 // ---- prints carry the code
 const written=[];w.open=()=>({document:{open(){},write(h){written.push(h);},close(){},images:[]},focus(){},print(){}});
 F.printPrescription(patient,{report_date:'2026-12-04',doctor_name:'د',diagnosis:'سكري',diagnosis_icd_code:'5A11',rx_text:'x'});
 assert.match(written.pop(),/5A11 · سكري/,'prescription print: code · text');
 F.printLabRequest(patient,{report_date:'2026-12-04',diagnosis:'ضغط',diagnosis_icd_code:'BA00',tests:[]});
 assert.match(written.pop(),/ICD-11: BA00/,'lab print shows the code');
 F.printRadiologyRequest(patient,{report_date:'2026-12-04',diagnosis:'ظهر',diagnosis_icd_code:'ME84.2',items:[]});
 assert.match(written.pop(),/ICD-11: ME84\.2/,'radiology print shows the code');
 F.printLabRequest(patient,{report_date:'2026-12-04',diagnosis:'بدون كود',tests:[]});
 assert.doesNotMatch(written.pop(),/ICD-11/,'no code → print unchanged');

 assert.equal(fetched,1,'still one fetch');assert.deepEqual(errors,[]);assert.deepEqual(toasts.filter(t=>t[1]==='error'),[]);
 console.log('icd11-diagnosis-dom: ok');
})().catch(e=>{console.error(e);process.exit(1);});
