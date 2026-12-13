// ci:fast
// 20261213990000 «طلب باكج مخصوص» (owner «ابني طلب باكج الدكتور» 2026-12-13): real reception server functions on PGlite.
// Reception (book) requests a custom derma package for ONE patient naming the doctor; price per visit 50..100% of the catalog price;
// cosmetic / derma / laser only; the requester cannot approve; a manager approves → private template (that patient only, sell window 30
// days) sold through the EXISTING package_sell; selling to another patient refused; one sale only; reject needs a reason; withdraw by
// the requester only; audit rows; exact rollback (refused once sold); live dry-run body == migration body.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
const MIG=fs.readFileSync('supabase/migrations/20261213990000_custom_package_request.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261213990000_custom_package_request.rollback.sql','utf8');
{const L=fs.readFileSync('tests/custom-package-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(L.trim(),/rollback;$/);}
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages','reception_contracts_controls','package_offers']);
 await db.exec('reset role');await db.exec("alter table admins add column if not exists name text;update admins set name='مستخدم '||right(id::text,1)");await as(1);
 const w=await rpc('clinic_reception_bootstrap');const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:randomUUID()});
 const cp=(a,p)=>rpc('clinic_reception_custom_package',{p_workspace:w,p_action:a,p_payload:p||{}});
 let s=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:'2026-01-01',p_to:'2026-01-01'});const provider=s.providers[0].id;
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('service',{code:'DRM1',name:'جلسة نضارة',department:'الجلدية',price:1000,minutes:30,bom:[]});await cmd('service',{code:'LAB1',name:'تحليل',department:'التحاليل',price:200,minutes:10,bom:[]});
 s=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:'2026-01-01',p_to:'2026-01-01'});const S=c=>s.services.find(x=>x.code===c).id;
 await db.exec('reset role');const pat=async n=>(await db.query("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,$2,$3,'01000000000',$4) returning id",[w,'C'+n,'مريضة '+n,id(1)])).rows[0].id;
 const A=await pat(1),B=await pat(2);
 // before: no such function
 assert.equal((await db.query("select to_regprocedure('public.clinic_reception_custom_package(uuid,text,jsonb)') p")).rows[0].p,null);
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 // request as reception
 await as(3);const base={patient_id:A,provider_id:provider,service_id:S('DRM1'),visits:6,price_per_visit:800,validity_days:120,note:'د. تجربة: 6 جلسات نضارة'};
 await assert.rejects(()=>cp('request',{...base,service_id:S('LAB1'),price_per_visit:150}),/للتجميل والجلدية والليزر بس/);
 await assert.rejects(()=>cp('request',{...base,price_per_visit:499}),/بين 500 و1000/);
 await assert.rejects(()=>cp('request',{...base,price_per_visit:1001}),/بين 500 و1000/);
 await assert.rejects(()=>cp('request',{...base,visits:51}),/من 1 لحد 50/);
 await assert.rejects(()=>cp('request',{...base,provider_id:null}),/الطبيب/);
 const tok=randomUUID();let r=await cp('request',{...base,token:tok});assert.equal(r.status,'pending');assert.equal(+r.list_price,1000);
 assert.equal((await cp('request',{...base,token:tok})).id,r.id,'same token replays');
 // the requester cannot approve; reception (not a manager) cannot approve
 await assert.rejects(()=>cp('review',{id:r.id,approve:true}),/للإدارة/);
 let L=await cp('list');assert.equal(L.can_review,false);assert.equal(L.items[0].mine,true);assert.equal(+L.items[0].total,4800);assert.equal(+L.items[0].off_percent,20);
 // manager approves → private template for A only
 await as(1);L=await cp('list');assert.equal(L.can_review,true);
 r=await cp('review',{id:r.id,approve:true,note:'تمام'});assert.equal(r.status,'approved');assert(r.template_id);
 await db.exec('reset role');const t=(await db.query('select * from clinic_reception.package_templates where id=$1',[r.template_id])).rows[0];
 assert.equal(+t.price,4800);assert.equal(t.visits,6);assert.equal(t.custom_patient_id,A);assert(t.sell_until,'30-day sell window');
 assert.equal(+(await db.query('select count(*) n from clinic_reception.template_lines where template_id=$1',[t.id])).rows[0].n,6);
 // selling: another patient refused; the patient → ok through the existing package_sell; then closed
 await as(3);await assert.rejects(()=>cmd('package_sell',{template_id:t.id,patient_id:B}),/لمريض تاني/);
 const sold=await cmd('package_sell',{template_id:t.id,patient_id:A});assert(sold.id);
 await db.exec('reset role');const pk=(await db.query('select * from clinic_reception.packages where id=$1',[sold.id])).rows[0];assert.equal(+pk.contract_price,4800);assert.equal(pk.visits,6);
 assert.equal(+(await db.query('select count(*) n from clinic_reception.entitlements where package_id=$1',[sold.id])).rows[0].n,6);
 assert.equal((await db.query('select active from clinic_reception.package_templates where id=$1',[t.id])).rows[0].active,false,'one sale only');
 // «خصم لو دفع مقدّم»: needs a first-payment %, max 20%; approved → template price = total × (1 − d), min_first_percent = that %
 await as(3);await assert.rejects(()=>cp('request',{...base,patient_id:B,upfront_discount:10,token:randomUUID()}),/لازم معاه نسبة الدفعة المقدّمة/);
 await assert.rejects(()=>cp('request',{...base,patient_id:B,first_percent:100,upfront_discount:25,token:randomUUID()}),/من 0 لحد 20٪/);
 const ru=await cp('request',{...base,patient_id:B,visits:5,price_per_visit:1000,first_percent:100,upfront_discount:10,token:randomUUID()});
 L=await cp('list');const li=L.items.find(x=>x.id===ru.id);assert.equal(+li.total,4500);assert.equal(+li.upfront_discount,10);assert.equal(+li.first_percent,100);
 await as(1);const ra=await cp('review',{id:ru.id,approve:true});await db.exec('reset role');
 const tu=(await db.query('select price,min_first_percent,terms from clinic_reception.package_templates where id=$1',[ra.template_id])).rows[0];
 assert.equal(+tu.price,4500,'total after the upfront discount');assert.equal(+tu.min_first_percent,100,'existing first-payment rule forces the upfront payment');assert.match(tu.terms,/خصم 10% بشرط دفعة مقدّمة 100%/);
 // reject needs a reason; withdraw by the requester only
 await as(3);const r2=await cp('request',{...base,patient_id:B,token:randomUUID()});const r3=await cp('request',{...base,patient_id:B,visits:3,token:randomUUID()});
 await as(1);await assert.rejects(()=>cp('review',{id:r2.id,approve:false}),/سبب الرفض/);assert.equal((await cp('review',{id:r2.id,approve:false,note:'السعر قليل'})).status,'rejected');
 await assert.rejects(()=>cp('withdraw',{id:r3.id}),/اللي طلب بس/);await as(3);assert.equal((await cp('withdraw',{id:r3.id})).status,'withdrawn');
 await db.exec('reset role');const acts=(await db.query("select action from clinic_reception.audit where action like 'custom_package%' order by id")).rows.map(x=>x.action);
 assert.deepEqual(acts.filter((v,i,a)=>a.indexOf(v)===i).sort(),['custom_package_approved','custom_package_rejected','custom_package_request','custom_package_withdrawn']);
 // rollback refused once sold; exact after removing the sale fixture
 await assert.rejects(()=>db.exec(RB),/اتباع/);await db.exec('rollback');
 await db.query('delete from clinic_reception.entitlements where package_id=$1',[sold.id]);await db.query('delete from clinic_reception.packages where id=$1',[sold.id]);
 await db.exec(RB);assert.equal((await db.query("select to_regclass('clinic_reception.custom_package_requests') t")).rows[0].t,null);
 assert.equal(+(await db.query("select count(*) n from information_schema.columns where table_schema='clinic_reception' and table_name='package_templates' and column_name like 'custom_%'")).rows[0].n,0);
 console.log('PASS custom package request: reception requests (derma only, 50..100% price, 1..50 visits, doctor named), manager approves (never the requester), private template sold to that patient only once via package_sell, reject reason, withdraw, audit, exact rollback');
 await db.close();})().catch(e=>{console.error(e);process.exit(1);});
