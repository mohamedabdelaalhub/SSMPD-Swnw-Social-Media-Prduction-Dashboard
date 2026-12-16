// ci:fast
// 20261214180000 «فلوس قبل الخدمة» (owner design correction 2026-12-14 «مش لازم ندخل قيد في التحصيل ما قبل الخدمة»). Real reception ↔
// finance bridge on PGlite (the live setup of tests/reception-bridge.cjs up to its first live cash collection), the reception member works
// on her OWN isolated register + shift; every expectation comes from the system's own functions (shift_cash, cash_limit, due, visit_owed).
//   take → no journal / finance line, shift_cash and cash_limit unchanged, cash only, idempotent; return → nothing posted, holder only,
//   reason; execute_check counts holds as collected; shift close refused while she holds cash (reception shift_close and a finance
//   shift end); convert before the visit ends → waits; another person converts → waits for the holder; the holder converts after
//   «إنهاء الزيارة» → ONE normal collection on HER shift (shift_cash + amount, allocation, journal invoice_payment, receipt reference),
//   the rest stays a pending hold; replay converts nothing more; handover needs a receiver with an open shift + a note, the receiver
//   confirms (reject / cancel too); then her shift closes; the non-cash «دفع مقدّم» path is untouched; aging; exact rollback.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const src=fs.readFileSync(path.join(__dirname,'reception-bridge.cjs'),'utf8');
const cut=src.indexOf('// A legacy inventory use');
assert(cut>0&&src.includes('await boot()'),'reception-bridge.cjs setup markers moved; update this test');
const prefix=src.slice(0,cut).replace("require('./helpers/reception-bridge.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception-bridge.cjs'))+')');
const ROOT=JSON.stringify(path.resolve(__dirname,'..'));
const body=`
const fs=require('fs'),path=require('path'),R=${ROOT};const mig=n=>fs.readFileSync(path.join(R,'supabase/migrations',fs.readdirSync(path.join(R,'supabase/migrations')).find(f=>f.startsWith(n))),'utf8');
const fnText=(file,name)=>{const t=mig(file),a=t.indexOf('create function '+name+'(');assert(a>0,name);const o=t.indexOf('$$',a);return t.slice(a,t.indexOf('$$;',o+2)+3);};
const q=(s,a)=>owner(s,a);const one=async(s,a)=>(await q(s,a))[0];
const M=mig('20261214180000'),RB=fs.readFileSync(path.join(R,'supabase/rollbacks/20261214180000_pre_service_holds.rollback.sql'),'utf8');
{const L=fs.readFileSync(path.join(R,'tests/pre-service-holds-live-rollback.sql'),'utf8');assert.equal(L.split('-- >>> body >>>\\n')[1].split('\\n-- <<< body <<<')[0],M.split('\\nbegin;\\n')[1].split('\\ncommit;')[0],'live dry-run body == migration body');assert.match(L.trim(),/rollback;$/);}
// ---- the live pieces this harness does not load, each exactly as its own migration defines it
await db.exec('reset role');
for(const [f,n] of [['20261204090000','clinic_reception.credit_free'],['20261204090000','clinic_reception.visit_owed'],['20261205100000','clinic_reception.order_patient_estimate']])await db.exec(fnText(f,n));
await db.exec("alter table clinic_reception.appointments add column if not exists payer_kind text, add column if not exists payer_pending boolean not null default false, add column if not exists patient_owner_provider_id uuid, add column if not exists referrer_kind text, add column if not exists referrer_provider_id uuid");
await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
// ---- a reception member on her OWN register + shift
await as(1);const RC=4;await cmd(live,'member',{admin_id:id(RC),capabilities:['view','book','execute','collect']});
const finReg2=await call('clinic_finance_save_register',[null,'درج نهى',1000,'both']);const reg2=(await cmd(live,'register',{name:'درج نهى',direction:'both'})).id;await cmd(live,'master_link',{kind:'register',id:reg2,external_id:finReg2});
await as(RC);const s4=(await cmd(live,'shift_open',{register_id:reg2})).id;
const fs4=(await one('select finance_shift_id f from clinic_reception.shifts where id=$1',[s4])).f;
const cashOf=async f=>+(await one('select clinic_finance.shift_cash($1) c',[f])).c,limitOf=async f=>+(await one('select clinic_finance.cash_limit($1) c',[f])).c;
const counts=async()=>{const r=await one("select (select count(*) from clinic_reception.journal)::int j,(select count(*) from clinic_finance.lines)::int l,(select count(*) from clinic_reception.payments)::int p");return r;};
const H=(a,p,t)=>call('clinic_reception_holds',[live,a,p||{},t===undefined?key():t]);
// ---- a new patient booked + arrived (the arrival order waits)
await as(1);const archA=(await owner("insert into patients(patient_code,full_name,phone) values('RX-H1','مريضة قبل الخدمة','01000000011') returning id"))[0].id;await as(1);const pA=(await cmd(live,'patient_attach',{patient_id:archA})).id;
const apA=(await cmd(live,'book',{patient_id:pA,provider_id:provider,service_id:service,starts_at:date+'T10:00Z'})).id;const vA=(await cmd(live,'arrive',{id:apA,encounter_type:'session'})).id;
s=await snap(live);const oA=s.orders.find(x=>x.visit_id===vA&&x.status==='ordered').id;
// ---- access
await as(RC);let A=await H('access',{},null);assert.equal(A.take,true);assert.equal(A.aging,false);assert.equal(+A.mine,0);assert.equal(A.shift_id,s4);
// ---- take 150 cash: NO entries, drawer untouched
const c0=await counts(),cash0=await cashOf(fs4),lim0=await limitOf(fs4);
await assert.rejects(()=>H('take',{patient_id:pA,visit_id:vA,amount:50,method:'instapay'}),/كاش بس/);
await assert.rejects(()=>H('take',{patient_id:pA,visit_id:vA,amount:0}),/اكتب المبلغ/);
const T1=key();const h1=await H('take',{patient_id:pA,visit_id:vA,amount:150,note:'دفع وهو مستني'},T1);assert.equal(h1.status,'pending');assert.equal(h1.holder_id,id(RC));
assert.equal((await H('take',{patient_id:pA,visit_id:vA,amount:150},T1)).replayed,true,'same token replays');
assert.deepEqual(await counts(),c0,'no journal row, no finance line, no payment');assert.equal(await cashOf(fs4),cash0,'shift_cash unchanged');assert.equal(await limitOf(fs4),lim0,'cash_limit unchanged');
assert.equal((await q("select count(*)::int n from clinic_reception.pre_service_hold_events where kind='take'"))[0].n,1);
// a second hold, returned: holder only, reason, nothing posted
const h2=await H('take',{patient_id:pA,appointment_id:apA,amount:50});
await as(1);await assert.rejects(()=>H('return',{id:h2.id,reason:'رجّعها'}),/هي اللي ترجّعها/);
await as(RC);await assert.rejects(()=>H('return',{id:h2.id,reason:''}),/اكتب السبب/);
const r2=await H('return',{id:h2.id,reason:'المريض مشي من غير خدمة'});assert.equal(r2.status,'returned');assert.deepEqual(await counts(),c0,'return posts nothing');
let L=await H('list',{visit_id:vA});assert.equal(L.rows.length,2);L=await H('list',{mine:true});assert.equal(L.rows.length,1);assert.equal(+L.mine,150);
// ---- execute_check: the 150 in hand counts as collected
let C=await H('execute_check',{order_ids:[oA]});const share=+(await one('select clinic_reception.order_patient_estimate($1) s',[oA])).s;
assert.equal(C.needs_reason,share>150+(+(await one('select clinic_reception.credit_free($1,$2) c',[live,pA])).c));
// ---- the safeguard: her shift cannot close / end while she holds the cash
await assert.rejects(async()=>cmd(live,'shift_close',{id:s4,counted:await cashOf(fs4)}),/معاك فلوس قبل الخدمة/);
await db.exec('reset role');await assert.rejects(()=>q("update clinic_finance.shifts set status='submitted' where id=$1",[fs4]),/معاك فلوس قبل الخدمة/);
await assert.rejects(()=>q("update clinic_reception.shifts set status='submitted' where id=$1",[s4]),/معاك فلوس قبل الخدمة/);
// ---- execute; convert waits for «إنهاء الزيارة»
await as(RC);await cmd(live,'execute',{id:oA,location_id:loc,materials:[{item_id:item,quantity:1}],additional_confirmed:true});
let X=await H('convert',{visit_id:vA});assert.equal(+X.converted,0);assert.equal(X.reason,'visit_open');
await cmd(live,'visit_close',{id:vA,reason:'انتهت الزيارة'});
await as(1);X=await H('convert',{visit_id:vA});assert.equal(+X.converted,0);assert.equal(X.waiting[0].holder_id,id(RC),'another person: waits for the holder');
// ---- the holder converts: ONE normal collection on HER shift
await as(RC);const due0=+(await one('select clinic_reception.visit_owed($1) d',[vA])).d,cashB=await cashOf(fs4);const expect=Math.min(150,due0);assert.ok(expect>0);
X=await H('convert',{visit_id:vA});assert.equal(+X.converted,expect);assert.equal(+X.rest,150-expect);
const pay=await one('select * from clinic_reception.payments where id=$1',[X.payment_id]);assert.equal(pay.method,'cash');assert.equal(pay.shift_id,s4,'on the holder\\'s shift');assert.equal(+pay.amount,expect);assert.equal(pay.reference,X.reference);
assert.equal(await cashOf(fs4),cashB+expect,'shift_cash + amount, exactly like «حصّل»');
assert.equal(+(await one('select clinic_reception.visit_owed($1) d',[vA])).d,due0-expect);
assert.equal((await q("select 1 from clinic_reception.allocations where payment_id=$1 and source='payment'",[pay.id])).length,1);
assert.equal((await q("select 1 from clinic_reception.journal where source='invoice_payment' and source_id=$1",[pay.id])).length,1);
assert.equal((await one('select status from clinic_reception.pre_service_holds where id=$1',[h1.id])).status,'converted');
const rest=await one('select * from clinic_reception.pre_service_holds where status=$1 and holder_id=$2',['pending',id(RC)]);
if(150-expect>0){assert.equal(+rest.amount,150-expect);assert.equal(rest.split_from,h1.id);}
assert.equal(+(await H('convert',{visit_id:vA})).converted,0,'replay converts nothing more');assert.equal(await cashOf(fs4),cashB+expect);
// the internal callable (for a future «إنهاء الزيارة» that posts at the end): twice → no second receipt; revoked from clients; actor = the signed-in holder
await as(RC);await assert.rejects(()=>db.query('select clinic_reception.pre_service_holds_convert($1,$2,$3)',[live,vA,id(RC)]),/permission denied/);
await db.exec('reset role');const np0=(await one('select count(*)::int n from clinic_reception.payments where patient_id=$1',[pA])).n;
for(let i=0;i<2;i++){const r=(await one('select clinic_reception.pre_service_holds_convert($1,$2,$3) r',[live,vA,id(RC)])).r;assert.equal(+r.converted,0);}
assert.equal((await one('select count(*)::int n from clinic_reception.payments where patient_id=$1',[pA])).n,np0,'called twice → no double receipt');
await assert.rejects(()=>db.query('select clinic_reception.pre_service_holds_convert($1,$2,$3)',[live,vA,id(1)]),/باسم اللي معاه الفلوس/);
// ---- handover of the rest: receiver needs an open shift + a note; receiver confirms
let restId=rest&&rest.id;if(!restId){restId=(await H('take',{patient_id:pA,amount:25})).id;}
await assert.rejects(()=>H('handover',{ids:[restId],to_admin_id:id(2),note:'تسليم'}),/ورديته مش مفتوحة/);
await assert.rejects(()=>H('handover',{ids:[restId],to_admin_id:id(1)}),/ملاحظة التسليم/);
await H('handover',{ids:[restId],to_admin_id:id(1),note:'مشيت — الباقي مع مدحت'});
await assert.rejects(async()=>cmd(live,'shift_close',{id:s4,counted:await cashOf(fs4)}),/معاك فلوس قبل الخدمة/,'still hers until the receiver confirms');
await as(1);await H('handover_reject',{ids:[restId]});await as(RC);await H('handover',{ids:[restId],to_admin_id:id(1),note:'تاني — الباقي مع مدحت'});
await H('handover_cancel',{ids:[restId]});await H('handover',{ids:[restId],to_admin_id:id(1),note:'تالت — الباقي مع مدحت'});
await assert.rejects(()=>H('handover_accept',{ids:[restId]}),/مش ليك/);
await as(1);A=await H('access',{},null);assert.equal(+A.incoming,1);await H('handover_accept',{ids:[restId]});
assert.equal((await one('select holder_id from clinic_reception.pre_service_holds where id=$1',[restId])).holder_id,id(1));
assert.deepEqual((await q("select kind from clinic_reception.pre_service_hold_events where hold_id=$1 order by id",[restId])).map(x=>x.kind).filter(k=>k.startsWith('handover')),['handover','handover_reject','handover','handover_cancel','handover','handover_accept']);
// her shift closes now
await as(RC);await cmd(live,'shift_close',{id:s4,counted:await cashOf(fs4)});assert.notEqual((await one('select status from clinic_reception.shifts where id=$1',[s4])).status,'open');
// ---- the non-cash «دفع مقدّم» path is untouched (credit, no hold)
await as(1);const cr0=+(await one('select clinic_reception.credit_free($1,$2) c',[live,pA])).c;
await cmd(live,'collect',{patient_id:pA,amount:200,method:'instapay',shift_id:shift,reference:'IP-H-1'});
assert.equal(+(await one('select clinic_reception.credit_free($1,$2) c',[live,pA])).c,cr0+200);assert.equal((await q("select 1 from clinic_reception.pre_service_holds where amount=200")).length,0);
// ---- aging
await as(RC);await assert.rejects(()=>H('aging',{},null),/للحسابات والإدارة/);
await db.exec('reset role');await q("update clinic_reception.pre_service_holds set created_at=now()-interval '45 days' where id=$1",[restId]);
await as(3);const G=await H('aging',{},null);assert.equal(G.rows.length,1);assert.equal(G.rows[0].bucket,'30');assert.equal(G.holders[0].holder_id,id(1));assert.equal(+G.total,+G.rows[0].amount);
// ---- rollback: refused while cash is held; after the holder returns it, exact
await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/لسه مع ناس/);await db.exec('rollback');
await as(1);await H('return',{id:restId,reason:'رجعت للمريض'});
await db.exec('reset role');await db.exec(RB);
assert.equal((await one("select to_regprocedure('public.clinic_reception_holds(uuid,text,jsonb,uuid)') p")).p,null);assert.equal((await one("select to_regclass('clinic_reception.pre_service_holds') t")).t,null);
assert.equal((await q("select 1 from pg_trigger where tgname='pre_service_holds_guard'")).length,0);assert.equal((await one("select to_regprocedure('clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)') p")).p,null);
await db.exec(M);await db.exec(RB);
await db.close();console.log('PASS pre-service holds: take/return post nothing (shift_cash, cash_limit, journal, lines unchanged), cash only, holder-only return, execute_check counts holds, shift close/end refused while holding, convert waits for the visit end and for the holder, ONE normal collection on the holder\\'s shift (shift_cash + min(hold, due)), rest stays pending, handover with receiver confirmation (reject/cancel), then the shift closes, non-cash untouched, aging, exact rollback');
})().catch(e=>{console.error(e);process.exit(1);});`;
const file=path.join(require('os').tmpdir(),'pre-service-holds-run-'+process.pid+'.cjs');
fs.writeFileSync(file,prefix+body);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
