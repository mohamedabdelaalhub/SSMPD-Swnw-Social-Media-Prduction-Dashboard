// ci:fast
// Three-press visit, phase 3 (owner 2026-12-18 «موافق», mockup docs/ui-references/mockups/three-press-visit.html p1 / p5 / p6 / p6b):
// «مشي من غير كشف — رجّع فلوسه» on the REAL reception screen + the REAL today board (today-operations.js + arrival-collect.js +
// reception-arrival-void.js), LIVE workspace, as RECEPTION (rules 9 / 10 / 11):
//   * the patient arrived and paid cash (the real 'arrive' + 'collect' on PGlite) → the card «حضر ودفع» gets «مشي من غير كشف — رجّع فلوسه»
//     ONLY after public.clinic_reception_arrival_void_check answers ok; a refusal (or an error) → no button;
//   * the window «رد المبلغ — ملف …»: the cash receipt + amount, «لم تُسجَّل أي خدمة على الزيارة ✓», 4 reasons, «✓ رد X ج.م نقداً» / «رجوع» / ✕ /
//     Esc; no reason → refused on the screen (no call); «سبب آخر» needs text; → public.clinic_reception_arrival_void(ws, visit, code, text, token);
//   * done → toast «تم رد X ج.م — اتجهزت رسالة للمريض» (never «اتبعتت»), the card says «رُدّت الفلوس» (from the server's done answer, and
//     after a reload from the visit's close note written by the server);
//   * needs_approval (p6) → «هذا هو الرد الثالث في ورديتك …», «ردودك في هذه الوردية 2 · 650.00 ج.م», «أرسل طلب الموافقة» → «اتبعت طلب الموافقة».
// The two arrival-void RPCs (20261218473000) need the live finance / outbox / review stack that this PGlite harness does not carry: they are
// answered here in their EXACT shapes from that migration, computed from the harness's real rows (payments, shift, visit); the server effect
// of «done» (visit completed + close note, appointment no_show, waiting orders cancelled) is written by the same SQL the migration runs.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{webcrypto,randomUUID}=require('crypto');
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls','reception_follow_ups']);
 const ws=await rpc('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date()),yday=new Date(Date.parse(day)-86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:ws,p_action:a,p_payload:p,p_token:t}),snapshot=()=>rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});
 await db.exec('reset role');
 await db.exec("alter table admins add column name text, add column email text;create table admin_extra_roles(admin_id uuid,role text);");
 await db.exec(fs.readFileSync('supabase/migrations/20261204090000_pay_before_after_service.sql','utf8'));await db.exec(fs.readFileSync('supabase/migrations/20261205100000_collect_at_arrival.sql','utf8'));
 await db.exec("alter table clinic_reception.appointments add column if not exists confirmed_at timestamptz;alter table clinic_reception.visits add column if not exists close_note text;alter table clinic_reception.payments add column if not exists receipt_no text");
 await as(1);
 let s=await snapshot();const provider=s.providers[0].id,svc=s.services.find(x=>x.code==='CONSULT');
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book']});await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 const ag=(await cmd('agreement',{provider_id:provider,service_code:'CONSULT',rate:20,from:yday,to:'2030-01-01',reference:'AG-3P3'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await cmd('availability',{provider_id:provider,starts_at:day+'T04:00:00Z',ends_at:day+'T21:00:00Z'});
 const pA=(await cmd('patient',{name:'مريض تجريبي (4)',file_no:'P-2026-000204',phone:'0100'})).id,pB=(await cmd('patient',{name:'مريض تجريبي (9)',file_no:'P-2026-000209',phone:'0101'})).id;
 const register=(await cmd('register',{name:'خزينة الاستقبال',direction:'both'})).id;
 const appA=(await cmd('book',{patient_id:pA,provider_id:provider,service_id:svc.id,starts_at:day+'T08:00Z'})).id,appB=(await cmd('book',{patient_id:pB,provider_id:provider,service_id:svc.id,starts_at:day+'T09:00Z'})).id;
 const price=+svc.price;let P=null;
 const sql=async(q,p)=>{await db.exec('reset role');const r=(await db.query(q,p)).rows;await as(3);return r;};
 await db.exec('reset role');await db.exec("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await db.exec("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");
 // both patients arrive and pay cash at arrival as reception (this harness posts money only in trial mode; the screen runs live)
 await as(3);const shift=(await cmd('shift_open',{register_id:register})).id||(await sql("select id from clinic_reception.shifts where status='open' limit 1"))[0].id;
 for(const [app,pat,rc] of [[appA,pA,'RC-2026-000310'],[appB,pB,'RC-2026-000311']]){await cmd('arrive',{id:app});await cmd('collect',{patient_id:pat,amount:price,method:'cash',reference:rc,shift_id:shift});await sql("update clinic_reception.payments set receipt_no=$1 where reference=$1",[rc]);}
 await sql("update clinic_reception.workspaces set mode='live' where id=$1",[ws]);
 const visitOf=async app=>(await sql("select id from clinic_reception.visits where appointment_id=$1",[app]))[0].id,vA=await visitOf(appA),vB=await visitOf(appB);
 // ── the two arrival-void RPCs, exact shapes of 20261218473000 ──
 let mode={},voids=[];const fail=(hint,message,x)=>Object.assign({ok:false,hint,message},x||{});
 const checkRpc=async a=>{assert.equal(a.p_workspace,ws);const v=(await sql("select * from clinic_reception.visits where id=$1",[a.p_visit]))[0];
  if(!v||v.status!=='open')return fail('not_open','الزيارة غير مفتوحة');
  const x=voids.find(z=>z.visit_id===v.id);if(x)return fail('already',x.status==='pending'?'تم طلب رد المبلغ ويحتاج موافقة':'تم رد المبلغ لهذه الزيارة من قبل',{status:x.status,id:x.id});
  if(mode[v.id]==='refuse')return fail('other_shift','المبلغ اتحصّل في وردية أخرى — استخدم طلب «استرداد»');
  const pays=await sql("select id,amount from clinic_reception.payments where patient_id=$1 and created_at>=$2 and method='cash' order by created_at",[v.patient_id,v.opened_at]);
  const amt=pays.reduce((t,p)=>t+ +p.amount,0),appr=mode[v.id]==='approval';
  return {ok:true,visit_id:v.id,appointment_id:v.appointment_id,patient_id:v.patient_id,amount:amt,payment_ids:pays.map(p=>p.id),shift_id:'s',count_in_shift:appr?2:0,total_in_shift:appr?650:0,needs_approval:appr};};
 const voidRpc=async a=>{const ck=await checkRpc({p_workspace:a.p_workspace,p_visit:a.p_visit});
  if(!['doctor_late','could_not_wait','changed_mind','other'].includes(a.p_reason_code)){const e=Error('اختار سبب رد المبلغ');e.hint='reason';throw e;}
  if(!ck.ok){const e=Error(ck.message);e.hint=ck.hint;throw e;}
  const row={id:randomUUID(),visit_id:a.p_visit,amount:ck.amount,status:ck.needs_approval?'pending':'done',token:a.p_token,reason_code:a.p_reason_code,reason_text:a.p_reason_text};voids.push(row);
  if(ck.needs_approval)return {status:'needs_approval',id:row.id,amount:row.amount,visit_id:a.p_visit,count_in_shift:ck.count_in_shift,total_in_shift:ck.total_in_shift};
  // arrival_void_apply's close (same statements as the migration)
  const why='مشي من غير كشف — '+({doctor_late:'الدكتور اتأخر',could_not_wait:'مقدرش يستنى',changed_mind:'غيّر رأيه'}[a.p_reason_code]||'سبب آخر')+(a.p_reason_text?' — '+a.p_reason_text:'');
  const n=(await sql("update clinic_reception.orders set status='cancelled' where visit_id=$1 and status='ordered' returning id",[a.p_visit])).length;
  await sql("update clinic_reception.visits set status='completed',closed_at=now(),close_note=left($2||' — رُدّ '||$3::numeric(14,2)::text||' ج.م',1000) where id=$1",[a.p_visit,why,ck.amount]);
  await sql("update clinic_reception.appointments set status='no_show' where id=$1 and status in ('booked','arrived')",[ck.appointment_id]);
  return {status:'done',id:row.id,amount:row.amount,visit_id:a.p_visit,journal_id:randomUUID(),message_queued:true,orders_cancelled:n};};
 // ── the screen ──
 const dom=new JSDOM('<main id="root"></main><div id="board"></div>',{url:'https://reception.test',runScripts:'outside-only'}),w=dom.window,errors=[];Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDAuth={};Object.defineProperty(w.SSMPDAuth,'currentAdmin',{get:()=>({id:id(3),role:'reception'})});
 w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};
 const toasts=[];w.SSMPDToast={show:(m,k)=>toasts.push([m,k||'success'])};
 w.SSMPDLazy={script:list=>{for(const u of list)w.eval(fs.readFileSync(u.split('?')[0],'utf8'));return Promise.resolve();},css:()=>Promise.resolve()};
 const calls=[],wrap=p=>p.catch(e=>{const x=new Error(e.message);x.hint=e.hint;throw x;});
 const QS={booked:'expected',arrived:'waiting',completed:'completed',cancelled:'cancelled',no_show:'no_show'};
 const journey=async()=>{const x=await snapshot();return {day,settings:{max_wait_minutes:20},can_view_finance:true,doctor_sessions:[],help_requests:[],events:[],outbox:[],
  appointments:x.appointments.map(a=>{const v=(x.visits||[]).find(v=>v.appointment_id===a.id),p=x.patients.find(p=>p.id===a.patient_id)||{};
   return {id:a.id,patient_id:a.patient_id,patient_name:'ملف '+p.file_no,file_no:p.file_no,provider_id:a.provider_id,provider_name:'د. تجريبي',service_name:'كشف',starts_at:a.starts_at,queue_status:QS[a.status]||'expected',visit_id:v?v.id:null,priority:0,wait_minutes:0,can_view_finance:true,patient_due:0,patient_payable_total:0,due_invoices:[]};})};};
 const R=(n,a)=>{calls.push([n,a]);
  if(n==='clinic_reception_journey_hub_snapshot')return journey();
  if(n==='clinic_reception_arrival_void_check')return checkRpc(a);
  if(n==='clinic_reception_arrival_void')return voidRpc(a);
  return wrap(rpc(n,a));};
 w.SSMPDDb={receptionWorkspaces:()=>rpc('clinic_reception_workspaces'),receptionBootstrap:()=>rpc('clinic_reception_bootstrap'),receptionSnapshot:(p_workspace,p_from,p_to)=>rpc('clinic_reception_snapshot',{p_workspace,p_from,p_to}),receptionReport:(p_workspace,p_from,p_to)=>rpc('clinic_reception_report',{p_workspace,p_from,p_to}),
  receptionCommand:(p_workspace,p_action,p_payload,p_token)=>wrap(rpc('clinic_reception_command',{p_workspace,p_action,p_payload,p_token})),
  client:{rpc:(n,a)=>Promise.resolve().then(()=>R(n,a)).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message,hint:e.hint}}))}};
 w.eval(fs.readFileSync('assets/js/money-format.js','utf8'));P=n=>w.SSMPDMoney.format(n,{unit:'ج.م'});
 for(const f of ['reception/reception-minicards','reception/reception-controls','reception/reception-services','reception/reception-look','reception/reception-visit-supplies','reception/reception-owed','reception/arrival-collect','reception/reception-arrived-collect','reception/reception-workspace','today/today-operations'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 let ctx=null;const PN=w.SSMPDReceptionModules.panel;w.SSMPDReceptionModules.panel=(sec,c)=>{if(sec!=='journey')ctx=c;return PN(sec,c);};
 const q=s=>w.document.querySelector(s),qa=s=>[...w.document.querySelectorAll(s)],sleep=ms=>new Promise(r=>setTimeout(r,ms)),
  wait=async(f,why)=>{for(let n=0;n<400;n++){if(await f())return;await sleep(10);}throw Error('timeout '+(why||'')+': '+(q('.rx-modal')||q('#board')).textContent.slice(0,500));};
 const start=async()=>{q('#root').innerHTML='';ctx=null;w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]')||q('[data-guide-skip]')||(ctx&&ctx.data),'render');if(q('[data-guide-skip]'))q('[data-guide-skip]').click();
  await wait(()=>(ctx&&ctx.data)||q('[data-rx-section="operations"]'),'sections');if(!(ctx&&ctx.data))q('[data-rx-section="operations"]').click();await wait(()=>ctx&&ctx.data&&ctx.data.orders,'context');};
 let bctx=null;const board=async()=>{const b=q('#board');bctx=Object.create(ctx);bctx.host=b;b.innerHTML=w.SSMPDReceptionModules.panel('journey',bctx);await wait(()=>b.querySelector('.journey-card'),'board');return b;};
 const card=id=>q('#board .journey-card[data-appointment="'+id+'"]');
 const open=async id=>{const c=card(id);if(c.querySelector('.journey-card-detail').hidden){c.querySelector('[data-journey-open]').click();await wait(()=>!card(id).querySelector('.journey-card-detail').hidden,'open card');}return card(id);};
 const deco=async()=>{w.SSMPDArrivalCollect.state.boardAt=0;w.SSMPDArrivalCollect.decorateBoard(q('#board [data-journey-root]'),bctx);};
 const nCalls=n=>calls.filter(c=>c[0]===n).length;

 // 1) RECEPTION, live: the paid card gets the button only after the server says ok
 await start();await board();await open(appA);await open(appB);mode[vB]='refuse';await deco();
 await wait(()=>card(appA).querySelector('[data-ac-state="paid"]')&&card(appA).querySelector('[data-av-open]'),'return button');
 assert.equal(card(appA).querySelector('[data-ac-state="paid"]').textContent,'حضر ودفع · ينتظر الطبيب');
 const btn=card(appA).querySelector('[data-av-open]');assert.equal(btn.textContent,'مشي من غير كشف — رجّع فلوسه');assert.equal(btn.getAttribute('data-av-open'),vA);
 assert(btn.closest('.journey-card-actions'),'next to the card buttons');
 const ck=calls.filter(c=>c[0]==='clinic_reception_arrival_void_check');assert(ck.some(c=>c[1].p_visit===vA&&c[1].p_workspace===ws),'asked the server for this visit');
 await wait(()=>calls.some(c=>c[0]==='clinic_reception_arrival_void_check'&&c[1].p_visit===vB),'check B');await sleep(30);
 assert.equal(card(appB).querySelector('[data-av-open]'),null,'a refused visit has NO button (rule 9)');
 assert(card(appB).querySelector('details.journey-more-text'),'«خيارات أخرى» kept (rule 11)');
 // cached per visit: a repaint does not ask again inside 20 s
 const before=nCalls('clinic_reception_arrival_void_check');w.SSMPDArrivalCollect.decorateBoard(q('#board [data-journey-root]'),bctx);await sleep(40);
 assert.equal(nCalls('clinic_reception_arrival_void_check'),before,'one check per visit (cached)');

 // 2) the window (p5): ✕ / «رجوع» / Esc close it and send nothing
 for(const how of ['x','back','esc']){card(appA).querySelector('[data-av-open]').click();await wait(()=>q('.rx-modal[data-av-window]'),'window '+how);const m=q('.rx-modal');
  if(how==='x')m.querySelector('.modal-close').click();else if(how==='back')m.querySelector('[data-rx-cancel]').click();else m.querySelector('[name="reason_code"]').dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));
  assert(!q('.rx-modal'),how+' closes');}
 assert.equal(nCalls('clinic_reception_arrival_void'),0,'closing sends nothing');
 card(appA).querySelector('[data-av-open]').click();await wait(()=>q('.rx-modal[data-av-window="return"]'),'window');let m=q('.rx-modal');
 assert.equal(m.querySelector('#rx-title').textContent,'رد المبلغ — ملف P-2026-000204');
 const sum=m.querySelector('[data-av-sum]').textContent;assert.match(sum,/إيصال RC-2026-000310 · نقدي/);assert(sum.includes(P(price)),"receipt amount "+sum+" / "+P(price));assert.match(sum,/لم تُسجَّل أي خدمة على الزيارة ✓/);
 assert.equal(m.querySelector('[data-av-amount]').textContent,P(price));
 assert.deepEqual(JSON.parse(JSON.stringify([...m.querySelectorAll('[name="reason_code"]')].map(r=>r.parentNode.textContent))),['تأخر الطبيب','المريض لم ينتظر','غيّر رأيه','سبب آخر']);
 assert.equal(m.querySelector('footer [type="submit"]').textContent,'✓ رد '+P(price)+' نقداً');assert.equal(m.querySelector('[data-rx-cancel]').textContent,'رجوع');assert(m.querySelector('.modal-close'),'✕ (rule 10)');
 assert.match(m.textContent,/تُجهَّز رسالة واتساب للمريض «تم رد مبلغ /);assert(!/اتبعت/.test(m.textContent),'never says «sent»');
 // no reason → refused on the screen; «سبب آخر» needs text
 m.querySelector('footer [type="submit"]').click();await wait(()=>/اختر سبب رد المبلغ/.test(m.querySelector('[data-rx-status]').textContent),'no reason');
 m.querySelector('[name="reason_code"][value="other"]').checked=true;m.querySelector('footer [type="submit"]').click();await wait(()=>/اكتب السبب/.test(m.querySelector('[data-rx-status]').textContent),'other text');
 assert.equal(nCalls('clinic_reception_arrival_void'),0,'nothing sent without a valid reason');
 m.querySelector('[name="reason_code"][value="doctor_late"]').checked=true;m.querySelector('footer [type="submit"]').click();
 await wait(()=>!q('.rx-modal'),'returned');
 const sent=calls.filter(c=>c[0]==='clinic_reception_arrival_void');assert.equal(sent.length,1,'the server, once');const a=sent[0][1];
 assert.equal(a.p_workspace,ws);assert.equal(a.p_visit,vA);assert.equal(a.p_reason_code,'doctor_late');assert.equal(a.p_reason_text,null);assert.match(a.p_token,/^[0-9a-f-]{36}$/);
 await wait(()=>toasts.some(t=>/^تم رد /.test(t[0])),'toast');const t=toasts.find(t=>/^تم رد /.test(t[0]))[0];
 assert.equal(t,'تم رد '+P(price)+' — اتجهزت رسالة للمريض');assert(!toasts.some(x=>/اتبعتت/.test(x[0])),'never «اتبعتت»');
 const vrow=(await sql("select status,close_note from clinic_reception.visits where id=$1",[vA]))[0];assert.equal(vrow.status,'completed');assert.match(vrow.close_note,/^مشي من غير كشف — الدكتور اتأخر — رُدّ /);
 // 3) «رُدّت الفلوس» on the card: right away (the server's done answer) …
 await wait(()=>card(appA)&&card(appA).dataset.status==='no_show','board refreshed');await open(appA);
 assert.equal(card(appA).querySelector('[data-journey-state]').textContent,'رُدّت الفلوس');assert.equal(card(appA).querySelector('[data-av-open]'),null,'no second return');
 // … and after a fresh page (no memory): from the visit's close note the server wrote
 w.SSMPDArrivalVoid.doneFor=()=>null;await start();await board();await open(appA);
 const chip=card(appA).querySelector('[data-journey-state="refunded"]');assert(chip,'«رُدّت الفلوس» from real data');assert.match(chip.getAttribute('title'),/^مشي من غير كشف — الدكتور اتأخر — رُدّ /);
 await open(appB);assert.equal(card(appB).querySelector('[data-journey-state="refunded"]'),null,'not on another card');

 // 4) needs approval (p6): 3rd return in the shift
 mode[vB]='approval';for(const k of Object.keys(w.SSMPDArrivalVoid._cache))delete w.SSMPDArrivalVoid._cache[k];await deco();
 await wait(()=>card(appB).querySelector('[data-av-open]'),'button B');card(appB).querySelector('[data-av-open]').click();await wait(()=>q('.rx-modal[data-av-window="approval"]'),'approval window');m=q('.rx-modal');
 assert.equal(m.querySelector('[data-av-warn]').textContent,'هذا هو الرد الثالث في ورديتك — يحتاج موافقة قبل صرف المبلغ');
 assert.match(m.querySelector('[data-av-sum]').textContent,new RegExp('ردودك في هذه الوردية2 · '+P(650)));assert.match(m.querySelector('[data-av-sum]').textContent,/المطلوب ردّه/);
 assert.equal(m.querySelector('footer [type="submit"]').textContent,'أرسل طلب الموافقة');assert.match(m.textContent,/ولا يُصرف المبلغ من الدرج قبل الموافقة/);
 m.querySelector('[name="reason_code"][value="other"]').checked=true;m.querySelector('[name="reason_text"]').value='اضطر للسفر';m.querySelector('footer [type="submit"]').click();
 await wait(()=>!q('.rx-modal'),'request sent');await wait(()=>toasts.some(t=>t[0]==='اتبعت طلب الموافقة'),'approval toast');
 const b2=calls.filter(c=>c[0]==='clinic_reception_arrival_void').pop()[1];assert.equal(b2.p_reason_code,'other');assert.equal(b2.p_reason_text,'اضطر للسفر');
 assert.equal((await sql("select status from clinic_reception.visits where id=$1",[vB]))[0].status,'open','nothing closed before approval');
 // a server refusal shows its own message as is: on the press (fresh check) and on «رد» (the window stays open)
 const ws2=w.SSMPDArrivalVoid;voids=voids.filter(v=>v.visit_id!==vB);mode[vB]='refuse';toasts.length=0;await ws2.press(bctx,vB);
 assert(!q('.rx-modal'),'no window when the server refuses');assert.deepEqual(JSON.parse(JSON.stringify(toasts[0])),['المبلغ اتحصّل في وردية أخرى — استخدم طلب «استرداد»','error']);
 m=ws2.open(bctx,vB,{ok:true,amount:price,payment_ids:[],patient_id:pB,needs_approval:false,count_in_shift:0,total_in_shift:0});m.querySelector('[name="reason_code"][value="changed_mind"]').checked=true;m.querySelector('footer [type="submit"]').click();
 await wait(()=>/وردية أخرى/.test(m.querySelector('[data-rx-status]').textContent),'server message in the window');assert(q('.rx-modal'),'stays open');m.querySelector('.modal-close').click();
 // > 1,000 wording
 const r2=ws2.open(Object.assign(Object.create(ctx),{}),vB,{ok:true,amount:400,payment_ids:[],patient_id:pB,needs_approval:true,count_in_shift:1,total_in_shift:700});
 assert.equal(r2.querySelector('[data-av-warn]').textContent,'مجموع الردود في ورديتك سيتجاوز '+P(1000)+' — يحتاج موافقة قبل صرف المبلغ');r2.querySelector('.modal-close').click();assert(!q('.rx-modal'));
 assert(!errors.length,errors.join('\n'));
 assert(!/[٠-٩]/.test(q('#board').textContent),'English digits');
 console.log('PASS three-press phase 3 (reception, live): «مشي من غير كشف — رجّع فلوسه» only after the server check says ok (refused visit: no button; cached per visit); window ✕ / رجوع / Esc send nothing; reason mandatory; → clinic_reception_arrival_void(ws, visit, code, text, token) once; toast «تم رد X — اتجهزت رسالة للمريض»; card «رُدّت الفلوس» (done answer + close note); needs_approval → «هذا هو الرد الثالث…» / «أرسل طلب الموافقة» → «اتبعت طلب الموافقة»; > 1,000 wording.');
 await db.close();w.close();process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
