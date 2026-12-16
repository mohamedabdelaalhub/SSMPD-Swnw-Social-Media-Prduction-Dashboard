// ci:fast
// 20261215170000 — «تنازل الطبيب» rule (e) PACKAGES (owner 2026-12-14): a package session executed under the doctor's permanent term gives
// the patient the doctor's share — (session value − cuts − actual included supplies if deduct) × the normal rate: the unpaid part comes off
// the session invoice (package funded / contract price follow, owed unchanged), the paid part goes back to the package as the patient's
// credit (recognized − share; contract price − what is still owed). Prepaid + unpaid packages, a doctor without a term (unchanged), the
// centre keeps exactly its %. PGlite, reception bridge boot (real package_sell / book with package / execute), the real live fee_rate +
// 20261214170000 + 20261214220000 + 20261215150000 + 20261215160000. Exact rollback; live body == body.
const boot=require('./helpers/reception-bridge.cjs'),prereqs=require('./helpers/line-relief-prereqs.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const BASE=fs.readFileSync('supabase/migrations/20261214170000_exceptional_discount_doctor_waiver.sql','utf8');
const FUP=fs.readFileSync('supabase/migrations/20261214220000_doctor_waiver_followup.sql','utf8');
const MIGA=fs.readFileSync('supabase/migrations/20261215150000_doctor_waiver_rules_a.sql','utf8');
const MIGB=fs.readFileSync('supabase/migrations/20261215160000_doctor_waiver_stacking.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261215170000_doctor_waiver_packages.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261215170000_doctor_waiver_packages.rollback.sql','utf8');
{const L=fs.readFileSync('tests/doctor-waiver-packages-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(L.trim(),/rollback;$/);}
const SAVED=['clinic_reception.line_relief_term_on_order()'];
(async()=>{const x=await boot([]),{db,as,call,key,id}=x;
try{
 const owner=async(q,v)=>{await db.exec('reset role');return (await db.query(q,v)).rows;};
 await db.exec('reset role');
 await db.exec(`insert into admins(id,name,role) values('${id(5)}','المدير العام','general_manager'),('${id(6)}','د. متنازل','sono_doctor');`);
 await prereqs(db);await db.exec(BASE);
 // the live offer guard (20261123200000) — the bridge boot lacks it
 if(!(await owner("select to_regprocedure('clinic_reception.offer_order_discount_zero()') p"))[0].p){
  const t=fs.readFileSync('supabase/migrations/20261123200000_offer_no_other_discount.sql','utf8'),i=t.indexOf('create function clinic_reception.offer_order_discount_zero()'),j=t.indexOf('for each row execute function clinic_reception.offer_order_discount_zero();',i);
  await db.exec(t.slice(i,j)+'for each row execute function clinic_reception.offer_order_discount_zero();');}
 await db.exec(`create function public.clinic_reception_doctor_payout(p_action text,p_payload jsonb,p_token uuid default null) returns jsonb language sql security definer set search_path=pg_catalog,public as $f$ select '{}'::jsonb $f$;
  grant execute on function public.clinic_reception_doctor_payout(text,jsonb,uuid) to authenticated;
  create function clinic_finance.doctor_dues(p_doctor text,p_from date,p_to date) returns jsonb language sql stable as $f$ select '{}'::jsonb $f$;`);
 await db.exec(FUP);await db.exec(MIGA);await db.exec(MIGB);
 const def=async f=>(await owner("select pg_get_functiondef($1::regprocedure) d",[f]))[0].d;
 const before={};for(const f of SAVED)before[f]=await def(f);
 // ---------- fixture: a 40% doctor on KSHF / SUP (supplies, deduct) / SUN (supplies, no deduct) / OFR (offer), linked to his account ----------
 await as(1);const w=await call('clinic_reception_bootstrap');const cmd=(a,p,k=key())=>call('clinic_reception_command',[w,a,p,k]);
 const LR=(a,p,k=key())=>call('clinic_reception_line_relief',[w,a,p||{},k]);
 const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 let s=await call('clinic_reception_snapshot',[w,day,day]);const pro=s.providers[0].id,dep=s.providers[0].department;
 await cmd('member',{admin_id:id(4),capabilities:['view','book','execute','collect']});await cmd('member',{admin_id:id(2),capabilities:['view','review']});
 // supplies: GEL (2 per service) on hand at 50 (older lot, FIFO next) and 70; NOS (1 per service) with nothing on hand, highest_cost 30
 const loc=(await owner("insert into clinic_reception.locations(workspace_id,name) values($1,'مخزن') returning id",[w]))[0].id;
 const gel=(await owner("insert into clinic_reception.items(workspace_id,code,name,unit,markup,highest_cost) values($1,'GEL','جل','عبوة',50,70) returning id",[w]))[0].id;
 const nos=(await owner("insert into clinic_reception.items(workspace_id,code,name,unit,markup,highest_cost) values($1,'NOS','بدون رصيد','قطعة',50,30) returning id",[w]))[0].id;
 const ext=(await owner("insert into clinic_reception.items(workspace_id,code,name,unit,markup,highest_cost) values($1,'EXT','إضافي','قطعة',50,90) returning id",[w]))[0].id;
 for(const [c,at] of [[50,'2026-01-01'],[70,'2026-02-01']]){const l=(await owner("insert into clinic_reception.lots(workspace_id,item_id,unit_cost,received_at) values($1,$2,$3,$4) returning id",[w,gel,c,at]))[0].id;
  await owner("insert into clinic_reception.movements(workspace_id,item_id,location_id,lot_id,kind,quantity,unit_cost,actor_id) values($1,$2,$3,$4,'receipt',10,$5,$6)",[w,gel,loc,l,c,id(1)]);}
 await as(1);
 const bom=[{item_id:gel,quantity:2,included:true},{item_id:nos,quantity:1,included:true},{item_id:ext,quantity:5,included:false}];
 for(const [code,name,price,b] of [['KSHF','كشف استشاري',1000,[]],['SUP','جلسة بمستلزمات',1000,bom],['SUN','جلسة بمستلزمات بدون خصم',1000,bom],['OFR','جلسة بعرض',600,[]]])
  await cmd('service',{code,name,department:dep,price,minutes:15,bom:b});
 const ags={};for(const [code,deduct] of [['KSHF',false],['SUP',true],['SUN',false],['OFR',false]])
  ags[code]=(await cmd('agreement',{provider_id:pro,service_code:code,rate:40,deduct_material_cost:deduct,from:'2020-01-01',to:'2030-01-01',reference:'AG-'+code})).id;
 await as(2);for(const a of Object.values(ags))await cmd('agreement_review',{id:a,approve:true});
 const C=(await owner("insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,basis,base_scope,deduction,refund_policy,reference,status,payload,created_by,token) values('EMP-DOC','د. متنازل','KSHF','2020-01-01','2030-12-31',40,'performed','service','none','proportional_revenue','C-W','active','{}',$1,gen_random_uuid()) returning id",[id(1)]))[0].id;
 await owner("update clinic_reception.doctor_agreements set finance_contract_id=$1 where id = any($2::uuid[])",[C,Object.values(ags)]);
 await owner("update clinic_reception.providers set doctor_key='EMP-DOC' where id=$1",[pro]);await owner("insert into clinic_people.people(admin_id,doctor_key) values($1,'EMP-DOC')",[id(6)]);
 await owner("update clinic_reception.services set pricing_evidence='{\"source\":\"offer\"}'::jsonb where workspace_id=$1 and code='OFR'",[w]);
 await as(1);await cmd('availability',{provider_id:pro,starts_at:new Date(Date.now()-3600e3).toISOString(),ends_at:new Date(Date.now()+12*3600e3).toISOString()});
 s=await call('clinic_reception_snapshot',[w,day,day]);const SV=c=>s.services.find(v=>v.code===c).id;
 const pats=(await owner("select id from clinic_reception.patients where workspace_id=$1 order by file_no",[w])).map(r=>r.id);
 let slot=0;const visit=async(code,payer)=>{await as(4);const b=(await cmd('book',{patient_id:pats[slot%pats.length],provider_id:pro,service_id:SV(code),starts_at:new Date(Math.ceil(Date.now()/900e3)*900e3+(slot++)*900e3).toISOString(),source:'phone',same_day_ok:true,confirm_duplicate:true})).id;
  if(payer)await owner("update clinic_reception.appointments set payer_kind='contract' where id=$1",[b]);
  await as(4);const v=(await cmd('arrive',{id:b})).id;return (await owner('select id from clinic_reception.orders where visit_id=$1',[v]))[0].id;};
 const ord=async o=>(await owner('select * from clinic_reception.orders where id=$1',[o]))[0];
 const waiverOf=async o=>(await owner("select * from clinic_reception.line_reliefs where order_id=$1 and kind='waiver' and status='approved'",[o]))[0];
 const feeRate=async (o,contract=C)=>+(await owner('select clinic_reception.fee_rate($1,$2,40) r',[o,contract]))[0].r;
 // ---------- packages: PKS (term, deduct supplies: 1 GEL per session), PKN (no term) ----------
 await as(1);await cmd('service',{code:'PKS',name:'جلسة باكج',department:dep,price:500,minutes:15,bom:[{item_id:gel,quantity:1,included:true}]});
 await cmd('service',{code:'PKN',name:'جلسة باكج عادية',department:dep,price:500,minutes:15,bom:[]});
 const agP=(await cmd('agreement',{provider_id:pro,service_code:'PKS',rate:40,deduct_material_cost:true,from:'2020-01-01',to:'2030-01-01',reference:'AG-PKS'})).id;
 const agN=(await cmd('agreement',{provider_id:pro,service_code:'PKN',rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2030-01-01',reference:'AG-PKN'})).id;
 await as(2);await cmd('agreement_review',{id:agP,approve:true});await cmd('agreement_review',{id:agN,approve:true});
 await owner("update clinic_reception.doctor_agreements set finance_contract_id=$1 where id = any($2::uuid[])",[C,[agP,agN]]);
 await as(2);const tP=await LR('term_request',{contract_id:C,service_code:'PKS',reason:'تنازل دائم على جلسات الباكج'});await as(5);await LR('term_decide',{id:tP.id,approve:true});
 await as(1);s=await call('clinic_reception_snapshot',[w,day,day]);
 await as(1);const tpl=(code,c)=>cmd('template',{code:c,name:'باكج '+c,price:800,visits:2,validity_days:90,terms:'جلستين',lines:[1,2].map(visit_no=>({visit_no,service_id:SV2(code),quantity:1}))});
 function SV2(c){return s.services.find(v=>v.code===c).id;}
 const TP=(await tpl('PKS','PK-W')).id,TN=(await tpl('PKN','PK-N')).id;
 const sell=async(t,pi)=>{await as(1);return (await cmd('package_sell',{template_id:t,patient_id:pats[pi%pats.length],installments:[{due_on:day,amount:400},{due_on:day,amount:400}]})).id;};
 const pk=async id=>(await owner('select * from clinic_reception.packages where id=$1',[id]))[0];
 let hr=0;const session=async(pkg,pi,code,vn)=>{await as(1);const b=(await cmd('book',{patient_id:pats[pi%pats.length],provider_id:pro,service_id:SV2(code),starts_at:new Date(Math.ceil(Date.now()/900e3)*900e3+(40+hr++)*900e3).toISOString(),package_id:pkg,package_visit_no:vn,source:'phone',same_day_ok:true,confirm_duplicate:true})).id;
  const v=(await cmd('arrive',{id:b})).id;const o=(await owner('select id from clinic_reception.orders where visit_id=$1',[v]))[0].id;
  await as(1);await cmd('member',{admin_id:id(1),capabilities:['view','book','execute','collect','manage','review','warehouse']}).catch(()=>{});
  await cmd('execute',{id:o,location_id:loc,materials:code==='PKS'?[{item_id:gel,quantity:1}]:[]});return o;};
 const inv=async o=>(await owner('select *, clinic_reception.due(id) due from clinic_reception.invoices where order_id=$1',[o]))[0];
 const row=async o=>(await owner('select * from clinic_reception.package_waiver_shares where order_id=$1',[o]))[0];
 // the migration
 await db.exec('reset role');await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // ---- 1) prepaid package: the share goes back to the package as the patient's credit ----
 const P1=await sell(TP,0);await as(1);await owner("update clinic_reception.packages set funded=contract_price where id=$1",[P1]);   // paid in full (the collect path is not in this boot)
 const g1=await session(P1,0,'PKS',1);const o1=await ord(g1);assert.equal(+o1.doctor_fee,0,'fee 0 by the term');
 let r1=await row(g1);assert(r1,'adjusted');const lotCost=+(await owner("select unit_cost from clinic_reception.lots where item_id=$1 order by received_at limit 1",[gel]))[0].unit_cost;
 const exp1=round2((400-lotCost)*0.4);assert.equal(+r1.share,exp1,'(400 − actual included supplies) × 40%');assert.equal(+r1.invoice_part,0);assert.equal(+r1.package_part,exp1);assert.equal(+r1.price_cut,0);
 let p1=await pk(P1);assert.equal(+p1.funded,800);assert.equal(+p1.recognized,400-exp1,'recognized − share');assert.equal(+p1.contract_price,800);
 const g2=await session(P1,0,'PKS',2);const r2=await row(g2);p1=await pk(P1);
 assert.equal(+p1.recognized,800-+r1.share-+r2.share,'both sessions');assert.equal(+p1.funded-+p1.recognized,+r1.share+ +r2.share,'the patient keeps both shares as unused package money');
 // ---- 2) unpaid package: the share comes off the session invoice, owed on the package unchanged ----
 const P2=await sell(TP,1);let p2=await pk(P2);const owed0=+p2.contract_price-+p2.funded;
 const h1=await session(P2,1,'PKS',1);const rh=await row(h1);const ih=await inv(h1);
 assert.equal(+rh.invoice_part,+rh.share,'unpaid: all of it off the invoice');assert.equal(+rh.package_part,0);
 assert.equal(+ih.amount,400-+rh.share,'invoice = session value − share');assert.equal(+ih.due,400-+rh.share);
 p2=await pk(P2);assert.equal(+p2.contract_price,800-+rh.share);assert.equal(+p2.contract_price-+p2.funded,owed0-400,'owed on the package = as without the waiver (the session moved onto its invoice at execution)');
 assert.equal(+p2.recognized,400-+rh.share);
 // ---- 3) a doctor / service without a term: nothing changes ----
 const P3=await sell(TN,2);const n1=await session(P3,2,'PKN',1);assert.equal(+(await ord(n1)).doctor_fee,160,'normal fee');assert.equal(await row(n1),undefined);
 const p3=await pk(P3);assert.equal(+p3.recognized,400);assert.equal(+p3.contract_price,800);
 // the ledger: revenue down by each share (Dr 4190) — the unpaid part off the receivable (Cr 1122), the paid part back to the package (Cr 2151)
 const L=await owner("select j.source, l.account, sum(l.debit)::numeric d, sum(l.credit)::numeric c from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id where j.source like 'package_waiver%' group by 1,2 order by 1,2");
 const pick=(src,acc,k)=>+((L.find(x=>x.source===src&&x.account===acc)||{})[k]||0);
 assert.equal(pick('package_waiver','4190','d'),+rh.share);assert.equal(pick('package_waiver','1122','c'),+rh.share);
 assert.equal(pick('package_waiver_credit','4190','d'),round2(+r1.share+ +r2.share));assert.equal(pick('package_waiver_credit','2151','c'),round2(+r1.share+ +r2.share));
 // the audit
 assert.equal((await owner("select count(*)::int n from clinic_reception.audit where action='package_waiver_share'"))[0].n,3);
 // ---------- rollback ----------
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/جلسات باكج/);await db.exec('rollback');
 await owner('delete from clinic_reception.package_waiver_shares');await db.exec(RB);
 for(const f of SAVED)assert.equal(await def(f),before[f],f+' exact');
 for(const f of ['clinic_reception.package_waiver_share(uuid)','clinic_reception.package_waiver_on_execute()'])assert.equal((await owner('select to_regprocedure($1) p',[f]))[0].p,null,f+' dropped');
 assert.equal((await owner("select to_regclass('clinic_reception.package_waiver_shares') t"))[0].t,null);
 console.log('PASS doctor waiver packages (e): prepaid package → each session share (value − actual included supplies) × rate goes back to the package as unused money (recognized − share); unpaid package → the share comes off the session invoice (owed unchanged, contract price follows); no term → unchanged; fee 0; audit; exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
function round2(v){return Math.round(v*100)/100;}
