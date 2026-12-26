// ci:fast
// 20261224350000 «المريض يدفع دلوقتي» from one server function. PGlite on the real reception commands + entity kinds + hidden money + #1778's shares.
// Before the file (asserted): «وردية حد تاني» accepts the full price of a covered service, and the review window shows it as the patient's.
// After it: random lines (cash / discount / letter, piaster prices) → asked = invoiced on every one; 'due', 'shares', the
// cross-shift limit and the review window give the same amount; package totals from one place; hidden money; rights; exact rollback; the live file.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto'),{prereq,mig}=require('./helpers/entity-kinds-db.cjs'),base=require('./helpers/collect-share-db.cjs'),beside=require('./helpers/pays-now-db.cjs');
const N='20261224350000_patient_pays_now',MIG=mig(N),RB=fs.readFileSync(`supabase/rollbacks/${N}.rollback.sql`,'utf8'),LIVE=fs.readFileSync('tests/patient-pays-now-live-rollback.sql','utf8');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];
assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);assert.match(MIG,/set local lock_timeout = '5s'/);
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages','package_offers','reception_contracts_controls','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere']);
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
 // what is live next to it: #1778, the cross-shift request, the review window, the custom package
 await db.exec('reset role');await db.exec(mig('20261224220000_collect_shares'));
 await beside(db);
 // this file's own rounding helper is exact, like live since 2026-12-23
 let seed=20261224;const rnd=()=>(seed=(seed*1103515245+12345)%2147483648)/2147483648,pick=a=>a[Math.floor(rnd()*a.length)];
 // a waiting line with any price / discount / coverage on a visit of its own
 const line=async()=>{const cov=pick([0,33.33,50,72.5,100]),v=await visit(SESS,cov?letter():{}),o=(await su('select id from clinic_reception.orders where visit_id=$1',[v]))[0].id;
  await su('update clinic_reception.orders set price=$2,discount=$3 where id=$1',[o,pick([100.01,33.33,449.99,300,87.5,0.05]),pick([0,0,10,33.33])]);if(cov)await su("update clinic_reception.order_quotes set snapshot=snapshot||jsonb_build_object('coverage',$2::numeric) where order_id=$1",[o,cov]);return {v,o};};
 const arrDue=v=>arr('due',{visit_id:v}),asked=async(rows)=>{let bad=0,sum=0;for(const {v,o} of rows){const d=await arrDue(v),ask=+d.to_collect,pt=+d.patient_total;if(d.pays_now){assert.equal(+d.pays_now.to_collect,ask);assert.equal(+d.pays_now.waiting,ask);assert.equal(+d.pays_now.advance,ask);}
  await cmd('execute',{id:o});const i=(await su('select amount,payer_amount from clinic_reception.invoices where order_id=$1',[o]))[0],inv=Math.round((i.amount-i.payer_amount)*100)/100;if(ask!==inv||pt!==inv||Math.abs(d.payer_total-i.payer_amount)>0.001)bad++;sum++;}return {bad,sum};};
 await be(3);const lines=async k=>{const r=[];for(let i=0;i<k;i++)r.push(await line());return r;};
 // ===== before
 await be(1);const reg=(await cmd('register',{name:'خزينة الليل',direction:'both'})).id;await be(2);const sh=(await cmd('shift_open',{register_id:reg})).id;await be(3);
 const xs=(v,amount)=>rpc('clinic_reception_cross_shift',{p_workspace:w,p_action:'request',p_payload:{visit_id:v,shift_id:sh,amount,method:'cash'},p_token:randomUUID()});
 {const v=await visit(SESS,letter());const r=await xs(v,300);assert.equal(r.status,'pending');}          // 60 on the patient, 300 accepted
 const review=async v=>{const p=await one('select patient_id from clinic_reception.visits where id=$1',[v]);return (await rpc('clinic_reception_collect_review',{p_workspace:w,p_patient:p})).visits[0].services[0];};
 {const s=await review(await visit(SESS,letter()));assert.deepEqual([+s.amount,+s.payer_amount],[300,0]);}
 // ===== the file: twice refused, exact rollback, on again
 const before=await sig();await db.exec('reset role');await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');await db.exec(RB);assert.equal(await sig(),before,'exact rollback');await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/مش متطبّق/);await db.exec('rollback');await db.exec(MIG);await be(3);
 // ===== after: asked = invoiced, on every line
 const now=await asked(await lines(60));assert.deepEqual(now.bad,0,'asked = invoiced on '+now.sum+' lines');
 // one visit with everything: a letter line, a cash line, an executed one; 'due' = 'shares' = the cross-shift limit
 {const v=await visit(SESS,letter());await cmd('order_add',{visit_id:v,service_id:SCAN,provider_id:provider,quantity:'1'});let d=await arrDue(v),s=(await arr('shares',{visit_ids:[v]})).visits;assert.deepEqual([+d.to_collect,s.length,+s[0].to_collect,+s[0].waiting,+s[0].payer,+s[0].invoices],[1060,1,1060,1060,240,0]);
  await assert.rejects(()=>xs(v,1060.01),/المطلوب على الزيارة \(1060/);
  await cmd('execute',{id:d.lines[0].order_id});d=await arrDue(v);assert.deepEqual([+d.pays_now.to_collect,+d.pays_now.waiting,+d.pays_now.invoices,+d.pays_now.advance],[1060,1000,60,1000]);assert.equal((await xs(v,1060)).status,'pending');}
 // the review window: a waiting covered service shows the patient's part and who pays the rest
 {const s=await review(await visit(SESS,letter()));assert.deepEqual([+s.amount,+s.payer_amount,+s.patient_due,s.payer],[300,240,60,'شركة تأمين تجربة']);const c=await review(await visit(SESS));assert.deepEqual([+c.amount,+c.payer_amount,+c.patient_due,c.payer],[300,0,300,null]);}
 // the custom package: one total; the form asks for it
 {const cp=(a,p)=>rpc('clinic_reception_custom_package',{p_workspace:w,p_action:a,p_payload:p});assert.deepEqual(await cp('quote',{price_per_visit:'167.55',visits:'7',upfront_discount:'12.5'}),{total:1026.24});assert.equal((await cp('quote',{price_per_visit:'',visits:''})).total,null);
  await cp('request',{patient_id:await pat(),provider_id:provider,service_id:SESS,visits:7,price_per_visit:167.55,first_percent:50,upfront_discount:12.5,token:randomUUID()});assert.equal(+(await cp('list',{})).items[0].total,1026.24);}
 // hidden money, no access, rights
 const v0=await visit(SESS);await su("update public.scope_now set v='none'");assert.equal((await arrDue(v0)).pays_now,undefined);assert.deepEqual(await arr('shares',{visit_ids:[v0]}),{rows:[],money_hidden:true});await su("update public.scope_now set v='all'");
 await su("insert into admins(id,role,active) values($1,'reception',true) on conflict do nothing",[id(4)]);await be(4);await assert.rejects(()=>arr('shares',{visit_ids:[v0]}),/صلاحية|مساحة/);await be(3);
 for(const f of ['clinic_reception.visit_pays_now(uuid)','clinic_reception.custom_package_total(numeric,int,numeric)','clinic_reception.order_share(uuid)','clinic_reception.arrival_before_pays_now(uuid,text,jsonb)'])assert.equal(await one(`select has_function_privilege('authenticated','${f}','execute')`),false,f);
 assert.deepEqual([await one("select has_function_privilege('authenticated','public.clinic_reception_arrival(uuid,text,jsonb)','execute')"),await one("select has_function_privilege('anon','public.clinic_reception_arrival(uuid,text,jsonb)','execute')")],[true,false]);
 // a later change of one of the functions stops the rollback
 await db.exec('reset role');const cr=await one("select pg_get_functiondef('public.clinic_reception_collect_review(uuid,uuid)'::regprocedure)");await db.exec('reset role');await db.exec(cr.replace('declare','declare later int;'));await assert.rejects(()=>db.exec(RB),/اتغيّرت بعد الملف ده/);await db.exec('rollback');await db.exec(cr);
 await db.exec(RB);assert.equal(await sig(),before);await db.exec('reset role');
 // the live dry-run file, on this database
 await db.exec("create schema if not exists auth;create table if not exists auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);select set_config('test.ws_mode',(select mode from clinic_reception.workspaces limit 1),false)");
 const lr=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW)console.table(lr);for(const r of lr)assert.equal(r.ok,true,r.chk+' '+r.detail);assert(lr.length>=9);assert.equal(await sig(),before,'nothing kept');
 console.log('PASS patient pays now: asked = invoiced on '+now.sum+' random lines; one amount in due / shares / cross-shift / review; package total; rights; exact rollback; live file');
}catch(e){console.error('FAIL',e.message,e.where||'',(e.internalQuery||'').slice(0,800),e.stack);process.exit(1);}
process.exit(0);})();
