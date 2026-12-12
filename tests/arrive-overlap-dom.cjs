// ci:fast
// Reception report 2026-12-01 (mig 20261201240000): «الحجز والاستقبال» → «تسجيل حضور» on a «الخدمة تتحدد عند الحضور» booking whose
// chosen service is longer than the reserved time while the doctor's next booking is taken. The REAL screen + the REAL server
// functions (PGlite), as a RECEPTION member: the refusal shows a warning INSIDE the window (✕ / «سجّل برضه» / «عدّل الميعاد»);
// «سجّل برضه» resends with confirm_overlap → the patient is arrived with the chosen service + an audit row; «عدّل الميعاد» closes the
// window and opens «تعديل الحجز» for that booking. Rules 9 / 10.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{webcrypto,randomUUID}=require('crypto');
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls']);
await db.exec('reset role');await db.exec("create schema if not exists clinic_finance;create table if not exists clinic_finance.doctor_contracts(doctor_key text,service_scope text,status text,valid_from date,valid_to date,basis text,base_scope text,deduction text)");
for(const suffix of ['reception_consultation_eligibility','reception_provider_service_scopes','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','reception_basic_services_readiness','reception_masa_links_fallback_booking','reception_booking_gap','reception_manual_overbook','reception_lab_units','reception_booking_qty_continuation_no_answer','reception_arrival_sessions','booking_service_later','arrive_overlap_confirm']){
 const file=fs.readdirSync('supabase/migrations').find(n=>n.endsWith('_'+suffix+'.sql'));await db.exec(fs.readFileSync('supabase/migrations/'+file,'utf8'));}
await as(1);
const ws=await rpc('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const cmd=(p_action,p_payload,p_token=randomUUID())=>rpc('clinic_reception_command',{p_workspace:ws,p_action,p_payload,p_token}),snapshot=()=>rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});let data=await snapshot();
const provider=data.providers[0],patient=data.patients[0].id,dept=provider.department||'عام';
await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
const long=(await cmd('service',{code:'LONG60',name:'جلسة طويلة',department:dept,price:300,minutes:60,bom:[]})).id;
const short=data.services.find(x=>x.code==='CONSULT').id;
await cmd('availability',{provider_id:provider.id,starts_at:day+'T06:00Z',ends_at:day+'T18:00Z'});
const later=(await cmd('book',{patient_id:patient,provider_id:provider.id,service_later:true,starts_at:day+'T08:00Z',same_day_ok:true})).id;
const next=(await cmd('book',{patient_id:patient,provider_id:provider.id,service_id:short,starts_at:day+'T08:35Z',same_day_ok:true})).id;
data=await snapshot();assert(data.appointments.find(a=>a.id===later).service_later,'booked as «تتحدد عند الحضور»');
await as(3);
const calls=[];const dom=new JSDOM('<main id="root"></main>',{url:'https://reception.test',runScripts:'outside-only'}),w=dom.window,errors=[];Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
w.SSMPDAuth={currentAdmin:{id:id(3),role:'reception'}};w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};
const wrap=p=>p.catch(e=>{const x=new Error(e.message);x.hint=e.hint;x.details=e.detail;throw x;});
w.SSMPDDb={receptionWorkspaces:()=>rpc('clinic_reception_workspaces'),receptionBootstrap:()=>rpc('clinic_reception_bootstrap'),receptionSnapshot:(p_workspace,p_from,p_to)=>rpc('clinic_reception_snapshot',{p_workspace,p_from,p_to}),receptionReport:(p_workspace,p_from,p_to)=>rpc('clinic_reception_report',{p_workspace,p_from,p_to}),
 receptionCommand:(p_workspace,p_action,p_payload,p_token)=>{calls.push([p_action,JSON.parse(JSON.stringify(p_payload)),p_token]);return wrap(rpc('clinic_reception_command',{p_workspace,p_action,p_payload,p_token}));}};
for(const file of ['reception/reception-controls','reception/reception-services','reception/reception-service-later','reception/reception-workspace'])w.eval(fs.readFileSync('assets/js/'+file+'.js','utf8'));
const q=s=>w.document.querySelector(s),click=s=>{assert(q(s),'missing '+s);q(s).click();},
 wait=async f=>{for(let n=0;n<300;n++){if(f())return;await new Promise(r=>setTimeout(r,10));}throw Error('timeout: '+(q('.rx-modal')||w.document.body).textContent.slice(0,400));};
