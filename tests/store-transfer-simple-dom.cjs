// ci:fast
// «نقل أصناف» (inventory-store-transfer.js, lazy) + the orange inbox rows (today-review-inbox.js) — mig 20261220110000, owner «موافق على التلاتة».
// (1) «النقلات»: tabs, the receive card «✓ استلمت» in one tap → inventory_confirm_transfer(p_lines null); «الكمية مختلفة» needs a reason, then
// sends the typed quantity per line; «وافق» / «ارفض» (reason required) → inventory_review_transfer with the row's lane. (2) the one screen: «من» /
// «إلى», item search by typing, the quantity typed (Arabic digits too) or −/+, the earliest-expiry lot line read-only, more than available →
// warning and «ابعت النقل» off, ✕ per line, «ابعت النقل» → inventory_create_transfer(p_receiver null), ✕ and Esc close (rule 10). (3) inbox:
// «وصلك نقل من …» → «استلم» opens the same card (no reason box, no «رفض»), «تم استلام النقل» → «تمام» → inventory_transfer_dismiss, the approval
// row says when it dispatches. English digits. Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const ST=fs.readFileSync(path.join(__dirname,'..','assets/js/inventory/inventory-store-transfer.js'),'utf8'),INBOX=fs.readFileSync(path.join(__dirname,'..','assets/js/today/today-review-inbox.js'),'utf8');
const tick=(ms)=>new Promise(r=>setTimeout(r,ms||30));const now=new Date().toISOString();
const A1='a1',A2='a2',B1='b1';
const STORES=[{id:'c',name:'المخزن الرئيسي',branch_id:null,rule_branch:'f1',central:true,mine:false,can_view:false,can_receive:false,can_request:false},
 {id:A1,name:'فرع 1 / مخزن أ1',branch_id:'f1',rule_branch:'f1',central:false,mine:false,can_view:false,can_receive:false,can_request:false},
 {id:A2,name:'فرع 1 / مخزن التمريض',branch_id:'f1',rule_branch:'f1',central:false,mine:true,can_view:true,can_receive:true,can_request:true},
 {id:B1,name:'فرع 2 / مخزن ب1',branch_id:'f2',rule_branch:'f2',central:false,mine:false,can_view:false,can_receive:false,can_request:false}];
const lines=[{id:'L1',item_id:'i1',name:'جوانتي',unit:'قطعة',kind:'supply',quantity:50,sent:50,received:null,lots:[]},
 {id:'L2',item_id:'i2',name:'محلول ملح',unit:'كيس',kind:'medicine',quantity:20,sent:20,received:null,lots:[{lot_number:'LT-2291',expiry:'2027-03-31',quantity:12},{lot_number:'LT-2340',expiry:'2027-08-31',quantity:8}]}];
function list(){return {me:'me',stores:STORES,transfers:[
 {id:'t1',source_id:'c',destination_id:A2,from:'المخزن الرئيسي',to:'فرع 1 / مخزن التمريض',status:'in_transit',created_at:now,dispatched_at:now,storekeeper_at:now,by:'سارة',mine:false,cross_branch:false,lane:null,can_receive:true,note:'احتياج الطوارئ',lines:JSON.parse(JSON.stringify(lines))},
 {id:'t2',source_id:A1,destination_id:A2,from:'فرع 1 / مخزن أ1',to:'فرع 1 / مخزن التمريض',status:'pending',created_at:now,by:'منى',mine:false,cross_branch:false,lane:'storekeeper',can_receive:false,lines:[{id:'L3',name:'شاش',unit:'لفة',quantity:5,lots:[]}]},
 {id:'t3',source_id:A1,destination_id:B1,from:'فرع 1 / مخزن أ1',to:'فرع 2 / مخزن ب1',status:'received',created_at:now,dispatched_at:now,received_at:now,storekeeper_at:now,manager_at:now,by:'منى',mine:true,cross_branch:true,lane:null,can_receive:false,lines:[{id:'L4',name:'قطن',unit:'لفة',quantity:3,sent:3,received:3,lots:[]}]}]};}
