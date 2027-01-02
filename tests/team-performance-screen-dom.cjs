// ci:fast
// «أداء الفريق»: the whole-performance strip, the improvement list, the patient-voice review and the role shares.
// They are fetched after the screen is drawn. The answer used to be compared with a period that ended "now", so for
// every period that is still running it was thrown away, and the place they were put in no longer exists.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const root=path.join(__dirname,'..'),src=fs.readFileSync(path.join(root,'assets/js/hr/employee-performance.js'),'utf8');
const wait=ms=>new Promise(r=>setTimeout(r,ms));
const person=(id,name,score,band,provisional)=>({admin_id:id,name,score,band,provisional:!!provisional,confidence:'متوسطة',dimensions:[],improvement_steps:['خطوة '+id],issues:[],roles:[{role:'nursing',allocation_pct:100}]});
const screen=preset=>`<section class="sk sk2"><div class="sk2-tools"><button class="sk-preset on" data-sk-preset="${preset}"></button></div><div class="sk2-grid"><button data-staff="b">موظف ب</button></div>
<section class="sk2-people"><article class="sk-card sk2-card" data-staff="a"><header><span></span><div><b>موظف أ</b></div></header><footer><span class="sk2-lnk">التفاصيل</span></footer></article></section><button class="sk-chip" data-staff="c">موظف ج</button></section>`;
(async()=>{
  const dom=new JSDOM('<main></main>',{runScripts:'outside-only',url:'https://example.invalid'}),w=dom.window,d=w.document,calls=[];
  let queue=[{id:'s1',admin_id:null,team:'reception',theme:'waiting_time',comment:'<img src=x onerror=1> تأخير',confidence:.45,status:'open',visit_date:'2026-12-30'}],reviewFails=false,manager=true;
  w.SSMPDAuth={currentAdmin:{id:'gm'}};w.SSMPDRoles={hasAnyRole:()=>manager,label:r=>r};
  w.SSMPDDb={client:{rpc:async(name,args)=>{calls.push([name,args]);await wait(15);
    if(name==='staff_comprehensive_team')return{data:{staff:[person('a','موظف أ',88,'ممتاز'),person('b','موظف ب',41,'سيئ'),person('c','موظف ج',null,'نتيجة مبدئية',true)]}};
    if(name==='performance_feedback_queue')return{data:queue};
    if(name==='performance_feedback_review'){if(reviewFails)return{error:{message:'الملاحظة غير متاحة'}};queue=[];return{data:null};}
    if(name==='performance_available_roles')return{data:[{role:'nursing',allocation_pct:100}]};
    return{data:null};}}};
  const reads=()=>calls.filter(c=>c[0]==='staff_comprehensive_team').length;
  w.eval(src);
  const main=d.querySelector('main');
  for(const preset of ['month','30d','week','prev_month']){
    main.innerHTML=screen(preset);for(let i=0;i<60&&!(d.querySelector('.ep-team-overview')&&d.querySelector('.ep-vop'));i++)await wait(100);
    assert(d.querySelector('.ep-team-overview'),preset+': the strip shows');
    assert(d.querySelector('.ep-vop'),preset+': the patient voice shows');
  }
  assert.equal(reads(),4,'one read for each period, no loop');
  await wait(300);assert.equal(reads(),4,'nothing is read again while the screen is still');
  assert.deepEqual([...d.querySelectorAll('.ep-team-overview b')].map(x=>x.textContent),['65%','1','0','0','1','1']);
  assert.equal(d.querySelector('.sk-card .ep-team-band').textContent,'الأداء الشامل 88% · ممتاز');
  assert(d.querySelector('.sk-card .sk2-lnk'),'the card keeps its own foot');
  assert(!d.querySelector('.ep-vop img'),'the comment is text only');
  assert.equal(d.querySelector('.ep-vop article b').textContent,'الاستقبال · وقت الانتظار','no English codes');
  // the person opened is the one whose details are added, from any list and by keyboard
  const open=(id,name)=>{d.querySelectorAll('.sk-modal').forEach(m=>m.remove());const m=d.createElement('div');m.className='sk-modal';m.innerHTML='<div class="sk-dh"><b>'+name+'</b></div>';d.body.appendChild(m);};
  d.querySelector('.sk-card').addEventListener('keydown',()=>open('a'));
  d.querySelectorAll('.sk-chip,.sk2-grid [data-staff],.sk-card').forEach(b=>b.addEventListener('click',()=>open(b.dataset.staff,b.textContent)));
  d.querySelector('.ep-team-attention [data-ep-open-staff="b"]').click();await wait(40);
  assert(d.querySelector('.sk-modal .ep-manager-score').textContent.includes('41%'),'the improvement list opens that person');
  d.querySelector('.sk-card').dispatchEvent(new w.KeyboardEvent('keydown',{key:'Enter',bubbles:true}));await wait(40);
  assert(d.querySelector('.sk-modal .ep-manager-score').textContent.includes('88%'),'Enter opens the focused person, not the last one clicked');
  d.querySelector('.sk-chip').click();await wait(40);
  d.querySelector('.sk-modal [data-role-alloc]').click();await wait(40);
  assert.equal(calls.filter(c=>c[0]==='performance_available_roles').pop()[1].p_admin,'c','role shares open for a person with little activity too');
  d.querySelectorAll('.sk-modal').forEach(m=>m.remove());
  // review: a refusal is said, a success clears it
  reviewFails=true;d.querySelector('[data-decision="confirmed"]').click();await wait(40);
  assert.equal(d.querySelector('.ep-vop .ep-form-error').textContent,'الملاحظة غير متاحة');
  reviewFails=false;d.querySelector('[data-decision="dismissed"]').click();await wait(260);
  assert.equal(calls.filter(c=>c[0]==='performance_feedback_review').pop()[1].p_decision,'dismissed');
  assert(!d.querySelector('.ep-vop'),'a reviewed comment leaves the list');
  // never on the personal page, never for others
  const n=reads();main.innerHTML='<section class="sk"><div class="sk-tools"><button class="sk-preset on" data-p="30d"></button></div></section>';await wait(260);
  assert(!d.querySelector('.ep-team-overview'));
  manager=false;main.innerHTML=screen('month');await wait(260);assert(!d.querySelector('.ep-team-overview'));assert.equal(reads(),n);
  w.close();console.log('PASS: team evaluation and patient voice show for running periods, right person, review and refusal, managers only');
})().catch(e=>{console.error(e);process.exit(1);});
