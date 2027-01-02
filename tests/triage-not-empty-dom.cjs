// ci:fast
// Pre-examination check on the screens: an empty form and half a blood pressure are not sent, and the doctor sees the number that is there or «لم يُسجَّل أي قياس.».
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),sleep=ms=>new Promise(r=>setTimeout(r,ms));
const DAY={date:'2027-01-01',my_section:'general',sections:['general'],unread:0,appointments:[1,2,3].map(n=>({id:'a'+n,starts_at:'2027-01-01T07:00:00Z',section:'general',patient_name:'مريض تجريبي '+n,file_no:'T-'+n,service:'كشف',doctor:'د. تجريبي',status:'arrived',queue_status:'waiting',ticket_no:n,triage:'none',prep:[]}))};
const ALL={bp:'not_done',pulse:'not_done',temp:'not_done',spo2:'not_done',weight:'not_done',sugar:'not_done'},T={a2:{status:'draft',chronic_diseases:[],vital_states:ALL},a3:{status:'recorded',bp_sys:180,bp_dia:null,chronic_diseases:[],vital_states:{...ALL,bp:'measured'}}};
function page(roles){const d=new JSDOM('<body><div id="h"></div></body>',{url:'https://x.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=d.window,sent=[],said=[];w.scrollTo=()=>{};w.Element.prototype.scrollIntoView=()=>{};
 w.SSMPDToast={show:(m,k)=>said.push([k||'success',m])};w.SSMPDRoles={hasAnyRole:(a,l)=>a.roles.some(r=>l.includes(r))};w.SSMPDAuth={currentAdmin:{roles}};
 w.SSMPDDb={client:{rpc:async(n,a)=>{const p=JSON.parse(JSON.stringify(a.p_payload||{}));if(a.p_action==='triage_save'){sent.push(p);return {data:{ok:true,status:p.status}};}return {data:a.p_action==='day'?DAY:a.p_action==='triage_get'?{triage:T[p.appointment_id]||null}:{}};}}};
 w.SSMPDReceptionModules={sections:()=>[],panel:()=>''};return {w,sent,said,q:s=>w.document.querySelector(s)};}
(async()=>{
 const {w,sent,said,q}=page(['nursing']);w.eval(fs.readFileSync('assets/js/patients/nursing-day-ops.js','utf8'));q('#h').innerHTML=w.SSMPDReceptionModules.panel('nursing',{workspace:'w1',data:{workspace:{mode:'live'}}});
 const till=async f=>{for(let i=0;i<150&&!f();i++)await sleep(10);assert(f(),String(f));},open=async id=>{await till(()=>w.SSMPDNursingDay.ready());w.SSMPDNursingDay.triage(id);await till(()=>q('[data-nd-form]'));},press=s=>q(s).click(),save=async()=>{const n=said.length;press('[data-nd="save_rec"]');await till(()=>said.length>n);return said[said.length-1];};
 await open('a1');let r=await save();assert.equal(r[0],'error');assert.match(r[1],/لسه ما كتبتش أي قياس/);
 q('[name=bp_sys]').value='180';r=await save();assert.match(r[1],/رقمين ضغط الدم/);assert.equal(sent.length,0,'nothing was sent');assert.equal(q('[name=bp_sys]').value,'180','what she typed stays');
 press('[data-nd="vs"][data-k="pulse"][data-v="measured"]');q('[name=bp_dia]').value='110';r=await save();assert.match(r[1],/اكتب رقم النبض/);
 press('[data-nd="vs"][data-k="pulse"][data-v="refused"]');r=await save();assert.equal(r[0],'success');assert.deepEqual([sent[0].bp_sys,sent[0].bp_dia,sent[0].vital_states],[180,110,{bp:'measured',pulse:'refused'}],'only what she said is sent');
 // an empty draft that is opened again: no word is pressed for her, so it is still empty; «متعملش» pressed by her is an answer
 await sleep(60);await open('a2');assert.equal(w.document.querySelectorAll('[data-nd="vs"][aria-pressed="true"]').length,0);assert.match((await save())[1],/لسه ما كتبتش/);
 press('[data-nd="vs"][data-k="weight"][data-v="not_done"]');assert.equal((await save())[0],'success');assert.deepEqual(sent[1].vital_states,{weight:'not_done'});w.close();
 // the doctor: a pressure saved in the past with one number, and an empty check
 const d=page(['sono_doctor']);d.w.eval(fs.readFileSync('assets/js/patients/nursing-triage-strip.js','utf8'));await sleep(150);
 d.w.document.body.insertAdjacentHTML('beforeend','<div class="journey-board">'+['a3','a2'].map(i=>'<div class="journey-card is-open" data-appointment="'+i+'"><div class="journey-card-detail"></div></div>').join('')+'</div>');
 d.w.__SWNWNursingStripTest.setContext({workspace:'w1',data:{workspace:{mode:'live'}}});d.w.__SWNWNursingStripTest.scan();for(let i=0;i<100&&!d.q('[data-nts="a2"]');i++)await sleep(10);
 assert.match(d.q('[data-nts="a3"]').textContent,/ضغط الدم180\/—مرتفع/);assert(d.q('[data-nts="a3"] .nts-tile.w'));assert.match(d.q('[data-nts="a2"]').textContent,/لم يُسجَّل أي قياس/);d.w.close();
 const dd=fs.readFileSync('assets/js/management/doctor-day.js','utf8');assert.match(dd,/has\(t\.bp_sys\) \|\| has\(t\.bp_dia\)/);assert.match(dd,/لم يُسجَّل أي قياس/);
 console.log('PASS pre-examination check: nothing empty is told to the doctor, and he sees the number that is there');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
