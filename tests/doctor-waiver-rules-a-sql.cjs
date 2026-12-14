// ci:fast
// 20261215150000 — «تنازل الطبيب» rules PR-A (owner 2026-12-14): (b) insurance / contract lines → the doctor's NORMAL fee (fee_waived false,
// no term share, no per-line waiver); (c) the share deducts the CURRENT cost of the included supplies (BOM × next on-hand lot cost,
// highest_cost when none) only when the agreement has deduct_material_cost; (d) offer-priced lines take the doctor's waiver (per line and
// permanent term) with the share on the offer price, while the centre's exceptional discount on them stays refused. PGlite, reception
// bridge boot (real commands + execute), the real live fee_rate (helpers/line-relief-prereqs.cjs), the real 20261214170000 + 20261214220000
// (desk / dues bases are stand-ins with the live signatures, as in tests/doctor-waiver-followup-sql.cjs). Exact rollback; live body == body.
const boot=require('./helpers/reception-bridge.cjs'),prereqs=require('./helpers/line-relief-prereqs.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const BASE=fs.readFileSync('supabase/migrations/20261214170000_exceptional_discount_doctor_waiver.sql','utf8');
const FUP=fs.readFileSync('supabase/migrations/20261214220000_doctor_waiver_followup.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261215150000_doctor_waiver_rules_a.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261215150000_doctor_waiver_rules_a.rollback.sql','utf8');
{const L=fs.readFileSync('tests/doctor-waiver-rules-a-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(L.trim(),/rollback;$/);}
const SAVED=['clinic_reception.line_relief_block(uuid)','clinic_reception.line_relief_share(uuid,numeric)','clinic_reception.line_relief_term_share(uuid)',
 'clinic_reception.line_relief_term_apply(uuid)','clinic_reception.fee_waived(uuid,uuid)','clinic_reception.offer_order_discount_zero()','public.clinic_reception_line_relief(uuid,text,jsonb,uuid)'];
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
 await db.exec(FUP);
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
 // lines BEFORE the migration
 const ins=await visit('KSHF',true),cash=await visit('KSHF'),offer0=await visit('OFR');
 // before: an insurance line under a per-line waiver row → fee 0 (the centre keeps the share) — what (b) fixes
 await owner("insert into clinic_reception.line_reliefs(workspace_id,order_id,kind,percent,amount,gross,provider_id,reason,status,confirm_mode,created_by,token,decided_at) values($1,$2,'waiver',40,400,1000,$3,'تنازل قديم على خدمة تأمين','approved','doctor',$4,gen_random_uuid(),now())",[w,ins,pro,id(6)]);
 assert.equal(await feeRate(ins),0,'before: payer line with a waiver row → fee 0');
 // ---------- the migration ----------
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // discount blocks: exactly the old answers
 assert.equal((await owner('select clinic_reception.line_relief_block($1) b',[offer0]))[0].b,'السعر ده عرض — مفيش خصم تاني عليه','discount block on an offer unchanged');
 assert.equal((await owner('select clinic_reception.line_relief_block($1) b',[ins]))[0].b,'خدمة على جهة تعاقد / تأمين — مفيش خصم استثنائي ولا تنازل عليها','discount block on a payer line unchanged');
 assert.equal((await owner('select clinic_reception.line_relief_block($1) b',[cash]))[0].b,null);
 assert.equal((await owner('select clinic_reception.line_relief_waiver_block($1) b',[offer0]))[0].b,null,'(d) an offer line is open to the waiver');
 assert.match((await owner('select clinic_reception.line_relief_waiver_block($1) b',[ins]))[0].b,/الدكتور بياخد أتعابه العادية/);
 // ---------- (b) insurance: the doctor's normal fee even with a waiver row / a permanent term ----------
 assert.equal(await feeRate(ins),40,'(b) payer line: normal rate despite the waiver row');
 assert.equal(await feeRate(cash),40,'cash line without a waiver: normal');
 await as(4);await assert.rejects(()=>LR('waiver_request',{order_id:ins,reason:'تنازل على خدمة تأمين'}),/الدكتور بياخد أتعابه العادية/);
 // the term on KSHF: the cash line gets the waiver, the payer line does not; a NEW payer line neither; fee 0 / 40 accordingly
 await as(2);const t=await LR('term_request',{contract_id:C,service_code:'KSHF',reason:'الدكتور متنازل عن الكشف لصالح المريض'});await as(5);await LR('term_decide',{id:t.id,approve:true});
 assert.equal(+(await waiverOf(cash)).percent,40,'cash line: the term applied');assert.equal(await feeRate(cash),0);
 assert.equal((await owner("select count(*)::int n from clinic_reception.line_reliefs where order_id=$1 and confirm_mode='term'",[ins]))[0].n,0,'payer line: no term row');
 assert.equal((await owner('select clinic_reception.line_relief_term_share($1) s',[ins]))[0].s,null,'(b) no term share on a payer line');
 const ins2=await visit('KSHF',true);assert.equal(await feeRate(ins2),40,'(b) payer line under the term: normal rate');assert.equal(await waiverOf(ins2),undefined);
 await as(4);await cmd('execute',{id:cash});const ec=await ord(cash);assert.equal(+ec.doctor_fee,0);assert.equal(+ec.net_revenue,600);
 // ---------- (c) supplies at current cost ----------
 assert.equal(+(await owner('select clinic_reception.line_relief_supplies($1) v',[await visit('SUP')]))[0].v,2*50+1*30,'BOM × next lot cost (50, FIFO) + highest_cost when none on hand (30); not-included items ignored');
 const sup=await visit('SUP'),sun=await visit('SUN');
 const shSup=(await owner('select clinic_reception.line_relief_share($1,0) s',[sup]))[0].s,shSun=(await owner('select clinic_reception.line_relief_share($1,0) s',[sun]))[0].s;
 assert.equal(+shSup.share,round2((1000-130)*0.4),'deduct_material_cost: (net − supplies) × rate');assert.equal(+shSup.percent,34.8);
 assert.equal(+shSun.share,400,'no deduct_material_cost: supplies not deducted');
 // the per-line waiver uses it: the patient gets 348 off, never the supplies
 await as(4);const wr=await LR('waiver_request',{order_id:sup,reason:'قريب الدكتور'});await as(6);await LR('decide',{id:wr.id,approve:true});
 const wsup=await waiverOf(sup);assert.equal(+wsup.percent,34.8);assert.equal(+wsup.amount,348);assert.equal(+(await ord(sup)).discount,34.8);
 // the term on SUP: share with supplies at the doctor's normal rate (fee_rate_base)
 await as(2);const t2=await LR('term_request',{contract_id:C,service_code:'SUP',reason:'تنازل دائم على الجلسة'});await as(5);await LR('term_decide',{id:t2.id,approve:true});
 const sup2=await visit('SUP');assert.equal(+(await waiverOf(sup2)).amount,348,'term share deducts the supplies too');
 // the stock cost changes → a new line follows the CURRENT cost (the 50 lot used up → 70)
 await owner("insert into clinic_reception.movements(workspace_id,item_id,location_id,lot_id,kind,quantity,unit_cost,actor_id) select $1,$2,$3,l.id,'included',-10,50,$4 from clinic_reception.lots l where l.item_id=$2 and l.unit_cost=50",[w,gel,loc,id(1)]);
 const sup3=await visit('SUP');assert.equal(+(await waiverOf(sup3)).amount,round2((1000-170)*0.4),'current cost: next lot 70');
 // ---------- (d) offer lines: waiver on the offer price, exceptional discount still refused ----------
 await as(4);await assert.rejects(()=>LR('discount_request',{order_id:offer0,percent:40,reason:'خصم كبير على عرض'}),/السعر ده عرض/);
 let L=await LR('lines',{});let lo=L.lines.find(l=>l.order_id===offer0);assert.equal(lo.block,'السعر ده عرض — مفيش خصم تاني عليه');assert.equal(lo.waiver_block,null);assert.equal(lo.waivable,true);
 const wo=await LR('waiver_request',{order_id:offer0,reason:'الدكتور متنازل للمريض'});assert.equal(wo.status,'pending');
 await as(6);await LR('decide',{id:wo.id,approve:true});
 const woa=await waiverOf(offer0);assert.equal(+woa.percent,40);assert.equal(+woa.amount,240,'share on the OFFER price (600 × 40%)');
 assert.equal(+(await ord(offer0)).discount,40,'offer guard keeps exactly the waiver percent');
 // the offer guard still zeroes anything beyond the waiver, and any discount on an offer line without a waiver
 await owner('update clinic_reception.orders set discount=70 where id=$1',[offer0]);assert.equal(+(await ord(offer0)).discount,40);
 const offer1=await visit('OFR');await owner('update clinic_reception.orders set discount=20 where id=$1',[offer1]);assert.equal(+(await ord(offer1)).discount,0);
 await as(4);await cmd('execute',{id:offer0});const eo=await ord(offer0);assert.equal(+eo.doctor_fee,0);assert.equal(+eo.net_revenue,360);
 // a permanent term on the offer service: auto at order time on the offer price
 await as(2);const t3=await LR('term_request',{contract_id:C,service_code:'OFR',reason:'تنازل دائم على العرض'});await as(5);await LR('term_decide',{id:t3.id,approve:true});
 assert.equal(+(await waiverOf(offer1)).amount,240,'term applied to the open offer line on approval');assert.equal(+(await ord(offer1)).discount,40);
 const offer2=await visit('OFR');assert.equal(+(await waiverOf(offer2)).amount,240,'new offer line: auto at order time');
 // ---------- rollback ----------
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/بسعر عرض/);await db.exec('rollback');
 await owner("update clinic_reception.line_reliefs set status='cancelled' where order_id in (select o.id from clinic_reception.orders o where clinic_reception.order_is_offer(o.id))");
 await db.exec(RB);
 for(const f of SAVED)assert.equal(await def(f),before[f],f+' exact');
 for(const f of ['clinic_reception.line_relief_supplies(uuid)','clinic_reception.line_relief_payer(uuid)','clinic_reception.line_relief_block_for(uuid,boolean)','clinic_reception.line_relief_waiver_block(uuid)'])
  assert.equal((await owner('select to_regprocedure($1) p',[f]))[0].p,null,f+' dropped');
 assert.equal((await owner("select to_regclass('clinic_reception.waiver_rules_a_saved_defs') t"))[0].t,null);
 assert.equal(await feeRate(ins),0,'after rollback: the old behaviour is back');
 console.log('PASS doctor waiver rules A: (b) insurance / contract lines keep the normal fee (waiver row / term ignored, no term share, per-line refused); (c) share deducts current supplies cost (FIFO next lot, highest_cost fallback, included only, deduct_material_cost only) for per-line + term; (d) offer lines take the waiver on the offer price (per line + term, guard keeps exactly the waiver %), exceptional discount on offers still refused; discount blocks unchanged; exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
function round2(v){return Math.round(v*100)/100;}
