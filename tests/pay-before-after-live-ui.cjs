// «الدفع قبل أو بعد الخدمة» (20261204090000 + reception-owed.js) — the real reception screen + the real server functions (PGlite),
// rules 9 / 10 / 12:
//   * RECEPTION member: visit card «💵 دفع مقدّم» → the normal «تسجيل تحصيل» prefilled (patient + not-yet-executed services) → saved
//     as patient credit; «تنفيذ» from the screen → the credit is used by itself (due 0, allocation 'credit', no new receipt), doctor
//     fee unchanged; a later service with no credit left stays owed.
//   * LIVE workspace: «الباقي على المريض» → «الباقي يتأجل» (date + customer-service follower) → saved; ✕ closes.
//   * CUSTOMER SERVICE member (live): «مبالغ على المرضى» card → sheet (✕), search by typing, no «حصّل», «سجّل تواصل» → saved.
//   * RECEPTION (live): «حصّل» in the list opens the normal «تسجيل تحصيل» of that visit's invoice.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{webcrypto,randomUUID}=require('crypto');
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls','reception_follow_ups']);
 const ws=await rpc('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date()),yday=new Date(Date.parse(day)-86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:ws,p_action:a,p_payload:p,p_token:t}),snapshot=()=>rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});
 await db.exec('reset role');
 await db.exec("alter table admins add column name text, add column email text;create table admin_extra_roles(admin_id uuid,role text);");
 await db.query("insert into admins(id,role,active,name) values($1,'customer_service',true,'سارة خدمة')",[id(4)]);
 await db.exec(fs.readFileSync('supabase/migrations/20261204090000_pay_before_after_service.sql','utf8'));
 await as(1);
 let s=await snapshot();const provider=s.providers[0].id,pat=s.patients[0].id,svc=s.services.find(x=>x.code==='CONSULT');
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book']});await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('member',{admin_id:id(4),capabilities:['view','book']});
 const ag=(await cmd('agreement',{provider_id:provider,service_code:'CONSULT',rate:20,from:yday,to:'2030-01-01',reference:'AG-PB'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await cmd('availability',{provider_id:provider,starts_at:day+'T04:00:00Z',ends_at:day+'T21:00:00Z'});
 const app=(await cmd('book',{patient_id:pat,provider_id:provider,service_id:svc.id,starts_at:day+'T08:00Z'})).id;const visit=(await cmd('arrive',{id:app})).id;
 await cmd('order_add',{visit_id:visit,service_id:svc.id,provider_id:provider,quantity:1});
 const price=+svc.price;
 const sql=async(q,p)=>{await db.exec('reset role');const r=(await db.query(q,p)).rows;return r;};
 // ── the screen, as RECEPTION ──
 const dom=new JSDOM('<main id="root"></main>',{url:'https://reception.test',runScripts:'outside-only'}),w=dom.window,errors=[];Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 let me=3;const roleOf={3:'reception',4:'customer_service'};
 w.SSMPDAuth={};Object.defineProperty(w.SSMPDAuth,'currentAdmin',{get:()=>({id:id(me),role:roleOf[me]})});
 w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>[roleOf[me]],hasRole:(a,r)=>r===roleOf[me],hasAnyRole:(a,l)=>l.indexOf(roleOf[me])>=0};
 const calls=[],wrap=p=>p.catch(e=>{const x=new Error(e.message);x.hint=e.hint;throw x;});
 const R=(n,a)=>{calls.push([n,a&&a.p_action]);if(n==='clinic_reception_finish_check')return Promise.resolve({missing:[]});if(n==='clinic_reception_arrival')return snapshot().then(s=>require('./helpers/pays-now.cjs')(s)(a));return wrap(rpc(n,a));};
 w.SSMPDDb={receptionWorkspaces:()=>rpc('clinic_reception_workspaces'),receptionBootstrap:()=>rpc('clinic_reception_bootstrap'),receptionSnapshot:(p_workspace,p_from,p_to)=>rpc('clinic_reception_snapshot',{p_workspace,p_from,p_to}),receptionReport:(p_workspace,p_from,p_to)=>rpc('clinic_reception_report',{p_workspace,p_from,p_to}),
  receptionCommand:(p_workspace,p_action,p_payload,p_token)=>{calls.push(['cmd',p_action,JSON.parse(JSON.stringify(p_payload))]);return wrap(rpc('clinic_reception_command',{p_workspace,p_action,p_payload,p_token}));},
  client:{rpc:(n,a)=>R(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}))}};
 for(const f of ['reception/reception-minicards','reception/reception-controls','reception/reception-services','reception/reception-look','reception/reception-visit-supplies','reception/reception-owed','reception/reception-workspace'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 let ctx=null;const P=w.SSMPDReceptionModules.panel;w.SSMPDReceptionModules.panel=(sec,c)=>{ctx=c;return P(sec,c);};
 const q=s=>w.document.querySelector(s),click=s=>{assert(q(s),'missing '+s);q(s).click();},
  wait=async(f,why)=>{for(let n=0;n<300;n++){if(f())return;await new Promise(r=>setTimeout(r,10));}throw Error('timeout '+(why||'')+': '+(q('.rx-modal')||w.document.body).textContent.slice(0,400));};
 const set=(sel,v)=>{const el=q(sel);assert(el,sel);el.value=v;el.dispatchEvent(new w.Event('input',{bubbles:true}));el.dispatchEvent(new w.Event('change',{bubbles:true}));};
 const start=async()=>{q('#root').innerHTML='';ctx=null;w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]')||q('[data-guide-skip]')||(ctx&&ctx.data),'render');if(q('[data-guide-skip]'))click('[data-guide-skip]');
  if(!(ctx&&ctx.data)){await wait(()=>q('[data-rx-section="operations"]'),'sections');click('[data-rx-section="operations"]');}await wait(()=>ctx&&ctx.data&&ctx.data.orders,'context');};
 await as(3);await start();
 // 1) «💵 دفع مقدّم» on the open visit
 ctx.act('visit-detail',visit);await wait(()=>q('[data-rx-action="prepay"]'),'prepay button on the visit card');
 click('[data-rx-action="prepay"]');await wait(()=>q('.rx-modal [data-ow-prepay]'),'prepay window');
 assert.match(q('.rx-modal #rx-title').textContent,/دفع مقدّم/);assert.ok(q('.rx-modal .modal-close'),'✕');
 assert.equal(q('.rx-modal [name="patient_id"]').value,pat,'patient prefilled');assert.equal(+q('.rx-modal [name="amount"]').value,2*price,'both services not executed yet');
 set('.rx-modal [name="method"]','instapay');set('.rx-modal [name="reference"]','PB-PRE-1');
 q('.rx-modal [type="submit"]').click();await wait(()=>!q('.rx-modal'),'prepay saved');
 let cr=await sql("select -clinic_reception.balance($1,'2150','patient_id',$2::text) c",[ws,pat]);assert.equal(+cr[0].c,2*price,'credit = prepaid');
 // 2) «تنفيذ» from the screen → credit used by itself
 await as(3);const ord=(await sql("select id from clinic_reception.orders where visit_id=$1 and status='ordered' order by created_at",[visit])).map(r=>r.id);await as(3);
 const receipts0=+(await sql("select count(*) n from clinic_reception.payments where patient_id=$1",[pat]))[0].n;await as(3);
 for(const o of ord){await ctx.load();ctx.act('execute',o);await wait(()=>q('.rx-modal [type="submit"]'),'execute window');
  if(q('.rx-modal [name="additional_confirmed"]'))set('.rx-modal [name="additional_confirmed"]','false');q('.rx-modal [type="submit"]').click();await wait(()=>!q('.rx-modal'),'executed');}
 const inv=await sql("select i.id,clinic_reception.due(i.id) due,(select string_agg(source,',') from clinic_reception.allocations a where a.invoice_id=i.id) src from clinic_reception.invoices i where i.visit_id=$1 order by i.created_at",[visit]);
 assert.equal(inv.length,2);assert.deepEqual(inv.map(x=>+x.due),[0,0],'both covered by the prepaid credit');assert.deepEqual(inv.map(x=>x.src),['credit','credit']);
 assert.equal(+(await sql("select count(*) n from clinic_reception.payments where patient_id=$1",[pat]))[0].n,receipts0,'no new receipt');
 const fees=await sql("select doctor_fee from clinic_reception.orders where visit_id=$1 and status='completed'",[visit]);assert.deepEqual(fees.map(f=>+f.doctor_fee),[price*0.2,price*0.2],'doctor fee at execution, as before');
 assert.equal(+(await sql("select -clinic_reception.balance($1,'2150','patient_id',$2::text) c",[ws,pat]))[0].c,0);
 // 3) a later visit with no credit left → owed
 await as(1);const app2=(await cmd('book',{patient_id:pat,provider_id:provider,service_id:svc.id,starts_at:day+'T09:00Z'})).id;const visit2=(await cmd('arrive',{id:app2})).id;
 const o2=(await sql("select id from clinic_reception.orders where visit_id=$1",[visit2]))[0].id;await as(3);await cmd('execute',{id:o2});
 assert.equal(+(await sql("select clinic_reception.visit_owed($1) d",[visit2]))[0].d,price,'owed');
 // ── LIVE workspace ──
 await sql("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await sql("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");await sql("update clinic_reception.workspaces set mode='live' where id=$1",[ws]);
 await as(3);await start();
 // 4) after closing the visit, RECEPTION gets «تحصيل الفرق» (the normal visit «حصّل» with the difference; owner 2026-12-04), with
 //    «الباقي يتأجل» inside it → the defer window; ✕ closes without saving
 await w.SSMPDOwed.afterClose({c:ctx,workspace:ws,visit_id:visit2});await wait(()=>q('.rx-modal [data-ow-diff]'),'تحصيل الفرق');
 assert.match(q('.rx-modal #rx-title').textContent,/تحصيل الفرق/);assert.equal(+q('.rx-modal [name="amount"]').value,price,'the difference');assert.ok(q('.rx-modal .modal-close'),'✕');
 q('.rx-modal .modal-close').click();assert(!q('.rx-modal'),'✕ closes, nothing saved');assert.equal(+(await sql("select count(*) n from clinic_reception.owed_follow_ups"))[0].n,0);await as(3);
 await w.SSMPDOwed.afterClose({c:ctx,workspace:ws,visit_id:visit2});await wait(()=>q('.rx-modal [data-ow-later]'));
 click('.rx-modal [data-ow-later]');await wait(()=>q('.rx-modal [data-ow-defer]'),'الباقي يتأجل');
 assert.match(q('.rx-modal').textContent,/الباقي على المريض/);
 const fol=q('.rx-modal [name="follower_id"]');assert.deepEqual([...fol.options].map(o=>o.textContent),['اختار من خدمة العملاء','سارة خدمة'],'customer service only');
 set('.rx-modal [name="follower_id"]',id(4));set('.rx-modal [name="note"]','هيحوّل');q('.rx-modal [type="submit"]').click();await wait(()=>!q('.rx-modal'),'deferred');
 const fu=(await sql("select follower_id,amount,due_on,note from clinic_reception.owed_follow_ups where visit_id=$1",[visit2]))[0];assert.equal(fu.follower_id,id(4));assert.equal(+fu.amount,price);assert.equal(fu.note,'هيحوّل');
 // 5) CUSTOMER SERVICE: «مبالغ على المرضى»
 me=4;await as(4);await start();await wait(()=>q('[data-mini="owed"]')&&/1/.test(q('[data-mini="owed"]').textContent),'owed mini card');
 click('[data-mini="owed"]');await wait(()=>q('[data-rx-sheet="owed"] .ow-row'),'sheet');
 assert.equal(w.document.querySelectorAll('[data-rx-sheet="owed"] [data-ow="collect"]').length,0,'customer service does not collect');
 const qq=q('[data-rx-sheet="owed"] [data-ow-q]');qq.value='لا يوجد اسم كده';qq.dispatchEvent(new w.Event('input'));assert.equal(w.document.querySelectorAll('[data-rx-sheet="owed"] .ow-row').length,0);
 qq.value='';qq.dispatchEvent(new w.Event('input'));assert.equal(w.document.querySelectorAll('[data-rx-sheet="owed"] .ow-row').length,1);
 click('[data-rx-sheet="owed"] [data-ow="contact"]');await wait(()=>q('.rx-modal [name="outcome"]'),'contact window');assert.ok(q('.rx-modal .modal-close'),'✕');
 set('.rx-modal [name="note"]','آخر الأسبوع');q('.rx-modal [type="submit"]').click();await wait(()=>!q('.rx-modal'),'contact saved');
 const ev=await sql("select kind,outcome,actor_id from clinic_reception.owed_follow_up_events order by id");assert.deepEqual(ev.map(e=>e.kind),['deferred','contact']);assert.equal(ev[1].outcome,'promised');assert.equal(ev[1].actor_id,id(4),'saved as customer service');
 await as(4);click('[data-mini="owed"]');await wait(()=>q('[data-rx-sheet="owed"]'));click('[data-rx-sheet="owed"] [data-rx-sheet-close]');assert(!q('[data-rx-sheet="owed"]'),'✕ closes the sheet');
 // 6) RECEPTION (live): «حصّل» in the list → the normal «تسجيل تحصيل» of that invoice
 me=3;await as(3);await start();await wait(()=>q('[data-mini="owed"]'));click('[data-mini="owed"]');await wait(()=>q('[data-rx-sheet="owed"] [data-ow="collect"]'),'«حصّل» for reception');
 click('[data-rx-sheet="owed"] [data-ow="collect"]');await wait(()=>q('.rx-modal [name="amount"]'),'collect window');
 assert.equal(+q('.rx-modal [name="amount"]').value,price,'amount = what is owed');assert.match(q('.rx-modal').textContent,/تسجيل تحصيل/);click('.rx-modal .modal-close');assert(!q('.rx-modal'));
 assert(!errors.length,errors.join('\n'));
 console.log('PASS pay before/after service (real server, reception + customer service, live): «دفع مقدّم» → credit → «تنفيذ» uses it by itself (no new receipt, doctor fee as before); «الباقي يتأجل» saved; «مبالغ على المرضى» search / «سجّل تواصل» / ✕; «حصّل» for reception only.');
 await db.close();
})().catch(e=>{console.error(e);process.exit(1);});
