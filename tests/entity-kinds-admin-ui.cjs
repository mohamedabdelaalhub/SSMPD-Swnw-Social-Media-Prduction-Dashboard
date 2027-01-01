// «جهات التعاقد ← الأنواع والخصومات» (owner 2026-12-21): the real screen on the real server functions (PGlite), as contract manager, financial
// manager, general manager and accountant (rule 9), at 1440 and 390. Every button is clicked: tabs, search by another name, type chips,
// + إضافة خصم مباشر, تعديل, اعتماد, رفض, إيقاف, قفل, رجّع الجهة, + خصم, excluded services by typing, percent chips, إزاي؟, ✕ / رجوع / Esc.
const assert=require('node:assert/strict'),fs=require('fs'),path=require('path'),{chromium}=require('./helpers/page-playwright.cjs'),boot=require('./helpers/reception.cjs'),{prereq,mig}=require('./helpers/entity-kinds-db.cjs');
const SHOTS=process.env.SHOTS,ROOT=path.resolve(__dirname,'..');
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 const {db,rpc,as,id}=await boot(['reception_services_packages','reception_contracts_controls','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere']);
 const w=await rpc('clinic_reception_bootstrap');let k=0;const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:'62000000-0000-4000-8000-'+String(++k).padStart(12,'0')});
 const LAB=(await cmd('service',{code:'LAB',name:'تحليل تجربة',department:'التحاليل',price:300,minutes:15,bom:[]})).id;await cmd('service',{code:'SES',name:'جلسة تجربة',department:'الجلدية والتجميل',price:800,minutes:15,bom:[]});
 await db.exec('reset role;alter table admins add column if not exists name text');await prereq(db,{LAB});await db.exec(mig('20261222100000_entity_kinds'));await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[w]);
 for(const [i,r] of [[4,'contract_manager'],[5,'financial_manager'],[6,'general_manager'],[7,'accountant']])await db.query('insert into admins(id,role,active) values($1,$2,true)',[id(i),r]);
 const ins=async(n,t,kind,al=[])=>(await db.query("insert into public.contracting_entities(name,entity_type,category,entity_kind,entity_aliases) values($1,$2,'cash',$3,$4) returning id",[n,t,kind,al])).rows[0].id;
 const NUR=await ins('حضانة تجربة','nursery','direct_discount',['بيبي تجربة']),AMIS=await ins('نقابة لائحة تجربة','union','contracted'),CARD=await ins('كارت تجربة','other','discount_card'),OLD=await ins('جهة قديمة تجربة','other',null);void CARD;void OLD;
 await db.query("insert into clinic_reception.entity_discount_terms(entity_id,scope,percent,valid_from,status) values($1,'all',30,'2026-01-01','active'),($2,'consultation',50,'2026-01-01','active')",[NUR,AMIS]);
 const errors=[];
 const open=async(n,role,width)=>{await as(n);const page=await browser.newPage({viewport:{width,height:900},deviceScaleFactor:SHOTS?2:1});page.on('pageerror',e=>errors.push(e.message));
  await page.exposeFunction('dbRpc',async(f,a)=>rpc(f,a));
  await page.route('**/*',r=>{const u=new URL(r.request().url());if(u.pathname==='/')return r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><main id="root"></main></html>'});const f=path.join(ROOT,u.pathname);return u.origin==='https://ek.test'&&f.startsWith(path.join(ROOT,'assets')+path.sep)&&fs.existsSync(f)?r.fulfill({path:f}):r.abort();});
  await page.goto('https://ek.test/');for(const f of ['styles','contracts-workbench'])if(fs.existsSync('assets/css/'+f+'.css'))await page.addStyleTag({url:'/assets/css/'+f+'.css'});
  await page.addScriptTag({content:`window.__help=[];window.SSMPDDashboardHelp={open:i=>__help.push(i)};window.SSMPDMoney={format:n=>String(n)};window.SSMPDAuth={currentAdmin:{id:'${id(n)}',role:'${role}'}};window.SSMPDRoles={hasRole:(a,r)=>a.role===r,canModuleAction:()=>true};window.SSMPDDb={listContractingEntities:()=>Promise.resolve([]),client:{rpc:(f,a)=>dbRpc(f,a||{}).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}))}};`});
  for(const f of ['lazy-load','contracts/contract-navigation'])await page.addScriptTag({url:'/assets/js/'+f+'.js'});
  await page.evaluate(()=>SSMPDContractNavigation.render(document.querySelector('#root'),{categories:{cash:'كاش'},statuses:{},selectCategory(){},open(){},edit(){}}));
  if(width<500)await page.locator('[data-ce-section-select]').selectOption('kinds');else await page.locator('[data-ce-section="kinds"]').click();await page.waitForSelector('.ek [data-ek-list]',{timeout:6000}).catch(async e=>{console.log((await page.textContent('#root')).slice(-300),errors);throw e;});
  const o={page,row:n=>page.locator('.ek-row').filter({hasText:n}),tab:t=>page.locator(`[data-ek-tab="${t}"]`).click(),b:t=>page.locator('.ek-sheet button').filter({hasText:t}),
   save:async()=>{await page.locator('.ek-sheet [type=submit]').click();await page.waitForSelector('.ek-sheet',{state:'detached',timeout:5000}).catch(async e=>{console.log(await page.locator('.ek-err').textContent());throw e;});},
   fits:async()=>assert(await page.evaluate(()=>{const s=document.querySelector('.ek-sheet')||document.querySelector('.ek');const r=s.getBoundingClientRect();return r.left>=-1&&r.right<=innerWidth+1&&document.documentElement.scrollWidth<=innerWidth+1&&[...s.querySelectorAll('button,input,textarea')].filter(e=>e.offsetParent&&!e.closest('.ek-tabs')&&e.type!=='radio').every(e=>{const x=e.getBoundingClientRect();return x.left>=-1&&x.right<=innerWidth+1;});}),'fits '+width),
   shot:async n=>{if(SHOTS)await page.screenshot({path:SHOTS+'/admin-'+n+'-'+width+'.png'});}};return o;};
 for(const width of [1440,390]){const T=width;
  // ---- contract manager: search, chips, add (30 waits, 40 waits), exclusions, close / reopen
  let s=await open(4,'contract_manager',width),p=s.page;await s.fits();await s.shot('list');
  assert.equal(await p.locator('[data-ek-tab]').count(),6,'5 tabs + «نوعها مش متحدد» while an entity has none');
  await p.fill('[data-ek-q]','بيبي تجربه');assert.equal(await p.locator('.ek-row').count(),1);assert.match(await s.row('حضانة تجربة').textContent(),/يُعرف أيضًا باسم: بيبي تجربة/);await p.fill('[data-ek-q]','');
  await p.locator('[data-ek-type="club"]').click();assert.equal(await s.row('حضانة تجربة').count(),0);await p.locator('[data-ek-type=""]').click();await p.locator('[data-ek-how]').click();assert.deepEqual(await p.evaluate(()=>__help),['entity-kinds-discounts']);
  assert.equal(await p.locator('[data-ek-approve],[data-ek-stop]').count(),0,'no approve / stop for the contract manager');
  const add=async(name,type,pct,ex)=>{await p.locator('[data-ek-new]').click();await p.fill('.ek-sheet [name=name]',name);await p.locator('.ek-sheet .ek-chip').filter({hasText:type}).first().click();await p.locator(`[data-ek-p="${pct}"]`).click();
   if(ex){await p.locator('.ek-sheet .ek-chip').filter({hasText:'ماعدا'}).click();await p.fill('[data-ek-exq]','جلسه');await p.locator('[data-ek-exr] button').first().click();assert.equal(await p.locator('[data-ek-del]').count(),1);}};
  await p.locator('[data-ek-new]').click();await p.keyboard.press('Escape');assert.equal(await p.locator('.ek-sheet').count(),0,'Esc');await p.locator('[data-ek-new]').click();await p.locator('.ek-x').click();assert.equal(await p.locator('.ek-sheet').count(),0,'✕');await p.locator('[data-ek-new]').click();await s.b('رجوع').click();assert.equal(await p.locator('.ek-sheet').count(),0,'رجوع');
  await add('نادي تجربة '+T,'نادي',30,true);assert.match(await p.locator('[data-ek-line]').textContent(),/المدير المالي/);await s.fits();await s.shot('add');await s.save();assert.match(await s.row('نادي تجربة '+T).textContent(),/30٪.*ماعدا 1 خدمة.*مستني اعتماد/s);
  await add('مركز تجربة '+T,'مركز',40);assert.match(await p.locator('[data-ek-line]').textContent(),/المدير العام/);await s.save();
  await add('نادي تجربة '+T,'نادي',30);await p.locator('.ek-sheet [type=submit]').click();await p.waitForSelector('.ek-err:not([hidden])');assert.match(await p.locator('.ek-err').textContent(),/متسجلة قبل كده/);await s.b('رجوع').click();
  await s.row('حضانة تجربة').locator('[data-ek-shut]').click();await s.save();assert.equal(await s.row('حضانة تجربة').count(),0);await s.tab('closed');await s.row('حضانة تجربة').locator('[data-ek-reopen]').click();await s.save();await s.tab('direct_discount');assert.equal(await s.row('حضانة تجربة').count(),1);
  await s.tab('contracted');if(width===1440){await s.row('نقابة لائحة').locator('[data-ek-addterm]').click();await p.locator('.ek-sheet .ek-chip').filter({hasText:'باقي الخدمات'}).click();await p.locator('[data-ek-p="30"]').click();await s.save();}
  assert.equal(await s.row('نقابة لائحة').locator('.ek-term').count(),2);await s.shot('contracted');await s.fits();await p.close();
  // ---- financial manager: approves 30, not 40; stops with a reason; no edit
  s=await open(5,'financial_manager',width);p=s.page;assert.equal(await p.locator('[data-ek-new],[data-ek-edit],[data-ek-shut]').count(),0);assert.equal(await s.row('مركز تجربة '+T).locator('[data-ek-approve]').count(),0);
  await s.row('نادي تجربة '+T).locator('[data-ek-approve]').click();await s.save();assert.match(await s.row('نادي تجربة '+T).textContent(),/شغال/);
  await s.row('نادي تجربة '+T).locator('[data-ek-stop]').click();await p.locator('.ek-sheet [type=submit]').click();assert.equal(await p.locator('.ek-sheet').count(),1,'a reason is required');await p.fill('[name=note]','تجربة إيقاف');await s.save();assert.match(await s.row('نادي تجربة '+T).textContent(),/مفيش خصم/);await p.close();
  // ---- general manager: approves 40, edits to 35 (active at once), rejects
  s=await open(6,'general_manager',width);p=s.page;await s.row('مركز تجربة '+T).locator('[data-ek-approve]').click();await s.save();await s.row('مركز تجربة '+T).locator('[data-ek-edit]').click();assert.equal(await p.inputValue('.ek-sheet [name=percent]'),'40');await p.fill('.ek-sheet [name=percent]','35');await s.save();assert.match(await s.row('مركز تجربة '+T).textContent(),/35٪.*شغال/s);
  await as(4);await rpc('contracting_entity_kinds_command',{p_action:'save_discount',p_payload:{name:'نقابة ترفض '+T,type:'union',percent:'20',from:'2026-01-01'}});await as(6);await p.locator('[data-ek-tab="direct_discount"]').click();await p.close();
  s=await open(6,'general_manager',width);p=s.page;await s.row('نقابة ترفض '+T).locator('[data-ek-reject]').click();await p.fill('[name=note]','تجربة رفض');await s.save();assert.match(await s.row('نقابة ترفض '+T).textContent(),/مفيش خصم/);await p.close();
  // ---- accountant: reads only
  s=await open(7,'accountant',width);assert.equal(await s.page.locator('.ek-acts button,[data-ek-new]').count(),0);await s.page.close();}
 assert.deepEqual(errors,[]);
 console.log('PASS entity kinds admin UI (contract manager / financial manager / general manager / accountant, 1440 + 390): every button, search by another name, approvals by role');
}finally{await browser.close();}process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
