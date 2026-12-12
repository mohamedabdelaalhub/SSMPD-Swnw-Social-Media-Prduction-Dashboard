// ci:fast
// «التحاليل في نفس الحجز» in «حجز» mode (Lojain 2026-12-05: CBC + Urine + Stool booked as 3 appointments 23:10 / 23:25 / 23:40) —
// reception role, LIVE workspace, the real booking window: lab extras on the same جهة → ONE «book» + the lines saved on that booking
// (clinic_reception_appointment_extra_lines 'add'), note «هتتضاف على نفس الحجز وتتحاسب مرة واحدة», no time box; a service with ANOTHER
// doctor keeps its own booking at its own time (owner 2026-11-18). ✕ on the window.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
(async()=>{
const d=new JSDOM('<main id="root"></main>',{url:'https://reception.test/',runScripts:'outside-only'}),w=d.window,errors=[];
Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));w.alert=m=>errors.push('alert:'+m);
w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};w.SSMPDRoles={canSeeTab:()=>true};
let avail=[],apps=[],calls=[],basic=[];const rpcs=[],toasts=[];w.SSMPDToast={show:m=>toasts.push(m)};
const base={workspace:{id:'w',mode:'live',booking_gap_minutes:5},patients:[{id:'pt',file_no:'1',name:'مريضة تجربة'}],services:[{id:'cbc',code:'0001410',name:'CBC',department:'التحاليل',price:200,minutes:15},{id:'urn',code:'0001118',name:'Urine Analysis',department:'باقي التحاليل',price:100,minutes:15},{id:'stl',code:'0001054',name:'Stool Analysis',department:'باقي التحاليل',price:100,minutes:15},{id:'s3',code:'N1',name:'كشف تغذية',department:'التغذية والتخسيس',price:200,minutes:20}],providers:[{id:'p1',name:'المعمل',department:'التحاليل'},{id:'p2',name:'د. تغذية',department:'التغذية والتخسيس'}],visits:[],orders:[],packages:[],catalog_unavailable:[],can_manage:true};
const h0=()=>w.SSMPDReception.helpers,inRange=(iso,f,t)=>{const dd=h0().day(iso);return dd>=f&&dd<=t;};
w.SSMPDDb={receptionBootstrap:async()=>'w',receptionSnapshot:async(ws,f,t)=>({...base,availability:avail.filter(a=>inRange(a.starts_at,f,t)),appointments:apps.filter(a=>inRange(a.starts_at,f,t))}),
 receptionCommand:async(ws,a,p,k)=>{calls.push([a,p]);return {id:'x'+calls.length};},receptionExternalEnabled:async()=>false,client:{rpc:async(n,a)=>{rpcs.push([n,JSON.parse(JSON.stringify(a||{}))]);return {data:{rows:[]},error:null};}},
 receptionPatientBasic:async(ws,a,p)=>{basic.push([a,p]);if(a==='get')return {id:p.id,name:'مريضة تجربة',phone:'01000000000',gender:'female',age:30,linked:true};return {id:p.id};}};
w.eval(fs.readFileSync('assets/js/reception/reception-workspace.js','utf8'));
const q=s=>w.document.querySelector(s),qa=s=>[...w.document.querySelectorAll(s)],wait=async fn=>{for(let n=0;n<300;n++){if(fn())return;await new Promise(r=>setTimeout(r,10));}throw Error('Wait failed')};
// owner 2026-12-02: «مصدر الحجز» is required in the booking form — pick one (by its button) before saving
const pickSrc=()=>{const b=q('.rx-modal [data-rx-src-pick="phone"]'),s=q('.rx-modal [name=source]');if(b&&s&&!s.value)b.click();};
const h=h0(),D=h.day(Date.now()+2*24*3600*1000);
avail=[{id:'a1',provider_id:'p1',starts_at:h.cairoISO(D+'T18:00'),ends_at:h.cairoISO(D+'T21:00')},{id:'a2',provider_id:'p2',starts_at:h.cairoISO(D+'T18:00'),ends_at:h.cairoISO(D+'T21:00')}];
apps=[{id:'b1',provider_id:'p2',status:'booked',starts_at:h.cairoISO(D+'T18:30'),ends_at:h.cairoISO(D+'T19:00')}];
w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]'));const skip=q('[data-guide-skip]');if(skip)skip.click();
q('[data-rx-section="appointments"]').click();q('[data-rx-action="book"]').click();await wait(()=>q('.rx-modal'));
const set=(n,v)=>{const e=q('.rx-modal [name="'+n+'"]');e.value=v;e.dispatchEvent(new w.Event('change',{bubbles:true}));};
set('patient_id','pt');set('service_id','cbc');set('provider_id','p1');set('day',D);
await wait(()=>[...q('.rx-modal [name=starts_at]').options].some(o=>o.value&&o.value!=='__custom__'));

await wait(()=>[...q('.rx-modal [name=starts_at]').options].some(o=>o.value&&o.value!=='__custom__'));
set('starts_at','__custom__');set('custom_time','18:40');
const xs=(r,v)=>{const e=r.querySelector('[data-x-service]');e.value=v;e.dispatchEvent(new w.Event('change',{bubbles:true}));};
for(const s of ['urn','stl']){q('[data-rx-add-extra]').click();const rows=qa('[data-rx-extra]');xs(rows[rows.length-1],s);}
let rows=qa('[data-rx-extra]');rows.forEach(r=>{assert.equal(r.querySelector('[data-x-note]').textContent,'هتتضاف على نفس الحجز وتتحاسب مرة واحدة');assert.equal(r.querySelector('[data-x-time-box]').hidden,true,'no time of its own');});
// a nutrition visit with another doctor keeps its own booking
q('[data-rx-add-extra]').click();rows=qa('[data-rx-extra]');xs(rows[2],'s3');const ps=rows[2].querySelector('[data-x-provider]');ps.value='p2';ps.dispatchEvent(new w.Event('change',{bubbles:true}));
const tsel=rows[2].querySelector('[data-x-time]');await wait(()=>tsel.value&&tsel.value!=='__custom__');
assert.ok(q('.rx-modal .modal-close'),'✕ (rule 10)');
pickSrc();q('.rx-modal form').requestSubmit();await wait(()=>calls.length>=2&&rpcs.length>=1);await new Promise(r=>setTimeout(r,60));
const books=calls.filter(c=>c[0]==='book');assert.equal(books.length,2,'main + the other doctor only: '+JSON.stringify(books.map(b=>b[1].service_id)));
assert.equal(books[0][1].service_id,'cbc');assert.equal(books[1][1].service_id,'s3');assert.equal(books[1][1].provider_id,'p2');
const add=rpcs.find(r=>r[0]==='clinic_reception_appointment_extra_lines');assert.equal(add[1].p_action,'add');assert.equal(add[1].p_payload.appointment_id,'x1');
assert.deepEqual(add[1].p_payload.items,[{service_id:'urn',provider_id:'p1'},{service_id:'stl',provider_id:'p1'}]);
assert.ok(toasts.some(t=>/اتضاف على نفس الحجز: Urine Analysis، Stool Analysis — هتتحاسب مرة واحدة/.test(t)),JSON.stringify(toasts));
console.log('PASS lab booking one visit (reception, live, «حجز»): CBC + Urine + Stool on المعمل → ONE book + 2 lines on that booking (no +15 chain); another doctor keeps its own booking; ✕.');
process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
