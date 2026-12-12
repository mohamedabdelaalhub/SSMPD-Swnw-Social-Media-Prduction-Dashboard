// ci:fast
// «خدمات الطوارئ بالتمريض» (owner / managers 2026-12-03, server 20261203010000) — the real reception screen + the REAL reception server
// functions (PGlite) with the live gates reproduced (see er-services-nursing-sql.cjs), RECEPTION user, LIVE-mode workspace (rules 9/10/12):
//   * «حجز موعد», القسم «التمريض», typing «نيبولايزر» finds «جلسة بخار نيبولايزر» (0000186) at 200; «الطبيب» offers «التمريض» only;
//     saving books it on the server (provider «التمريض», service 0000186);
//   * القسم «الطوارئ» + the same service offers both the ER doctor and «التمريض»; a doctor of another department is never offered;
//   * the booking window keeps its ✕ (clicked);
//   * «تنفيذ» of an ER service under «التمريض»: «مين نفّذ الخدمة؟» is REQUIRED (nursing) → saved with the nurse → performed_by = nurse,
//     doctor_fee 0; «تنفيذ» of the ER doctor's ER service: the field stays optional and it executes without a performer.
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
 let s=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const pat=s.patients[0].id,otherDoc=s.providers[0].id;
 const nurseProv=(await cmd('provider',{name:'التمريض',department:'التمريض',branch:'حدائق الأهرام'})).id;
 const erDoc=(await cmd('provider',{name:'دكتور طوارئ',department:'الطوارئ',branch:'حدائق الأهرام'})).id;
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book']});
 for(const m of [3,4,5])await cmd('member',{admin_id:id(m),capabilities:['view','book','execute','collect']});
 await cmd('service',{code:'0000186',name:'جلسة بخار نيبولايزر',department:'الطوارئ',price:200,minutes:10,bom:[]});
 await cmd('service',{code:'SUT',name:'خياطة جرح',department:'الطوارئ',price:300,minutes:10,bom:[]});
 await cmd('service',{code:'INJ',name:'حقنة عضل',department:'التمريض',price:50,minutes:10,bom:[]});
 for(const [prov,code,rate] of [[nurseProv,'0000186',0],[nurseProv,'SUT',0],[nurseProv,'INJ',0],[erDoc,'SUT',10],[erDoc,'0000186',10]]){
  const ag=(await cmd('agreement',{provider_id:prov,service_code:code,rate,from:yday,to:'2030-01-01',reference:'AG-'+code+rate})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);}
 for(const p of [nurseProv,erDoc,otherDoc])await cmd('availability',{provider_id:p,starts_at:day+'T04:00:00Z',ends_at:day+'T21:00:00Z'});
 await owner(`create function clinic_reception.provider_restricted_departments(p uuid) returns text[] language sql stable as $$select array[]::text[]$$;
  create function clinic_reception.provider_serves_code(p_provider uuid, p_department text, p_code text, p_day date default null) returns boolean
  language sql stable security definer set search_path = pg_catalog, public as $$
    select exists(select 1 from clinic_reception.providers p join clinic_reception.services s on s.workspace_id=p.workspace_id and s.code=p_code and s.active
                   where p.id=p_provider and p.active and p.department=coalesce(nullif(btrim(coalesce(p_department,'')),''), s.department))$$;
  -- the finance ledger link of a live execution is not part of the PGlite base
  create or replace function clinic_reception.post(p_workspace uuid,p_source text,p_id uuid,p_description text,p_debit text,p_credit text,p_amount numeric,p_dimensions jsonb default '{}') returns uuid language sql as $$select null::uuid$$;
  update clinic_reception.workspaces set mode='live' where id='${ws}'; update clinic_reception.settings set live_enabled=true, cutover_at=now();`);
 for(const [sig,pairs] of [['clinic_reception.workspace_command(uuid,text,jsonb,uuid)',[["and active and department=s.department;","and active and clinic_reception.provider_serves_code(id,s.department,s.code,null);"]]],
   ['clinic_reception.service_operation(uuid,text,jsonb,uuid)',[["active and department=s.department) then raise exception 'راجع الخدمة وطبيبها'","active and clinic_reception.provider_serves_code(id,s.department,s.code,null)) then raise exception 'راجع الخدمة وطبيبها'"],
     ["active and department=o.snapshot->>'department') then raise exception","active and clinic_reception.provider_serves_code(id,o.snapshot->>'department',o.snapshot->>'code',null)) then raise exception"]]]]){
  let d=(await owner('select pg_get_functiondef($1::regprocedure) d',[sig]))[0].d;
  for(const [a,b] of pairs){assert.equal(d.split(a).length,2,'anchor once: '+a);d=d.replace(a,b);}await owner(d);}
 for(const f of ['20261127270000_execute_all','20261202110000_nurse_performer','20261202260000_booking_nurse_performer_default','20261203010000_er_services_by_nursing'])
  await owner(fs.readFileSync('supabase/migrations/'+f+'.sql','utf8'));
 // an arrived ER doctor visit (SUT) to execute later
 await as(3);s=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const sv=c=>s.services.find(x=>x.code===c).id;
 const apDoc=(await cmd('book',{patient_id:pat,provider_id:erDoc,service_id:sv('SUT'),starts_at:day+'T05:00Z'})).id;const vDoc=(await cmd('arrive',{id:apDoc})).id;
 // the screen as RECEPTION
 const calls=[];const dom=new JSDOM('<main id="root"></main>',{url:'https://reception.test',runScripts:'outside-only'}),w=dom.window,errors=[];Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 const role='reception';w.SSMPDAuth={currentAdmin:{id:id(3),role}};w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>[role],hasRole:(a,r)=>r===role,hasAnyRole:(a,l)=>l.indexOf(role)>=0};
 const wrap=p=>p.catch(e=>{const x=new Error(e.message);x.hint=e.hint;throw x;});
 w.SSMPDDb={receptionWorkspaces:()=>rpc('clinic_reception_workspaces'),receptionBootstrap:()=>rpc('clinic_reception_bootstrap'),receptionSnapshot:(p_workspace,p_from,p_to)=>rpc('clinic_reception_snapshot',{p_workspace,p_from,p_to}),receptionReport:(p_workspace,p_from,p_to)=>rpc('clinic_reception_report',{p_workspace,p_from,p_to}),
  receptionCommand:(p_workspace,p_action,p_payload,p_token)=>{calls.push([p_action,JSON.parse(JSON.stringify(p_payload))]);return wrap(rpc('clinic_reception_command',{p_workspace,p_action,p_payload,p_token}));},
  client:{rpc:(n,a)=>rpc(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message,hint:e.hint}}))}};
 w.SSMPDToast={show:()=>{}};
 for(const f of ['patients/nurse-performer','reception/reception-controls','reception/reception-services','reception/reception-look','reception/reception-collect-once','reception/reception-execute-all','reception/reception-workspace'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 let ctx=null;const P=w.SSMPDReceptionModules.panel;w.SSMPDReceptionModules.panel=(sec,c)=>{ctx=c;return P(sec,c);};
 const q=s=>w.document.querySelector(s),qa=s=>[...w.document.querySelectorAll(s)],sleep=ms=>new Promise(r=>setTimeout(r,ms)),
  wait=async(f,why)=>{for(let n=0;n<300;n++){if(f())return;await sleep(10);}throw Error('timeout '+(why||'')+': '+(q('.rx-modal')||w.document.body).textContent.slice(-700)+' calls='+JSON.stringify(calls.map(c=>c[0])));};
 const type=(sel,v)=>{const e=q(sel);e.focus();e.value=v;e.dispatchEvent(new w.Event('input',{bubbles:true}));};
 const opts=()=>qa('#rx-svc-list [role=option]').map(o=>o.textContent);
 const provs=()=>[...q('.rx-modal [name=provider_id]').options].filter(o=>o.value).map(o=>o.text);
 const setDept=v=>{const d=q('.rx-modal [data-rx-dept]');assert(d,'department filter');d.value=v;d.dispatchEvent(new w.Event('change',{bubbles:true}));};
 const pick=t=>{type('#rx-svc-q',t);const o=qa('#rx-svc-list [role=option]').find(x=>/نيبولايزر/.test(x.textContent));assert(o,'option');o.dispatchEvent(new w.MouseEvent('mousedown',{bubbles:true,cancelable:true}));};
 w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]'));if(q('[data-guide-skip]'))q('[data-guide-skip]').click();
 q('[data-rx-section="appointments"]').click();await wait(()=>q('[data-rx-action="book"]'),'book button');
 // 1) القسم «التمريض» → «نيبولايزر» → «التمريض»
 q('[data-rx-action="book"]').click();await wait(()=>q('.rx-modal [data-rx-dept]'),'booking window');
 setDept('التمريض');type('#rx-svc-q','نيبولايزر');
 assert(opts().some(t=>/جلسة بخار نيبولايزر/.test(t)&&/200/.test(t)),'«نيبولايزر» from «التمريض» finds 0000186 at 200: '+opts().join(' | '));
 pick('نيبولايزر');assert.equal(q('.rx-modal [name=service_id]').value,sv('0000186'));
 assert.deepEqual(provs(),['التمريض'],'only «التمريض» offered under «التمريض»');
 // the same service under «الطوارئ»: the ER doctor and «التمريض»; never the other department's doctor
 setDept('الطوارئ');pick('نيبولايزر');assert.deepEqual(provs().sort(),['التمريض','دكتور طوارئ'].sort(),'ER: doctor + nursing');
 assert(!provs().includes(s.providers.find(p=>p.id===otherDoc).name),'other department doctor not offered');
 setDept('التمريض');pick('نيبولايزر');
 const f=q('.rx-modal form');f.elements.provider_id.value=nurseProv;f.elements.provider_id.dispatchEvent(new w.Event('change',{bubbles:true}));
 f.elements.patient_id.value=pat;f.elements.patient_id.dispatchEvent(new w.Event('change',{bubbles:true}));
 if(f.elements.day){f.elements.day.value=day;f.elements.day.dispatchEvent(new w.Event('change',{bubbles:true}));}
 await wait(()=>f.elements.starts_at&&f.elements.starts_at.options&&f.elements.starts_at.options.length>1,'free times');
 f.elements.starts_at.value=f.elements.starts_at.options[1].value;f.elements.starts_at.dispatchEvent(new w.Event('change',{bubbles:true}));
 if(q('.rx-modal [data-rx-src-pick="phone"]'))q('.rx-modal [data-rx-src-pick="phone"]').click();
 q('.rx-modal [type="submit"]').click();await wait(()=>!q('.rx-modal'),'booked');
 const bk=calls.find(c=>c[0]==='book');assert.equal(bk[1].provider_id,nurseProv);assert.equal(bk[1].service_id,sv('0000186'));
 const ap=(await owner("select a.id from clinic_reception.appointments a join clinic_reception.services x on x.id=a.service_id where a.provider_id=$1 and x.code='0000186'",[nurseProv]));assert.equal(ap.length,1,'server booked it');
 // ✕ on the booking window
 q('[data-rx-action="book"]').click();await wait(()=>q('.rx-modal .modal-close'),'✕');q('.rx-modal .modal-close').click();await wait(()=>!q('.rx-modal'),'closed by ✕');
 // 2) «تنفيذ»: ER under «التمريض» = nursing (required), ER doctor = optional
 await as(3);const vis=(await cmd('arrive',{id:ap[0].id})).id;
 // + «خياطة جرح» (an ER service NOT flagged nursing) under «التمريض»: nursing only by the new rule
 await cmd('order_add',{visit_id:vis,service_id:sv('SUT'),provider_id:nurseProv,quantity:1});
 ctx=null;q('#root').innerHTML='';w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-action="back"]')||q('[data-rx-section="operations"]'),'reloaded');if(!q('[data-rx-section="operations"]'))q('[data-rx-action="back"]').click();await wait(()=>q('[data-rx-section="operations"]'),'sections');if(q('[data-guide-skip]'))q('[data-guide-skip]').click();q('[data-rx-section="operations"]').click();await wait(()=>ctx&&ctx.data&&(ctx.data.orders||[]).filter(o=>o.visit_id===vis).length===2,'context');
 const oid=(v,c)=>ctx.data.orders.find(o=>o.visit_id===v&&(!c||o.snapshot.code===c)).id;
 assert.equal(ctx.data.services.find(x=>x.code==='SUT').nursing,false,'SUT not flagged');
 ctx.act('execute',oid(vis,'SUT'));await wait(()=>q('.rx-modal [data-np-field] select option[value="'+id(4)+'"]'),'execute window');
 const fld=q('.rx-modal [data-np-field]');assert(fld.classList.contains('np-need'),'required (nursing)');assert.match(fld.textContent,/إجباري/);
 assert.equal(fld.querySelector('select').required,true);assert.ok(q('.rx-modal .modal-close'),'✕ on the execute window');
 fld.querySelector('select').value=id(4);const c0=q('.rx-modal [name="additional_confirmed"]');if(c0&&!c0.value)c0.value='false';
 q('.rx-modal [type="submit"]').click();await wait(()=>!q('.rx-modal'),'executed');
 let o=(await owner("select o.* from clinic_reception.orders o join clinic_reception.services x on x.id=o.service_id where o.visit_id=$1 and x.code='SUT'",[vis]))[0];
 assert.equal(o.status,'completed');assert.equal(o.performed_by,id(4));assert.equal(o.executed_by,id(3));assert.equal(+o.doctor_fee,0);
 ctx.act('execute',oid(vDoc));await wait(()=>q('.rx-modal [data-np-field]'),'execute window (ER doctor)');
 assert(!q('.rx-modal [data-np-field]').classList.contains('np-need'),'ER doctor: optional');
 q('.rx-modal [data-np-field] select').value='';const c1=q('.rx-modal [name="additional_confirmed"]');if(c1&&!c1.value)c1.value='false';
 q('.rx-modal [type="submit"]').click();await wait(()=>!q('.rx-modal'),'executed (ER doctor)');
 o=(await owner('select * from clinic_reception.orders where visit_id=$1',[vDoc]))[0];assert.equal(o.status,'completed');assert.equal(o.performed_by,null);assert.equal(+o.doctor_fee,30);
 assert.deepEqual(errors,[]);
 console.log('PASS ER services by nursing DOM (real server, reception, live): «التمريض» + «نيبولايزر» → 0000186 at 200 → «التمريض» → booked; ER shows doctor + nursing; ✕; «تنفيذ» ER/«التمريض» requires the nurse → performed_by, fee 0; ER doctor optional, fee 10%');
})().catch(e=>{console.error(e);process.exit(1);});
