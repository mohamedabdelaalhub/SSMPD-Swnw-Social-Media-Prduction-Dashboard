// ci:fast
// «نقل أصناف» on the REAL dashboard (index.html with every script and stylesheet, tests/helpers/real-home.cjs), signed in as a store's receive
// staff (page_manager), at 390 and 1440: «المخزن» → «التحويلات» lazy-loads inventory-store-transfer.js; the receive card «✓ استلمت» in one tap →
// inventory_confirm_transfer; «⇄ نقل» → the one screen: item by typing, the quantity TYPED (and −/+), the earliest-expiry lot line, «ابعت النقل» →
// inventory_create_transfer with no named receiver; ✕ closes (rule 10); nothing wider than the screen; English digits. Fake server, sample data.
// The orange bar window «افتح الطلبات»: the transfer rows, «تمام» → inventory_transfer_dismiss, «استلم» closes the window and opens the receive card.
// SHOTS=<dir> saves the screenshots shown to the owner.
const path=require('path'),assert=require('node:assert/strict');const {chromium}=require('./helpers/page-playwright.cjs');const {openRealHome}=require('./helpers/real-home.cjs');
const SHOTS=process.env.SHOTS;
(async()=>{
 const browser=await chromium.launch({executablePath:process.env.PW_CHROMIUM||undefined,args:['--no-sandbox']});
 try{
  for(const width of [390,1440]){
   const {page,ctx,errors}=await openRealHome(browser,{width,approvals:0,notif:'0',role:'super_admin'});
   await page.evaluate(()=>{
    const now=new Date().toISOString();window.__calls=[];
    const stores=[{id:'c',name:'المخزن الرئيسي',branch_id:null,central:true,mine:false,can_view:true,can_receive:true,can_request:true},
     {id:'n',name:'الفرع الرئيسي / مخزن التمريض',branch_id:'f1',central:false,mine:true,can_view:true,can_receive:true,can_request:true},
     {id:'z',name:'زمزم / مخزن الصيدلية',branch_id:'f2',central:false,mine:false,can_view:true,can_receive:true,can_request:true}];
    const L=[{id:'L1',item_id:'i1',name:'جوانتي لاتكس مقاس M',unit:'قطعة',kind:'supply',quantity:50,sent:50,lots:[]},
     {id:'L2',item_id:'i2',name:'محلول ملح 0.9% 500 مل',unit:'كيس',kind:'medicine',quantity:20,sent:20,lots:[{lot_number:'LT-2291',expiry:'2027-03-31',quantity:12},{lot_number:'LT-2340',expiry:'2027-08-31',quantity:8}]}];
    const list={me:'admin-1',stores,transfers:[
     {id:'t1',source_id:'c',destination_id:'n',from:'المخزن الرئيسي',to:'الفرع الرئيسي / مخزن التمريض',status:'in_transit',created_at:now,storekeeper_at:now,dispatched_at:now,by:'سارة',mine:false,cross_branch:false,lane:null,can_receive:true,note:'احتياج قسم الطوارئ للأسبوع',lines:L},
     {id:'t2',source_id:'c',destination_id:'n',from:'المخزن الرئيسي',to:'الفرع الرئيسي / مخزن التمريض',status:'pending',created_at:now,by:'منى',mine:true,cross_branch:false,lane:null,can_receive:false,lines:[{id:'L3',name:'شاش طبي',unit:'لفة',quantity:30,lots:[]}]},
     {id:'t3',source_id:'z',destination_id:'n',from:'زمزم / مخزن الصيدلية',to:'الفرع الرئيسي / مخزن التمريض',status:'received',created_at:now,storekeeper_at:now,manager_at:now,dispatched_at:now,received_at:now,by:'منى',mine:true,cross_branch:true,lane:null,can_receive:false,lines:[{id:'L4',name:'قطن طبي',unit:'لفة',quantity:4,sent:4,received:4,lots:[]}]},
     {id:'t4',source_id:'n',destination_id:'c',from:'الفرع الرئيسي / مخزن التمريض',to:'المخزن الرئيسي',status:'discrepancy',created_at:now,storekeeper_at:now,dispatched_at:now,received_at:now,by:'سارة',mine:false,cross_branch:false,lane:null,can_receive:false,lines:[{id:'L5',name:'سرنجة 5 مل',unit:'قطعة',quantity:100,sent:100,received:90,lots:[]}]}]};
    const stock=[{item_id:'i1',name:'جوانتي لاتكس مقاس M',sku:'SUP-0142',unit:'قطعة',kind:'supply',available:120,lots:[{lot_number:null,expiry:null,quantity:120}]},
     {item_id:'i2',name:'محلول ملح 0.9% 500 مل',sku:'MED-0007',unit:'كيس',kind:'medicine',available:64,lots:[{lot_number:'LT-2291',expiry:'2027-03-31',quantity:12},{lot_number:'LT-2340',expiry:'2027-08-31',quantity:52}]}];
    const snap={workspace_version:2,location_id:'n',me:'admin-1',can_manage:true,can_setup:false,can_request:true,can_receive:true,can_approve:false,items:[],lots:[],suppliers:[],requests:[],movements:[],alerts:[],imports:[],schedules:[],audit:[],counts:[],transfers:[],balances:[],staff:[],
     branches:[{id:'f1',name:'الفرع الرئيسي'}],locations:[{id:'c',name:'المخزن الرئيسي',can_view:true},{id:'n',name:'مخزن التمريض',branch_name:'الفرع الرئيسي',can_view:true}]};
    const old=window.__fake.rpc;
    window.__fake.rpc=(n,a)=>{window.__calls.push([n,a]);
     if(n==='inventory_transfers_list')return Promise.resolve({data:JSON.parse(JSON.stringify(list)),error:null});
     if(n==='inventory_transfer_stock')return Promise.resolve({data:stock,error:null});
     if(n==='inventory_workspace_snapshot'||n==='inventory_snapshot')return Promise.resolve({data:snap,error:null});
     if(n==='inventory_confirm_transfer'){list.transfers[0].status='received';list.transfers[0].can_receive=false;list.transfers[0].received_at=new Date().toISOString();return Promise.resolve({data:null,error:null});}
     if(n==='inventory_create_transfer')return Promise.resolve({data:'t9',error:null});
     return old(n,a);};
    /* «المخزن والجرد» opens inside «الحسابات» for this role (app.js switchTab('inventory') → openInventory + accounting) */
    const go=()=>document.querySelector('[data-goto="accounting"]').click();go();setTimeout(()=>{window.SSMPDRenderAccounting.openInventory();go();},800);
   });
   await page.waitForFunction(()=>/نظرة على المخزن/.test(document.body.innerText),null,{timeout:20000});
   await page.evaluate(()=>window.SSMPDRenderInventory.go('transfers'));
   await page.waitForSelector('[data-store-transfer] .stx',{timeout:20000});await page.waitForTimeout(500);
   assert.equal(await page.locator('script[src*="inventory-store-transfer.js"]').count(),1,'lazy-loaded once');
   const fits=async label=>{const s=await page.evaluate(()=>({w:innerWidth,d:document.documentElement.scrollWidth}));assert(s.d<=s.w+1,label+' wider than the screen '+JSON.stringify(s));};
   await fits('النقلات');const txt=await page.locator('[data-store-transfer]').innerText();assert(!/[٠-٩]/.test(txt),'English digits');assert.match(txt,/وصلك نقل من المخزن الرئيسي/);
   assert.equal(await page.locator('details.inv-old-transfers').count(),1,'the old table stays (folded)');
   await page.locator('[data-stx-receive="t1"]').scrollIntoViewIfNeeded();
   if(SHOTS)await page.screenshot({path:path.join(SHOTS,width+'-history-receive.png')});
   // one tap
   await page.click('[data-stx-receive="t1"] [data-stx-got-all]');await page.waitForFunction(()=>window.__calls.some(c=>c[0]==='inventory_confirm_transfer'));
   assert.deepEqual(await page.evaluate(()=>window.__calls.filter(c=>c[0]==='inventory_confirm_transfer').pop()[1]),{p_id:'t1',p_lines:null,p_note:''});
   await page.waitForFunction(()=>!document.querySelector('[data-stx-receive="t1"]'));
   // the one screen
   await page.click('[data-stx-new]');await page.waitForSelector('.stx-back [data-stx-q]');
   await page.fill('.stx-back [data-stx-q]','محلول');await page.click('.stx-back [data-stx-pick]');
   await page.fill('.stx-back [data-stx-qty="0"]','20');await page.press('.stx-back [data-stx-qty="0"]','Tab');
   assert.equal(await page.inputValue('.stx-back [data-stx-qty="0"]'),'20','typed quantity');
   assert.match(await page.locator('.stx-back [data-stx-row="0"] .stx-lot').innerText(),/LT-2291 · صلاحية 03\/2027 \(12\) \+ تشغيلة LT-2340 · صلاحية 08\/2027 \(8\)/);
   await page.fill('.stx-back [data-stx-q]','جوانتي');await page.click('.stx-back [data-stx-pick]');await page.fill('.stx-back [data-stx-qty="1"]','50');await page.press('.stx-back [data-stx-qty="1"]','Tab');
   await page.click('.stx-back [data-stx-plus="1"]');assert.equal(await page.inputValue('.stx-back [data-stx-qty="1"]'),'51');await page.click('.stx-back [data-stx-minus="1"]');
   await page.fill('.stx-back [data-stx-note]','احتياج قسم الطوارئ للأسبوع');
   await fits('نقل أصناف');assert(await page.locator('.stx-back [data-stx-x]').isVisible(),'✕ visible');
   if(SHOTS){await page.addStyleTag({content:'.toast,.ssmpd-toast,[class*="toast"]{display:none!important}'});await page.screenshot({path:path.join(SHOTS,width+'-transfer-form.png')});}
   await page.click('.stx-back [data-stx-send]');await page.waitForFunction(()=>window.__calls.some(c=>c[0]==='inventory_create_transfer'));
   assert.deepEqual(await page.evaluate(()=>window.__calls.filter(c=>c[0]==='inventory_create_transfer').pop()[1]),{p_source:'c',p_destination:'n',p_receiver:null,p_lines:[{item_id:'i2',quantity:20},{item_id:'i1',quantity:50}],p_note:'احتياج قسم الطوارئ للأسبوع'});
   assert.equal(await page.locator('.stx-back').count(),0,'closed after send');
   await page.click('[data-stx-new]');await page.waitForSelector('.stx-back [data-stx-x]');await page.click('.stx-back [data-stx-x]');assert.equal(await page.locator('.stx-back').count(),0,'✕ closes');
   // the orange bar «افتح الطلبات»: the three transfer rows (approval that sends at once, «وصلك نقل» → «استلم», «اتستلم بفرق» → «تمام»)
   await page.evaluate(()=>{const now=new Date().toISOString(),b={at:now,by:'سارة',mine:false,approve_blocked:null,amount:null};
    window.__inbox={visible:true,can_review:true,treasury:{configured:false},shifts:[],open_shifts:[],handovers:[],counts:{requests:3,total:3},requests:[
     {...b,source:'inv_transfer',kind:'storekeeper',lane:'storekeeper',id:'t5',from:'الفرع الرئيسي / مخزن الصيدلية',to:'الفرع الرئيسي / مخزن التمريض',items:'شاش × 5 لفة',other_signed:false,final:true,cross_branch:false,rpc:'inventory_review_transfer',action:'storekeeper',note_required:true},
     {...b,source:'inv_transfer_receive',kind:'receive',id:'t6',from:'المخزن الرئيسي',to:'الفرع الرئيسي / مخزن التمريض',items:'جوانتي × 50 قطعة، محلول ملح × 20 كيس',note_required:false,rpc:'inventory_confirm_transfer',action:'receive'},
     {...b,source:'inv_transfer_done',kind:'discrepancy',id:'t7',info:true,approve_only:true,from:'الفرع الرئيسي / مخزن التمريض',to:'زمزم / مخزن الصيدلية',items:'قطن × 3 من 5 لفة',reason:'كرتونة ناقصة',rpc:'inventory_transfer_dismiss',action:'seen'}]};
    const t6={id:'t6',source_id:'c',destination_id:'n',from:'المخزن الرئيسي',to:'الفرع الرئيسي / مخزن التمريض',status:'in_transit',created_at:now,storekeeper_at:now,dispatched_at:now,by:'سارة',mine:false,cross_branch:false,lane:null,can_receive:true,
     lines:[{id:'L6',item_id:'i1',name:'جوانتي لاتكس مقاس M',unit:'قطعة',kind:'supply',quantity:50,sent:50,lots:[]}]};
    const prev=window.__fake.rpc;window.__fake.rpc=(n,a)=>{
     if(n==='clinic_review_inbox')return Promise.resolve({data:window.__inbox,error:null});
     if(n==='inventory_transfers_list'){window.__calls.push([n,a]);return Promise.resolve({data:{me:'admin-1',stores:[],transfers:[JSON.parse(JSON.stringify(t6))]},error:null});}
     return prev(n,a);};});
   await page.evaluate(()=>window.SSMPDReviewInbox.load(true));await page.evaluate(()=>window.SSMPDApprovalsBanner.tick());
   const bar=page.locator('[data-apb-bar]');await bar.waitFor({timeout:15000});await bar.locator('[data-apb-open]').click();
   const win=page.locator('[data-apb-modal]');await win.waitFor();await page.waitForTimeout(300);
   const wt=await win.innerText();
   assert.match(wt,/موافقتك بتبعت الأصناف على طول/);assert.match(wt,/وصلك نقل من المخزن الرئيسي/);assert.match(wt,/اتستلم بفرق — الفرع الرئيسي \/ مخزن التمريض ← زمزم \/ مخزن الصيدلية/);
   assert.equal(await win.locator('[data-tri-xfer="recv"]').count(),1,'«استلم»');assert.equal(await win.locator('[data-tri-xfer="seen"]').count(),1,'«تمام»');
   await fits('الطلبات');
   if(SHOTS)await page.screenshot({path:path.join(SHOTS,width+'-inbox-rows.png')});
   await win.locator('[data-tri-xfer="seen"]').click();await page.waitForFunction(()=>window.__calls.some(c=>c[0]==='inventory_transfer_dismiss'));
   assert.deepEqual(await page.evaluate(()=>window.__calls.filter(c=>c[0]==='inventory_transfer_dismiss').pop()[1]),{p_id:'t7'});
   await page.waitForFunction(()=>!document.querySelector('[data-apb-modal] [data-tri-key="inv_transfer_done:t7"]'),null,{timeout:5000});
   // «استلم» from the same window → the receive card (lazy) → «✓ استلمت» → inventory_confirm_transfer
   await page.locator('[data-apb-modal] [data-tri-xfer="recv"]').click();
   const rc=page.locator('[data-stx-receive="t6"]');await rc.waitFor({timeout:15000});assert.equal(await page.locator('[data-apb-modal]').count(),0,'the orange window closed, the card is on top');assert.match(await rc.innerText(),/وصلك نقل من المخزن الرئيسي/);
   await rc.locator('[data-stx-got-all]').click();
   await page.waitForFunction(()=>window.__calls.some(c=>c[0]==='inventory_confirm_transfer'&&c[1]&&c[1].p_id==='t6'));
   assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[],'no page errors');
   await ctx.close();
  }
  console.log('PASS store transfer on the real index.html at 390/1440: lazy load from «التحويلات», one-tap receive, the orange window rows («تمام» / «استلم» → card on top), the one screen (typed quantity, −/+, FEFO lot line, send with no named receiver), ✕, fits the screen, English digits.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exit(1);});
