// ci:fast
// 20261224170000 «مصدر الحجز غلط»: reception corrects it in the same shift: the doctor's fee stays → at once + «راجعت»;
// the fee would change, up or down → a request somebody else approves, with both figures.
// PGlite on the REAL bodies: 20261202210000 (base), 20261206560000 (fee recalculation), 20261210900000 (case doctor), the real gate and age wrapper of
// 20261206700000. The fixture is the one of doctor-own-case-rate-sql.cjs. Invented data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const sib=fs.readFileSync(path.join(__dirname,'doctor-own-case-rate-sql.cjs'),'utf8'),end=sib.indexOf(' // stand-in for 20261206700000');assert.ok(end>0);
const head=sib.slice(sib.indexOf('const fs='),end).replace('(async()=>{','');
(async()=>{
 const AF=Object.getPrototypeOf(async()=>{}).constructor,{db,q,one,A,LIVE,cut}=await new AF('require',head+'\nreturn {db,q,one,A,LIVE,cut};')(require);
 const D1='00000000-0000-0000-0000-0000000000d1',D2='00000000-0000-0000-0000-0000000000d2';
 const G='20261206700000_accounting_corrections.sql';
 await db.exec(`insert into public.admins(id,name) values('${D1}','استقبال تجربة 1'),('${D2}','استقبال تجربة 2');
  create or replace function public.has_role(p text) returns boolean language sql stable as $$select case p when 'reception' then current_setting('t.me',true) in ('${D1}','${D2}') when 'financial_manager' then current_setting('t.me',true)='${A.fin}' when 'accountant' then current_setting('t.me',true)='${A.acc}' else false end$$;
  create or replace function clinic_finance.allowed(p text) returns boolean language sql stable as $$select coalesce(current_setting('t.me',true)='${A.fin}',false)$$;
  create function clinic_finance.is_owner_override() returns boolean language sql stable as $$select false$$;
  alter table clinic_reception.visits add workspace_id uuid default '${LIVE}',add opened_at timestamptz default now();
  create table clinic_reception.shifts(id uuid primary key default gen_random_uuid(),workspace_id uuid,cashier_id uuid,status text,opened_at timestamptz);
  create table clinic_reception.payments(id uuid primary key,created_at timestamptz);alter table clinic_reception.invoices add created_at timestamptz default now(),add order_id uuid;alter table clinic_reception.visits add if not exists workspace_id uuid;
  alter table clinic_reception.source_fixes add needs_owner boolean not null default false,add age_days int;`);
 for(const [a,b] of [['create function clinic_reception.correction_staff()','$$;'],['create function clinic_reception.reception_only()','$$;'],['create function clinic_reception.correction_age_days(','$$;'],
   ['create function clinic_reception.source_fix_gate()','end $$;'],['create trigger trg_zz_source_fix_gate','source_fix_gate();'],
   ['alter function public.clinic_reception_source_fix(uuid, text, jsonb) rename to source_fix_before_age_gate','to authenticated;']])await db.exec(cut(G,a,b));
 // what 20261210900000 needs around it: the case-doctor layer only
 {const C='20261210900000_doctor_own_case_rate.sql';await db.exec(cut(C,'alter table clinic_reception.source_fixes add column if not exists case_provider_id','revoke all on function clinic_reception.source_fix_before_refee(uuid, text, jsonb) from public, anon, authenticated;'));}
 const as=id=>db.exec(`select set_config('t.me','${id||''}',false)`);
 const fix=(action,p)=>one('select public.clinic_reception_source_fix($1,$2,$3::jsonb) r',[LIVE,action,JSON.stringify(p)]).then(x=>x.r);
 const box=async()=>(await one('select public.clinic_review_inbox() r')).r;
 const P=(await one("insert into clinic_reception.patients(name,file_no) values('مريض تجربة','30222') returning id")).id;
 const prov=async n=>(await one('insert into clinic_reception.providers(workspace_id,name) values($1,$2) returning id',[LIVE,n])).id,DR=await prov('دكتور تجربة 1'),DR2=await prov('دكتور تجربة 2');
 const SV=(await one("insert into clinic_reception.services(name) values('كشف تجربة') returning id")).id;
 await db.exec(`create or replace function clinic_reception.platform_cut(p_order uuid,p_net numeric) returns numeric language sql stable as $$select case when a.source='vezeeta' then round(p_net*0.25,2) else 0 end from clinic_reception.orders o join clinic_reception.visits v on v.id=o.visit_id join clinic_reception.appointments a on a.id=v.appointment_id where o.id=p_order$$`);
 const CT=(await one('insert into clinic_finance.doctor_contracts(rate) values(60) returning id')).id,AG=(await one('insert into clinic_reception.doctor_agreements(rate,finance_contract_id) values(60,$1) returning id',[CT])).id;
 const mk=async(o={})=>{const {src='phone',opened='now()',dr=DR,done=true}=o;
  const a=(await one(`insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,source,starts_at) values($1,$2,$3,$4,$5,${o.starts||'now()'}) returning id`,[LIVE,P,dr,SV,src])).id;
  await q('insert into clinic_reception.attributions values($1,$2)',[a,src]);
  const v=(await one(`insert into clinic_reception.visits(appointment_id,opened_at) values($1,${opened}) returning id`,[a])).id;if(!done)return {a,v};
  const od=(await one("insert into clinic_reception.orders(workspace_id,visit_id,service_id,status,price,net_revenue,doctor_fee,agreement_id,provider_id) values($1,$2,$3,'completed',1000,1000,600,$4,$5) returning id",[LIVE,v,SV,AG,dr])).id;
  const i=(await one('insert into clinic_reception.invoices(visit_id,amount,order_id) values($1,1000,$2) returning id',[v,od])).id;
  const j=(await one("insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions) values($1,'doctor_fee',$2,'x',$3) returning id",[LIVE,od,JSON.stringify({provider_id:dr})])).id;
  await q("insert into clinic_reception.journal_lines values($1,'5111',600,0),($1,'2120',0,600)",[j]);return {a,v,o:od,i};};
 const row=a=>one('select a.source,t.source att,(select doctor_fee from clinic_reception.orders o join clinic_reception.visits v on v.id=o.visit_id where v.appointment_id=a.id) fee,(select count(*)::int from clinic_reception.source_fixes f where f.appointment_id=a.id) n from clinic_reception.appointments a join clinic_reception.attributions t on t.appointment_id=a.id where a.id=$1',[a]);
 const bal=async acc=>+(await one("select clinic_reception.balance($1,$2,'provider_id',$3) b",[LIVE,acc,DR])).b;
 const FN="select n.nspname||'.'||p.proname||md5(pg_get_functiondef(p.oid))||coalesce((select string_agg(x::text,',' order by x::text) from unnest(p.proacl) x),'') f from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_reception','clinic_finance') order by 1";
 const M=fs.readFileSync('supabase/migrations/20261224170000_desk_source_fix.sql','utf8'),R=fs.readFileSync('supabase/rollbacks/20261224170000_desk_source_fix.rollback.sql','utf8');
 {const cutm=(t,m)=>t.slice(t.indexOf('-- >>> '+m+' >>>'),t.indexOf('-- <<< '+m+' <<<')),live=fs.readFileSync('tests/desk-source-fix-live-rollback.sql','utf8');for(const [t,m] of [[M,'body'],[R,'rollback']])assert.ok(live.includes(cutm(t,m)),'the live file carries this '+m);}
 const before=(await q(FN)).rows;

 await as(D1);const x1=await mk();await assert.rejects(()=>fix('request',{appointment_id:x1.a,source:'vezeeta',reason:'المريض قال فيزيتا'}),/في غلطة/,'before: refused');
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // no open shift → the same refusal
 assert.equal((await fix('direct_check',{appointment_id:x1.a})).direct,false);await assert.rejects(()=>fix('request',{appointment_id:x1.a,source:'vezeeta',reason:'المريض قال فيزيتا'}),/في غلطة/);
 await q("insert into clinic_reception.shifts(workspace_id,cashier_id,status,opened_at) values($1,$2,'open',now()-interval '2 hours')",[LIVE,D1]);
 // same shift, the fee stays: at once
 assert.equal((await fix('direct_check',{appointment_id:x1.a})).direct,true);
 await assert.rejects(()=>fix('request',{appointment_id:x1.a,source:'facebook',reason:'غلط'}),/اكتب إيه الغلطة/);assert.equal((await row(x1.a)).n,0,'a refusal leaves nothing');
 const l0=await bal('2120'),r1=await fix('request',{appointment_id:x1.a,source:'facebook',reason:'المريض جه من فيسبوك وأنا كتبتها تليفون'});
 assert.equal(r1.status,'approved');assert.equal(r1.direct,true);
 let w=await row(x1.a);assert.deepEqual([w.source,w.att,+w.fee,w.n],['facebook','facebook',600,1]);assert.equal(await bal('2120'),l0);
 const f1=await one('select * from clinic_reception.source_fixes where appointment_id=$1',[x1.a]);assert.deepEqual([f1.status,f1.direct,f1.decided_by,f1.reviewed_by,f1.fee_before],['approved',true,null,null,null]);
 assert.equal((await one("select count(*)::int n from clinic_reception.audit where action='source_fix_direct' and entity_id=$1",[x1.a])).n,1);
 // the fee would go DOWN (platform share 250: 600 → 450) or UP (450 → 600): a request, and nothing moved yet
 const x9=await mk(),r9=await fix('request',{appointment_id:x9.a,source:'vezeeta',reason:'المريض حجز من فيزيتا'});assert.deepEqual([r9.status,r9.direct,+r9.old_fee,+r9.new_fee],['pending',false,600,450]);
 const l9=await bal('2120');w=await row(x9.a);assert.deepEqual([w.source,w.att,+w.fee,w.n],['phone','phone',600,1]);assert.equal((await one('select count(*)::int n from clinic_reception.source_fix_fees')).n,0);assert.equal((await one("select count(*)::int n from clinic_reception.journal where source='doctor_fee_source_fix'")).n,0);
 assert.equal((await one("select count(*)::int n from clinic_reception.audit where action='source_fix_direct' and entity_id=$1",[x9.a])).n,0);
 await assert.rejects(()=>fix('approve',{id:r9.id}),/أو الإدارة بس/,'the employee cannot approve it');await assert.rejects(()=>fix('request',{appointment_id:x9.a,source:'facebook',reason:'المريض قال فيسبوك'}),/مستني الاعتماد/);
 await as(A.fin);{const z=(await box()).requests.find(y=>y.id===r9.id);assert.deepEqual([z.source,+z.old_fee,+z.new_fee,z.mine],['source_fix',600,450,false]);}
 await assert.rejects(()=>fix('direct_review',{id:r9.id}),/مش موجود/);assert.equal((await fix('approve',{id:r9.id})).status,'approved');w=await row(x9.a);assert.deepEqual([w.source,+w.fee],['vezeeta',450]);assert.equal(l9-(await bal('2120')),-150);
 await as(D1);{const u=await fix('request',{appointment_id:x9.a,source:'phone',reason:'طلع حجز تليفون فعلًا'});assert.deepEqual([u.status,+u.old_fee,+u.new_fee],['pending',450,600]);assert.equal((await fix('cancel',{id:u.id})).status,'cancelled','he may take it back');}
 // visit of an earlier shift, a colleague without a shift, not executed yet
 const x2=await mk({opened:"now()-interval '5 hours'"});await assert.rejects(()=>fix('request',{appointment_id:x2.a,source:'facebook',reason:'المريض قال فيسبوك'}),/في غلطة/);
 await as(D2);const x3=await mk({done:false});await assert.rejects(()=>fix('request',{appointment_id:x3.a,source:'vezeeta',reason:'المريض قال فيزيتا'}),/في غلطة/);
 await as(D1);assert.equal((await fix('request',{appointment_id:x3.a,source:'vezeeta',reason:'المريض قال فيزيتا'})).direct,true,'nothing executed: no fee to move');assert.equal((await row(x3.a)).source,'vezeeta');
 // the doctor already took the money: same fee → at once; another fee → a request, and the approval books what he owes (existing rule)
 const x5=await mk({dr:DR2});{const j=(await one("insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions) values($1,'paid',gen_random_uuid(),'x',$2) returning id",[LIVE,JSON.stringify({provider_id:DR2})])).id;await q("insert into clinic_reception.journal_lines values($1,'2120',600,0),($1,'1110',0,600)",[j]);}
 {const u=await fix('request',{appointment_id:x5.a,source:'vezeeta',reason:'المريض قال فيزيتا'});assert.equal(u.status,'pending');await fix('cancel',{id:u.id});}
 // older than 30 days stays the owner's; a doctor's own referral needs the doctor and is direct too
 const x6=await mk({starts:"now()-interval '40 days'"});await assert.rejects(()=>fix('request',{appointment_id:x6.a,source:'facebook',reason:'المريض قال فيسبوك'}),/للمالك بس/);assert.equal((await row(x6.a)).n,0);
 const x7=await mk();await assert.rejects(()=>fix('request',{appointment_id:x7.a,source:'doctor_referral',reason:'تحويل من دكتور'}),/صاحب الحالة/);
 assert.equal((await fix('request',{appointment_id:x7.a,source:'doctor_referral',reason:'تحويل من دكتور',case_provider_id:DR2})).direct,true);assert.equal((await one('select referrer_provider_id r from clinic_reception.appointments where id=$1',[x7.a])).r,DR2);
 // the inbox and «راجعت»
 await assert.rejects(()=>fix('direct_review',{id:f1.id}),/للمدير المالي/);
 await as(A.fin);let b=await box();const mine=b.requests.filter(z=>z.source==='source_fix_direct');assert.equal(mine.length,3);assert.equal(b.counts.requests,3);
 {const z=mine.find(y=>y.id===f1.id);assert.deepEqual([z.from_label,z.to_label,z.mine,z.action],['حجز تليفون','فيسبوك',false,'direct_review']);assert.match(z.reason,/فيسبوك/);}
 await assert.rejects(()=>db.exec(R),/لسه ما اتراجعتش/);await db.exec('rollback');
 for(const z of mine)assert.equal((await fix('direct_review',{id:z.id,note:'تمام'})).reviewed,true);assert.equal((await fix('direct_review',{id:f1.id})).reviewed,true,'twice is harmless');assert.equal((await box()).counts.requests,0);
 // accounts staff: still a request that somebody else approves
 await as(A.acc);const x8=await mk(),r8=await fix('request',{appointment_id:x8.a,source:'vezeeta',reason:'مراجعة'});assert.equal(r8.status,'pending');await assert.rejects(()=>fix('approve',{id:r8.id}),/أو الإدارة بس/);
 await as(A.fin);assert.equal((await fix('approve',{id:r8.id})).status,'approved');assert.equal((await one('select decided_by d from clinic_reception.source_fixes where id=$1',[r8.id])).d,A.fin);
 await as('');await assert.rejects(()=>fix('direct_check',{appointment_id:x8.a}),/سجل الدخول/);
 assert.equal(+(await one('select coalesce(sum(debit-credit),0) s from clinic_reception.journal_lines')).s,0,'every entry balances');
 await db.exec(R);assert.deepEqual((await q(FN)).rows,before,'exact rollback');await db.exec(M);
 console.log('desk-source-fix-sql ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
