// ci:fast
// «إنهاء الزيارة» / «تنفيذ» on a nursing booking (reception live 2026-12-02, server 20261202260000) — the real reception screen + the
// REAL server functions (PGlite), rules 9 / 10, RECEPTION user on the live-mode workspace:
//   * the booking has «ممرض/ة لوحده» + the nurse → «تنفيذ» opens with «مين نفّذ الخدمة؟» already on that nurse (+ hint); saving sends
//     performer_id = the booking nurse and the server stores performed_by = nurse, executed_by = the receptionist;
//   * a command sent WITHOUT any performer (the finish path) → executed, performer = the booking nurse (no «اختار مين نفّذ» window);
//   * the execute window keeps its ✕.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{webcrypto,randomUUID}=require('crypto');
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls']);
 const owner=async(sql,a)=>{await db.exec('reset role');if(!a){await db.exec(sql);return [];}return (await db.query(sql,a)).rows;};
 await owner(`create table if not exists admin_extra_roles(admin_id uuid, role text);
  create or replace function has_role_for(p_admin_id uuid, p_role text) returns boolean language sql stable as $$
    select exists(select 1 from admins where id=p_admin_id and role=p_role) or exists(select 1 from admin_extra_roles where admin_id=p_admin_id and role=p_role)$$;
  create or replace function clinic_reception.nurse_section(p uuid) returns text language sql stable as $$select 'general'$$;
  alter table clinic_reception.appointments add column if not exists performer_mode text not null default 'doctor', add column if not exists nurse_admin_id uuid;`);
 for(const [n,r] of [[4,'nursing'],[5,'head_nursing']])await owner('insert into admins values($1,$2,true)',[id(n),r]);
 await as(1);const ws=await rpc('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date()),yday=new Date(Date.parse(day)-86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:ws,p_action:a,p_payload:p,p_token:t});
 let s=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const pat=s.patients[0].id;
 const nurseProv=(await cmd('provider',{name:'وحدة التمريض',department:'التمريض',branch:'حدائق الأهرام'})).id,docProv=s.providers[0].id,docDept=s.providers[0].department;
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book']});
 for(const m of [3,4,5])await cmd('member',{admin_id:id(m),capabilities:['view','book','execute','collect']});
 for(const [code,name,dept,prov] of [['IV','تعليق محلول','التمريض',nurseProv],['CAN','تركيب كانيولا','التمريض',nurseProv],['INJ','حقنة عضل','التمريض',nurseProv],['DRS','غيار','التمريض',nurseProv],['DOC2','خدمة عيادة',docDept,docProv]]){
  await cmd('service',{code,name,department:dept,price:100,minutes:10,bom:[]});
  const ag=(await cmd('agreement',{provider_id:prov,service_code:code,rate:10,from:yday,to:'2030-01-01',reference:'AG-'+code})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);}
 await cmd('availability',{provider_id:nurseProv,starts_at:day+'T04:00:00Z',ends_at:day+'T21:00:00Z'});
 s=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const sv=c=>s.services.find(x=>x.code===c).id;
 const app=(await cmd('book',{patient_id:pat,provider_id:nurseProv,service_id:sv('IV'),starts_at:day+'T08:00Z'})).id;const visit=(await cmd('arrive',{id:app})).id;
 for(const c of ['CAN','INJ','DRS'])await cmd('order_add',{visit_id:visit,service_id:sv(c),provider_id:nurseProv,quantity:1});
 await cmd('order_add',{visit_id:visit,service_id:sv('DOC2'),provider_id:docProv,quantity:1});
 await owner(fs.readFileSync('supabase/migrations/20261127270000_execute_all.sql','utf8'));
 await owner(fs.readFileSync('supabase/migrations/20261202110000_nurse_performer.sql','utf8'));
 await owner(fs.readFileSync('supabase/migrations/20261202260000_booking_nurse_performer_default.sql','utf8'));
 // the booking carries the nurse (card «ممرض/ة: …»)
 await owner("update clinic_reception.appointments set performer_mode='nurse_alone', nurse_admin_id=$1 where id=$2",[id(4),app]);
 const ord=async c=>(await owner("select o.* from clinic_reception.orders o join clinic_reception.services v on v.id=o.service_id where o.visit_id=$1 and v.code=$2",[visit,c]))[0];
 // the screen as RECEPTION
 await as(3);const calls=[];const dom=new JSDOM('<main id="root"></main>',{url:'https://reception.test',runScripts:'outside-only'}),w=dom.window,errors=[];Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 let role='reception';w.SSMPDAuth={currentAdmin:{id:id(3),role}};w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>[role],hasRole:(a,r)=>r===role,hasAnyRole:(a,l)=>l.indexOf(role)>=0};
 const wrap=p=>p.catch(e=>{const x=new Error(e.message);x.hint=e.hint;throw x;});
 w.SSMPDDb={receptionWorkspaces:()=>rpc('clinic_reception_workspaces'),receptionBootstrap:()=>rpc('clinic_reception_bootstrap'),receptionSnapshot:(p_workspace,p_from,p_to)=>rpc('clinic_reception_snapshot',{p_workspace,p_from,p_to}),receptionReport:(p_workspace,p_from,p_to)=>rpc('clinic_reception_report',{p_workspace,p_from,p_to}),
  receptionCommand:(p_workspace,p_action,p_payload,p_token)=>{calls.push([p_action,JSON.parse(JSON.stringify(p_payload))]);return wrap(rpc('clinic_reception_command',{p_workspace,p_action,p_payload,p_token}));},
  client:{rpc:(n,a)=>rpc(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message,hint:e.hint}}))}};
 w.SSMPDToast={show:()=>{}};
 for(const f of ['patients/nurse-performer','reception/reception-controls','reception/reception-services','reception/reception-look','reception/reception-collect-once','reception/reception-execute-all','reception/reception-workspace'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 let ctx=null;const P=w.SSMPDReceptionModules.panel;w.SSMPDReceptionModules.panel=(sec,c)=>{ctx=c;return P(sec,c);};
 const q=s=>w.document.querySelector(s),sleep=ms=>new Promise(r=>setTimeout(r,ms)),
  wait=async(f,why)=>{for(let n=0;n<300;n++){if(f())return;await sleep(10);}throw Error('timeout '+(why||'')+': '+(q('.rx-modal')||w.document.body).textContent.slice(0,400));};
 w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]'));if(q('[data-guide-skip]'))q('[data-guide-skip]').click();
 q('[data-rx-section="operations"]').click();await wait(()=>ctx&&ctx.data&&ctx.data.orders,'context');
 const oid=c=>ctx.data.orders.find(o=>o.visit_id===visit&&o.snapshot.code===c).id;
 // 1) reception «تنفيذ» on the booked nursing service → the booking nurse is preselected
 ctx.act('execute',oid('IV'));await wait(()=>q('.rx-modal [data-np-field] select option[value="'+id(4)+'"]')&&q('.rx-modal [data-np-field] select').value,'execute window + nurse preselected');
 const f1=q('.rx-modal [data-np-field]'),sel=f1.querySelector('select');assert.equal(sel.value,id(4),'booking nurse preselected');assert.match(f1.textContent,/اتحدد في الحجز/);
 assert.ok(q('.rx-modal .modal-close'),'✕ on the window');
 const c0=q('.rx-modal [name="additional_confirmed"]');if(c0&&!c0.value)c0.value='false';
 q('.rx-modal [type="submit"]').click();await wait(()=>!q('.rx-modal'),'executed');
 assert.equal(calls.find(c=>c[0]==='execute')[1].performer_id,id(4),'sent the booking nurse');
 let o=await ord('IV');assert.equal(o.status,'completed');assert.equal(o.performed_by,id(4));assert.equal(o.executed_by,id(3));
 // 2) the finish path sends no performer at all → executed for the booking nurse, no «مين نفّذ الخدمة؟» question
 const can=(await ord('CAN')).id;await w.SSMPDDb.receptionCommand(ws,'execute',{id:can,additional_confirmed:false},randomUUID());
 assert.equal(q('[data-np-ask]'),null,'no question window');o=await ord('CAN');assert.equal(o.status,'completed');assert.equal(o.performed_by,id(4),'server: booking nurse');
 assert.deepEqual(errors,[]);console.log('PASS booking nurse performer DOM (real server, reception, live): «تنفيذ» preselects the booking nurse (+hint, ✕) → performed_by = nurse; a command with no performer (finish path) executes for the booking nurse without asking');
})().catch(e=>{console.error(e);process.exit(1);});
