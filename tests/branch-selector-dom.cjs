// Zamzam step 1 — branch bar DOM test (Chromium) with the real role shapes returned by public.branches_context():
// owner / GM (3 branches, can switch, company data) vs a single-branch staff member (locked badge, no company button),
// pill → set_active_branch, «تقرير الفروع» opens and ✕ closes, «بيانات الشركة والفروع» saves through branches_admin,
// and the printed facts band appears only once the commercial register is filled.
const {chromium}=require('playwright'),fs=require('fs'),path=require('path'),assert=require('assert/strict');
const root=path.resolve(__dirname,'..'),src=f=>fs.readFileSync(path.join(root,f),'utf8');
const SONO='b0000000-0000-4000-8000-000000000001',ZM='b0000000-0000-4000-8000-000000000002',GR='b0000000-0000-4000-8000-000000000003';
const B=[{id:SONO,code:'sono_ha',name_ar:'سونو حدائق الأهرام',kind:'branch',license_label:'رقم ترخيص العيادات',license_no:'',doc_prefix:'',is_default:true},
 {id:ZM,code:'zamzam',name_ar:'زمزم',kind:'branch',license_label:'رقم ترخيص المستشفى',license_no:'',doc_prefix:'ZM',is_default:false},
 {id:GR,code:'group_office',name_ar:'إدارة المجموعة',kind:'group_office',license_label:'رقم الترخيص',license_no:'',doc_prefix:'GR',is_default:false}];
