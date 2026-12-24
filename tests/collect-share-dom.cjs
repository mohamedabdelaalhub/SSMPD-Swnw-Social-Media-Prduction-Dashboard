// ci:fast
// reception-collect-share.js without a browser: the amount is the server's; an error opens no window · the executed invoice goes through the usual
// «حصّل» · several waiting services → «تنفيذ الكل» · the patient already paid his part · a package line · duplicate service asked once and sent with
// a new token · amounts are asked from the server before the full price is ever shown for an entity's visit. (Real screen: collect-share-ui.cjs.)
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
(async()=>{const dom=new JSDOM('<body></body>',{runScripts:'outside-only',url:'https://x.test/'}),w=dom.window,d=w.document,sleep=ms=>new Promise(r=>setTimeout(r,ms));Object.defineProperty(w,'crypto',{value:webcrypto});
 const acts=[],calls=[],toasts=[];let due=null,shares=null,can=true,add=null;w.SSMPDToast={show:(m,k)=>toasts.push([m,k])};w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};w.SSMPDRoles={rolesOf:()=>['reception']};
 w.SSMPDDb={client:{rpc:async(n,a)=>{calls.push([n,a]);if(n==='clinic_reception_execute_all_info')return {data:{can_execute:can}};if(n==='clinic_reception_order_add_letter')return add(a);if(a.p_action==='due')return due instanceof Error?{error:due}:{data:due};if(a.p_action==='shares')return shares?{data:{rows:[],visits:shares}}:{error:new Error('إجراء غير معروف')};return {data:{}};}}};
 const box=(title,body,ok)=>{const m=d.createElement('div');m.className='modal-backdrop rx-modal';m.innerHTML='<section class="modal"><header class="modal-head"><h3 id="rx-title">'+title+'</h3><button type="button" class="modal-close">×</button></header><form class="rx-form">'+body+'<p data-rx-status></p><footer><button type="submit">'+ok+'</button></footer></form></section>';m.querySelector('.modal-close').onclick=()=>m.remove();d.body.appendChild(m);return m;};
 const FORM='<label>المبلغ بالجنيه<input name="amount"></label><label>طريقة السداد<select name="method"><option value="">-</option><option value="cash">نقدي</option><option value="pos">فيزا</option><option value="instapay">إنستا</option></select></label><label>مرجع<input name="reference"></label><label>وردية<select name="shift_id"><option value="s1">s1</option></select></label><label>ملاحظة<input name="note"></label>';
 w.SSMPDReceptionModules={act:(a,id)=>{acts.push([a,id]);if(/^collect/.test(a))box('تسجيل تحصيل',(a==='collect'?'<label>م<select name="patient_id"><option value="p1">CS-1 — مريض تجربة</option></select></label>':'')+FORM,'حفظ');return true;}};
 for(const f of ['reception/arrival-collect','reception/reception-owed','reception/reception-got-money','reception/reception-collect-share'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 const mk=()=>({workspace:'w1',esc:x=>String(x),data:{workspace:{id:'w1',mode:'live'},visits:[{id:'v1',patient_id:'p1',appointment_id:'a1',status:'open',opened_by:'me',opened_at:new Date().toISOString()}],appointments:[{id:'a1',payer_kind:'contract',payer_mode:'letter'}],patients:[{id:'p1',credit:0}],invoices:[],payments:[],shifts:[],services:[{id:'s1',price:900}],
   orders:[{id:'o1',visit_id:'v1',status:'ordered',price:300,quantity:1,discount:0,snapshot:{name:'جلسة تجربة'}}]},
  modal:(t,b,save,done,o)=>{const m=box(t,b,(o&&o.ok)||'حفظ');m.querySelector('form').onsubmit=async e=>{e.preventDefault();const r=await save({},'k');m.remove();if(done)await done(r);};return m;}});
 const q=s=>d.querySelector('.rx-modal '+s),t=s=>q(s).textContent.replace(/\s+/g,' ').trim(),clear=()=>d.querySelectorAll('.rx-modal').forEach(m=>m.remove()),G=w.SSMPDGotMoney;
 const info=x=>({visit_id:'v1',patient_id:'p1',patient_name:'مريض تجربة',file_no:'CS-1',to_collect:60,paid:0,credit:0,invoice_ids:[],patient_total:60,payer_total:240,lines:[{order_id:'o1',name:'جلسة تجربة',status:'ordered',patient:60,payer:240,payer_mode:'letter'}],...x});
 // the handover list waits for the server's share: 60, never the full 300
 let c=mk();shares=[{visit_id:'v1',to_collect:60,waiting:60,payer:240,invoices:0,advance:60}];let went=0;G.beforeHandover(()=>went++,c);await sleep(30);assert.equal(G.owes(c,'v1').total,60);assert.doesNotMatch(d.body.textContent,/300/);d.querySelectorAll('[data-gm-open]').forEach(x=>x.remove());
 // a package line is nobody's money
 c=mk();c.data.orders[0].entitlement_id='e1';shares=[{visit_id:'v1',to_collect:0,waiting:0,payer:0}];await G.shares(c);assert.deepEqual([G.owes(c,'v1').total,G.onEntity(c,'v1')],[0,0]);
 // not an entity's visit: the usual window with the server's amount, and the payment names its visit; no answer: no window with a guess, and it says so
 c=mk();shares=null;due=info({to_collect:290,patient_total:300,payer_total:0,pays_now:{to_collect:290,waiting:300,invoices:0,payer:0,advance:290}});G.open('v1',c);await sleep(40);assert.equal(q('[data-cs-shares]'),null);assert.equal(q('[name=amount]').value,'290');assert.equal(q('[name=visit_id]').value,'v1');clear();
 c=mk();due=new Error('x');G.open('v1',c);await sleep(40);assert.equal(q('form'),null);assert.match(toasts.pop()[0],/المبلغ ما اتحمّلش/);
 // the card is painted again when the amount arrives: its new buttons still work, on the page and inside an open window (it closes first)
 {const presses=[];w.SSMPDReceptionLook={gmBlock:(x,v)=>'<div data-gm-host="'+v.id+'"><button data-rx-action="got_money" data-id="'+v.id+'">'+G.owes(x,v.id).total+'</button></div>'};
  const m=d.createElement('div');m.className='rx-modal';const card='<div data-gm-host="v1"><button data-rx-action="got_money" data-id="v1">old</button></div>';m.innerHTML=card;const pg=d.createElement('div');pg.innerHTML=card;d.body.append(pg,m);
  c=mk();c.act=(a,id)=>presses.push([a,id,!!d.querySelector('.rx-modal')]);shares=[{visit_id:'v1',to_collect:60,waiting:60,payer:240}];await G.shares(c);assert.equal(pg.textContent,'60');pg.querySelector('button').click();m.querySelector('button').click();
  assert.deepEqual(presses,[['got_money','v1',true],['got_money','v1',false]]);pg.remove();delete w.SSMPDReceptionLook;}
 // executed: the invoice's own «حصّل», laid out the same
 c=mk();c.data.invoices=[{id:'i1',visit_id:'v1',due:60}];due=info({invoice_ids:['i1'],lines:[{name:'جلسة تجربة',status:'completed',patient:60,payer:240,payer_mode:'coupon'}]});acts.length=0;G.open('v1',c);await sleep(40);assert.deepEqual(acts,[['collect-invoice','i1']]);assert.equal(t('#rx-title'),'تحصيل');assert.match(t('[data-cs-line]'),/بكوبون/);
 assert.equal(q('footer [type=submit]').textContent,'حصّل 60 ج.م');const am=q('[name=amount]');am.value='50';am.dispatchEvent(new w.Event('input',{bubbles:true}));assert.equal(q('footer [type=submit]').textContent,'حصّل 50 ج.م');
 for(const b of [...d.querySelectorAll('[data-cs-method]')]){b.click();assert.equal(q('[name=method]').value,b.getAttribute('data-cs-method'));assert.equal(q('[name=reference]').closest('label').hidden,b.getAttribute('data-cs-method')==='cash');}
 assert.ok(q('[data-cs-more] [name=note]'),'every field stays');assert.ok(q('[data-cs-more] [data-gm-note]'));q('.modal-close').click();assert.equal(d.querySelector('.rx-modal'),null);
 // «حصّل» after «وصل» goes to the same sheet
 due=null;await w.SSMPDArrivalCollect._t.collectNow(mk(),info());assert.ok(q('[data-cs-shares]'));clear();
 // paid already; two waiting services → «تنفيذ الكل» of the visit
 acts.length=0;due=info({to_collect:0,paid:60,lines:[{order_id:'o1',name:'أ',status:'ordered',patient:60,payer:240,payer_mode:'letter'},{order_id:'o2',name:'ب',status:'ordered',patient:0,payer:0,package:true}]});G.open('v1',mk());await sleep(40);
 assert.match(t('[data-cs-none]'),/المريض دفع اللي عليه/);assert.match(t('form'),/من الباكدج/);assert.match(t('[data-cs-paid]'),/60 ج\.م/);assert.equal(d.querySelectorAll('.rx-modal input,.rx-modal select').length,0);q('footer [type=submit]').click();await sleep(120);assert.deepEqual(acts,[['execute_all','v1']]);clear();
 // cannot execute: no «نفّذ»
 can=false;acts.length=0;G.open('v1',mk());await sleep(40);assert.equal(t('footer [type=submit]'),'تمام');q('footer [type=submit]').click();await sleep(80);assert.deepEqual(acts,[]);clear();
 // letter + the same service again: asked, then sent once more with a new token and the confirmation; «لأ» sends nothing
 const S=w.SSMPDCollectShare,tk=[];let yes=true;w.SSMPDDupService={ask:async()=>yes,BACK:'رجعت'};add=a=>{tk.push([a.p_token,a.p_order.confirm_duplicate]);if(!a.p_order.confirm_duplicate){const e=new Error('مكررة');e.hint='duplicate_service';return {error:e};}return {data:{id:'n1',patient_share:200}};};
 const root={_csLetter:()=>true},v={service_id:'s1',provider_id:'d1',quantity:'1',payer_doc_no:'L1',payer_proof_path:'p.jpg'};
 await S.saveLetter(root,mk(),'v1',v,'k1');assert.equal(tk.length,2);assert.deepEqual([tk[0][0],tk[1][1]],['k1',true]);assert.notEqual(tk[1][0],'k1');assert.match(toasts.pop()[0],/200/);
 yes=false;tk.length=0;await assert.rejects(()=>S.saveLetter(root,mk(),'v1',v,'k2'),/رجعت/);assert.equal(tk.length,1);await assert.rejects(()=>S.saveLetter(root,mk(),'v1',{...v,payer_proof_path:''},'k3'),/صورة الجواب/);assert.equal(S.saveLetter({_csLetter:()=>false},mk(),'v1',v,'k4'),null);
 console.log('PASS collect share DOM: fallbacks, server amount only, buttons alive after repaint, invoice «حصّل», «تنفيذ الكل», paid already, package, duplicate letter service');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
