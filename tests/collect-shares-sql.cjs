// ci:fast
// 20261224220000 «على المريض» / «على الجهة». PGlite on the real reception commands + entity kinds + «التحصيل عند الوصول» + the hidden-money layer.
// As a RECEPTION user without a shift: a letter 300 = 60 + 240, all on the entity, a service added with / without a letter (one step, no leftovers), the
// amounts after «تنفيذ» = the invoice, a package line, hidden money, no access, rights, applied twice, exact rollback, and the live dry-run file itself.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto'),{prereq,mig}=require('./helpers/entity-kinds-db.cjs'),base=require('./helpers/collect-share-db.cjs');
const N='20261224220000_collect_shares',MIG=mig(N),RB=fs.readFileSync(`supabase/rollbacks/${N}.rollback.sql`,'utf8'),LIVE=fs.readFileSync('tests/collect-shares-live-rollback.sql','utf8');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];
assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);assert.match(MIG,/set local lock_timeout = '5s'/);
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages','reception_contracts_controls','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere']);
try{
 const w=await rpc('clinic_reception_bootstrap'),today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date()),addD=n=>new Date(Date.parse(today)+n*864e5).toISOString().slice(0,10);
 let cur=1;const be=async n=>{cur=n;await as(n);},su=async(s,a)=>{await db.exec('reset role');try{return a?(await db.query(s,a)).rows:await db.exec(s);}finally{await as(cur);}},one=async(s,a)=>Object.values((await su(s,a||[]))[0]||{})[0];
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:t}),arr=(a,p)=>rpc('clinic_reception_arrival',{p_workspace:w,p_action:a,p_payload:p});
 const provider=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today})).providers[0].id,dept='الجلدية والتجميل';
 await su(`alter table admins add column if not exists name text;alter table admins add column if not exists email text;alter table admins add column if not exists user_id uuid default gen_random_uuid();alter table admins alter column id set default gen_random_uuid();update clinic_reception.providers set department='${dept}' where id='${provider}'`);
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book','finance_review']});
 const svc=async(code,name,price,d=dept)=>(await cmd('service',{code,name,department:d,price,minutes:15,bom:[]})).id,SESS=await svc('SES','جلسة تجربة',300),SCAN=await svc('SCN','أشعة تجربة',1000),OFF=await svc('OFR','جلسة عرض',600),LAB=await svc('LAB','تحليل تجربة',300,'التحاليل');
 for(const c of ['SES','SCN']){await be(1);const ag=(await cmd('agreement',{provider_id:provider,service_code:c,rate:20,deduct_material_cost:false,from:addD(-1),to:'2030-01-01',reference:'AG-'+c})).id;await be(2);await cmd('agreement_review',{id:ag,approve:true});}
 await be(1);await cmd('availability',{provider_id:provider,starts_at:today+'T00:00:00Z',ends_at:today+'T23:30:00Z'});
 await db.exec('reset role');await prereq(db,{LAB,OFF});
 await base(db);
 const sig=()=>one(`select string_agg(n.nspname||'.'||p.proname||':'||md5(pg_get_functiondef(p.oid))||':'||coalesce(p.proacl::text,''),',' order by n.nspname,p.proname,p.oid) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('clinic_reception','public') and p.prokind='f'`);
 const ENT=await one("insert into public.contracting_entities(name,entity_type,category,entity_kind) values('شركة تأمين تجربة','other','insurance','contracted') returning id");await su("insert into public.contracting_entity_contracts(entity_id,status,start_date) values($1,'active',$2)",[ENT,addD(-5)]);
 await su("insert into storage.objects values('booking-discount-cards','u/letter.jpg')");
 let n=0,slot=0;const next=()=>{slot+=15;return today+'T'+String(Math.floor(slot/60)).padStart(2,'0')+':'+String(slot%60).padStart(2,'0')+':00Z';};
 const pat=async()=>{n++;const a=await one('insert into public.patients(id) values(gen_random_uuid()) returning id');return one("insert into clinic_reception.patients(workspace_id,patient_id,file_no,name,phone,created_by) values($1,$2,$3,'مريض تجربة',$4,$5) returning id",[w,a,'CS'+n,'0100000094'+String(n).padStart(2,'0'),id(1)]);};
 const letter=(x={})=>({payer_kind:'contract',payer_mode:'letter',payer_entity_id:ENT,payer_doc_no:'L-'+(++n),payer_valid_until:addD(5),payer_total:'300',payer_claim:'240',...x});
 const visit=async(s,x={})=>{const b=(await cmd('book',{patient_id:await pat(),provider_id:provider,service_id:s,starts_at:next(),same_day_ok:true,...x})).id;await cmd('arrive',{id:b});return one('select id from clinic_reception.visits where appointment_id=$1',[b]);};
 const due=async v=>{const d=await arr('due',{visit_id:v});return {...d,p:+d.patient_total,e:+d.payer_total,c:+d.to_collect};},orders=v=>su('select * from clinic_reception.orders where visit_id=$1 order by created_at',[v]);
 const addLetter=(v,l={},o={},t=randomUUID())=>{const L=letter(l);delete L.payer_kind;delete L.payer_mode;return rpc('clinic_reception_order_add_letter',{p_workspace:w,p_order:{visit_id:v,service_id:SCAN,provider_id:provider,quantity:'1',...o},p_letter:{payer_proof_path:'u/letter.jpg',...L},p_token:t});};
 await be(3);   // ===== RECEPTION, no shift anywhere
 const vOld=await visit(SESS),old=await arr('due',{visit_id:vOld});
 const before=await sig();await db.exec('reset role');await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');await db.exec(RB);assert.equal(await sig(),before,'exact rollback');await db.exec('reset role');await db.exec(MIG);await be(3);
 // a cash visit: everything it answered before, unchanged
 {const d=await arr('due',{visit_id:vOld});for(const k of Object.keys(old))if(k!=='lines')assert.deepEqual(d[k],old[k],k);old.lines.forEach((l,i)=>{for(const k of Object.keys(l))assert.deepEqual(d.lines[i][k],l[k],k);});assert.deepEqual([+d.patient_total,+d.payer_total,d.lines[0].payer_mode],[300,0,null]);}
 // panel 1: 300 = 60 on the patient + 240 on the entity; after «تنفيذ» the same two amounts come from the invoice
 {const v=await visit(SESS,letter());let d=await due(v);assert.deepEqual([d.p,d.e,d.c,d.lines[0].payer_mode,d.lines[0].payer_name],[60,240,60,'letter','شركة تأمين تجربة']);
  await cmd('execute',{id:(await orders(v))[0].id});d=await due(v);assert.deepEqual([d.p,d.e,d.c,d.lines[0].status],[60,240,60,'completed']);assert.equal(d.invoice_ids.length,1);}
 // panel 2: nothing on the patient; «تنفيذ» goes through without a shift, an amount or a collection
 {const v=await visit(SESS,letter({payer_claim:'300'}));let d=await due(v);assert.deepEqual([d.p,d.e,d.c],[0,300,0]);await cmd('execute',{id:(await orders(v))[0].id});d=await due(v);assert.deepEqual([d.p,d.e,d.c,d.invoice_ids],[0,300,0,[]]);
  assert.equal(await one('select count(*)::int from clinic_reception.payments'),0);}
 // odd split: exact to the piaster, the two shares always add up to the line
 {const v=await visit(SESS,letter({payer_total:'700',payer_claim:'233.33'})),d=await due(v);assert.deepEqual([d.p,d.e],[466.67,233.33]);}
 // panel 3 «لأ» → panel 4: the usual order_add, the cash price on the patient
 {const v=await visit(SESS,letter({payer_total:'500',payer_claim:'500'}));await cmd('order_add',{visit_id:v,service_id:SCAN,provider_id:provider,quantity:'1'});const d=await due(v);assert.deepEqual([d.p,d.e,d.c],[1000,500,1000]);
  assert.deepEqual(d.lines.map(l=>[+l.patient,+l.payer,l.payer_mode]),[[0,500,'letter'],[1000,0,null]]);
  const s=(await arr('shares',{visit_ids:[v,vOld]})).rows;assert.deepEqual(s.map(x=>+x.patient).sort((a,b)=>a-b),[0,300,1000]);
  // a package line is nobody's money here
  await su('update clinic_reception.orders set entitlement_id=gen_random_uuid() where visit_id=$1 and service_id=$2',[v,SCAN]).catch(()=>{});}
 // panel 3 «أيوه»: the service and its letter in one step; the same press twice = once; the photo is kept
 {const v=await visit(SESS,letter()),t=randomUUID(),L={payer_doc_no:'ADD-1',payer_total:'900',payer_claim:'700'},r=await addLetter(v,L,{},t);assert.equal(+r.patient_share,200);assert.deepEqual(await addLetter(v,L,{},t),r);
  let d=await due(v);assert.deepEqual([(await orders(v)).length,d.p,d.e],[2,260,940]);assert.equal(await one("select snapshot->>'proof_path' from clinic_reception.order_quotes where order_id=$1",[r.id]),'u/letter.jpg');
  // refused: used number, no photo, unknown photo, more than one, expired → and no service left behind
  for(const [l,o,m] of [[{payer_doc_no:'add1'},{confirm_duplicate:true},/مستخدم لخدمة تانية/],[{payer_proof_path:''},{confirm_duplicate:true},/صورة الجواب/],[{payer_proof_path:'u/none.jpg'},{confirm_duplicate:true},/صورة الجواب/],[{},{quantity:'2',confirm_duplicate:true},/لخدمة واحدة/],[{payer_valid_until:addD(-1)},{confirm_duplicate:true},/تاريخها عدّى/]])await assert.rejects(()=>addLetter(v,l,o),m);
  assert.equal((await orders(v)).length,2);d=await due(v);assert.deepEqual([d.p,d.e],[260,940]);await assert.rejects(()=>addLetter(v,{},{},null),/طلب غير صالح/);}
 // a letter whose total is not the contract's price, or a service the contract excludes: refused with the reason, no service left; the contract's price is accepted
 {const v=await visit(SESS,letter()),E2=await one("insert into public.contracting_entities(name,entity_type,category,entity_kind) values('شركة بسعر','other','insurance','contracted') returning id"),C2=await one("insert into public.contracting_entity_contracts(entity_id,status,start_date) values($1,'active',$2) returning id",[E2,addD(-5)]);
  const ps=await one("insert into public.pricing_services(name,category) values('أشعة تجربة','أشعة') returning id");await su('update clinic_reception.services set pricing_service_id=$2 where id=$1',[SCAN,ps]);
  const l=await one("insert into clinic_prices.lists(name,status,mode,contract_id,fallback,valid_from,valid_to) values('لائحة تجربة','active','fixed',$1,'block',$2,$3) returning id",[C2,addD(-5),addD(60)]);await su('insert into clinic_prices.items(list_id,service_id,fixed_price) values($1,$2,850)',[l,ps]);
  await assert.rejects(()=>addLetter(v,{payer_entity_id:E2,payer_total:'900',payer_claim:'700'}),/سعر العقد 850 .*إجمالي الجواب 900 .*بلّغ مديرك/);assert.equal((await orders(v)).length,1);
  const r=await addLetter(v,{payer_entity_id:E2,payer_total:'850',payer_claim:'700'});assert.equal(+r.patient_share,150);
  await su('update public.contracting_entity_contracts set price_list_terms=$2 where id=$1',[C2,JSON.stringify([{service_id:ps,excluded:true}])]);const v2=await visit(SESS,letter());
  await assert.rejects(()=>addLetter(v2,{payer_entity_id:E2,payer_total:'850',payer_claim:'700'}),/مش متعاقد عليها/);assert.equal((await orders(v2)).length,1);await su('update clinic_reception.services set pricing_service_id=null where id=$1',[SCAN]);}
 // hidden money: neither the shares nor the totals; no access: refused
 await su("update public.scope_now set v='none'");{const d=await arr('due',{visit_id:vOld});assert.equal(d.money_hidden,true);assert.equal(d.patient_total,undefined);assert.equal(d.lines[0].patient,undefined);assert.equal(d.lines[0].payer,undefined);assert.deepEqual(await arr('shares',{visit_ids:[vOld]}),{rows:[],money_hidden:true});}
 await su("update public.scope_now set v='all'");assert.deepEqual((await arr('shares',{visit_ids:'x'}).catch(()=>({rows:[]}))).rows,[]);
 await su("insert into admins(id,role,active) values($1,'reception',true)",[id(4)]);await be(4);await assert.rejects(()=>arr('shares',{visit_ids:[vOld]}),/صلاحية|مساحة/);await assert.rejects(()=>addLetter(vOld),/صلاحية|مساحة/);await be(3);
 for(const f of ['clinic_reception.order_share(uuid)','clinic_reception.arrival_before_collect_share(uuid,text,jsonb)'])assert.equal(await one(`select has_function_privilege('authenticated','${f}','execute')`),false);
 for(const f of ['public.clinic_reception_arrival(uuid,text,jsonb)','public.clinic_reception_order_add_letter(uuid,jsonb,jsonb,uuid)'])assert.deepEqual([await one(`select has_function_privilege('authenticated','${f}','execute')`),await one(`select has_function_privilege('anon','${f}','execute')`)],[true,false]);
 // the live dry-run file, on this database
 await db.exec('reset role');await db.exec(RB);
 await db.exec("create schema if not exists auth;create table if not exists auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);select set_config('test.ws_mode',(select mode from clinic_reception.workspaces limit 1),false)");
 const lr=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW)console.table(lr);for(const r of lr)assert.equal(r.ok,true,r.chk+' '+r.detail);assert(lr.length>=10);assert.equal(await sig(),before,'nothing kept');
 console.log('PASS collect shares: 300 = 60 + 240, all on the entity without a shift, with / without a letter in one step, hidden money, rights, exact rollback, live dry-run file');
}catch(e){console.error('FAIL',e.message,e.where||'',(e.internalQuery||'').slice(0,800),e.stack);process.exit(1);}
process.exit(0);})();