function page(role){return `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><div id="host"><div id="acc-sub-view"></div></div><script>
var ROLE=${JSON.stringify(role)},B=${JSON.stringify(B)},calls=[];
var ctx=ROLE==='owner'?{branches:B,active_branch_id:null,can_switch:true,sees_all:true,can_report:true,company:{group_name_ar:'مجموعة سونو الطبية',commercial_register:'',tax_number:'758-688-423'}}
 :{branches:[B[1]],active_branch_id:B[1].id,can_switch:false,sees_all:false,can_report:true,company:{commercial_register:'',tax_number:'758-688-423'}};
window.SSMPDDb={client:{rpc:function(n,a){calls.push([n,a]);var d=null;
 if(n==='branches_context')d=JSON.parse(JSON.stringify(ctx));
 else if(n==='set_active_branch'){if(ROLE!=='owner')return Promise.resolve({error:{message:'ليس لديك صلاحية على هذا الفرع'}});ctx.active_branch_id=a.p_branch;d=JSON.parse(JSON.stringify(ctx));}
 else if(n==='branches_admin'){if(a.p_action==='update_company')ctx.company.commercial_register=a.p_payload.commercial_register;if(a.p_action==='update_branch')ctx.branches.forEach(function(b){if(b.id===a.p_payload.branch_id)b.license_no=a.p_payload.license_no;});d=ctx;}
 else if(n==='clinic_finance_branch_report')d={branches:ctx.branches.filter(function(b){return !a.p_branch||b.id===a.p_branch;}).map(function(b,i){return {id:b.id,name_ar:b.name_ar,kind:b.kind,income:1000*(i+1),expense:200,profit:1000*(i+1)-200,interbranch_balance:i?-50:50};}),treasuries:[{id:'t1',name:'الخزينة الرئيسية — زمزم',branch_id:B[1].id,treasury_kind:'main'}],company:ROLE==='owner'&&!a.p_branch?{income:3000,expense:400,interbranch_total:0}:null};
 return Promise.resolve({data:d,error:null});}}};
var renders=0;window.SSMPDFinanceCash={render:function(r){renders++;r.innerHTML='<p class="fc-workspace">الخزينة</p>';}};
</script><script>${src('assets/js/swnw-print.js')}</script><script>${src('assets/js/branch-selector.js')}</script>
<script>window.SSMPDFinanceCash.render(document.getElementById('acc-sub-view'));</script></body></html>`;}
(async()=>{const b=await chromium.launch(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:(fs.existsSync('/opt/pw-browsers/chromium')?{executablePath:'/opt/pw-browsers/chromium'}:{}));
 for(const w of [1280,390]){
  // ── owner / general manager ──
  let p=await b.newPage({viewport:{width:w,height:900}});await p.setContent(page('owner'));await p.waitForSelector('#br-bar .br-pill');
  assert.deepEqual(await p.$$eval('#br-bar .br-pill',e=>e.map(x=>x.textContent)),['كل الفروع','سونو حدائق الأهرام','زمزم','إدارة المجموعة']);
  assert.equal(await p.$eval('#br-bar .br-pill.on',e=>e.textContent),'كل الفروع');
  assert.equal(await p.evaluate(()=>document.getElementById('br-bar').nextElementSibling.id),'acc-sub-view','bar sits above the finance view');
  await p.click('#br-bar .br-pill:nth-child(3)');await p.waitForFunction(()=>document.querySelector('#br-bar .br-pill.on')&&document.querySelector('#br-bar .br-pill.on').textContent==='زمزم');
  assert.deepEqual(await p.evaluate(()=>calls.filter(c=>c[0]==='set_active_branch').map(c=>c[1].p_branch)),[ZM]);
  assert(await p.evaluate(()=>renders)>=2,'finance view re-rendered after switching');
  await p.click('#br-bar .br-pill:nth-child(1)');await p.waitForFunction(()=>document.querySelector('#br-bar .br-pill.on').textContent==='كل الفروع');
  // report modal + ✕
  await p.click('[data-br-report]');await p.waitForSelector('.br-md table');
  assert.match(await p.textContent('.br-md'),/صافي ربح الشركة/);assert.match(await p.textContent('.br-md'),/الخزينة الرئيسية — زمزم/);
  assert(!(await p.evaluate(()=>document.documentElement.scrollWidth>innerWidth)),'no horizontal overflow @'+w);
  await p.click('.br-md [data-br-close]');assert.equal(await p.$('.br-ov'),null);
  // company data → saved → print band appears
  assert.equal(await p.evaluate(()=>SSMPDPrint.title('فاتورة','رقم الفاتورة','INV-1').includes('bfacts')),false,'no band before the CR is filled');
  await p.click('[data-br-company]');await p.waitForSelector('.br-md [data-f="cr"]');
  await p.fill('.br-md [data-f="cr"]','123456');await p.fill(`.br-md [data-lic="${ZM}"]`,'LIC-ZM-9');await p.click('.br-md [data-save]');
  await p.waitForFunction(()=>!document.querySelector('.br-ov'));
  const acts=await p.evaluate(()=>calls.filter(c=>c[0]==='branches_admin').map(c=>c[1].p_action));assert(acts.includes('update_company')&&acts.includes('update_branch'));
  const band=await p.evaluate(()=>SSMPDPrint.title('فاتورة','رقم الفاتورة','INV-1'));assert.match(band,/bfacts/);assert.match(band,/123456/);assert.match(band,/758-688-423/);assert.match(band,/سونو حدائق الأهرام/);
  await p.click('[data-br-company]');await p.waitForSelector('.br-md [data-br-close]');await p.click('.br-md [data-br-close]');assert.equal(await p.$('.br-ov'),null);
  await p.close();
  // ── single-branch staff (Zamzam) ──
  p=await b.newPage({viewport:{width:w,height:900}});await p.setContent(page('staff'));await p.waitForSelector('#br-bar .br-lock');
  assert.match(await p.textContent('#br-bar .br-lock'),/زمزم/);assert.equal(await p.$('#br-bar .br-pill'),null);assert.equal(await p.$('[data-br-company]'),null,'no company button for staff');
  await p.click('[data-br-report]');await p.waitForSelector('.br-md table');assert.doesNotMatch(await p.textContent('.br-md'),/صافي ربح الشركة/);
  await p.click('.br-md [data-br-close]');assert.equal(await p.$('.br-ov'),null);
  await p.close();}
 await b.close();console.log('PASS branch selector DOM: owner pills + switch + re-render, report modal ✕, company data → print facts band, staff locked badge without company button, no overflow at 1280/390');
})().catch(e=>{console.error(e);process.exitCode=1;});
