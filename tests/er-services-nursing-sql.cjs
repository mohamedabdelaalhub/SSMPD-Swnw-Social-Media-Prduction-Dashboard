// ci:fast
// «خدمات الطوارئ بالتمريض» (owner / managers 2026-12-03, 20261203010000) on the real reception server functions (PGlite), live-mode
// workspace, RECEPTION user. The live gates (20261126050000: booking / order_add / execute call clinic_reception.provider_serves_code)
// are reproduced on the PGlite base the same way (exact anchors), with the pre-change rule (own department only) as the stub.
//   * before: an ER service with the «التمريض» provider → «الطبيب خارج تخصص الخدمة»;
//   * after: booking + order_add + execute of ER services with «التمريض» work; an ER service with a doctor of another department is
//     still refused; a real ER doctor is unchanged; the snapshot offers ER codes under «التمريض» (live only);
//   * an ER order of «التمريض» is nursing for «مين نفّذ الخدمة؟» (performer_required → with a nurse: performed_by, doctor_fee 0);
//     an ER order of the ER doctor executes without a performer; management restriction respected; privileges; rollback.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
const MIG='supabase/migrations/20261203010000_er_services_by_nursing.sql',RB='supabase/rollbacks/20261203010000_er_services_by_nursing.rollback.sql';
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
 const err=async f=>{try{await f();}catch(e){return e;}throw Error('expected a refusal');};
 let s=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const pat=s.patients[0].id,otherDoc=s.providers[0].id;
 const nurseProv=(await cmd('provider',{name:'التمريض',department:'التمريض',branch:'حدائق الأهرام'})).id;
 const erDoc=(await cmd('provider',{name:'دكتور طوارئ',department:'الطوارئ',branch:'حدائق الأهرام'})).id;
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book']});
 for(const m of [3,4,5])await cmd('member',{admin_id:id(m),capabilities:['view','book','execute','collect']});
 await cmd('service',{code:'0000186',name:'جلسة بخار نيبولايزر',department:'الطوارئ',price:200,minutes:10,bom:[]});
 await cmd('service',{code:'SUT',name:'خياطة جرح',department:'الطوارئ',price:300,minutes:10,bom:[]});
 for(const [prov,code,rate] of [[nurseProv,'0000186',0],[nurseProv,'SUT',0],[erDoc,'SUT',10],[erDoc,'0000186',10]]){
  const ag=(await cmd('agreement',{provider_id:prov,service_code:code,rate,from:yday,to:'2030-01-01',reference:'AG-'+code+rate})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);}
 for(const p of [nurseProv,erDoc,otherDoc])await cmd('availability',{provider_id:p,starts_at:day+'T04:00:00Z',ends_at:day+'T21:00:00Z'});
 // the live gates (20261126050000) on the PGlite base: provider_serves_code by name; stub = the rule before this file (own department)
 await owner(`create table test_restricted(provider_id uuid, department text);
  create function clinic_reception.provider_restricted_departments(p uuid) returns text[] language sql stable as $$select coalesce(array_agg(department), array[]::text[]) from test_restricted where provider_id=p$$;
  create function clinic_reception.provider_serves_code(p_provider uuid, p_department text, p_code text, p_day date default null) returns boolean
  language sql stable security definer set search_path = pg_catalog, public as $$
    select exists(select 1 from clinic_reception.providers p join clinic_reception.services s on s.workspace_id=p.workspace_id and s.code=p_code and s.active
                   where p.id=p_provider and p.active and p.department=coalesce(nullif(btrim(coalesce(p_department,'')),''), s.department))$$;
  update clinic_reception.workspaces set mode='live' where id='${ws}'; update clinic_reception.settings set live_enabled=true, cutover_at=now();`);
 for(const [sig,pairs] of [['clinic_reception.workspace_command(uuid,text,jsonb,uuid)',[["and active and department=s.department;","and active and clinic_reception.provider_serves_code(id,s.department,s.code,null);"]]],
   ['clinic_reception.service_operation(uuid,text,jsonb,uuid)',[["active and department=s.department) then raise exception 'راجع الخدمة وطبيبها'","active and clinic_reception.provider_serves_code(id,s.department,s.code,null)) then raise exception 'راجع الخدمة وطبيبها'"],
     ["active and department=o.snapshot->>'department') then raise exception","active and clinic_reception.provider_serves_code(id,o.snapshot->>'department',o.snapshot->>'code',null)) then raise exception"]]]]){
  let d=(await owner('select pg_get_functiondef($1::regprocedure) d',[sig]))[0].d;
  for(const [a,b] of pairs){assert.equal(d.split(a).length,2,'anchor once: '+a);d=d.replace(a,b);}await owner(d);}
 await owner(fs.readFileSync('supabase/migrations/20261202110000_nurse_performer.sql','utf8'));
 await owner(fs.readFileSync('supabase/migrations/20261202260000_booking_nurse_performer_default.sql','utf8'));
 s=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const sv=c=>s.services.find(x=>x.code===c).id;
 assert.equal(s.services.find(x=>x.code==='SUT').nursing,false,'«خياطة جرح» is not flagged nursing');
 // BEFORE: «التمريض» on an ER service is refused
 await as(3);let e=await err(()=>cmd('book',{patient_id:pat,provider_id:nurseProv,service_id:sv('0000186'),starts_at:day+'T06:00Z'}));
 assert.match(e.message,/الطبيب خارج تخصص الخدمة/,'before: refused');
 await owner(fs.readFileSync(MIG,'utf8'));
 e=await err(()=>owner(fs.readFileSync(MIG,'utf8')));assert.match(e.message,/تم تطبيق هذا الملف من قبل/,'second apply refused');await db.exec('rollback');
 // AFTER (reception)
 await as(3);
 const ap1=(await cmd('book',{patient_id:pat,provider_id:nurseProv,service_id:sv('0000186'),starts_at:day+'T07:00Z'})).id;
 e=await err(()=>cmd('book',{patient_id:pat,provider_id:otherDoc,service_id:sv('0000186'),starts_at:day+'T08:00Z'}));
 assert.match(e.message,/الطبيب خارج تخصص الخدمة/,'other-department doctor still refused');
 const ap2=(await cmd('book',{patient_id:pat,provider_id:erDoc,service_id:sv('SUT'),starts_at:day+'T09:00Z'})).id;
 // snapshot (reception): ER codes listed for «التمريض» only
 s=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const sc=s.provider_service_scopes||{};
 assert.deepEqual([...(sc[nurseProv]||[])].sort(),['0000186','SUT'],'nursing scope = ER codes');
 assert.equal((sc[otherDoc]||[]).includes('0000186'),false,'other doctor not offered');
 // order_add of an ER service to the nursing visit, then «تنفيذ»
 const v1=(await cmd('arrive',{id:ap1})).id;await cmd('order_add',{visit_id:v1,service_id:sv('SUT'),provider_id:nurseProv,quantity:1});
 e=await err(()=>cmd('order_add',{visit_id:v1,service_id:sv('SUT'),provider_id:otherDoc,quantity:1}));assert.match(e.message,/راجع الخدمة وطبيبها/);
 const ord=async(v,c)=>(await owner("select o.* from clinic_reception.orders o join clinic_reception.services x on x.id=o.service_id where o.visit_id=$1 and x.code=$2 order by o.created_at",[v,c]))[0];
 // finance posting of a live execution is not part of the PGlite base: executions run on the trial mode (same gates, patched above)
 await owner("update clinic_reception.workspaces set mode='trial' where id=$1",[ws]);await as(3);
 let o=await ord(v1,'SUT');assert.equal((await owner('select clinic_reception.order_is_nursing($1) n',[o.id]))[0].n,true,'ER order of «التمريض» = nursing');
 e=await err(()=>cmd('execute',{id:o.id,additional_confirmed:false}));assert.equal(e.hint,'performer_required','asks «مين نفّذ الخدمة؟»');
 e=await err(()=>cmd('execute',{id:o.id,additional_confirmed:false,performer_id:id(3)}));assert.equal(e.hint,'performer_invalid','reception is not a performer');
 await cmd('execute',{id:o.id,additional_confirmed:false,performer_id:id(4)});o=await ord(v1,'SUT');
 assert.equal(o.status,'completed');assert.equal(o.performed_by,id(4));assert.equal(o.executed_by,id(3));assert.equal(+o.doctor_fee,0,'no doctor fee (0% unit)');
 o=await ord(v1,'0000186');await cmd('execute',{id:o.id,additional_confirmed:false,performer_id:id(4)});o=await ord(v1,'0000186');assert.equal(o.status,'completed');assert.equal(+o.price,200);
 // the real ER doctor: unchanged (not nursing, no performer needed, fee 10%)
 const v2=(await cmd('arrive',{id:ap2})).id;o=await ord(v2,'SUT');
 assert.equal((await owner('select clinic_reception.order_is_nursing($1) n',[o.id]))[0].n,false,'ER doctor order not nursing');
 await cmd('execute',{id:o.id,additional_confirmed:false});o=await ord(v2,'SUT');assert.equal(o.status,'completed');assert.equal(o.performed_by,null);assert.equal(+o.doctor_fee,30);
 // management restriction in «الطوارئ» is respected; «التمريض المنزلي» is not «التمريض»
 const home=(await (async()=>{await as(1);return cmd('provider',{name:'تمريض منزلي',department:'التمريض المنزلي',branch:'حدائق الأهرام'});})()).id;
 const serves=async(p,d,c)=>(await owner('select clinic_reception.provider_serves_code($1,$2,$3,null) v',[p,d,c]))[0].v;
 assert.equal(await serves(nurseProv,'الطوارئ','0000186'),true);assert.equal(await serves(nurseProv,null,'0000186'),true);
 assert.equal(await serves(nurseProv,'الباطنة','0000186'),false,'only as an ER service');
 assert.equal(await serves(home,'الطوارئ','0000186'),false,'home nursing not included');
 await owner('insert into test_restricted values($1,$2)',[nurseProv,'الطوارئ']);assert.equal(await serves(nurseProv,'الطوارئ','0000186'),false,'restricted');
 await owner('delete from test_restricted');
 // privileges
 for(const f of ['clinic_reception.er_nursing_serves(uuid,text,text)','clinic_reception.provider_serves_code(uuid,text,text,date)','clinic_reception.order_is_nursing(uuid)','clinic_reception.snapshot_before_er_nursing(uuid,date,date)'])
  assert.equal((await owner("select has_function_privilege('authenticated',$1,'execute') v",[f]))[0].v,false,'no client access: '+f);
 assert.equal((await owner("select has_function_privilege('authenticated','public.clinic_reception_snapshot(uuid,date,date)','execute') v",[]))[0].v,true);
 // rollback (back on the live mode for the snapshot check)
 await owner("update clinic_reception.workspaces set mode='live' where id=$1",[ws]);
 await owner(fs.readFileSync(RB,'utf8'));
 assert.equal(await serves(nurseProv,'الطوارئ','SUT'),false,'rollback: back to own department');
 await as(3);e=await err(()=>cmd('book',{patient_id:pat,provider_id:nurseProv,service_id:sv('0000186'),starts_at:day+'T11:00Z'}));assert.match(e.message,/الطبيب خارج تخصص الخدمة/);
 s=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});assert.equal(((s.provider_service_scopes||{})[nurseProv]||[]).length,0,'rollback: snapshot clean');
 await owner(fs.readFileSync(MIG,'utf8'));
 console.log('PASS ER services by nursing (PGlite, live, reception): book/order_add/execute ER with «التمريض», other-department doctor refused, ER doctor unchanged, snapshot scope, performer required → nurse, doctor_fee 0, restriction, privileges, rollback + re-apply');
})().catch(e=>{console.error(e);process.exit(1);});
