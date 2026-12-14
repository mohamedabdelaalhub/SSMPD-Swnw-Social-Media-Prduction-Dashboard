// ci:fast
// 20261214220000 — follow-up of «تنازل الطبيب» (owner answers 2026-12-14): (1) the permanent contract waiver goes to the PATIENT like the
// per-line waiver (auto at order time + on approval for open «ordered» lines; share = the line_relief_share formula with the doctor's
// normal rate fee_rate_base; doctor fee 0 at execution); (2) the desk «حساب الطبيب» ('detail') and the accounting doctor_dues ADD
// waived_cases with fee 0 + «اتنازل عن أتعابه» + how / who / when, every other key unchanged. PGlite, reception bridge boot (real commands
// + execute), the real live fee_rate (helpers/line-relief-prereqs.cjs) + the real 20261214170000; the desk / dues bases are stand-ins with
// the live signatures (the finance stack is not in this boot; the live dry-run uses the real ones). Exact rollback; live body == body.
const boot=require('./helpers/reception-bridge.cjs'),prereqs=require('./helpers/line-relief-prereqs.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const BASE=fs.readFileSync('supabase/migrations/20261214170000_exceptional_discount_doctor_waiver.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261214220000_doctor_waiver_followup.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261214220000_doctor_waiver_followup.rollback.sql','utf8');
{const L=fs.readFileSync('tests/doctor-waiver-followup-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(L.trim(),/rollback;$/);}
(async()=>{const x=await boot([]),{db,as,call,key,id}=x;
try{
 const owner=async(q,v)=>{await db.exec('reset role');return (await db.query(q,v)).rows;};
 await db.exec('reset role');
 await db.exec(`insert into admins(id,name,role) values('${id(5)}','المدير العام','general_manager'),('${id(6)}','د. متنازل','sono_doctor');`);
 await prereqs(db);await db.exec(BASE);
 // stand-ins of the live desk / dues (same signatures; a fixed answer so «nothing else changed» is checkable)
 await db.exec(`create function public.lr_refuse(m text) returns jsonb language plpgsql as $r$begin raise exception '%',m;end$r$;
  create function public.clinic_reception_doctor_payout(p_action text,p_payload jsonb,p_token uuid default null) returns jsonb language sql security definer set search_path=pg_catalog,public as $f$
   -- like the live base: 'detail' finds the provider by provider_id IN the payload's workspace_id, else it refuses
   select case when p_action<>'detail' then jsonb_build_object('doctors','[]'::jsonb)
          when exists(select 1 from clinic_reception.providers pr where pr.id=nullif(p_payload->>'provider_id','')::uuid and pr.workspace_id=nullif(p_payload->>'workspace_id','')::uuid)
          then jsonb_build_object('name','د. متنازل','state','ready','payable',1540,'held',200,'invoices','[]'::jsonb,'limit',jsonb_build_object('balance',2040,'cap',1540))
          else public.lr_refuse('الطبيب غير موجود') end $f$;
  grant execute on function public.clinic_reception_doctor_payout(text,jsonb,uuid) to authenticated;
  create function clinic_finance.doctor_dues(p_doctor text,p_from date,p_to date) returns jsonb language sql stable security definer set search_path=pg_catalog,public as $f$
   -- like the live base (20261108250000): an empty / reversed period is refused
   select case when p_from is null or p_to is null or p_from>p_to then public.lr_refuse('راجع فترة الكشف')
          else jsonb_build_object('doctor',p_doctor,'dues',jsonb_build_object('balance',2040,'available_now',1540),'lines','[]'::jsonb) end $f$;`);
 const def=async f=>(await db.query("select pg_get_functiondef($1::regprocedure) d",[f])).rows[0].d;
 const before={rpc:await def('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)'),desk:await def('public.clinic_reception_doctor_payout(text,jsonb,uuid)'),dues:await def('clinic_finance.doctor_dues(text,date,date)'),
  con:(await db.query("select pg_get_constraintdef(oid) d from pg_constraint where conname='line_reliefs_confirm_mode_check'")).rows[0].d};
 // ---------- fixture: a 40% doctor on KSHF + SESS, linked to his account ----------
 await as(1);const w=await call('clinic_reception_bootstrap');const cmd=(a,p,k=key())=>call('clinic_reception_command',[w,a,p,k]);
 const LR=(a,p,k=key())=>call('clinic_reception_line_relief',[w,a,p||{},k]);
 const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 let s=await call('clinic_reception_snapshot',[w,day,day]);const pro=s.providers[0].id;
 await cmd('member',{admin_id:id(4),capabilities:['view','book','execute','collect']});await cmd('member',{admin_id:id(2),capabilities:['view','review']});
 await cmd('service',{code:'KSHF',name:'كشف استشاري',department:s.providers[0].department,price:1000,minutes:15,bom:[]});
 await cmd('service',{code:'SESS',name:'جلسة',department:s.providers[0].department,price:800,minutes:15,bom:[]});
 const ag=(await cmd('agreement',{provider_id:pro,service_code:'KSHF',rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2030-01-01',reference:'AG-W'})).id;
 const ag2=(await cmd('agreement',{provider_id:pro,service_code:'SESS',rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2030-01-01',reference:'AG-S'})).id;
 await as(2);await cmd('agreement_review',{id:ag,approve:true});await cmd('agreement_review',{id:ag2,approve:true});
 const C=(await owner("insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,basis,base_scope,deduction,refund_policy,reference,status,payload,created_by,token) values('EMP-DOC','د. متنازل','KSHF','2020-01-01','2030-12-31',40,'performed','service','none','proportional_revenue','C-W','active','{}',$1,gen_random_uuid()) returning id",[id(1)]))[0].id;
 await owner("update clinic_reception.doctor_agreements set finance_contract_id=$1 where id in ($2,$3)",[C,ag,ag2]);
 await owner("update clinic_reception.providers set doctor_key='EMP-DOC' where id=$1",[pro]);await owner("insert into clinic_people.people(admin_id,doctor_key) values($1,'EMP-DOC')",[id(6)]);
 await as(1);await cmd('availability',{provider_id:pro,starts_at:new Date(Date.now()-3600e3).toISOString(),ends_at:new Date(Date.now()+12*3600e3).toISOString()});
 s=await call('clinic_reception_snapshot',[w,day,day]);const K=s.services.find(v=>v.code==='KSHF').id,S=s.services.find(v=>v.code==='SESS').id;
 const pats=(await owner("select id from clinic_reception.patients where workspace_id=$1 order by file_no",[w])).map(r=>r.id);
 let slot=0;const visit=async(svc,i)=>{await as(4);const b=(await cmd('book',{patient_id:pats[i%pats.length],provider_id:pro,service_id:svc,starts_at:new Date(Math.ceil(Date.now()/900e3)*900e3+(slot++)*900e3).toISOString(),source:'phone',same_day_ok:true,confirm_duplicate:true})).id;
  const v=(await cmd('arrive',{id:b})).id;return (await owner('select id from clinic_reception.orders where visit_id=$1',[v]))[0].id;};
 const ord=async o=>(await owner('select * from clinic_reception.orders where id=$1',[o]))[0];
 const waiverOf=async o=>(await owner("select * from clinic_reception.line_reliefs where order_id=$1 and kind='waiver' and status='approved'",[o]))[0];
 const shareOf=async o=>(await owner('select clinic_reception.line_relief_term_share($1) s',[o]))[0].s;
 // lines BEFORE the migration / the term: a clean SESS line, a SESS line with another discount, a SESS line on an insurance booking, a KSHF line
 const A=await visit(S,0),B=await visit(S,1),Cc=await visit(S,2),D=await visit(K,3);
 await as(4);await cmd('discount',{id:B,percent:5,reason:'خصم عادي صغير'});
 await owner("update clinic_reception.appointments set payer_kind='contract' where id=(select appointment_id from clinic_reception.visits where id=(select visit_id from clinic_reception.orders where id=$1))",[Cc]);
 // ---------- the migration ----------
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 assert.equal((await owner("select pg_get_functiondef('clinic_reception.fee_rate_base(uuid,uuid,numeric)'::regprocedure) d"))[0].d,
   (await owner("select def from clinic_reception.line_relief_saved_defs where name='fee_rate'"))[0].def.replace('FUNCTION clinic_reception.fee_rate(','FUNCTION clinic_reception.fee_rate_base('),'fee_rate_base = the saved pre-waiver text');
 // ---------- (1) the term goes to the patient ----------
 await as(2);const t=await LR('term_request',{contract_id:C,service_code:'SESS',reason:'الدكتور متنازل عن الجلسات لصالح المريض'});
 assert.equal((await waiverOf(A)),undefined,'pending term: nothing applied');
 // the expected share comes from the system itself: the doctor's normal rate on the line (fee_rate_base) — same formula as line_relief_share
 const expA=+(await owner("select round(round(o.price*o.quantity,2)*clinic_reception.fee_rate_base(o.id,$2,40)/100*100/round(o.price*o.quantity,2),2) p from clinic_reception.orders o where o.id=$1",[A,C]))[0].p;
 assert.equal(expA,40);
 await as(5);await LR('term_decide',{id:t.id,approve:true});
 let wa=await waiverOf(A);assert(wa,'approval applied to the open ordered line');assert.equal(wa.confirm_mode,'term');assert.equal(+wa.percent,expA);assert.equal(+wa.amount,320);assert.equal(wa.decided_by,null);assert(wa.decided_at,'when');
 assert.equal(+(await ord(A)).discount,expA,'patient price reduced by the doctor share');
 assert.equal(await waiverOf(B),undefined,'a line with another discount: no stacking');assert.equal(+(await ord(B)).discount,5);
 assert.equal(await waiverOf(Cc),undefined,'insurance / contract payer line excluded');
 assert.equal(await waiverOf(D),undefined,'another service of the same doctor untouched');assert.equal(+(await ord(D)).discount,0);
 // a NEW line of that doctor + service gets it at order time
 const E=await visit(S,4);let we=await waiverOf(E);assert(we&&we.confirm_mode==='term','new order: auto waiver at creation');assert.equal(+(await ord(E)).discount,+we.percent);
 assert.equal(+we.percent,40);
 // per-line requests on it: refused (already waived); an exceptional discount still allowed on top
 await as(4);await assert.rejects(()=>LR('waiver_request',{order_id:E,reason:'تنازل تاني على نفس الخدمة'}),/عليها تنازل بالفعل/);
 // execution: doctor fee 0, revenue = gross − share
 await cmd('execute',{id:A});const ea=await ord(A);assert.equal(+ea.doctor_fee,0);assert.equal(+ea.net_revenue,800-320);
 assert.equal(+(await owner("select count(*)::int n from clinic_reception.journal where source='doctor_fee' and source_id=$1",[A]))[0].n,0);
 await cmd('execute',{id:D});assert.equal(+(await ord(D)).doctor_fee,400,'normal fee elsewhere unchanged');
 // statement flag
 await as(5);let WL=await LR('waived_lines',{});const wl=WL.lines.find(l=>l.order_id===A);assert.equal(wl.flag,'تنازل دائم في العقد');assert.equal(+wl.doctor_fee,0);
 // ---------- (2) the desk + the dues ----------
 await as(4);const desk=await call('clinic_reception_doctor_payout',['detail',{workspace_id:w,provider_id:pro,day},null]);
 const {waived_cases:wc,...rest}=desk;assert.deepEqual(rest,{name:'د. متنازل',state:'ready',payable:1540,held:200,invoices:[],limit:{balance:2040,cap:1540}},'every other key unchanged');
 const ca=wc.find(c=>c.order_id===A);assert(ca,'waived case listed at the desk');assert.equal(ca.flag,'اتنازل عن أتعابه');assert.equal(+ca.doctor_fee,0);assert.equal(+ca.waived,320);
 assert.equal(ca.how,'تنازل دائم في عقد الدكتور');assert.equal(ca.by,'المدير العام');assert.match(ca.reference,/^RX-\d+/);assert.equal(ca.executed,true);
 assert(wc.some(c=>c.order_id===E&&c.executed===false));assert.equal(wc.some(c=>c.order_id===D),false,'a normal case is not in the waived list');
 assert.deepEqual(await call('clinic_reception_doctor_payout',['list',{},null]),{doctors:[]},'other actions untouched');
 await assert.rejects(()=>call('clinic_reception_doctor_payout',['detail',{provider_id:pro},null]),/الطبيب غير موجود/,'without workspace_id the base refuses (as live)');
 const dues=(await owner("select clinic_finance.doctor_dues('EMP-DOC',date_trunc('month',(now() at time zone 'Africa/Cairo'))::date,(now() at time zone 'Africa/Cairo')::date) d"))[0].d;assert.deepEqual(dues.dues,{balance:2040,available_now:1540},'amounts unchanged');
 assert(dues.waived_cases.some(c=>c.order_id===A&&c.flag==='اتنازل عن أتعابه'));
 // a per-line waiver confirmed by the doctor shows «الدكتور أكد» + his name
 await as(4);const F=await visit(K,5);const wr=await LR('waiver_request',{order_id:F,reason:'قريب الدكتور'});await as(6);await LR('decide',{id:wr.id,approve:true});
 await as(4);const d2=await call('clinic_reception_doctor_payout',['detail',{workspace_id:w,provider_id:pro,day},null]);const cf=d2.waived_cases.find(c=>c.order_id===F);
 assert.equal(cf.how,'الدكتور أكد التنازل من حسابه');assert.equal(cf.by,'د. متنازل');
 // the term ended → new lines normal again
 await as(5);await LR('term_end',{id:t.id,note:'اتفاق جديد'});const G=await visit(S,6);assert.equal(await waiverOf(G),undefined,'after the end: no auto waiver');assert.equal(+(await ord(G)).discount,0);
 // ---------- rollback ----------
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/تنازل دائم من عقد الدكتور/);await db.exec('rollback');
 await db.exec("update clinic_reception.line_reliefs set confirm_mode='doctor',decided_by=null where confirm_mode='term';");
 await db.exec(RB);
 assert.equal(await def('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)'),before.rpc,'RPC exact');
 assert.equal(await def('public.clinic_reception_doctor_payout(text,jsonb,uuid)'),before.desk,'desk exact');
 assert.equal(await def('clinic_finance.doctor_dues(text,date,date)'),before.dues,'dues exact');
 assert.equal((await db.query("select pg_get_constraintdef(oid) d from pg_constraint where conname='line_reliefs_confirm_mode_check'")).rows[0].d,before.con,'CHECK exact');
 for(const f of ['clinic_reception.fee_rate_base(uuid,uuid,numeric)','clinic_reception.line_relief_term_apply(uuid)','clinic_finance.doctor_payout_before_waivers(text,jsonb,uuid)'])assert.equal((await db.query('select to_regprocedure($1) p',[f])).rows[0].p,null,f+' dropped');
 assert.equal((await db.query("select to_regclass('clinic_reception.waiver_followup_saved_defs') t")).rows[0].t,null);
 console.log('PASS doctor waiver follow-up: the contract term goes to the patient (on approval for open lines + at order time; share from fee_rate_base; no stacking / insurance excluded / other service untouched; fee 0 + revenue at execution; ended → normal), desk «حساب الطبيب» + accounting dues list waived cases (fee 0, «اتنازل عن أتعابه», how / who / when) with every other key unchanged, exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
