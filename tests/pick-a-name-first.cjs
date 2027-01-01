// ci:fast
// A window that records something on a person never opens on the first name of the list (O-F03): one helper for the HR windows, and the same empty first line,
// with a required choice, in the other windows. A window with one click and no name writes nothing.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),read=f=>fs.readFileSync('assets/js/'+f,'utf8'),tick=()=>new Promise(r=>setTimeout(r,20));
(async()=>{
 const dom=new JSDOM('<main></main><div id="t"></div>',{url:'https://x.test',runScripts:'outside-only'}),w=dom.window,d=w.document;w.SSMPDRoles={ALL:{},hasRole:()=>true,canModuleAction:()=>true};w.SSMPDAuth={currentAdmin:{id:'me'}};w.SSMPDDb={client:{rpc:async()=>({data:null})}};
 w.eval(read('hr/workforce-prices.js'));const U=w.SSMPDWorkforceUtils;let saved=0;
 const f=U.modal('تجربة',U.person('person_id','الموظف',[['p1','أول اسم'],['p2','تاني اسم']]),async()=>{saved++;});const s=f.elements.person_id;
 assert.deepEqual([s.value,s.required,s.options[0].textContent],['',true,'— اختار الموظف —']);
 f.dispatchEvent(new w.Event('submit',{bubbles:true,cancelable:true}));await tick();assert.equal(saved,0,'no name, no save');s.value='p2';f.dispatchEvent(new w.Event('submit',{bubbles:true,cancelable:true}));await tick();assert.equal(saved,1);
 // a chosen person stays chosen
 d.querySelector('#t').innerHTML=U.person('x','الموظف',[['p1','أ'],['p2','ب']],'p2');assert.equal(d.querySelector('#t select').value,'p2');
 // the windows use it (or the same empty first line)
 for(const [file,re,n] of [['hr/hr-tax.js',/U\.person\('person_id'/g,1],['hr/hr-insurance.js',/U\.person\('person_id'/g,1],['hr/hr-custody.js',/U\.person\('holder_id', 'إلى'/g,1],['hr/hr-payroll-workspace.js',/n==='person_id'\?ui\.person\(/g,1],['hr/workforce-prices.js',/personSelect\('person','الموظف',options/g,1],
  ['hr/employee-debt.js',/function staffOptions\(list,def\)\{return '<option value="">/g,1],['patients/render-patients.js',/<select id="ad-doctor" required><option value="">/g,1],['content/render-tasks.js',/"(manager|assignee)_id" required>'\+pickOne\+/g,4],
  ['management/business-intelligence.js',/name="assignee" required><option value="">/g,1],['management/indicator-reports.js',/name="assignee" required><option value="">/g,1],['inventory/render-inventory.js',/name="assignee" required><option value="">/g,2],
  ['finance/finance-platform-custody.js',/data-pcu-holder><option value="">/g,1],['content/digital-team-server-chat.js',/data-sc-grant-user><option value="">/g,1],['reception/reception-execute-all.js',/data-xall-doc="'\+e\(dp\)\+'"><option value="">/g,1]])
  assert.equal((read(file).match(re)||[]).length,n,file);
 assert(!/U\.select\('(person_id|holder_id)', '(الموظف|إلى)', (data\.people|list)/.test(['hr-tax','hr-insurance','hr-custody','hr-offboarding'].map(x=>read('hr/'+x+'.js')).join('')),'no HR window opens on the first name');
 console.log('PASS a name is picked by hand in every window that records on a person');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
