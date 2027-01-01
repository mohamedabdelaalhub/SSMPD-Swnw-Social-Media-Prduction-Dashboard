// ci:fast
// Two nurses on one check, the screen: two different readings → nothing is saved, both are named in a window and in the form, her typed values stay in the boxes
// together with the colleague's newer ones, and the next save is made on the current revision. A lost answer keeps the form and its key for the second save.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),sleep=ms=>new Promise(r=>setTimeout(r,ms));
const DAY={date:'2026-11-20',my_section:'physio',sections:['physio'],unread:0,appointments:[{id:'a1',starts_at:'2026-11-20T07:00:00Z',section:'physio',patient_name:'مريض ١',service:'جلسة',doctor:'د. أ',status:'arrived',queue_status:'waiting',triage:'none',prep:[]}]};
const MSG='لم يُحفظ الفحص، فقد سُجّلت بيانات أحدث بعد فتحك للنموذج. ضغط الدم: المسجّل 180/110 بواسطة ممرضة أ، والمكتوب في نموذجك 150/90.';
(async()=>{
 const w=new JSDOM('<body><div id="h"></div></body>',{url:'https://x.test/',runScripts:'outside-only',pretendToBeVisual:true}).window,saves=[],toasts=[];let answer;
 w.scrollTo=()=>{};w.Element.prototype.scrollIntoView=()=>{};w.SSMPDToast={show:m=>toasts.push(m)};w.SSMPDRoles={hasAnyRole:(a,l)=>(a.roles||[]).some(r=>l.includes(r))};w.SSMPDAuth={currentAdmin:{roles:['nursing']}};
 w.SSMPDDb={client:{rpc:async(n,g)=>{const a=g.p_action;if(a==='day')return {data:DAY};if(a==='triage_get')return {data:{triage:null}};if(a==='triage_save'){saves.push(JSON.parse(JSON.stringify(g.p_payload)));return answer();}return {data:{}};}}};
 w.SSMPDReceptionModules={sections:()=>[],panel:()=>''};w.eval(fs.readFileSync('assets/js/patients/nursing-day-ops.js','utf8'));
 const q=s=>w.document.querySelector(s),until=async f=>{for(let i=0;i<100&&!f();i++)await sleep(10);assert(f(),String(f));};
 q('#h').innerHTML=w.SSMPDReceptionModules.panel('nursing',{workspace:'w1',data:{workspace:{mode:'live'}}});await until(()=>q('[data-nd-card]'));assert(w.SSMPDNursingDay.triage('a1'));await until(()=>q('[data-nd-form]'));
 const f=()=>q('[data-nd-form]').elements,press=()=>q('[data-nd="save_rec"]').click();assert(!q('[data-nd-newer]'));
 f().bp_sys.value='150';f().bp_dia.value='90';f().allergies.value='أسبرين';
 // the answer is lost: the form stays, and the same key goes with the second save
 answer=()=>{throw new Error('Failed to fetch');};press();await until(()=>toasts.length);assert.equal(f().bp_sys.value,'150');assert(!q('[data-nd="save_rec"]').disabled);
 answer=()=>({data:{ok:false,conflict:true,revision:3,message:MSG,triage:{status:'recorded',bp_sys:150,bp_dia:90,pulse:88,allergies:'بنسلين، أسبرين',chronic_diseases:['ضغط'],chronic_other:'ج',on_chronic_meds:true,chronic_meds:'أ',vital_states:{bp:'measured',pulse:'measured',temp:'refused',spo2:'not_done',weight:'not_done',sugar:'not_done'}}}});
 press();await until(()=>q('.nd-win'));assert.equal(saves.length,2);assert(saves[0].form_key&&saves[0].form_key===saves[1].form_key);assert.deepEqual([saves[0].base_revision,saves[1].base_revision],[0,0]);
 assert(q('.nd-win').textContent.includes(MSG));assert(!toasts.some(m=>/اتحفظ الفحص/.test(m)),'not reported as saved');q('.nd-win [data-nd="close"]').click();assert(!q('.nd-win'));
 assert(q('[data-nd-newer]').textContent.includes('180/110'),'both readings stay written in the form');
 assert.deepEqual(['bp_sys','bp_dia','pulse','allergies','chronic_other','chronic_meds'].map(k=>f()[k].value),['150','90','88','بنسلين، أسبرين','ج','أ']);assert.equal(q('[data-nd-vital="temp"]').dataset.state,'refused');
 answer=()=>({data:{ok:true,status:'recorded',revision:4,kept:[]}});press();await until(()=>toasts.some(m=>/اتحفظ الفحص/.test(m)));
 const p=saves[2];assert.deepEqual([p.base_revision,p.bp_sys,p.bp_dia,p.pulse,p.allergies,p.vital_states.temp,p.chronic_diseases],[3,150,90,88,'بنسلين، أسبرين','refused',['ضغط']]);assert(!q('.nd-win'));
 console.log('PASS two readings on one check: named, kept in the boxes, saved on the current check');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
