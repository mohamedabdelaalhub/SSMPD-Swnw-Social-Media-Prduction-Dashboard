// ci:fast
// «اشترينا من برا» UI (20261202130000, help «pharmacy-buy») — the real reception screen + real reception server functions (PGlite), as a
// RECEPTION member with the execute capability, the workspace shown as LIVE (rules 9 / 10 / 12):
//   * «تنفيذ» window shows «🛒 اشترينا من برا (صيدلية)» (live only; a trial workspace gets no button);
//   * the purchase window closes with ✕ and with «إلغاء»; empty submit → the message, nothing sent;
//   * typing filters the store items (search by typing), picking one fills the unit + sale price; the receipt photo is uploaded to
//     '<uid>/…' and clinic_reception_pharmacy_buy gets {order_id, location_id, item_id, quantity, unit_cost, pharmacy, paid_from, receipt_path};
//   * the bought line (item, quantity) lands in the execute form and «تنفيذ» sends it in materials → the service is executed;
//   * a NEW item name → item_name + unit, «من غير فاتورة» needs a reason, payload no_receipt; the returned item gets an option + line;
//   * finance review section under «مصروفات الورديات»: approve / reject (reason) calls, «mine» has no buttons, report opens and ✕ closes.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{webcrypto,randomUUID}=require('crypto');
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls']);
 const ws=await rpc('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date()),yday=new Date(Date.parse(day)-86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:ws,p_action:a,p_payload:p,p_token:t}),snapshot=()=>rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});
 let s=await snapshot();const provider=s.providers[0].id,dept=s.providers[0].department,pat=s.patients[0].id;
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book']});await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 const gel=(await cmd('item',{code:'GELPH',name:'جل تبريد',unit:'عبوة',markup:0,track_expiry:false})).id,L1=(await cmd('location',{name:'فرعي مستلزمات تمريض'})).id;
 await db.exec('reset role');{const lot=(await db.query('insert into clinic_reception.lots(workspace_id,item_id,unit_cost) values($1,$2,10) returning id',[ws,gel])).rows[0].id;
  await db.query("insert into clinic_reception.movements(workspace_id,item_id,location_id,lot_id,kind,quantity,unit_cost,actor_id) values($1,$2,$3,$4,'receipt',5,10,$5)",[ws,gel,L1,lot,id(1)]);
  await db.query('update clinic_reception.items set sale_price=20 where id=$1',[gel]);}
 await as(1);await cmd('service',{code:'INJ',name:'حقنة عضل',department:dept,price:50,minutes:10,bom:[]});
 const ag=(await cmd('agreement',{provider_id:provider,service_code:'INJ',rate:0,from:yday,to:'2030-01-01',reference:'AG-INJ'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await cmd('availability',{provider_id:provider,starts_at:day+'T04:00:00Z',ends_at:day+'T21:00:00Z'});s=await snapshot();const inj=s.services.find(x=>x.code==='INJ').id;
 const v1=(await cmd('arrive',{id:(await cmd('book',{patient_id:pat,provider_id:provider,service_id:inj,starts_at:day+'T08:00Z'})).id})).id;
 const v2=(await cmd('arrive',{id:(await cmd('book',{patient_id:pat,provider_id:provider,service_id:inj,starts_at:day+'T09:00Z'})).id})).id;
 await as(3);
 const calls=[],buys=[],reviews=[],uploads=[];let buyReply=null,listReply=null;
 const dom=new JSDOM('<main id="root"></main><div id="fin"></div>',{url:'https://reception.test',runScripts:'outside-only'}),w=dom.window,errors=[];Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDAuth={currentAdmin:{id:id(3),role:'reception'}};w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};
 const wrap=p=>p.catch(e=>{const x=new Error(e.message);x.hint=e.hint;throw x;});
 const live=x=>{if(x&&x.workspace)x.workspace={...x.workspace,mode:'live'};return x;};
 w.SSMPDDb={receptionWorkspaces:()=>rpc('clinic_reception_workspaces'),receptionBootstrap:()=>rpc('clinic_reception_bootstrap'),receptionSnapshot:(p_workspace,p_from,p_to)=>rpc('clinic_reception_snapshot',{p_workspace,p_from,p_to}).then(live),receptionReport:(p_workspace,p_from,p_to)=>rpc('clinic_reception_report',{p_workspace,p_from,p_to}),
  receptionCommand:(p_workspace,p_action,p_payload,p_token)=>{calls.push([p_action,JSON.parse(JSON.stringify(p_payload))]);return wrap(rpc('clinic_reception_command',{p_workspace,p_action,p_payload,p_token}));},
  client:{rpc:(n,a)=>{if(n==='clinic_reception_pharmacy_buy'){buys.push(JSON.parse(JSON.stringify(a)));return Promise.resolve({data:buyReply(a),error:null});}
    if(n==='clinic_reception_pharmacy_review'){reviews.push(JSON.parse(JSON.stringify(a)));return Promise.resolve(a.p_action==='list'?{data:listReply,error:null}:a.p_action==='report'?{data:{month:day.slice(0,7),can_cost:true,total:27,rows:[{item:'ستيمولان امبول',temp:true,unit:'أمبول',times:3,quantity:4,total:27}]},error:null}:{data:{ok:true},error:null});}
    return rpc(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}));},
   auth:{getUser:()=>Promise.resolve({data:{user:{id:'uid-3'}}})},storage:{from:b=>({upload:(path,file)=>{uploads.push([b,path,file&&file.name]);return Promise.resolve({data:{path},error:null});}})}}};
 w.SSMPDFinanceControls={panel:(tab)=>'<p data-prior>'+tab+'</p>',act:()=>{},due:()=>0,ledger:()=>''};
 for(const f of ['reception/reception-controls','reception/reception-services','reception/reception-look','reception/reception-collect-once','reception/reception-execute-all','inventory/pharmacy-buy','reception/reception-workspace'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 let ctx=null;const P=w.SSMPDReceptionModules.panel;w.SSMPDReceptionModules.panel=(sec,c)=>{ctx=c;return P(sec,c);};
 const q=s=>w.document.querySelector(s),click=s=>{assert(q(s),'missing '+s);q(s).click();},tick=(n=20)=>new Promise(r=>setTimeout(r,n)),
  wait=async(f,why)=>{for(let n=0;n<300;n++){if(f())return;await tick(10);}throw Error('timeout '+(why||'')+': '+(q('.phb-modal')||q('.rx-modal')||w.document.body).textContent.slice(0,400));};
 const set=(sel,v)=>{const el=q(sel);assert(el,sel);el.value=v;el.dispatchEvent(new w.Event('input',{bubbles:true}));el.dispatchEvent(new w.Event('change',{bubbles:true}));};
 const pickFile=(name)=>{const inp=q('.phb-modal input[name="receipt"]');const f=new w.File(['x'],name,{type:'image/jpeg'});Object.defineProperty(inp,'files',{value:[f],configurable:true});};
 w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]'));if(q('[data-guide-skip]'))click('[data-guide-skip]');
 click('[data-rx-section="operations"]');await wait(()=>ctx&&ctx.data&&ctx.data.orders,'context');assert.equal(ctx.data.workspace.mode,'live');
 const o1=ctx.data.orders.find(o=>o.visit_id===v1),o2=ctx.data.orders.find(o=>o.visit_id===v2);
 // ---- the button inside «تنفيذ»
 ctx.act('execute',o1.id);await wait(()=>q('.rx-modal [data-phb-open]'),'button in the execute window');
 assert.match(q('.rx-modal [data-phb-open]').textContent,/اشترينا من برا \(صيدلية\)/);assert(!q('.rx-modal [data-phb-open]').hidden);
 // ✕ and «إلغاء» close the purchase window (the execute window stays)
 click('.rx-modal [data-phb-open]');assert(q('.phb-modal [role="dialog"]'),'window');click('.phb-modal [data-phb-close]');assert(!q('.phb-modal'),'✕ closes');assert(q('.rx-modal'),'execute window stays');
 click('.rx-modal [data-phb-open]');click('.phb-modal [data-phb-cancel]');assert(!q('.phb-modal'),'«إلغاء» closes');
 // validation
 click('.rx-modal [data-phb-open]');set('.phb-modal [name="item_q"]','');q('.phb-modal [data-phb-save]').click();await tick();
 assert.match(q('.phb-modal [data-phb-status]').textContent,/اكتب اسم الصنف/);assert.equal(buys.length,0,'nothing sent');
 // search by typing + pick
 set('.phb-modal [name="item_q"]','جل');await wait(()=>q('.phb-modal [data-phb-item]'),'suggestion');assert(!q('.phb-modal [data-phb-sug]').hidden);
 click('.phb-modal [data-phb-item="'+gel+'"]');assert.equal(q('.phb-modal [name="unit"]').value,'عبوة');assert.equal(q('.phb-modal [name="unit"]').readOnly,true);assert.match(q('.phb-modal [data-phb-sale]').textContent,/20/);
 set('.phb-modal [name="quantity"]','2');set('.phb-modal [name="unit_cost"]','10');set('.phb-modal [name="location_id"]',L1);set('.phb-modal [name="pharmacy"]','صيدلية الشفاء');set('.phb-modal [name="paid_from"]','drawer');
 assert.match(q('.phb-modal [data-phb-total]').textContent,/20/);
 q('.phb-modal [data-phb-save]').click();await tick();assert.match(q('.phb-modal [data-phb-status]').textContent,/صوّر فاتورة الصيدلية/);assert.equal(buys.length,0,'receipt required');
 pickFile('r.jpg');
 buyReply=a=>({purchase_id:randomUUID(),item_id:gel,location_id:L1,status:'posted',item_name:'جل تبريد',unit:'عبوة',quantity:2,sale_price:20,new_item:false});
 q('.phb-modal [data-phb-save]').click();await wait(()=>!q('.phb-modal'),'saved');
 assert.equal(buys.length,1);const b1=buys[0];assert.equal(b1.p_workspace,ws);assert(b1.p_token);
 assert.deepEqual({...b1.p_payload,receipt_path:undefined},{order_id:o1.id,location_id:L1,item_id:gel,quantity:2,unit_cost:10,pharmacy:'صيدلية الشفاء',paid_from:'drawer',note:'',receipt_path:undefined});
 assert.match(b1.p_payload.receipt_path,/^uid-3\//);assert.equal(uploads[0][0],'shift-expense-receipts');
 const line=[...w.document.querySelectorAll('.rx-modal [data-rx-lines] .rx-line-editor')].find(r=>r.querySelector('[data-field="item_id"]').value===gel);
 assert(line,'line added to the execute form');assert.equal(line.querySelector('[data-field="quantity"]').value,'2');assert.equal(q('.rx-modal [name="location_id"]').value,L1,'execute store = purchase store');
 // remove the empty default line, then «تنفيذ» consumes the bought item
 [...w.document.querySelectorAll('.rx-modal [data-rx-lines] .rx-line-editor')].filter(r=>!r.querySelector('[data-field="item_id"]').value||r!==line).forEach(r=>r.remove());
 set('.rx-modal [name="additional_confirmed"]','true');set('.rx-modal [name="material_note"]','اشتريناه من برا');q('.rx-modal [type="submit"]').click();await wait(()=>!q('.rx-modal'),'executed');
 const ex=calls.filter(c=>c[0]==='execute').pop()[1];assert.equal(ex.location_id,L1);assert.deepEqual(ex.materials.map(m=>[m.item_id,+m.quantity]),[[gel,2]]);
 await db.exec('reset role');assert.equal((await db.query('select status from clinic_reception.orders where id=$1',[o1.id])).rows[0].status,'completed');
 assert.equal(+(await db.query('select sum(quantity) n from clinic_reception.movements where item_id=$1 and location_id=$2',[gel,L1])).rows[0].n,3,'2 consumed');await as(3);
 // ---- a NEW item, «من غير فاتورة»
 const newId=randomUUID();ctx.act('execute',o2.id);await wait(()=>q('.rx-modal [data-phb-open]'),'button 2');click('.rx-modal [data-phb-open]');
 set('.phb-modal [name="item_q"]','ستيمولان امبول');await tick();assert.match(q('.phb-modal [data-phb-itemnote]').textContent,/صنف مؤقت/);assert.match(q('.phb-modal [data-phb-sug]').textContent,/مش في المخزن/);
 assert.equal(q('.phb-modal [name="unit"]').readOnly,false);set('.phb-modal [name="unit"]','أمبول');set('.phb-modal [name="quantity"]','1');set('.phb-modal [name="unit_cost"]','7');set('.phb-modal [name="location_id"]',L1);
 set('.phb-modal [name="pharmacy"]','صيدلية النور');set('.phb-modal [name="paid_from"]','employee');
 const nr=q('.phb-modal [name="no_receipt"]');nr.checked=true;nr.dispatchEvent(new w.Event('change',{bubbles:true}));assert(q('.phb-modal [data-phb-photo]').hidden,'photo hidden');
 q('.phb-modal [data-phb-save]').click();await tick();assert.match(q('.phb-modal [data-phb-status]').textContent,/ليه مفيش فاتورة/);assert.equal(buys.length,1);
 set('.phb-modal [name="note"]','الصيدلية مبتطلعش فواتير');
 buyReply=a=>({purchase_id:randomUUID(),item_id:newId,location_id:L1,status:'needs_approval',approval_reason:'من غير فاتورة',item_name:'ستيمولان امبول',unit:'أمبول',quantity:1,sale_price:7,new_item:true});
 q('.phb-modal [data-phb-save]').click();await wait(()=>!q('.phb-modal'),'saved 2');
 const b2=buys[1].p_payload;assert.equal(b2.item_name,'ستيمولان امبول');assert.equal(b2.unit,'أمبول');assert.equal(b2.no_receipt,true);assert.equal(b2.item_id,undefined);assert.equal(b2.receipt_path,undefined);assert.equal(b2.paid_from,'employee');
 assert.equal(uploads.length,1,'no upload without a receipt');
 const l2=[...w.document.querySelectorAll('.rx-modal [data-rx-lines] select[data-field="item_id"]')].find(x=>x.value===newId);assert(l2,'new item option + line');assert.match(l2.selectedOptions[0].textContent,/ستيمولان امبول/);
 assert(ctx.data.items.some(i=>i.id===newId),'context items updated');
 click('.rx-modal .modal-close');assert(!q('.rx-modal'));
 // trial workspace → no button
 {const fake=w.document.createElement('div');fake.innerHTML='<form><div data-rx-lines></div><button type="button" data-rx-add></button><footer></footer></form>';w.SSMPDPharmacyBuy.attach(fake,{workspace:ws,data:{workspace:{mode:'trial'}}},{id:o2.id});assert(!fake.querySelector('[data-phb-open]'),'no button in trial');}
 // ---- finance review section
 listReply={can_cost:true,can_fix:true,can_limit:true,limit:500,purchases:[
  {id:'p1',at:new Date().toISOString(),by:'مازن',mine:false,item:'ستيمولان امبول',inventory_item_id:'i1',temp:true,quantity:1,unit:'أمبول',unit_cost:7,total:7,pharmacy:'صيدلية النور',paid_from:'employee',status:'needs_approval',approval_reason:'من غير فاتورة',receipt:'no-receipt'},
  {id:'p2',at:new Date().toISOString(),by:'أنا',mine:true,item:'جل تبريد',inventory_item_id:'i2',temp:false,quantity:2,unit:'عبوة',unit_cost:10,total:20,pharmacy:'صيدلية الشفاء',paid_from:'drawer',status:'posted',receipt:'uid/r.jpg'}],temp_items:[{id:'i1',name:'ستيمولان امبول'}]};
 q('#fin').innerHTML=w.SSMPDFinanceControls.panel('shift-expenses',{},{});assert(q('#fin [data-prior]'),'the shift expenses panel is kept');
 assert.equal(w.SSMPDFinanceControls.panel('other',{},{}).indexOf('data-phb-review'),-1,'other tabs untouched');
 await wait(()=>q('#fin [data-phb-ok]'),'review list');assert.match(q('#fin .phb-review').textContent,/محتاج موافقة — من غير فاتورة/);
 assert.equal(w.document.querySelectorAll('#fin [data-phb-ok]').length,1,'own purchase has no approve button');assert(q('#fin [data-phb-fix="i1"]'),'fix temp item');
 click('#fin [data-phb-ok="p1"]');await wait(()=>reviews.some(r=>r.p_action==='approve'),'approve');assert.equal(reviews.find(r=>r.p_action==='approve').p_payload.id,'p1');
 await wait(()=>q('#fin [data-phb-no]'),'reload');w.prompt=()=>'سعر مبالغ فيه';click('#fin [data-phb-no="p1"]');await wait(()=>reviews.some(r=>r.p_action==='reject'),'reject');
 assert.deepEqual(reviews.find(r=>r.p_action==='reject').p_payload,{id:'p1',note:'سعر مبالغ فيه'});
 await wait(()=>q('#fin [data-phb-report]'),'reload 2');click('#fin [data-phb-report]');await wait(()=>q('#fin .phb-report table'),'report');assert.match(q('#fin .phb-report').textContent,/ستيمولان امبول/);
 click('#fin [data-phb-report-close]');assert(q('#fin [data-phb-reportbox]').hidden,'report ✕ closes');
 assert.deepEqual(errors,[]);await db.close();
 console.log('PASS pharmacy buy UI (reception member, live): button in «تنفيذ» (not in trial), window ✕ / «إلغاء», validation, search by typing, receipt upload to <uid>/…, RPC payload, line + store put into the execute form and executed (materials), new item + «من غير فاتورة» payload + option/line, finance review approve / reject / report ✕.');
})().catch(e=>{console.error(e);process.exit(1);});
