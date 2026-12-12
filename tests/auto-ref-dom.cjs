// ci:fast
// Owner 2026-12-02 «فودافون كاش مالهاش رقم عملية… الداشبورد هتولد رقم عملية لكل مريض في بقية التحويلات اللي غير الفيزا»:
// real payment-proof.js + finance-cash.js (the shared method/receipt-number listener) in the «تسجيل تحصيل» form shape, reception user.
// Wallet / InstaPay / bank get <letter>-<file no>-<dd-mm> AT ONCE (no photo needed, -2 when taken); card stays empty (its own number);
// back to cash → the cash receipt number again; a typed number is never replaced; a number read from the photo wins; an unreadable
// photo keeps the automatic reference with a note; a patient change refreshes the automatic one. Sample data only.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');const sleep=ms=>new Promise(r=>setTimeout(r,ms));
(async()=>{
 const html='<form><select name="method"><option value="cash">نقدي</option><option value="pos">فيزا</option><option value="bank">بنك</option><option value="instapay">إنستا باي</option><option value="wallet">محفظة إلكترونية</option></select>'+
  '<input name="reference" data-pay-ref data-auto="1" value="RC-261202-010203-123"><input name="patient_file" value="1234"></form>';
 const dom=new JSDOM(html,{runScripts:'outside-only'}),w=dom.window,d=w.document,calls=[],errors=[];w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDAuth={currentAdmin:{id:'u-rec',role:'reception'}};const taken=['VF-1234-02-12'];
 w.SSMPDDb={client:{rpc:async(n,a)=>{calls.push([n,a]);if(n==='clinic_reception_reference_free'){let c=a.p_base,k=1;while(taken.includes(c))c=a.p_base+'-'+(++k);return {data:c,error:null};}return {data:null,error:null};}}};
 w.SSMPDBusinessDay={today:()=>'2026-12-02'};
 // the shared receipt-number listener of finance-cash.js (same code, without the rest of the accounts screen)
 const fc=fs.readFileSync('assets/js/finance/finance-cash.js','utf8');const line=fc.split('\n').find(l=>l.startsWith('if(!window.__ssmpdPayRef)'));assert.ok(line,'finance-cash listener found');
 w.eval('(function(){function autoRef(){return "RC-261202-NEW";}'+line+'})();');
 w.eval(fs.readFileSync('assets/js/finance/payment-proof.js','utf8'));const P=w.SSMPDPaymentProof,form=d.querySelector('form'),ref=form.elements.reference;
 let ocr=()=>new Error('x');P._ocr=f=>{const t=ocr(f);if(t instanceof Error)throw t;return t;};
 form.insertAdjacentHTML('beforeend',P.field());const input=form.elements.proof_file;let store=[];
 Object.defineProperty(input,'files',{get:()=>store,set:v=>{store=v;},configurable:true});Object.defineProperty(input,'value',{get:()=>store.length?'C:\\fakepath\\x':'',set:v=>{if(v==='')store=[];},configurable:true});
 w.DataTransfer=function(){const l=[];this.items={add:f=>l.push(f)};this.files=l;};w.URL.createObjectURL=()=>'blob:x';w.URL.revokeObjectURL=()=>{};
 P.bind(form);await sleep(10);
 const setMethod=async m=>{form.elements.method.value=m;form.elements.method.dispatchEvent(new w.Event('change',{bubbles:true}));await sleep(15);};
 const pick=async()=>{const f=new w.File(['x'],'shot.png',{type:'image/png'});Object.defineProperty(f,'size',{value:4096});const e=new w.Event('drop',{bubbles:true,cancelable:true});e.dataTransfer={files:[f]};form.querySelector('[data-pp-drop]').dispatchEvent(e);await sleep(40);};
 assert.equal(ref.value,'RC-261202-010203-123','cash keeps the receipt number');
 // 1) Vodafone Cash with NO photo yet: generated at once, -2 because VF-1234-02-12 is taken
 await setMethod('wallet');assert.equal(ref.value,'VF-1234-02-12-2','wallet → VF-<file>-<dd-mm>, -2 when taken');
 assert.ok(calls.some(c=>c[0]==='clinic_reception_reference_free'&&c[1].p_method==='wallet'&&c[1].p_base==='VF-1234-02-12'));
 // 2) card: never a generated number
 await setMethod('pos');assert.equal(ref.value,'','card stays empty for its real number');
 // 3) InstaPay / bank
 await setMethod('instapay');assert.equal(ref.value,'IP-1234-02-12');await setMethod('bank');assert.equal(ref.value,'BK-1234-02-12');
 // 4) back to cash → the cash receipt number again (not the bank reference)
 await setMethod('cash');assert.equal(ref.value,'RC-261202-NEW','cash gets its receipt number back');
 // 5) another patient → the automatic one follows the file number
 await setMethod('wallet');const pf=form.elements.patient_file;pf.value='88';pf.dispatchEvent(new w.Event('change',{bubbles:true}));await sleep(15);assert.equal(ref.value,'VF-88-02-12');
 // 6) unreadable photo → the automatic reference stays + a note
 await pick();assert.equal(ref.value,'VF-88-02-12');assert.match(form.querySelector('[data-pp-read]').textContent,/مقدرتش أقرا الصورة، فعملنا مرجع تلقائي VF-88-02-12/);
 // 7) a real number on the photo wins over the automatic one
 ocr=()=>'Vodafone Cash\nرقم العملية: 009988776655\nتم تحويل 2000';await pick();assert.equal(ref.value,'009988776655','number read from the photo replaces the automatic one');
 // 8) a typed number is never replaced
 ref.value='MY-REF-1';ref.dispatchEvent(new w.Event('input',{bubbles:true}));await setMethod('instapay');assert.equal(ref.value,'MY-REF-1','typed value kept');
 pf.value='99';pf.dispatchEvent(new w.Event('change',{bubbles:true}));await sleep(15);assert.equal(ref.value,'MY-REF-1');
 // 9) the attach step accepts the generated reference (photo still required for non-cash)
 await assert.rejects(()=>P.attach('ws',{method:'wallet',reference:'VF-88-02-12'}),/ارفع صورة/);
 assert.deepEqual(errors,[]);console.log('PASS auto reference (owner 2026-12-02): wallet/InstaPay/bank get <letter>-<file>-<dd-mm> at once (-2 when taken), card empty, cash gets its receipt number back, follows the patient, unreadable photo keeps it with a note, photo number wins, typed value kept');
})().catch(e=>{console.error(e);process.exit(1);});