const STOCK=[{item_id:'i1',name:'جوانتي لاتكس',sku:'SUP-0142',unit:'قطعة',kind:'supply',available:120,lots:[{lot_number:null,expiry:null,quantity:120}]},
 {item_id:'i2',name:'محلول ملح 0.9%',sku:'MED-7',unit:'كيس',kind:'medicine',available:20,lots:[{lot_number:'LT-2291',expiry:'2027-03-31',quantity:12},{lot_number:'LT-2340',expiry:'2027-08-31',quantity:8}]}];
function page(html,extra){
 const dom=new JSDOM('<!doctype html><html><body>'+(html||'<div id="host"></div>')+'</body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[],toasts=[];
 w.SSMPDToast={show:(m,k)=>toasts.push([m,k]),error:m=>toasts.push([m,'error'])};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);const r=(extra&&extra(n,a));if(r)return Promise.resolve(r);
  if(n==='inventory_transfers_list')return Promise.resolve({data:list(),error:null});if(n==='inventory_transfer_stock')return Promise.resolve({data:STOCK,error:null});
  return Promise.resolve({data:null,error:null});}}};
 w.SSMPDLazy={css:()=>Promise.resolve(),script:()=>{if(!w.SSMPDStoreTransfer)w.eval(ST);return Promise.resolve();}};
 return {w,d:w.document,calls,toasts,last:n=>calls.filter(c=>c[0]===n).pop()};
}
const type=(t,el,v)=>{el.value=v;el.dispatchEvent(new t.w.Event('input',{bubbles:true}));};
const key=(t,k)=>t.d.dispatchEvent(new t.w.KeyboardEvent('keydown',{key:k,bubbles:true}));
(async()=>{
 // (1) «النقلات»
 let t=page();t.w.eval(ST);await t.w.SSMPDStoreTransfer.mount(t.d.getElementById('host'),{location:A2,name:'فرع 1 / مخزن التمريض'});await tick();
 const host=t.d.getElementById('host');assert.match(host.querySelector('h2').textContent,/النقلات — فرع 1 \/ مخزن التمريض/);assert(!/[٠-٩]/.test(host.textContent),'English digits');
 assert.deepEqual(t.last('inventory_transfers_list')[1],{p_location:A2});
 const rc=host.querySelector('[data-stx-receive="t1"]');assert(rc,'receive card');assert.match(rc.textContent,/وصلك نقل من المخزن الرئيسي/);assert.match(rc.textContent,/تشغيلة LT-2291 · صلاحية 03\/2027 \(12\) \+ تشغيلة LT-2340 · صلاحية 08\/2027 \(8\)/);
 assert.equal(host.querySelectorAll('[data-stx-card]').length,2,'all tab: t2, t3 (t1 is the receive card)');
 host.querySelector('[data-stx-tab="got"]').click();assert.deepEqual([...host.querySelectorAll('[data-stx-card]')].map(e=>e.getAttribute('data-stx-card')),['t3']);
 assert.match(host.querySelector('[data-stx-card="t3"] [data-stx-steps]').textContent,/طلب›مسؤول المخزن›المدير›اتبعت›استلمت/);
 host.querySelector('[data-stx-tab="wait"]').click();assert.deepEqual([...host.querySelectorAll('[data-stx-card]')].map(e=>e.getAttribute('data-stx-card')),['t2']);
 assert.match(host.querySelector('[data-stx-card="t2"]').textContent,/مستني موافقة مسؤول المخزن/);
 // one tap
 host.querySelector('[data-stx-receive="t1"] [data-stx-got-all]').click();await tick();
 assert.deepEqual(t.last('inventory_confirm_transfer')[1],{p_id:'t1',p_lines:null,p_note:''});assert.match(t.toasts.pop()[0],/اتسجّل الاستلام/);
 // «الكمية مختلفة»: reason required, then the typed quantity per line
 let c=host.querySelector('[data-stx-receive="t1"]');c.querySelector('[data-stx-diff]').click();
 assert(!c.querySelector('[data-stx-why]').closest('label').hidden,'reason shown');const got=c.querySelector('[data-stx-got="L1"]');assert(!got.closest('label').hidden);
 got.value='٣٠';c.querySelector('[data-stx-got-diff]').click();await tick();assert.match(c.querySelector('[data-stx-err]').textContent,/سبب الفرق/);
 const n0=t.calls.filter(x=>x[0]==='inventory_confirm_transfer').length;
 c.querySelector('[data-stx-why]').value='كرتونة ناقصة';c.querySelector('[data-stx-got-diff]').click();await tick();
 assert.equal(t.calls.filter(x=>x[0]==='inventory_confirm_transfer').length,n0+1);
 assert.deepEqual(t.last('inventory_confirm_transfer')[1],{p_id:'t1',p_lines:[{line_id:'L1',quantity:30},{line_id:'L2',quantity:20}],p_note:'كرتونة ناقصة'});
 c=host.querySelector('[data-stx-receive="t1"]');c.querySelector('[data-stx-diff]').click();c.querySelector('[data-stx-got="L1"]').value='60';c.querySelector('[data-stx-got-diff]').click();
 assert.match(c.querySelector('[data-stx-err]').textContent,/من صفر لحد الكمية المبعوتة/,'more than sent refused');c.querySelector('[data-stx-diff-back]').click();assert(c.querySelector('.stx-why').hidden);
 // approve / reject from a card (the row's lane)
 host.querySelector('[data-stx-tab="all"]').click();host.querySelector('[data-stx-ok="t2"]').click();
 let m=t.d.querySelector('.stx-back');assert.match(m.textContent,/الأصناف بتخرج من «فرع 1 \/ مخزن أ1» على طول/);m.querySelector('[data-stx-go]').click();await tick();
 assert.deepEqual(t.last('inventory_review_transfer')[1],{p_id:'t2',p_lane:'storekeeper',p_approve:true,p_note:''});assert(!t.d.querySelector('.stx-back'),'closed after approve');
 host.querySelector('[data-stx-no="t2"]').click();m=t.d.querySelector('.stx-back');m.querySelector('[data-stx-go]').click();assert.match(m.querySelector('[data-stx-err]').textContent,/سبب الرفض/);
 m.querySelector('[data-stx-note]').value='مش محتاجينه';m.querySelector('[data-stx-go]').click();await tick();
 assert.deepEqual(t.last('inventory_review_transfer')[1],{p_id:'t2',p_lane:'storekeeper',p_approve:false,p_note:'مش محتاجينه'});
 host.querySelector('[data-stx-ok="t2"]').click();t.d.querySelector('.stx-back [data-stx-x]').click();assert(!t.d.querySelector('.stx-back'),'✕ closes');
 // (2) the one screen
 host.querySelector('[data-stx-new]').click();await tick();m=t.d.querySelector('.stx-back');assert(m,'form open');assert.match(m.querySelector('.stx-head').textContent,/نقل أصناف/);
 assert.equal(m.querySelector('[data-stx-to]').value,A2,'إلى = my store');assert.equal(m.querySelector('[data-stx-from]').value,'c','من = the central store by default');
 assert.deepEqual(t.last('inventory_transfer_stock')[1],{p_source:'c'});assert.match(m.querySelector('[data-stx-ins]').textContent,/موافقة مسؤول مخزن «من» بس/);
 assert(m.querySelector('[data-stx-send]').disabled,'nothing to send yet');
 type(t,m.querySelector('[data-stx-q]'),'محلول');let picks=m.querySelectorAll('[data-stx-pick]');assert.equal(picks.length,1);assert.match(picks[0].textContent,/متاح 20 كيس/);picks[0].click();
 let row=m.querySelector('[data-stx-row="0"]');assert.match(row.textContent,/متاح في «من»: 20 كيس/);assert.match(row.textContent,/دواء/);
 const q=row.querySelector('[data-stx-qty="0"]');q.value='١٢';q.dispatchEvent(new t.w.Event('input'));q.dispatchEvent(new t.w.Event('change'));
 row=m.querySelector('[data-stx-row="0"]');assert.equal(row.querySelector('[data-stx-qty]').value,'12','typed quantity (Arabic digits → 12)');
 assert.match(row.querySelector('.stx-lot').textContent,/^تشغيلة LT-2291 · صلاحية 03\/2027 \(12\) — الأقرب انتهاءً أولاً$/);
 row.querySelector('[data-stx-plus]').click();row=m.querySelector('[data-stx-row="0"]');assert.equal(row.querySelector('[data-stx-qty]').value,'13');assert.match(row.querySelector('.stx-lot').textContent,/\(12\) \+ تشغيلة LT-2340 · صلاحية 08\/2027 \(1\)/);
 row.querySelector('[data-stx-minus]').click();assert.equal(m.querySelector('[data-stx-qty="0"]').value,'12');
 type(t,m.querySelector('[data-stx-q]'),'sup-01');m.querySelector('[data-stx-pick]').click();assert.equal(m.querySelectorAll('[data-stx-row]').length,2,'search by code');
 const q2=m.querySelector('[data-stx-qty="1"]');q2.value='500';q2.dispatchEvent(new t.w.Event('input'));q2.dispatchEvent(new t.w.Event('change'));
 assert.match(m.querySelector('[data-stx-row="1"]').textContent,/أكبر من المتاح/);assert(m.querySelector('[data-stx-send]').disabled,'over available → off');
 const q3=m.querySelector('[data-stx-qty="1"]');q3.value='50';q3.dispatchEvent(new t.w.Event('input'));assert(!m.querySelector('[data-stx-send]').disabled,'typing alone re-enables');
 q3.dispatchEvent(new t.w.Event('change'));
 m.querySelector('[data-stx-note]').value='احتياج الطوارئ';m.querySelector('[data-stx-send]').click();await tick();
 assert.deepEqual(t.last('inventory_create_transfer')[1],{p_source:'c',p_destination:A2,p_receiver:null,p_lines:[{item_id:'i2',quantity:12},{item_id:'i1',quantity:50}],p_note:'احتياج الطوارئ'});
 assert(!t.d.querySelector('.stx-back'),'closed after send');assert.match(t.toasts.pop()[0],/اتبعت طلب النقل/);
 // ✕ per line, cross-branch note, Esc
 await t.w.SSMPDStoreTransfer.open({from:B1,to:A2,item_id:'i1'});await tick();m=t.d.querySelector('.stx-back');
 assert.equal(m.querySelector('[data-stx-from]').value,B1);assert.equal(m.querySelectorAll('[data-stx-row]').length,1,'the chip item is added');assert.match(m.querySelector('[data-stx-ins]').textContent,/موافقة المدير \(شخصين مختلفين/);
 m.querySelector('[data-stx-rm="0"]').click();assert.equal(m.querySelectorAll('[data-stx-row]').length,0);assert(m.querySelector('[data-stx-send]').disabled);
 key(t,'Escape');assert(!t.d.querySelector('.stx-back'),'Esc closes');
 await t.w.SSMPDStoreTransfer.open({});await tick();t.d.querySelector('.stx-back [data-stx-x]').click();assert(!t.d.querySelector('.stx-back'),'✕ closes the form');
 // (3) inbox rows (narrow: a receiver who is not a finance reviewer)
 const b={at:now,by:'سارة',mine:false,approve_blocked:null,amount:null};
 const inbox={visible:true,narrow:true,can_review:false,shifts:[],open_shifts:[],handovers:[],counts:{requests:3,total:3},requests:[
  {...b,source:'inv_transfer_receive',kind:'receive',id:'t1',from:'المخزن الرئيسي',to:'فرع 1 / مخزن التمريض',items:'جوانتي × 50 قطعة، محلول ملح × 20 كيس',note_required:false,rpc:'inventory_confirm_transfer',action:'receive'},
  {...b,source:'inv_transfer_done',kind:'discrepancy',id:'t9',info:true,approve_only:true,from:'فرع 1 / مخزن أ1',to:'فرع 2 / مخزن ب1',items:'قطن × 3 من 5 لفة',reason:'كرتونة ناقصة',rpc:'inventory_transfer_dismiss',action:'seen'},
  {...b,source:'inv_transfer',kind:'storekeeper',lane:'storekeeper',id:'t2',from:'فرع 1 / مخزن أ1',to:'فرع 1 / مخزن التمريض',items:'شاش × 5 لفة',other_signed:false,final:true,cross_branch:false,rpc:'inventory_review_transfer',action:'storekeeper',note_required:true}]};
 t=page('<div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section>',
  (n,a)=>{if(n==='inventory_transfer_dismiss'||n==='inventory_confirm_transfer')inbox.requests=inbox.requests.filter(e=>e.id!==a.p_id);/* the server drops a decided row */
   return n==='clinic_review_inbox'?{data:JSON.parse(JSON.stringify(inbox)),error:null}:null;});
 t.w.SSMPDAuth={currentAdmin:{id:'r1',role:'page_manager'}};t.w.SSMPDRoles={rolesOf:a=>[a.role]};t.w.eval(INBOX);await tick(80);
 const fold=t.d.querySelector('[data-tri-fold-toggle]');if(fold&&fold.getAttribute('aria-expanded')==='false')fold.click();
 const g=t.d.querySelector('[data-tri-grp="requests"]');if(g&&g.getAttribute('aria-expanded')==='false')g.click();
 const it=k=>t.d.querySelector('[data-tri-item="'+k+'"]');
 const r1=it('inv_transfer_receive:t1');assert(r1,'«وصلك نقل» listed');assert.match(r1.textContent,/وصلك نقل من المخزن الرئيسي/);assert.match(r1.textContent,/جوانتي × 50 قطعة/);
 assert(!r1.querySelector('[data-tri-do]'),'no reason dialog / no «رفض» on a receive row');assert.equal(r1.querySelector('[data-tri-xfer="recv"]').textContent,'استلم');
 const r2=it('inv_transfer_done:t9');assert.match(r2.textContent,/اتستلم بفرق — فرع 1 \/ مخزن أ1 ← فرع 2 \/ مخزن ب1/);assert.match(r2.textContent,/قطن × 3 من 5 لفة/);assert(!r2.querySelector('[data-tri-do]'));
 const r3=it('inv_transfer:t2');assert.match(r3.textContent,/موافقتك بتبعت الأصناف على طول/);
 r3.querySelector('[data-tri-do="approve"]').click();assert.match(t.d.querySelector('.tri-modal').textContent,/تخرج الأصناف من مخزن «من» فورًا/);t.d.querySelector('.tri-modal [data-tri-x]').click();
 assert(!/[٠-٩]/.test(t.d.querySelector('[data-tri-grp-sec="requests"]').textContent),'English digits');
 r2.querySelector('[data-tri-xfer="seen"]').click();await tick();assert.deepEqual(t.last('inventory_transfer_dismiss')[1],{p_id:'t9'});assert(!it('inv_transfer_done:t9'),'«تمام» removes the row');
 it('inv_transfer_receive:t1').querySelector('[data-tri-xfer="recv"]').click();await tick(60);
 m=t.d.querySelector('.stx-back');assert(m,'the receive card opens from the inbox');assert.match(m.textContent,/استلام نقل/);assert(m.querySelector('[data-stx-x]'),'✕');
 m.querySelector('[data-stx-got-all]').click();await tick(60);
 assert.deepEqual(t.last('inventory_confirm_transfer')[1],{p_id:'t1',p_lines:null,p_note:''});assert(!t.d.querySelector('.stx-back'),'closed');assert(!it('inv_transfer_receive:t1'),'row gone after receiving');
 console.log('PASS store transfer DOM: «النقلات» tabs + step trail, one-tap receive, different quantity with reason, approve / reject by lane, the one screen (من / إلى, search by name or code, typed quantity incl. Arabic digits, −/+, FEFO lot line, over-available guard, ✕ per line, send with no named receiver), ✕ / Esc, inbox «وصلك نقل» → receive card, «تم استلام النقل» → «تمام», approval row text, English digits.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
