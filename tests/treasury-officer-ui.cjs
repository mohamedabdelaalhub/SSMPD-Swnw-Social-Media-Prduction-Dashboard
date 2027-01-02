// ci:fast
// «مسئول الخزنة» (treasury_officer, migration 20270103306000): roles.js label + the users screen (render-admin.js) + the HR new-employee
// form (hr/workforce-prices.js), real files, mocked Supabase (rule 9).
// - the key is an EXTRA role only: never offered in «الدور الأساسي» (new user, every existing user) nor in the HR «دور المستخدم الجديد»;
// - the users screen shows its checkbox with the formal-Arabic label and the one-line explanation; ticking / unticking calls
//   addAdminExtraRole / removeAdminExtraRole; a server refusal is shown and the box returns to its real state;
// - it opens no tab by itself (the base role's screens stay exactly the same); every other role is offered as before.
const fs=require('fs'),assert=require('node:assert/strict'),{JSDOM}=require('./helpers/page-jsdom.cjs');
const tick=()=>new Promise(r=>setTimeout(r,20));
(async()=>{
  const dom=new JSDOM('<main id="root"></main>',{runScripts:'outside-only'}),w=dom.window,d=w.document,errors=[],calls=[];
  w.alert=s=>errors.push(s);w.addEventListener('error',e=>errors.push(e.message));
  const staff={id:'u1',name:'مستخدم تجريبي',email:'u1@example.invalid',role:'accountant',active:true,user_id:'auth-u1',extra_roles:[]};
  w.SSMPDAuth={currentAdmin:{id:'super',role:'super_admin'}};
  w.SSMPDDb={listAdmins:async()=>[staff],getAppSettings:async()=>({}),listBrandLogos:async()=>[],updateAdmin:async(id,p)=>{calls.push(['update',id,p]);Object.assign(staff,p);},
    addAdminExtraRole:async(id,r)=>{calls.push(['add',id,r]);staff.extra_roles=[...staff.extra_roles,r];},removeAdminExtraRole:async(id,r)=>{calls.push(['remove',id,r]);staff.extra_roles=staff.extra_roles.filter(x=>x!==r);}};
  for(const f of ['roles','render-admin'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
  const R=w.SSMPDRoles;
  assert.equal(R.label('treasury_officer'),'مسئول الخزنة');assert.deepEqual([...R.EXTRA_ONLY],['treasury_officer']);
  // no tab by itself: accountant + key = accountant
  const TABS=['home','summary','production','review','design','publish','comments','admin','reports','human_resources','accounting','booking_cash','reception_services','price_lists','tasks','patients','archive'];
  const plain={id:'a',role:'accountant',roles:['accountant'],active:true},keyed={id:'a',role:'accountant',roles:['accountant','treasury_officer'],active:true};
  assert.deepEqual(TABS.filter(t=>R.canSeeTab(keyed,t)),TABS.filter(t=>R.canSeeTab(plain,t)),'the key adds no tab');
  assert.equal(R.defaultTab(keyed),R.defaultTab(plain));
  // users screen
  w.SSMPDRenderAdmin.render(d.querySelector('#root'));await tick();
  const baseOpts=sel=>[...d.querySelectorAll(sel+' option')].map(o=>o.value);
  assert(!baseOpts('#new-role').includes('treasury_officer'),'not offered as a base role for a new user');
  assert(!baseOpts('select[data-role]').includes('treasury_officer'),'not offered as a base role for an existing user');
  for(const k of Object.keys(R.ALL).filter(k=>!['treasury_officer','system_supervisor'].includes(k)))assert(baseOpts('#new-role').includes(k),k+' still offered');
  // «مشرف النظام» needs its entity first (20270103530000): given to an existing account only
  assert(!baseOpts('#new-role').includes('system_supervisor')&&baseOpts('select[data-role]').includes('system_supervisor'),'the supervisor is offered for an existing account only');
  const cb=()=>d.querySelector('[data-extra-role-value="treasury_officer"]');
  assert.ok(cb(),'checkbox for the key');assert.equal(cb().checked,false);assert.match(cb().closest('label').textContent,/مسئول الخزنة/);
  const note=d.querySelector('[data-treasury-officer-note]');assert.ok(note);
  assert.equal(note.textContent,'تتيح مراجعة ورديات تحصيل الاستقبال المغلقة وإلغاءات الوصول التي نفّذها موظفون آخرون. لا تشمل الخزينة الرئيسية ولا خزينة الحسابات ولا ورديات المستخدم نفسه ولا الاعتماد أو الرفض.');
  assert(!/[٠-٩]/.test(note.textContent));
  cb().click();await tick();assert.deepEqual(calls.pop(),['add','u1','treasury_officer']);assert.equal(cb().checked,true,'ticked after the write');
  assert(!baseOpts('select[data-role]').includes('treasury_officer'),'still not a base option once held');
  cb().click();await tick();assert.deepEqual(calls.pop(),['remove','u1','treasury_officer']);assert.equal(cb().checked,false);
  w.SSMPDDb.addAdminExtraRole=async()=>{throw new Error('رفض السيرفر');};cb().click();await tick();
  assert.ok(errors.some(e=>/رفض السيرفر/.test(e)),'server refusal shown');assert.equal(cb().checked,false);
  // an account whose BASE role somehow is the key still shows it selected (nothing hidden from the admin)
  staff.role='treasury_officer';w.SSMPDRenderAdmin.render(d.querySelector('#root'));await tick();
  assert.equal(d.querySelector('select[data-role="u1"]').value,'treasury_officer');
  w.close();
  // HR: «دور المستخدم الجديد»
  const dom2=new JSDOM('<main></main>',{url:'https://test.invalid',runScripts:'outside-only'}),w2=dom2.window,d2=w2.document;
  w2.SSMPDAuth={currentAdmin:{id:'mgr',role:'super_admin'}};w2.SSMPDToast={show:()=>{}};w2.eval(fs.readFileSync('assets/js/roles.js','utf8'));
  w2.SSMPDDb={client:{rpc:async()=>({data:{can_manage:true,people:[],accounts:[],documents:[],attendance:[],requests:[],doctor_keys:[],employee_keys:[]}})},hrSaveEmployee:async()=>({}),staffAccountInvite:async()=>({}),staffProfilePhoto:async()=>({photo:null})};
  w2.eval(fs.readFileSync('assets/js/hr/workforce-prices.js','utf8'));w2.SSMPDHumanResources.render(d2.querySelector('main'));await tick();
  d2.querySelector('[data-wp=new]').click();const f=d2.querySelector('form');
  const hr=[...f.elements.account_role.options].map(o=>o.value);
  assert(!hr.includes('treasury_officer'),'HR new-account role list: not offered');assert(hr.includes('accountant')&&hr.includes('super_admin'),'others offered');
  w2.close();
  console.log('PASS treasury-officer UI: label, extra-role checkbox + explanation + add/remove + refusal; never a base role (users screen, HR form); no tab by itself');
})().catch(e=>{console.error(e);process.exit(1);});
