// ci:fast
// «مين نفّذ الخدمة؟» (owner 2026-12-02, mockup nurse-performer.html, server 20261202110000) — the real reception screen + the REAL
// server functions (PGlite), rules 9 / 10:
//   * reception (live member) «تنفيذ» on a nursing service: «مين نفّذ الخدمة؟» is required (empty = nothing sent); picking the nurse
//     executes it and the server stores performed_by = nurse (executed_by = the receptionist);
//   * a non-nursing service: the field is optional, nothing needed;
//   * «تنفيذ الكل» on two nursing services: one field for all → both get the nurse;
//   * a nurse executing herself: the list opens on «(أنا)» and the server stores her;
//   * visit detail shows «نفّذها»; «تعديل المنفّذ» is hidden for reception and shown for head nursing; its window has ✕ and saves
//     through clinic_reception_set_performer with a reason.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{webcrypto,randomUUID}=require('crypto');
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls']);
 const owner=async(sql,a)=>{await db.exec('reset role');if(!a){await db.exec(sql);return [];}return (await db.query(sql,a)).rows;};
 await owner(`create table if not exists admin_extra_roles(admin_id uuid, role text);
  create or replace function has_role_for(p_admin_id uuid, p_role text) returns boolean language sql stable as $$
    select exists(select 1 from admins where id=p_admin_id and role=p_role) or exists(select 1 from admin_extra_roles where admin_id=p_admin_id and role=p_role)$$;
  create or replace function clinic_reception.nurse_section(p uuid) returns text language sql stable as $$select 'general'$$;`);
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
 // 1) reception «تنفيذ» on a nursing service → required list, nothing sent while empty
 ctx.act('execute',oid('IV'));await wait(()=>q('.rx-modal [data-np-field] select option[value="'+id(4)+'"]'),'execute window + nurses');
 const f1=q('.rx-modal [data-np-field]');assert.match(f1.textContent,/مين نفّذ الخدمة؟/);assert.match(f1.textContent,/إجباري — خدمة تمريض/);
 const conf=()=>{const c=q('.rx-modal [name="additional_confirmed"]');if(c&&!c.value)c.value='false';};conf();const sel=f1.querySelector('select');assert.equal(sel.required,true);assert.equal(sel.value,'','reception is not a nurse → nothing preselected');
 assert.deepEqual([...sel.options].map(o=>o.value).filter(Boolean).sort(),[id(4),id(5)].sort(),'nurses only');
 q('.rx-modal [type="submit"]').click();await sleep(30);assert(!calls.some(c=>c[0]==='execute'),'empty → nothing sent');
 sel.value=id(4);q('.rx-modal [type="submit"]').click();await wait(()=>!q('.rx-modal'),'executed');
 assert.equal(calls.find(c=>c[0]==='execute')[1].performer_id,id(4));let o=await ord('IV');assert.equal(o.status,'completed');assert.equal(o.performed_by,id(4));assert.equal(o.executed_by,id(3));
 // 2) non-nursing service → optional, executes without a performer
 await wait(()=>ctx.data.orders.some(x=>x.snapshot.code==='IV'&&x.status==='completed'),'reloaded');
 ctx.act('execute',oid('DOC2'));await wait(()=>q('.rx-modal [data-np-field]'),'window 2');assert.equal(q('.rx-modal [data-np-field] select').required,false);assert.match(q('.rx-modal [data-np-field]').textContent,/اختياري/);conf();
 q('.rx-modal [type="submit"]').click();await wait(()=>!q('.rx-modal'),'executed 2');o=await ord('DOC2');assert.equal(o.status,'completed');assert.equal(o.performed_by,null);
 // 3) «تنفيذ الكل» (CAN + INJ + DRS, all nursing): one required field → every line gets the nurse
 await wait(()=>ctx.data.orders.some(x=>x.snapshot.code==='DOC2'&&x.status==='completed'),'reloaded 2');
 ctx.act('visit-detail',visit);await wait(()=>q('.rx-modal [data-xall]')&&!q('.rx-modal [data-xall]').hidden,'xall button');q('.rx-modal [data-xall]').click();
 await wait(()=>q('[data-xall-modal] [data-np-field] select option[value="'+id(4)+'"]'),'xall window + nurses');const m=q('[data-xall-modal]');
 assert.ok(m.querySelector('.modal-close'),'✕');assert.equal(m.querySelector('[data-np-field] select').required,true);
 m.querySelector('[type="submit"]').click();await sleep(30);assert(!calls.some(c=>c[0]==='execute_many'),'empty → nothing sent');
 m.querySelector('[data-np-field] select').value=id(4);m.querySelector('[type="submit"]').click();await wait(()=>!q('[data-xall-modal]'),'xall executed');
 assert.equal(calls.find(c=>c[0]==='execute_many')[1].performer_id,id(4));for(const c of ['CAN','INJ','DRS'])assert.equal((await ord(c)).performed_by,id(4),c);
 // 4) visit detail: «نفّذها», no «تعديل المنفّذ» for reception
 if(q('.rx-modal'))q('.rx-modal .modal-close').click();const reload=async(why)=>{const r=q('[data-rx-action="reload"]');if(r)r.click();await sleep(50);await wait(()=>ctx&&ctx.data&&ctx.data.orders,why);};
 await reload('reload');await wait(()=>ctx.data.orders.filter(x=>x.visit_id===visit).every(x=>x.status==='completed'),'all done');ctx.act('visit-detail',visit);await wait(()=>q('.rx-modal .rv-orow'),'detail');
 assert.match(q('.rx-modal').textContent,/نفّذها/);assert.equal(q('.rx-modal [data-np-change]'),null,'reception: no change button');q('.rx-modal .modal-close').click();
 // 5) HEAD NURSING: the change button shows, its window has ✕, saving goes through the server with a reason
 role='head_nursing';w.SSMPDAuth.currentAdmin={id:id(5),role};await as(5);
 ctx.act('visit-detail',visit);await wait(()=>q('.rx-modal [data-np-change]'),'change button for head nursing');
 const ivRow=[...w.document.querySelectorAll('.rx-modal .rv-orow')].find(r=>/تعليق محلول/.test(r.textContent));ivRow.querySelector('[data-np-change]').click();
 await wait(()=>q('[data-np-modal] select option[value="'+id(5)+'"]'),'change window');assert.ok(q('[data-np-modal] [data-np-x]'),'✕');
 q('[data-np-modal] [data-np-x]').click();assert.equal(q('[data-np-modal]'),null,'✕ closes');
 ivRow.querySelector('[data-np-change]').click();await wait(()=>q('[data-np-modal] select option[value="'+id(5)+'"]'),'change window 2');
 q('[data-np-modal] select').value=id(5);q('[data-np-modal] [name="reason"]').value='هي اللي ركبت المحلول';q('[data-np-modal] form').dispatchEvent(new w.Event('submit',{cancelable:true}));
 await wait(()=>!q('[data-np-modal]'),'saved');assert.equal((await ord('IV')).performed_by,id(5));
 assert.equal((await owner("select count(*)::int n from clinic_reception.audit where action='performer_change'",[]))[0].n,1);
 // 6) a NURSE executing herself: the list opens on «(أنا)» → stored as her
 const app2=(await (async()=>{await as(1);return cmd('book',{patient_id:pat,provider_id:nurseProv,service_id:sv('IV'),starts_at:day+'T10:00Z'});})()).id;const visit2=(await cmd('arrive',{id:app2})).id;await cmd('order_add',{visit_id:visit2,service_id:sv('CAN'),provider_id:nurseProv,quantity:1});
 role='nursing';w.SSMPDAuth.currentAdmin={id:id(4),role};await as(4);w.SSMPDNursePerformer._reset();
 if(q('.rx-modal'))q('.rx-modal .modal-close').click();q('[data-rx-action="reload"]')&&q('[data-rx-action="reload"]').click();
 await wait(()=>ctx.data.orders.some(x=>x.visit_id===visit2),'reloaded with the new visit');
 ctx.act('execute',ctx.data.orders.find(x=>x.visit_id===visit2&&x.snapshot.code==='IV').id);await wait(()=>q('.rx-modal [data-np-field] select option[value="'+id(4)+'"]'),'nurse window');
 assert.equal(q('.rx-modal [data-np-field] select').value,id(4),'herself preselected');assert.match(q('.rx-modal [data-np-field] select').selectedOptions[0].textContent,/\(أنا\)/);conf();
 q('.rx-modal [type="submit"]').click();await wait(()=>!q('.rx-modal'),'nurse executed');
 assert.equal((await owner("select o.performed_by::text p from clinic_reception.orders o join clinic_reception.services v on v.id=o.service_id where o.visit_id=$1 and v.code='IV'",[visit2]))[0].p,id(4));
 // 7) safety net: another path executes a nursing service without the field (e.g. «تحصيل» on the arrived card) → the server's
 //    performer_required opens «مين نفّذ الخدمة؟» (✕ / إلغاء = not executed), picking the nurse sends it again
 role='reception';w.SSMPDAuth.currentAdmin={id:id(3),role};await as(3);
 const can2=(await owner("select o.id::text id from clinic_reception.orders o join clinic_reception.services v on v.id=o.service_id where o.visit_id=$1 and v.code='CAN'",[visit2]))[0].id;
 let pr=w.SSMPDDb.receptionCommand(ws,'execute',{id:can2,additional_confirmed:false},randomUUID());
 await wait(()=>q('[data-np-ask] select option[value="'+id(4)+'"]'),'ask window');assert.ok(q('[data-np-ask] [data-np-x]'),'✕');q('[data-np-ask] [data-np-x]').click();
 await assert.rejects(pr,/لازم تختار مين نفّذ الخدمة/);assert.equal((await owner("select status from clinic_reception.orders where id=$1",[can2]))[0].status,'ordered','✕ = not executed');
 pr=w.SSMPDDb.receptionCommand(ws,'execute',{id:can2,additional_confirmed:false},randomUUID());
 await wait(()=>q('[data-np-ask] select option[value="'+id(4)+'"]'),'ask window 2');q('[data-np-ask] select').value=id(4);q('[data-np-ask] form').dispatchEvent(new w.Event('submit',{cancelable:true}));
 await pr;const r2=(await owner("select status, performed_by::text p from clinic_reception.orders where id=$1",[can2]))[0];assert.equal(r2.status,'completed');assert.equal(r2.p,id(4));
 assert.deepEqual(errors,[]);console.log('PASS nurse performer DOM (real server): reception nursing «تنفيذ» needs the nurse (empty = nothing sent) → performed_by stored; non-nursing optional; «تنفيذ الكل» one field for all; «نفّذها» in visit detail; «تعديل المنفّذ» hidden for reception, head nursing ✕ + save with reason + audit; nurse self-preselected; safety net asks on any other execute path (✕ = not executed)');
})().catch(e=>{console.error(e);process.exit(1);});
