// ci:fast
// The patient file (REAL render-patients.js in jsdom, assigned doctor): «الالتزام» only beside a prescription with lines, opening its own doses; and in a visit's
// details the percent is taken ÷ doses already due (it was ÷ the whole course), «لم تُسجَّل» apart, and no percent when the server cannot count. Invented data.
const fs=require('node:fs'),assert=require('node:assert/strict');
const {JSDOM}=require('./helpers/page-jsdom.cjs');
const read=f=>fs.readFileSync(f,'utf8'),tick=()=>new Promise(r=>setTimeout(r,30));
const P={id:'p-assigned',full_name:'مريض تجربة',patient_code:'P-2026-000001',age:40};
const rx={id:'rx1',patient_id:P.id,report_date:'2026-12-01',doctor_name:'د',diagnosis:'x',rx_text:'y',lines:[{id:'l1',kind:'drug',name:'Demo Drug A',freq:'d1',days:3}]},old={id:'rx0',patient_id:P.id,report_date:'2026-11-01',doctor_name:'د',rx_text:'z',lines:[]};
const visit={id:'v1',patient_id:P.id,visit_date:'2026-12-20',complaint:'متابعة'};let answer,asked=[];
const lr={id:'lr1',patient_id:P.id,report_date:'2026-12-01',tests:['CBC']},rr={id:'rr1',patient_id:P.id,report_date:'2026-12-01',items:['Chest X-Ray']};
async function open(admin){
 const dom=new JSDOM('<div id="root"></div>',{runScripts:'outside-only',url:'https://example.test'}),w=dom.window,errors=[];
 w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDToast={show(m,k){if(k==='error')errors.push(m);}};w.SSMPDAuth={currentAdmin:Object.assign({id:'a1',active:true},admin)};
 w.SSMPDLazy={css:async()=>{},script:async l=>{for(const x of l)w.eval(read(x.split('?')[0]));}};
 w.eval(read('assets/js/roles.js'));
 const saved=[];
 w.SSMPDDb=new Proxy({
  getPatientArchiveStats:async()=>({}),getPatientFiles:async()=>({patient:P,files:[]}),
  listPrescriptions:async()=>[rx,old],listPatientVisits:async()=>[visit],
  listVisitMedications:async()=>[{id:'m1',medicine_name:'Demo Drug V',frequency_hours:12,duration_days:10}],listVisitMedicationDoseCompletions:async()=>[{status:'taken',scheduled_date:'2026-12-20',scheduled_time:'20:00:00',patient_visit_medications:{medicine_name:'Demo Drug V'}},{status:'missed',scheduled_date:'2026-12-21',scheduled_time:'08:00:00',patient_visit_medications:{medicine_name:'Demo Drug V'}}],
  rxAdherence:async(...a)=>{asked.push(a);if(answer instanceof Error)throw answer;return answer;},listLabRequests:async()=>[lr],listRadiologyRequests:async()=>[rr],listPendingDoctorAssignments:async()=>[],
  savePrescription:async(pid,patch)=>{saved.push(['rx',pid,patch]);return {};},saveLabRequest:async(pid,patch)=>{saved.push(['lr',pid,patch]);return {};},
  saveRadiologyRequest:async(pid,patch)=>{saved.push(['rr',pid,patch]);return {};}
 },{get:(o,k)=>o[k]||(()=>Promise.resolve([]))});
 w.eval(read('assets/js/patients/render-patients.js'));
 w.SSMPDRenderPatients.render(w.document.getElementById('root'));await tick();
 w.SSMPDRenderPatients.openPatientById(P.id);for(let i=0;i<6;i++)await tick();
 return {w,saved,errors,$:s=>w.document.querySelector(s),$$:s=>[...w.document.querySelectorAll(s)]};
}
(async()=>{
 const A={src:'visit',id:'v1',date:'2026-12-20',doctor:'طبيب تجربة',visible:true,portal_active:true,can_edit:false,nutrition:true,total:20,drugs:{due:4,taken:1,missed:1,unrecorded:2},exercises:{due:0,done:0},older:false,doses:[]};
 answer={...A,src:'rx',id:'rx1',date:'2026-12-01'};
 const {w,errors,$,$$}=await open({role:'sono_doctor',roles:['sono_doctor'],has_archive_view_only:true});
 assert.deepEqual($$('[data-rx-adherence]').map(b=>[b.getAttribute('data-rx-adherence'),b.textContent]),[['rx1','الالتزام']],'only the prescription with lines');
 $('[data-rx-adherence]').click();await tick();await tick();assert.deepEqual(asked.at(-1).slice(0,2),[P.id,'rx1']);
 const f=$('.rxf.rxa');assert.match(f.textContent,/روشتة 01\/12\/2026، طبيب تجربة\. حتى الآن: 4 جرعات حان وقتها من 20، ونسبة الالتزام 25%/);assert.match(f.textContent,/الوجبات: في «خطة التغذية» في ملف المريض/);assert.equal($('[data-rxa-edit]'),null);
 $('[data-rxa-x]').click();assert.equal($('.rxf.rxa'),null);
 answer={};$('[data-rx-adherence]').click();await tick();await tick();assert.match($('.rxf.rxa').textContent,/لا توجد في هذه الروشتة جرعات تُتابَع/);$('[data-rxa-x]').click();
 // the visit
 answer=A;$('[data-view-visit="v1"]').click();await tick();await tick();assert.deepEqual(asked.at(-1),[P.id,null,'v1']);
 let m=$('[data-med-status]').textContent;assert.match(m,/25%نسبة الالتزام1أُخذت2لم تُسجَّل/);assert.match(m,/من 4 جرعة حان وقتها، وإجمالي جرعات العلاج 20/);assert.equal($$('[data-med-log] tbody tr').length,2,'the log is still there');
 $$('.modal-backdrop').pop().querySelector('.modal-close').click();
 answer=new Error('Could not find the function public.rx_adherence');$('[data-view-visit="v1"]').click();await tick();await tick();m=$('[data-med-status]').textContent;assert.match(m,/—نسبة الالتزام1تم أخذها20إجمالي/,'no server count → no wrong percent');
 $$('.modal-backdrop').pop().querySelector('.modal-close').click();
 assert.deepEqual(errors,[]);console.log('rx-adherence-file-dom: ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
