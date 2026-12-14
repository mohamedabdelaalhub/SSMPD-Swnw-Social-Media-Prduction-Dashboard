// ci:fast
// 20261215160000 — «تنازل الطبيب» rule (a) STACKING (owner 2026-12-14): the doctor's waiver stacks on any other discount (share on the
// line price, the other discount is the centre's), in both orders (waiver then an outside discount path / other discount then the waiver
// or the permanent term); the other discount is trimmed so the patient pays at least the supplies; the exceptional discount keeps
// «مفيش خصمين»; payer lines untouched; a normal discount request is allowed on a waived line; fee 0 at execution. PGlite, reception
// bridge boot, the real live fee_rate + 20261214170000 + 20261214220000 + 20261215150000. Exact rollback; live body == body.
const boot=require('./helpers/reception-bridge.cjs'),prereqs=require('./helpers/line-relief-prereqs.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const BASE=fs.readFileSync('supabase/migrations/20261214170000_exceptional_discount_doctor_waiver.sql','utf8');
const FUP=fs.readFileSync('supabase/migrations/20261214220000_doctor_waiver_followup.sql','utf8');
const MIGA=fs.readFileSync('supabase/migrations/20261215150000_doctor_waiver_rules_a.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261215160000_doctor_waiver_stacking.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261215160000_doctor_waiver_stacking.rollback.sql','utf8');
{const L=fs.readFileSync('tests/doctor-waiver-stacking-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(L.trim(),/rollback;$/);}
const SAVED=['clinic_reception.line_relief_block_for(uuid,boolean)','clinic_reception.line_relief_apply(uuid)','clinic_reception.line_relief_no_other_discount()'];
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
 await db.exec(FUP);await db.exec(MIGA);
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
 const disc=async o=>+(await ord(o)).discount;
 const setDisc=async(o,p)=>owner('update clinic_reception.orders set discount=$2 where id=$1',[o,p]);   // an outside path setting the discount outright
 // BEFORE the migration: a line with another discount under an active term on SUN → skipped (the centre keeps the share)
 await as(2);const tS=await LR('term_request',{contract_id:C,service_code:'SUN',reason:'تنازل دائم على الجلسة'});await as(5);await LR('term_decide',{id:tS.id,approve:true});
 const old1=await visit('SUN');await setDisc(old1,0);await owner("delete from clinic_reception.line_reliefs where order_id=$1",[old1]);await setDisc(old1,10);
 assert.equal(await waiverOf(old1),undefined);assert.equal(await disc(old1),10);assert.equal(await feeRate(old1),0,'before: fee 0 and the patient got nothing of it');
 const pre1=await visit('KSHF');await setDisc(pre1,10);
 await as(4);await assert.rejects(()=>LR('waiver_request',{order_id:pre1,reason:'تنازل على خدمة بخصم'}),/خصم تاني/,'before: refused');
 // ---------- the migration ----------
 await db.exec('reset role');await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // the migration applied the active term to the open line it had skipped: 10 + 40
 assert.equal(+(await waiverOf(old1)).percent,40,'term backfilled on the line with another discount');assert.equal(await disc(old1),50);
 // ---------- other discount first, then the per-line waiver ----------
 await as(4);const wr=await LR('waiver_request',{order_id:pre1,reason:'الدكتور متنازل والمريض نقابة'});await as(6);await LR('decide',{id:wr.id,approve:true});
 const w1=await waiverOf(pre1);assert.equal(+w1.percent,40,'share on the line price (1000), not on the net after the other discount');assert.equal(+w1.amount,400);
 assert.equal(await disc(pre1),50,'10 (centre) + 40 (doctor)');assert.equal(await feeRate(pre1),0);
 assert.equal(+(await owner('select percent from clinic_reception.line_relief_other where order_id=$1',[pre1]))[0].percent,10);
 // the exceptional discount keeps «مفيش خصمين»
 await as(4);await assert.rejects(()=>LR('discount_request',{order_id:pre1,percent:45,reason:'خصم استثنائي فوق نقابة'}),/خصم تاني/);
 // ---------- waiver first, then outside paths change the other discount ----------
 const a=await visit('KSHF');await as(4);const wa=await LR('waiver_request',{order_id:a,reason:'الدكتور متنازل'});await as(6);await LR('decide',{id:wa.id,approve:true});
 assert.equal(await disc(a),40);
 await setDisc(a,15);assert.equal(await disc(a),55,'an outside path sets 15 → 15 + 40');
 await setDisc(a,0);assert.equal(await disc(a),40,'the other discount removed → the waiver stays');
 await setDisc(a,25);assert.equal(await disc(a),65);
 // the real command path (the desk «خصم» on an arrived visit) keeps the waiver too
 await as(4);await cmd('discount',{id:a,percent:5,reason:'خصم عادي صغير'}).catch(e=>{throw new Error('desk discount: '+e.message);});
 assert.equal(await disc(a),45,'desk «خصم» 5 → 5 + 40');
 // a normal discount request on a waived line is allowed now (an exceptional one on the line still blocks it)
 const drq=(await owner("insert into clinic_reception.discount_requests(workspace_id,order_id,percent,reason,status,created_by) values($1,$2,5,'طلب خصم عادي','pending',$3) returning id",[w,a,id(4)]))[0];
 assert(drq&&drq.id,'a normal discount request on a waived line is accepted');await owner('delete from clinic_reception.discount_requests where id=$1',[drq.id]);
 // execution: fee 0, the patient pays price × (1 − 45%), the doctor's 400 is not kept by the centre
 await as(4);await cmd('execute',{id:a});const ea=await ord(a);assert.equal(+ea.doctor_fee,0);assert.equal(+ea.net_revenue,550);
 // ---------- the permanent term on a NEW line, then a booking-like discount arrives ----------
 const n1=await visit('SUN');assert.equal(+(await waiverOf(n1)).percent,40);await setDisc(n1,20);assert.equal(await disc(n1),60,'term + 20');
 // ---------- supplies floor: the other discount is trimmed, never the waiver ----------
 const sp=await visit('SUP');await as(4);const ws=await LR('waiver_request',{order_id:sp,reason:'تنازل على جلسة بمستلزمات'});await as(6);await LR('decide',{id:ws.id,approve:true});
 assert.equal(+(await waiverOf(sp)).percent,34.8);await setDisc(sp,80);
 assert.equal(await disc(sp),87,'34.8 waiver + other trimmed to 52.2 → the patient pays 130 = the supplies');
 // ---------- the exceptional discount line: an outside discount does not change it ----------
 const ex=await visit('KSHF');await as(4);const er=await LR('discount_request',{order_id:ex,percent:45,reason:'حالة إنسانية'});await as(5);await LR('decide',{id:er.id,approve:true});
 await as(4);const ew=await LR('waiver_request',{order_id:ex,reason:'والدكتور كمان'});await as(6);await LR('decide',{id:ew.id,approve:true});
 const exd=await disc(ex);assert.equal(exd,45+ +(await waiverOf(ex)).percent);await setDisc(ex,10);assert.equal(await disc(ex),exd,'exceptional + waiver kept; an outside 10 adds nothing');
 await assert.rejects(()=>owner("insert into clinic_reception.discount_requests(workspace_id,order_id,percent,reason,status,created_by) values($1,$2,5,'طلب','pending',$3)",[w,ex,id(4)]).then(()=>{},e=>{throw e;}),/خصم استثنائي/);
 // ---------- a payer line with a waiver row: outside paths are not stacked (rule b) ----------
 const pl=await visit('KSHF',true);
 await owner("insert into clinic_reception.line_reliefs(workspace_id,order_id,kind,percent,amount,gross,provider_id,reason,status,confirm_mode,created_by,token,decided_at) values($1,$2,'waiver',40,400,1000,$3,'تنازل قديم على تأمين','approved','doctor',$4,gen_random_uuid(),now())",[w,pl,pro,id(6)]);
 await setDisc(pl,30);assert.equal(await disc(pl),30,'payer line: no waiver on top');
 // ---------- rollback ----------
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/فوق خصم تاني/);await db.exec('rollback');
 await owner("update clinic_reception.orders set status='cancelled' where status='ordered'");
 await db.exec(RB);
 for(const f of SAVED)assert.equal(await def(f),before[f],f+' exact');
 for(const f of ['clinic_reception.line_relief_total(uuid,numeric)','clinic_reception.line_relief_keep_waiver()'])assert.equal((await owner('select to_regprocedure($1) p',[f]))[0].p,null,f+' dropped');
 for(const t of ['clinic_reception.line_relief_other','clinic_reception.waiver_stacking_saved_defs'])assert.equal((await owner('select to_regclass($1) t',[t]))[0].t,null,t+' dropped');
 assert.equal((await owner("select count(*)::int n from pg_trigger where tgname='line_relief_keep_waiver'"))[0].n,0);
 console.log('PASS doctor waiver stacking (a): waiver on top of another discount in both orders (per-line + term, migration backfills skipped term lines, outside paths + the desk «خصم» keep it), share on the line price, supplies floor trims the other discount, exceptional discount keeps «مفيش خصمين», payer lines untouched, fee 0 / revenue at execution; exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
