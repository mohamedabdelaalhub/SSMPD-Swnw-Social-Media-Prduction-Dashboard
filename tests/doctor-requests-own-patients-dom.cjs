// ci:fast
// «الدكتور يكتب لمرضاه هو بس» (owner 2026-12-04, 20261204235000). The REAL render-patients.js in jsdom.
// As a referred doctor (has_archive_view_only, no archive access) opening HIS referred patient's file:
//   * «+ إنشاء جديد» shows on روشتة / تحاليل / أشعة and each opens its form, which saves through the real Db call;
//   * no «+ رفع مستند», no «حذف» on any of them; the modal ✕ closes.
// As a full-archive user nothing changes (create + upload + delete). As reception scope: no create buttons.
const fs=require('node:fs'),assert=require('node:assert/strict');
const {JSDOM}=require(require.resolve('jsdom',{paths:[process.env.SSMPD_TEST_MODULES||process.cwd()]}));
const read=f=>fs.readFileSync(f,'utf8'),tick=()=>new Promise(r=>setTimeout(r,30));
const P={id:'p-assigned',full_name:'مريض تجربة',patient_code:'P-2026-000001',age:40};
const rx={id:'rx1',patient_id:P.id,report_date:'2026-12-01',doctor_name:'د',diagnosis:'x',rx_text:'y'};
const lr={id:'lr1',patient_id:P.id,report_date:'2026-12-01',tests:['CBC']},rr={id:'rr1',patient_id:P.id,report_date:'2026-12-01',items:['Chest X-Ray']};
async function open(admin){
 const dom=new JSDOM('<div id="root"></div>',{runScripts:'outside-only',url:'https://example.test'}),w=dom.window,errors=[];
 w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDToast={show(m,k){if(k==='error')errors.push(m);}};w.SSMPDAuth={currentAdmin:Object.assign({id:'a1',active:true},admin)};
 w.eval(read('assets/js/roles.js'));
 const saved=[];
 w.SSMPDDb=new Proxy({
  getPatientArchiveStats:async()=>({}),getPatientFiles:async()=>({patient:P,files:[]}),
  listPrescriptions:async()=>[rx],listLabRequests:async()=>[lr],listRadiologyRequests:async()=>[rr],listPendingDoctorAssignments:async()=>[],
  savePrescription:async(pid,patch)=>{saved.push(['rx',pid,patch]);return {};},saveLabRequest:async(pid,patch)=>{saved.push(['lr',pid,patch]);return {};},
  saveRadiologyRequest:async(pid,patch)=>{saved.push(['rr',pid,patch]);return {};}
 },{get:(o,k)=>o[k]||(()=>Promise.resolve([]))});
 w.eval(read('assets/js/patients/render-patients.js'));
 w.SSMPDRenderPatients.render(w.document.getElementById('root'));await tick();
 w.SSMPDRenderPatients.openPatientById(P.id);for(let i=0;i<6;i++)await tick();
 return {w,saved,errors,$:s=>w.document.querySelector(s),$$:s=>[...w.document.querySelectorAll(s)]};
}
(async()=>{
 // ---- the referred doctor
 let {w,saved,errors,$,$$}=await open({role:'sono_doctor',roles:['sono_doctor'],has_archive_view_only:true});
 for(const a of ['data-new-prescription','data-new-lab-request','data-new-radiology-request'])assert.ok($('['+a+']'),'doctor sees '+a);
 for(const c of ['prescription','lab_result','radiology'])assert.equal($$('[data-upload-cat="'+c+'"]').length,0,'doctor has no upload on '+c);
 for(const a of ['data-del-prescription','data-del-lab-request','data-del-radiology-request'])assert.equal($$('['+a+']').length,0,'doctor has no delete '+a);
 $('[data-new-lab-request]').click();await tick();
 assert.ok($('#lr-diagnosis'),'lab form opens');$('#lr-diagnosis').value='سكري';$('[data-lr-item="CBC"]').checked=true;$('#lr-save').click();for(let i=0;i<4;i++)await tick();
 assert.equal(saved.at(-1)[0],'lr');assert.equal(saved.at(-1)[1],P.id);assert.deepEqual([...saved.at(-1)[2].tests],['CBC']);
 $('[data-new-radiology-request]').click();await tick();
 assert.ok($('#rr-diagnosis'),'radiology form opens');$('#rr-save').click();for(let i=0;i<4;i++)await tick();
 assert.equal(saved.at(-1)[0],'rr');assert.equal(saved.at(-1)[1],P.id);
 $('[data-new-prescription]').click();await tick();
 $('#rx-body').value='Paracetamol';$('#rx-save').click();for(let i=0;i<4;i++)await tick();
 assert.equal(saved.at(-1)[0],'rx');assert.equal(saved.at(-1)[1],P.id);
 $('[data-edit-lab-request="lr1"]').click();await tick();$('#lr-save').click();for(let i=0;i<4;i++)await tick();
 assert.equal(saved.at(-1)[2].id,'lr1','doctor edits a lab request of his patient');
 const modal=$$('.modal-backdrop').pop();modal.querySelector('.modal-close').click();await tick();
 assert.ok(!w.document.body.contains(modal),'patient file ✕ closes');
 assert.deepEqual(errors,[]);w.close();

 // ---- full archive: unchanged
 ({w,$,$$,errors}=await open({role:'general_manager',roles:['general_manager'],has_archive_access:true}));
 for(const a of ['data-new-prescription','data-new-lab-request','data-new-radiology-request','data-upload-cat="lab_result"','data-del-lab-request','data-del-radiology-request','data-del-prescription'])assert.ok($('['+a+']'),'archive user keeps '+a);
 assert.deepEqual(errors,[]);w.close();

 // ---- archive reception scope: no medical create buttons
 ({w,$,$$,errors}=await open({role:'reception',roles:['reception'],has_archive_reception_access:true}));
 for(const a of ['data-new-prescription','data-new-lab-request','data-new-radiology-request'])assert.equal($$('['+a+']').length,0,'reception has no '+a);
 w.close();
 console.log('PASS doctor own patients: create روشتة/تحاليل/أشعة + edit, no upload/delete, ✕; archive user unchanged; reception none.');
})().catch(e=>{console.error(e);process.exit(1);});
