// ci:fast
// «العبوة المفتوحة» (mig 20261214120000): assets/js/inventory/performer-supplies.js (the nurse line) + assets/js/inventory/inventory-open-pack.js
// (the screen) + the «العبوة المفتوحة» button in assets/js/patients/nursing-day-ops.js + the warning in assets/js/patients/nursing-home.js.
// Same browser harness as tests/supplies-performer-vitals-ui.cjs (its setup is reused, cut before its scenario): mocked RPC, LIVE workspace,
// 1280 + 390. Rule 9: as a NURSE — «تنفيذ وتسجيل المستلزمات» → «+ مستلزم تاني» → an open-pack item shows قليل / متوسط / كتير (no − / +),
// «تكلفة بس», «العبوة خلصت؟» toggles, ✕ removes, «نفّذت ✓» sends {item_id, level, pack_finished}; «العبوة المفتوحة» → only «العبوات
// المفتوحة» → «اتبهدلت / انتهت» → reason required → «اقفلها هالك» (close_waste) / «رجوع»; «→ رجوع» closes the screen (rule 10).
// As HEAD NURSING — «الأصناف»: search by typing (rule 12), «شغّل العبوة المفتوحة» / «حفظ» / «رجّعه عادي» send set; a billable item has no buttons.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const SRC=fs.readFileSync(path.join(__dirname,'supplies-performer-vitals-ui.cjs'),'utf8');
const CUT=SRC.indexOf('(async()=>{');assert(CUT>0&&SRC.includes("if(n==='clinic_reception_vitals_kit')")&&SRC.includes("['patients/nursing-day-ops','inventory/performer-supplies']"),'supplies-performer-vitals-ui.cjs markers moved; update this test');
let pre=SRC.slice(SRC.indexOf('const {chromium}'),CUT)
 .replace("if(n==='clinic_reception_vitals_kit')",`if(n==='clinic_reception_open_pack'){if(k==='items')return {data:__D.OPI,error:null};if(k==='packs')return {data:__D.OPP,error:null};
   if(k==='set'){const i=__D.OPI.find(x=>x.item_id===a.p_payload.item_id);i.enabled=a.p_payload.enabled;return {data:{item_id:i.item_id,enabled:i.enabled},error:null};}
   if(k==='close_waste'){const x=__D.OPP.find(y=>y.id===a.p_payload.pack_id);x.closed_at=new Date().toISOString();x.close_kind='waste';x.close_reason=a.p_payload.reason;return {data:{id:x.id,left:x.left},error:null};}}
  if(n==='clinic_reception_vitals_kit')`)
 .replace("['patients/nursing-day-ops','inventory/performer-supplies']","['inventory/inventory-open-pack','patients/nursing-day-ops','inventory/performer-supplies']")
 .replace("mock({TODAY:JSON.parse(JSON.stringify(TODAY)),DAY,KIT,EDIT})","mock({TODAY:JSON.parse(JSON.stringify(TODAY)),DAY,KIT,EDIT,OPI:JSON.parse(JSON.stringify(OPI)),OPP:JSON.parse(JSON.stringify(OPP))})");
