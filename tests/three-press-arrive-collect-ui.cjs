// ci:fast
// Three-press visit, phase 1 (owner 2026-12-18 «موافق», mockup docs/ui-references/mockups/three-press-visit.html p1 + p2):
// the REAL reception screen + the REAL today board (today-operations.js) + the real server functions (PGlite), LIVE workspace, rules 9 / 10 / 11:
//   RECEPTION: booked card → state chip «محجوز» / «مؤكد», ONE main button «وصل وحصّل», the old «وصل» + the rest under «خيارات أخرى ▾»;
//   «وصل وحصّل» → 'arrive' (the board's command) → ONE window «وصل وحصّل — ملف …» (the normal «تسجيل تحصيل» form: lines, «المطلوب الآن»,
//   method buttons, «✓ وصل وحصّل X») → the real 'collect' (patient credit, nothing executed) → the card «حضر ودفع · ينتظر الطبيب»;
//   «وصل — سيدفع لاحقاً (مع ذكر السبب)» → refused without a reason → the real 'pay_later' as reception; ✕ / «رجوع» / Esc close (nothing saved);
//   «خلص» chip on a finished visit. CUSTOMER SERVICE: no «وصل وحصّل» (it could not collect) — «وصل» stays the main button.
// The journey board's own 'arrive' (clinic_reception_journey_command) is not in this PGlite harness: it is answered here by the reception
// screen's 'arrive' (clinic_reception_command) — the same visit + queue row; the journey command itself is unchanged by this PR.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{webcrypto,randomUUID}=require('crypto');
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls','reception_follow_ups']);
 const ws=await rpc('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date()),yday=new Date(Date.parse(day)-86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:ws,p_action:a,p_payload:p,p_token:t}),snapshot=()=>rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});
 await db.exec('reset role');
 await db.exec("alter table admins add column name text, add column email text;create table admin_extra_roles(admin_id uuid,role text);");
 await db.query("insert into admins(id,role,active,name) values($1,'customer_service',true,'خدمة عملاء (1)')",[id(4)]);
 await db.exec(fs.readFileSync('supabase/migrations/20261204090000_pay_before_after_service.sql','utf8'));await db.exec(fs.readFileSync('supabase/migrations/20261205100000_collect_at_arrival.sql','utf8'));
 await db.exec("alter table clinic_reception.appointments add column if not exists confirmed_at timestamptz");
 await as(1);
 let s=await snapshot();const provider=s.providers[0].id,pat=s.patients[0].id,svc=s.services.find(x=>x.code==='CONSULT');
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book']});await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('member',{admin_id:id(4),capabilities:['view','book']});
 const ag=(await cmd('agreement',{provider_id:provider,service_code:'CONSULT',rate:20,from:yday,to:'2030-01-01',reference:'AG-3P'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await cmd('availability',{provider_id:provider,starts_at:day+'T04:00:00Z',ends_at:day+'T21:00:00Z'});
 const pat2=(await cmd('patient',{name:'مريض تجريبي (2)',file_no:'P-2026-000202',phone:'0100'})).id,pat3=(await cmd('patient',{name:'مريض تجريبي (3)',file_no:'P-2026-000203',phone:'0101'})).id;
 const register=(await cmd('register',{name:'خزينة الاستقبال',direction:'both'})).id;
 const app=(await cmd('book',{patient_id:pat,provider_id:provider,service_id:svc.id,starts_at:day+'T08:00Z'})).id,app2=(await cmd('book',{patient_id:pat2,provider_id:provider,service_id:svc.id,starts_at:day+'T09:00Z'})).id,
  app3=(await cmd('book',{patient_id:pat3,provider_id:provider,service_id:svc.id,starts_at:day+'T10:00Z'})).id;
 const price=+svc.price;
 const sql=async(q,p)=>{await db.exec('reset role');const r=(await db.query(q,p)).rows;return r;};
 await sql("update clinic_reception.appointments set confirmed_at=now() where id=$1",[app2]);
 await sql("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await sql("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");await sql("update clinic_reception.workspaces set mode='live' where id=$1",[ws]);
 await as(3);await cmd('shift_open',{register_id:register});
 // ── the screen ──
 const dom=new JSDOM('<main id="root"></main><div id="board"></div>',{url:'https://reception.test',runScripts:'outside-only'}),w=dom.window,errors=[];Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 let me=3;const roleOf={3:'reception',4:'customer_service'};
 w.SSMPDAuth={};Object.defineProperty(w.SSMPDAuth,'currentAdmin',{get:()=>({id:id(me),role:roleOf[me]})});
 w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>[roleOf[me]],hasRole:(a,r)=>r===roleOf[me],hasAnyRole:(a,l)=>l.indexOf(roleOf[me])>=0};
 const calls=[],wrap=p=>p.catch(e=>{const x=new Error(e.message);x.hint=e.hint;throw x;});
 const QS={booked:'expected',arrived:'waiting',completed:'completed',cancelled:'cancelled',no_show:'no_show'};let finished=null;
 const journey=async()=>{const x=await snapshot();return {day,settings:{max_wait_minutes:20},can_view_finance:true,doctor_sessions:[],help_requests:[],events:[],outbox:[],
  appointments:x.appointments.map(a=>{const v=(x.visits||[]).find(v=>v.appointment_id===a.id);const q=a.id===finished?'completed':QS[a.status]||'expected';
   return {id:a.id,patient_id:a.patient_id,patient_name:'مريض تجريبي',file_no:'P-2026-0002'+String(x.appointments.indexOf(a)+1).padStart(2,'0'),provider_id:a.provider_id,provider_name:'د. تجريبي',service_name:'كشف',starts_at:a.starts_at,queue_status:q,visit_id:v?v.id:null,priority:0,wait_minutes:0,can_view_finance:true,patient_due:0,patient_payable_total:0,due_invoices:[]};})};};
 const R=(n,a)=>{calls.push([n,a&&a.p_action,a&&a.p_payload]);if(n==='clinic_reception_finish_check')return Promise.resolve({missing:[]});
  if(n==='clinic_reception_journey_hub_snapshot')return journey();
  if(n==='clinic_reception_journey_command'){if(a.p_action!=='arrive')return Promise.reject(new Error('unexpected journey command '+a.p_action));return wrap(cmd('arrive',{id:a.p_payload.appointment_id},a.p_token));}
  return wrap(rpc(n,a));};
 w.SSMPDDb={receptionWorkspaces:()=>rpc('clinic_reception_workspaces'),receptionBootstrap:()=>rpc('clinic_reception_bootstrap'),receptionSnapshot:(p_workspace,p_from,p_to)=>rpc('clinic_reception_snapshot',{p_workspace,p_from,p_to}),receptionReport:(p_workspace,p_from,p_to)=>rpc('clinic_reception_report',{p_workspace,p_from,p_to}),
  receptionCommand:(p_workspace,p_action,p_payload,p_token)=>{calls.push(['cmd',p_action,JSON.parse(JSON.stringify(p_payload))]);return wrap(rpc('clinic_reception_command',{p_workspace,p_action,p_payload,p_token}));},
  client:{rpc:(n,a)=>R(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}))}};
 w.SSMPDMoney={format:(n,o)=>{const v=(+n||0).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});return o&&o.unit?v+' '+o.unit:v;}};
 for(const f of ['reception/reception-minicards','reception/reception-controls','reception/reception-services','reception/reception-look','reception/reception-visit-supplies','reception/reception-owed','reception/arrival-collect','reception/reception-arrived-collect','reception/reception-workspace','today/today-operations'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 let ctx=null;const P=w.SSMPDReceptionModules.panel;w.SSMPDReceptionModules.panel=(sec,c)=>{if(sec!=='journey')ctx=c;return P(sec,c);};
 const q=s=>w.document.querySelector(s),qa=s=>[...w.document.querySelectorAll(s)],click=s=>{assert(q(s),'missing '+s);q(s).click();},sleep=ms=>new Promise(r=>setTimeout(r,ms)),
  wait=async(f,why,more)=>{for(let n=0;n<400;n++){if(f())return;await sleep(10);}throw Error('timeout '+(why||'')+': '+(more?more():(q('.rx-modal')||w.document.body).textContent.slice(0,400)));};
 const start=async()=>{q('#root').innerHTML='';ctx=null;w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]')||q('[data-guide-skip]')||(ctx&&ctx.data),'render');if(q('[data-guide-skip]'))click('[data-guide-skip]');
  await wait(()=>(ctx&&ctx.data)||q('[data-rx-section="operations"]'),'sections');if(!(ctx&&ctx.data))click('[data-rx-section="operations"]');await wait(()=>ctx&&ctx.data&&ctx.data.orders,'context');};
 let bctx=null;const board=async()=>{const b=q('#board');bctx=Object.create(ctx);bctx.host=b;b.innerHTML=w.SSMPDReceptionModules.panel('journey',bctx);await wait(()=>b.querySelector('.journey-card'),'board');return b;};
 const card=id=>q('#board .journey-card[data-appointment="'+id+'"]');
 const open=async id=>{const c=card(id);if(c.querySelector('.journey-card-detail').hidden){c.querySelector('[data-journey-open]').click();await wait(()=>!card(id).querySelector('.journey-card-detail').hidden,'open card');}return card(id);};

 // ── RECEPTION, live ──
 await as(3);await start();await board();
 let c1=await open(app);
 assert.equal(c1.querySelector('[data-journey-state]').textContent,'محجوز','booked chip');
 const mains=[...c1.querySelectorAll('.journey-card-actions > .btn')];assert.equal(mains.length,1,'one main button');assert.equal(mains[0].dataset.journeyAction,'arrive_collect');assert.equal(mains[0].textContent,'وصل وحصّل');
 const more=c1.querySelector('details.journey-more-text');assert(more,'«خيارات أخرى» disclosure');assert.equal(more.open,false,'hidden behind the toggle');assert.match(more.querySelector('summary').textContent,/^خيارات أخرى/);
 for(const a of ['arrive','on_the_way','no_show','qr','account'])assert(more.querySelector('[data-journey-action="'+a+'"]'),'kept under «خيارات أخرى»: '+a);
 assert.equal(more.querySelector('[data-journey-action="arrive"]').textContent,'وصل');
 more.querySelector('summary').click();assert.equal(more.open,true,'the toggle opens');more.querySelector('summary').click();
 c1=await open(app2);assert.equal(card(app2).querySelector('[data-journey-state]').textContent,'مؤكد','confirmed chip');

 // 1) «وصل وحصّل» → arrive → ONE window → the real collect
 card(app).querySelector('[data-journey-action="arrive_collect"]').click();
 await wait(()=>q('.rx-modal[data-ac-merged]'),'وصل وحصّل window');
 assert.equal(calls.filter(c=>c[0]==='clinic_reception_journey_command'&&c[1]==='arrive').length,1,'arrive once, no extra confirm');
 const visit=(await sql("select id from clinic_reception.visits where appointment_id=$1",[app]))[0].id;await as(3);
 let m=q('.rx-modal');assert.match(m.querySelector('#rx-title').textContent,/^وصل وحصّل — ملف /);assert(m.querySelector('.modal-close'),'✕');
 assert.match(m.querySelector('[data-ac-merged-sum]').textContent,new RegExp('المطلوب الآن'+price.toLocaleString('en-US',{minimumFractionDigits:2})+' ج.م'));
 assert.deepEqual([...m.querySelectorAll('[data-ac-method]')].map(b=>b.textContent),['نقدي','فيزا','إنستا باي','محفظة']);
 m.querySelector('[data-ac-method="pos"]').click();assert.equal(m.querySelector('[name="method"]').value,'pos');assert.equal(m.querySelector('[data-ac-method="pos"]').getAttribute('aria-pressed'),'true');
 m.querySelector('[data-ac-method="cash"]').click();assert.equal(m.querySelector('[name="method"]').value,'cash');
 assert.equal(+m.querySelector('[name="amount"]').value,price);assert.equal(m.querySelector('footer [type="submit"]').textContent,'✓ وصل وحصّل '+price.toLocaleString('en-US',{minimumFractionDigits:2})+' ج.م');
 assert.equal(m.querySelector('[data-rx-cancel]').textContent,'رجوع');assert.equal(m.querySelector('[data-ac-merged-act="later"]').textContent,'وصل — سيدفع لاحقاً (مع ذكر السبب)');
 assert(/يُسجَّل حضور المريض ويُصدر إيصال باسمه الآن/.test(m.textContent),'formal note');
 const shiftSel=m.querySelector('[name="shift_id"]');if(shiftSel&&!shiftSel.value){const o=[...shiftSel.options].find(o=>o.value);assert(o,'open shift offered');shiftSel.value=o.value;}
 if(!m.querySelector('[name="reference"]').value)m.querySelector('[name="reference"]').value='RC-TEST-0001';
 // this PGlite harness has only the early posting function (it refuses every live posting: «الربط المالي الفعلي لم يعتمد بعد», lifted by later
 // migrations on the real server) → the server takes this one payment in its trial mode; the screen stays the live one.
 await sql("update clinic_reception.workspaces set mode='trial' where id=$1",[ws]);await as(3);
 const nCollect=calls.filter(c=>c[0]==='cmd'&&c[1]==='collect').length;
 m.querySelector('footer [type="submit"]').click();await wait(()=>!q('.rx-modal[data-ac-merged]'),'collected',()=>[...m.querySelectorAll('[data-rx-status],input,select')].map(x=>(x.name||'st')+'='+(x.value||x.textContent)+(x.validity&&!x.validity.valid?'!INVALID':'')).join(' | '));
 const sent=calls.filter(c=>c[0]==='cmd'&&c[1]==='collect');assert.equal(sent.length,nCollect+1,'the existing collect command, once');
 const pay=sent.pop()[2];assert.equal(pay.patient_id,pat);assert.equal(+pay.amount,price);assert.equal(pay.method,'cash');assert.equal(pay.invoice_id,undefined,'credit, no invoice');
 assert.equal(pay.reason_code,undefined,'the reason fields are not sent with the money');
 await sql("update clinic_reception.workspaces set mode='live' where id=$1",[ws]);
 const paid=await sql("select amount,method,created_by from clinic_reception.payments where patient_id=$1 order by created_at desc limit 1",[pat]);assert.equal(+paid[0].amount,price);assert.equal(paid[0].created_by,id(3),'saved as reception');
 assert.equal(+(await sql("select count(*) n from clinic_reception.orders where visit_id=$1 and status='completed'",[visit]))[0].n,0,'nothing executed');await as(3);
 // the card: «حضر ودفع · ينتظر الطبيب»
 await start();await board();await open(app);w.SSMPDArrivalCollect.state.boardAt=0;w.SSMPDArrivalCollect.decorateBoard(q('#board [data-journey-root]'),bctx);
 await wait(()=>card(app).querySelector('[data-ac-state="paid"]'),'paid chip');assert.equal(card(app).querySelector('[data-ac-state="paid"]').textContent,'حضر ودفع · ينتظر الطبيب');
 assert(!card(app).querySelector('[data-journey-action="arrive_collect"]'),'no «وصل وحصّل» after arrival');
 for(const x of qa('.rx-modal'))x.remove();

 // 2) «وصل — سيدفع لاحقاً (مع ذكر السبب)» → mandatory reason → the real pay_later
 await open(app2);card(app2).querySelector('[data-journey-action="arrive_collect"]').click();await wait(()=>q('.rx-modal[data-ac-merged]'),'window 2');m=q('.rx-modal');
 const visit2=(await sql("select id from clinic_reception.visits where appointment_id=$1",[app2]))[0].id;await as(3);
 assert.equal(m.querySelector('[data-ac-reason]').hidden,true);m.querySelector('[data-ac-merged-act="later"]').click();assert.equal(m.querySelector('[data-ac-reason]').hidden,false);
 assert.equal(m.getAttribute('data-ac-mode'),'later');
 m.querySelector('[data-ac-merged-act="later-save"]').click();await sleep(60);assert(q('.rx-modal[data-ac-merged]'),'not saved without a reason');assert.match(m.querySelector('[data-rx-status]').textContent,/اختر سبب/);
 assert.equal(+(await sql("select count(*) n from clinic_reception.arrival_pay_later where visit_id=$1",[visit2]))[0].n,0);await as(3);
 m.querySelector('[name="reason_code"][value="other"]').checked=true;m.querySelector('[data-ac-merged-act="later-save"]').click();await sleep(60);assert.match(m.querySelector('[data-rx-status]').textContent,/اكتب السبب/);
 m.querySelector('[name="reason_text"]').value='سيحوّل المبلغ بعد الكشف';m.querySelector('[data-ac-merged-act="later-save"]').click();await wait(()=>!q('.rx-modal[data-ac-merged]'),'pay later saved');
 const pl=(await sql("select reason_code,reason_text,created_by from clinic_reception.arrival_pay_later where visit_id=$1",[visit2]))[0];assert.equal(pl.reason_code,'other');assert.equal(pl.reason_text,'سيحوّل المبلغ بعد الكشف');assert.equal(pl.created_by,id(3),'saved as reception');await as(3);

 // 3) ✕ / «رجوع» / Esc close the window; nothing saved
 const nPay=+(await sql("select count(*) n from clinic_reception.payments"))[0].n;await as(3);
 for(const how of ['x','back','esc']){await w.SSMPDArrivalCollect.afterArrive({c:ctx,workspace:ws,visit_id:visit2,merged:true});await wait(()=>q('.rx-modal[data-ac-merged]'),'window '+how);m=q('.rx-modal');
  if(how==='x')m.querySelector('.modal-close').click();else if(how==='back')m.querySelector('[data-rx-cancel]').click();else m.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));
  assert(!q('.rx-modal'),how+' closes');}
 assert.equal(+(await sql("select count(*) n from clinic_reception.payments"))[0].n,nPay,'nothing saved by closing');await as(3);

 // 4) «خلص» chip on a finished visit (the board's completed state)
 finished=app2;w.SWNTodayOperations.refresh();await wait(()=>card(app2)&&card(app2).dataset.status==='completed','refreshed');await open(app2);assert.equal(card(app2).querySelector('[data-journey-state]').textContent,'خلص');assert.equal(card(app2).querySelector('[data-journey-state="refunded"]'),null,'no «رُدّت الفلوس» without data');

 // 5) CUSTOMER SERVICE: cannot collect → no «وصل وحصّل», «وصل» is the main button
 me=4;await as(4);await start();await board();await open(app3);
 assert.equal(card(app3).querySelector('[data-journey-action="arrive_collect"]'),null,'no «وصل وحصّل» for customer service');
 assert.equal(card(app3).querySelector('.journey-card-actions > .btn').dataset.journeyAction,'arrive');
 assert(!errors.length,errors.join('\n'));
 // English digits only on the board and the windows
 assert(!/[٠-٩]/.test(q('#board').textContent),'English digits');
 console.log('PASS three-press phase 1 (real server, reception + customer service, live): chips محجوز / مؤكد / حضر ودفع · ينتظر الطبيب / خلص; «وصل وحصّل» = one main button, old «وصل» + the rest under «خيارات أخرى»; arrive → ONE window → the real collect (credit, nothing executed, as reception); «وصل — سيدفع لاحقاً» needs a reason → pay_later as reception; ✕ / رجوع / Esc save nothing; customer service keeps «وصل».');
 await db.close();w.close();process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