const audit=async()=>{await db.exec('reset role');const r=(await db.query("select actor_id::text a,detail from clinic_reception.audit where action='arrive_overlap'")).rows;await as(3);return r;};
const st=async()=>{await db.exec('reset role');const r=(await db.query('select status,service_later,service_id::text s from clinic_reception.appointments where id=$1',[later])).rows[0];await as(3);return r;};
w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]'));if(q('[data-guide-skip]'))click('[data-guide-skip]');
click('[data-rx-section="appointments"]');await new Promise(r=>setTimeout(r,300));
const openArrive=async()=>{if(q('[data-tl-open="'+later+'"]')&&!q('[data-rx-action="arrive"][data-id="'+later+'"]'))q('[data-tl-open="'+later+'"]').click();await wait(()=>q('[data-rx-action="arrive"][data-id="'+later+'"]'));click('[data-rx-action="arrive"][data-id="'+later+'"]');await wait(()=>q('.rx-modal [name="service_id"]'));
 const s=q('.rx-modal [name="service_id"]');s.value=long;s.dispatchEvent(new w.Event('change',{bubbles:true}));const et=q('.rx-modal [name="encounter_type"]');if(et){et.value='session';et.dispatchEvent(new w.Event('change',{bubbles:true}));}click('.rx-modal [type="submit"]');await wait(()=>q('.rx-modal [data-overlap-ask]'));};
// 1) the warning shows inside the window; nothing recorded yet; ✕ closes the warning only
await openArrive();let box=q('.rx-modal [data-overlap-ask]');
assert.match(box.textContent,/60 دقيقة/);assert.match(box.textContent,/الدكتور عنده حجز تاني الساعة/);
assert(box.querySelector('[data-overlap-force]')&&box.querySelector('[data-overlap-move]')&&box.querySelector('[data-overlap-close]'),'«سجّل برضه» + «عدّل الميعاد» + ✕');
assert.equal((await st()).status,'booked');assert.equal((await audit()).length,0);
click('.rx-modal [data-overlap-close]');await wait(()=>!q('.rx-modal [data-overlap-ask]'));assert(q('.rx-modal'),'window stays');
await wait(()=>/ما اتسجلش الحضور/.test(q('.rx-modal [data-rx-status]').textContent));click('.rx-modal .modal-close');await wait(()=>!q('.rx-modal'));
// 2) «عدّل الميعاد» → the window closes and «تعديل الحجز» opens for that booking
await openArrive();click('.rx-modal [data-overlap-move]');await wait(()=>q('.rx-modal')&&/تعديل|حجز/.test(q('.rx-modal #rx-title').textContent)&&!q('.rx-modal [data-overlap-ask]'));
assert.doesNotMatch(q('.rx-modal #rx-title').textContent,/تسجيل حضور/,'booking editor, not the arrival window');click('.rx-modal .modal-close');await wait(()=>!q('.rx-modal'));
assert.equal((await st()).status,'booked','nothing recorded');
// 3) «سجّل برضه» → resent with confirm_overlap → arrived with the chosen service, audit row by the receptionist
await openArrive();click('.rx-modal [data-overlap-force]');await wait(()=>!q('.rx-modal'));
const s3=await st();assert.notEqual(s3.status,'booked','arrived');assert.equal(s3.service_later,false);assert.equal(s3.s,long);
const a=await audit();assert.equal(a.length,1);assert.equal(a[0].a,id(3),'who confirmed');assert(a[0].detail.overlaps.some(o=>o.id===next));
const sent=calls.filter(c=>c[0]==='arrive');assert.equal(sent.pop()[1].confirm_overlap,true);
assert.deepEqual(errors,[]);await db.close();
console.log('PASS arrive overlap DOM (reception, real server functions): warning inside «تسجيل حضور» (✕ closes it), «عدّل الميعاد» opens «تعديل الحجز», «سجّل برضه» → confirm_overlap → arrived with the chosen service + audit by the receptionist; nothing recorded before.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