const body=`
// CTN is counted by the open pack (0.05 / 0.25 / 0.5), 0.4 left in «رئيسي أسنان»
TODAY.items.find(x=>x.id==='CTN').open_pack={small:0.05,medium:0.25,large:0.5,left:{'L-D':0.4}};
const OPI=[{item_id:'CTN',name:'قطن',unit:'قطعة',billable:false,enabled:true,small:0.05,medium:0.25,large:0.5},{item_id:'GLV',name:'جلافز',unit:'قطعة',billable:false,enabled:false,small:0.05,medium:0.1,large:0.2},{item_id:'ANS',name:'كارتريدج بنج',unit:'قطعة',billable:true,enabled:false,small:0.05,medium:0.1,large:0.2}];
const OPP=[{id:'pk1',item:'قطن',unit:'قطعة',location:'رئيسي أسنان',location_id:'L-D',item_id:'CTN',opened_at:new Date(now-3600e3).toISOString(),opened_by:'هدى',used:0.6,left:0.4,closed_at:null,close_kind:null,close_reason:null,patients:3}];
(async()=>{const b=await chromium.launch({args:['--no-sandbox']});try{
for(const [w,h] of [[1280,900],[390,844]]){
 // NURSE — the line on «تنفيذ وتسجيل المستلزمات»
 let p=await page(b,w,h,['nursing']);await nursing(p);
 await p.click('[data-nd="tools"]');await p.click('[data-nd="performer"]');await p.waitForSelector('[data-pf-order="o2"] [data-pf="add"]');
 await p.click('[data-pf-order="o2"] [data-pf="add"]');await p.fill('[data-pf-search="o2"]','قطن');await p.click('[data-pf-order="o2"] [data-pf="pick"][data-item="CTN"]');
 const L=line('o2','CTN');await p.waitForSelector(L+'.ps-op');
 assert.equal(await p.locator(L+' [data-pf="inc"]').count(),0,'no − / + on an open-pack line');assert.match(await p.textContent(L),/تكلفة بس/);assert.match(await p.textContent(L),/فاضل تقريباً 0\\.4/);
 assert.equal(await p.getAttribute(L+' [data-lv="medium"]','aria-pressed'),'true','متوسط by default');
 await p.click(L+' [data-lv="large"]');assert.equal(await p.getAttribute(L+' [data-lv="large"]','aria-pressed'),'true');
 await p.click(L+' [data-pf="fin"]');assert.match(await p.textContent(L+' [data-pf="fin"]'),/العبوة خلصت — اللي فاضل/);
 assert.doesNotMatch(await p.textContent('[data-pf-order="o2"]'),/المريض وافق/,'no patient consent for an open-pack line');
 if(process.env.SHOTS)await p.locator('[data-pf-order="o2"]').screenshot({path:path.join(process.env.SHOTS,'open-pack-line-'+w+'.png')});
 assert(await fit(p),'no sideways scroll at '+w);
 await p.fill('[data-pf-note="o2"]','عبوة مفتوحة').catch(()=>{});
 await p.click('[data-pf-order="o2"] [data-pf="exec"]');await p.waitForSelector('[data-pf-order="o2"][data-done="1"]');
 let c=(await calls(p,'execute')).pop();assert.deepEqual(c[2].materials.find(m=>m.item_id==='CTN'),{item_id:'CTN',level:'large',pack_finished:true},'level + pack_finished sent');
 // ✕ removes an open-pack line
 await p.click('[data-pf-order="o3"] [data-pf="add"]');await p.fill('[data-pf-search="o3"]','قطن');await p.click('[data-pf-order="o3"] [data-pf="pick"][data-item="CTN"]');
 await p.click(line('o3','CTN')+' [data-pf="rm"]');assert.equal(await p.locator(line('o3','CTN')).count(),0,'✕ removes the line');
 await p.click('[data-pf="back"]');
 // NURSE — «العبوة المفتوحة»: packs only
 await p.click('[data-nd="openpack"]');await p.waitForSelector('[data-op-pack="pk1"]');
 assert.equal(await p.locator('[data-op="tab"][data-t="items"]').count(),0,'a nurse has no «الأصناف» tab');
 assert.match(await p.textContent('[data-op-pack="pk1"]'),/فاضل تقريباً 0\\.4[\\s\\S]*|3 مريض/);
 await p.click('[data-op-pack="pk1"] [data-op="waste"]');await p.click('[data-op="waste_go"]');assert.equal((await calls(p,'close_waste')).length,0,'reason required');
 await p.click('[data-op="waste_back"]');await p.click('[data-op-pack="pk1"] [data-op="waste"]');await p.fill('[data-op-why]','وقعت على الأرض');await p.click('[data-op="waste_go"]');
 await p.waitForFunction(()=>__t.some(t=>/تسجيل هالك/.test(t[0])));
 c=(await calls(p,'close_waste')).pop();assert.deepEqual(c[2],{pack_id:'pk1',reason:'وقعت على الأرض'});
 await p.waitForSelector('[data-op-pack="pk1"] .op-tag.w');assert(await fit(p),'no sideways scroll on «العبوة المفتوحة» at '+w);
 await p.click('[data-op="back"]');await p.click('[data-nd="home"][aria-label="رجوع"]');await p.waitForSelector('.nd-pc');assert.deepEqual(p.errors,[]);await p.close();
 // HEAD NURSING — «الأصناف»
 p=await page(b,w,h,['head_nursing']);await nursing(p);await p.click('[data-nd="tools"]');await p.click('[data-nd="openpack"]');await p.waitForSelector('[data-op-item="CTN"]');
 assert.equal(await p.locator('[data-op-item="ANS"] [data-op="save"]').count(),0,'billable item: no buttons');assert.match(await p.textContent('[data-op-item="ANS"]'),/بيتحاسب عليه المريض/);
 await p.fill('[data-op-q]','جلا');assert.equal(await p.locator('[data-op-item]').count(),1,'search by typing');
 await p.fill('[data-op-item="GLV"] [data-op-n="large"]','0.3');await p.click('[data-op-item="GLV"] [data-op="save"]');
 await p.waitForFunction(()=>__calls.some(c=>c[1]==='set'));c=(await calls(p,'set')).pop();assert.deepEqual(c[2],{item_id:'GLV',enabled:true,small:0.05,medium:0.1,large:0.3});
 if(process.env.SHOTS)await p.screenshot({path:path.join(process.env.SHOTS,'open-pack-items-'+w+'.png'),fullPage:true});
 await p.fill('[data-op-q]','');await p.waitForSelector('[data-op-item="CTN"] [data-op="off"]');await p.click('[data-op-item="CTN"] [data-op="off"]');
 await p.waitForFunction(()=>__calls.filter(c=>c[1]==='set').length>=2);c=(await calls(p,'set')).pop();assert.equal(c[2].enabled,false);
 await p.click('[data-op="tab"][data-t="packs"]');await p.waitForSelector('[data-op-pack]');
 assert(await fit(p));await p.click('[data-op="back"]');await p.click('[data-nd="home"][aria-label="رجوع"]');await p.waitForSelector('.nd-pc');assert.deepEqual(p.errors,[]);await p.close();}
console.log('PASS «العبوة المفتوحة» UI (1280 + 390): nurse — قليل/متوسط/كتير + «العبوة خلصت؟» + ✕ on the line, «نفّذت ✓» sends level + pack_finished, no consent; packs tab only, «اتبهدلت» needs a reason then close_waste + «تسجيل هالك» reminder, «→ رجوع»; head nursing — search, «حفظ» / «رجّعه عادي» send set, billable has no buttons; no sideways scroll');
}finally{await b.close();}})().catch(e=>{console.error(e);process.exit(1);});`;
const file=path.join(require('os').tmpdir(),'open-pack-ui-'+process.pid+'.cjs');
fs.writeFileSync(file,"process.chdir("+JSON.stringify(path.resolve(__dirname,'..'))+");\n"+pre.replace("const R=path.resolve(__dirname,'..')+'/';","const R="+JSON.stringify(path.resolve(__dirname,'..')+'/')+";").replace(/require\('\.\/helpers\//g,"require("+JSON.stringify(path.join(__dirname,'helpers'))+"+'/")+body.replace(/fs\.readFileSync\(R\+/g,'fs.readFileSync(R+'));
try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
