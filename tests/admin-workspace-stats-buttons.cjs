// ci:fast
const {JSDOM,VirtualConsole}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');const read=n=>fs.readFileSync(__dirname+'/../assets/js/'+n+'.js','utf8'),tick=()=>new Promise(r=>setTimeout(r,12));
(async()=>{const errors=[],vc=new VirtualConsole();vc.on('jsdomError',e=>errors.push(e.message));const dom=new JSDOM('<main></main>',{url:'https://test.invalid',runScripts:'outside-only',virtualConsole:vc}),w=dom.window,d=w.document,host=d.querySelector('main');w.HTMLElement.prototype.scrollIntoView=function(){};
 const admins=[{id:'me',name:'محمد',email:'owner@example.invalid',role:'super_admin',active:true,user_id:'u1'},{id:'lina',name:'د لينا الحسين',email:'lina@example.invalid',role:'page_manager',active:true,user_id:'u2',has_archive_access:true},{id:'other',name:'زميلة أخرى',email:'staff@example.invalid',role:'designer',active:false,user_id:null}],calls=[];
 w.SSMPDAuth={currentAdmin:{id:'me',role:'super_admin'}};w.SSMPDRoles={ALL:{super_admin:'سوبر أدمن',page_manager:'مسؤول المحتوى',designer:'مصمم'},label:r=>w.SSMPDRoles.ALL[r]};w.confirm=()=>false;w.alert=()=>{};w.SSMPDToast={show:()=>{}};
 w.SSMPDDb={listAdmins:async()=>admins,getAppSettings:async()=>null,listBrandLogos:async()=>[],updateAdmin:async(id,p)=>{calls.push([id,p]);Object.assign(admins.find(a=>a.id===id),p);},addAdminExtraRole:async()=>{},removeAdminExtraRole:async()=>{}};
 w.SSMPDFinancePermissions={open:a=>calls.push(['finance',a.id])};w.SSMPDSupplyRequests={openPermissions:a=>calls.push(['supply',a.id])};
 w.eval(read('management/admin-workspace'));w.eval(read('render-admin'));w.SSMPDRenderAdmin.render(host);await tick();
 // owner request #5: the four totals buttons on «لوحة التحكم» must open the users list with that filter, with no error
 const stats=[...d.querySelectorAll('.aw-stat')];assert.equal(stats.length,4,'four totals buttons');
 for(const b of stats){d.querySelector('.aw-home').hidden=false;b.click();assert.deepEqual(errors,[],'no error on click');assert.equal(d.querySelector('.aw-home').hidden,true,'«'+b.textContent+'» opens the users panel');assert(d.querySelector('#admin-users').closest('.aw-panel').hidden===false,'users panel visible');
  const sel=d.querySelector('.aw-user-tools select');assert.equal(sel.value,{0:'all',1:'active',2:'inactive',3:'pending'}[stats.indexOf(b)],'filter follows the button');
  d.querySelector('.aw-panel-head button').click();assert.equal(d.querySelector('.aw-home').hidden,false,'back to the control panel');}
 assert.deepEqual(errors,[]);w.close();console.log('PASS admin totals buttons open the users list with their filter, no error, ✕/back returns.');process.exit(0);
})().catch(e=>{console.error(e.message);process.exit(1)});
