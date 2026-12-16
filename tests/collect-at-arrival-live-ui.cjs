// «التحصيل عند الوصول» (20261205100000 + arrival-collect.js) — the real reception screen + the real server functions (PGlite), LIVE
// workspace, rules 9 / 10: RECEPTION «تسجيل حضور» through the screen command → «تحصيل عند الوصول» opens with the booked service →
// «هيدفع بعدين» refused without a reason, saved with one (server row, as reception) · «حصّل» opens «تسجيل تحصيل» for the patient with the
// amount (no «تنفيذ») · the old card «تحصيل» = money only · ✕ closes · CUSTOMER SERVICE «وصل» → no window.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{webcrypto,randomUUID}=require('crypto');
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls','reception_follow_ups']);
 const ws=await rpc('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date()),yday=new Date(Date.parse(day)-86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:ws,p_action:a,p_payload:p,p_token:t}),snapshot=()=>rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});
 await db.exec('reset role');
 await db.exec("alter table admins add column name text, add column email text;create table admin_extra_roles(admin_id uuid,role text);");
 await db.query("insert into admins(id,role,active,name) values($1,'customer_service',true,'سارة خدمة')",[id(4)]);
 await db.exec(fs.readFileSync('supabase/migrations/20261204090000_pay_before_after_service.sql','utf8'));await db.exec(fs.readFileSync('supabase/migrations/20261205100000_collect_at_arrival.sql','utf8'));
 await as(1);
 let s=await snapshot();const provider=s.providers[0].id,pat=s.patients[0].id,svc=s.services.find(x=>x.code==='CONSULT');
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book']});await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('member',{admin_id:id(4),capabilities:['view','book']});
 const ag=(await cmd('agreement',{provider_id:provider,service_code:'CONSULT',rate:20,from:yday,to:'2030-01-01',reference:'AG-PB'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await cmd('availability',{provider_id:provider,starts_at:day+'T04:00:00Z',ends_at:day+'T21:00:00Z'});
 const app=(await cmd('book',{patient_id:pat,provider_id:provider,service_id:svc.id,starts_at:day+'T08:00Z'})).id;const app2=(await cmd('book',{patient_id:pat,provider_id:provider,service_id:svc.id,starts_at:day+'T09:00Z'})).id;
 const price=+svc.price;
 const sql=async(q,p)=>{await db.exec('reset role');const r=(await db.query(q,p)).rows;return r;};
 // ── the screen, as RECEPTION ──
 const dom=new JSDOM('<main id="root"></main>',{url:'https://reception.test',runScripts:'outside-only'}),w=dom.window,errors=[];Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 let me=3;const roleOf={3:'reception',4:'customer_service'};
 w.SSMPDAuth={};Object.defineProperty(w.SSMPDAuth,'currentAdmin',{get:()=>({id:id(me),role:roleOf[me]})});
 w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>[roleOf[me]],hasRole:(a,r)=>r===roleOf[me],hasAnyRole:(a,l)=>l.indexOf(roleOf[me])>=0};
 const calls=[],wrap=p=>p.catch(e=>{const x=new Error(e.message);x.hint=e.hint;throw x;});
 const R=(n,a)=>{calls.push([n,a&&a.p_action]);if(n==='clinic_reception_finish_check')return Promise.resolve({missing:[]});return wrap(rpc(n,a));};
 w.SSMPDDb={receptionWorkspaces:()=>rpc('clinic_reception_workspaces'),receptionBootstrap:()=>rpc('clinic_reception_bootstrap'),receptionSnapshot:(p_workspace,p_from,p_to)=>rpc('clinic_reception_snapshot',{p_workspace,p_from,p_to}),receptionReport:(p_workspace,p_from,p_to)=>rpc('clinic_reception_report',{p_workspace,p_from,p_to}),
  receptionCommand:(p_workspace,p_action,p_payload,p_token)=>{calls.push(['cmd',p_action,JSON.parse(JSON.stringify(p_payload))]);return wrap(rpc('clinic_reception_command',{p_workspace,p_action,p_payload,p_token}));},
  client:{rpc:(n,a)=>R(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}))}};
 for(const f of ['reception/reception-minicards','reception/reception-controls','reception/reception-services','reception/reception-look','reception/reception-visit-supplies','reception/reception-owed','reception/arrival-collect','reception/reception-arrived-collect','reception/reception-workspace'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 let ctx=null;const P=w.SSMPDReceptionModules.panel;w.SSMPDReceptionModules.panel=(sec,c)=>{ctx=c;return P(sec,c);};
 const q=s=>w.document.querySelector(s),click=s=>{assert(q(s),'missing '+s);q(s).click();},
  wait=async(f,why)=>{for(let n=0;n<300;n++){if(f())return;await new Promise(r=>setTimeout(r,10));}throw Error('timeout '+(why||'')+': '+(q('.rx-modal')||w.document.body).textContent.slice(0,400));};
 const set=(sel,v)=>{const el=q(sel);assert(el,sel);el.value=v;el.dispatchEvent(new w.Event('input',{bubbles:true}));el.dispatchEvent(new w.Event('change',{bubbles:true}));};
 const start=async()=>{q('#root').innerHTML='';ctx=null;w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]')||q('[data-guide-skip]')||(ctx&&ctx.data),'render');if(q('[data-guide-skip]'))click('[data-guide-skip]');
  if(!(ctx&&ctx.data)){await wait(()=>q('[data-rx-section="operations"]'),'sections');click('[data-rx-section="operations"]');}await wait(()=>ctx&&ctx.data&&ctx.data.orders,'context');};

 // live workspace
 await sql("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await sql("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");await sql("update clinic_reception.workspaces set mode='live' where id=$1",[ws]);
 await as(3);await start();
 // 1) «تسجيل حضور» (the screen's command) → «تحصيل عند الوصول»
 await ctx.command('arrive',{id:app},randomUUID());await wait(()=>q('.rx-modal [data-ac="collect"]'),'تحصيل عند الوصول');
 assert.match(q('.rx-modal #rx-title').textContent,/تحصيل عند الوصول/);assert.ok(q('.rx-modal .modal-close'),'✕');
 assert.match(q('.rx-modal').textContent,new RegExp('المطلوب دلوقتي'+price.toLocaleString('en-US')));
 // «هيدفع بعدين» → refused without a reason, then saved (as reception)
 click('.rx-modal [data-ac="later"]');q('.rx-modal [type="submit"]').click();await new Promise(r=>setTimeout(r,60));
 assert(q('.rx-modal'),'not saved without a reason');assert.equal(+(await sql("select count(*) n from clinic_reception.arrival_pay_later"))[0].n,0);await as(3);
 q('.rx-modal [name="reason_code"][value="insurance_pending"]').checked=true;q('.rx-modal [type="submit"]').click();await wait(()=>!q('.rx-modal'),'pay later saved');
 const pl=(await sql("select reason_code,created_by from clinic_reception.arrival_pay_later"))[0];assert.equal(pl.reason_code,'insurance_pending');assert.equal(pl.created_by,id(3),'saved as reception');await as(3);
 // 2) «حصّل» → «تسجيل تحصيل» for the patient with the amount; nothing executed
 const visit=(await sql("select id from clinic_reception.visits where appointment_id=$1",[app]))[0].id;await as(3);await ctx.load();
 await w.SSMPDArrivalCollect.afterArrive({c:ctx,workspace:ws,visit_id:visit});await wait(()=>q('.rx-modal [data-ac="collect"]'));
 click('.rx-modal [data-ac="collect"]');await wait(()=>q('.rx-modal [data-ac-credit]'),'collect form');
 assert.equal(q('.rx-modal [name="patient_id"]').value,pat);assert.equal(+q('.rx-modal [name="amount"]').value,price);click('.rx-modal .modal-close');
 assert.equal(+(await sql("select count(*) n from clinic_reception.orders where visit_id=$1 and status='completed'",[visit]))[0].n,0,'nothing executed');await as(3);
 // 3) the old card «تحصيل» → money only
 assert.equal(await w.SSMPDArrivedCollect.run(app,()=>ctx),'credit');await wait(()=>q('.rx-modal [data-ac-credit]'));click('.rx-modal .modal-close');
 assert.equal(+(await sql("select count(*) n from clinic_reception.orders where visit_id=$1 and status='completed'",[visit]))[0].n,0,'still nothing executed');await as(3);
 // 4) ✕ on the arrival window → nothing saved
 await w.SSMPDArrivalCollect.afterArrive({c:ctx,workspace:ws,visit_id:visit});await wait(()=>q('.rx-modal [data-ac="collect"]'));click('.rx-modal .modal-close');assert(!q('.rx-modal'));
 // 5) CUSTOMER SERVICE «وصل» → no window
 await as(1);await cmd('member',{admin_id:id(4),capabilities:['view','book','execute']});me=4;await as(4);await start();
 await ctx.command('arrive',{id:app2},randomUUID());await new Promise(r=>setTimeout(r,300));assert(!q('.rx-modal [data-ac="collect"]'),'no arrival window for customer service');
 assert(!errors.length,errors.join('\n'));
 console.log('PASS collect at arrival (real server, reception + customer service, live): «تسجيل حضور» → «تحصيل عند الوصول»; «هيدفع بعدين» needs a reason (saved as reception); «حصّل» / old card «تحصيل» = money only (nothing executed); ✕; customer service: no window.');
 await db.close();
})().catch(e=>{console.error(e);process.exit(1);});
