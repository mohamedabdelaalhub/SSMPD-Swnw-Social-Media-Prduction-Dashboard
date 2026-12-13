// ci:fast
// 20261214110000 «خدمات سابقة — التفاصيل الكاملة» (owner 2026-12-13 via main chat 9, fields 1–6): public.clinic_reception_previous_services_full
// on PGlite with the real reception functions (same setup as tests/consult-window-sql.cjs). A super admin and a financial manager get list price,
// discount, paid + methods, payer, doctor fee and due/collected; reception (and anyone without finance review) is REFUSED on the server; the
// plain strip (service · date · doctor) is unchanged; no patient field is returned; exact rollback; live dry-run body == migration body.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
const mig=f=>fs.readFileSync('supabase/migrations/'+f,'utf8');
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages','reception_contracts_controls','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in']);
 const w=await rpc('clinic_reception_bootstrap'),date=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const yday=new Date(Date.parse(date)-86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:t});
 const fu=(a,p)=>rpc('clinic_reception_follow_up',{p_workspace:w,p_action:a,p_payload:p||{}});
 const q=async(sql,a,who=1)=>{await db.exec('reset role');const r=(await db.query(sql,a)).rows;await as(who);return r;};
 let s=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:date,p_to:date});const provider=s.providers[0].id,dept=s.providers[0].department;
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book','finance_review']});
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 for(const [c,n,pr] of [['KSF','كشف أسنان',300],['RCT','حشو عصب',1000],['FU','متابعة أسنان',150]])await cmd('service',{code:c,name:n,department:dept,price:pr,minutes:15,bom:[]});
 s=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:date,p_to:date});const S=c=>s.services.find(x=>x.code===c).id;
 for(const [c,r] of [['KSF',20],['RCT',30],['FU',50]]){const ag=(await cmd('agreement',{provider_id:provider,service_code:c,rate:r,deduct_material_cost:false,from:yday,to:'2030-01-01',reference:'AG-'+c})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);}
 await cmd('availability',{provider_id:provider,starts_at:date+'T04:00:00Z',ends_at:date+'T21:00:00Z'});
 // live helpers this partial database lacks (same bodies as live)
 await db.exec('reset role');
 if(!(await db.query("select to_regprocedure('clinic_reception.consult_kind(text)') p")).rows[0].p)await db.exec(mig(fs.readdirSync('supabase/migrations').find(n=>n.startsWith('20261124210000'))).split('create function clinic_reception.consult_pickable')[0].replace(/^[\s\S]*?(create function clinic_reception\.consult_kind)/,'$1'));
 if(!(await db.query("select to_regprocedure('clinic_reception.serves_service(uuid,text,text)') p")).rows[0].p)await db.exec(`create function clinic_reception.serves_service(p_provider uuid,p_department text,p_code text) returns boolean language sql stable as $$select exists(select 1 from clinic_reception.providers p where p.id=p_provider and p.department=p_department)$$;`);
 if(!(await db.query("select to_regprocedure('clinic_reception.today()') p")).rows[0].p)await db.exec(`create function clinic_reception.today() returns date language sql stable as $$select (now() at time zone 'Africa/Cairo')::date$$;`);
 // live: «if net+extra<0» (20261017051044) — a 0-priced included follow-up can be executed
 await db.exec(`alter table clinic_reception.invoices drop constraint invoices_amount_check;alter table clinic_reception.invoices add constraint invoices_amount_check check(amount>=0);`);
 await db.exec(`do $x$ begin execute replace(pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure),'if net+extra<=0 then','if net+extra<0 then'); end $x$;`);
 // live has the contract line with clinic_reception.today() (business-day fix), not current_date: test against that form
 await db.exec(`do $x$ begin execute replace(pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure),$q$service_code=o.snapshot->>'code' and status='active' and current_date between valid_from and valid_to;$q$,$q$service_code=o.snapshot->>'code' and status='active' and clinic_reception.today() between valid_from and valid_to;$q$); end $x$;`);
 assert.match((await db.query("select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d")).rows[0].d,/and status='active' and clinic_reception\.today\(\) between valid_from and valid_to;/,'simulated live form');
 const M=mig('20261128160000_follow_up_visits.sql');await db.exec(M);
 {const d=(await db.query("select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d")).rows[0].d;
  assert(d.includes("o.snapshot ? 'follow_up'")&&d.includes("clinic_reception.today() between valid_from and valid_to\n"),'patched, keeping today()');}await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 const pat=async n=>(await db.query("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,$2,$3,'01000000000',$4) returning id",[w,'F'+n,'مريض '+n,id(1)])).rows[0].id;
 const A=await pat(1),B=await pat(2);await as(1);
 let slot=6;const at=()=>date+'T'+String(slot++).padStart(2,'0')+':00:00Z';
 const visitOf=async ap=>(await cmd('arrive',{id:ap})).id;
 const orderOf=async v=>(await q('select * from clinic_reception.orders where visit_id=$1 order by created_at',[v]))[0];
 // the consult-window migration (already live) then this one
 await db.exec('reset role');await db.exec(mig('20261213970000_consult_window_doctor_extension.sql'));
 // live helpers this partial database lacks: is_super / clinic_finance.allowed (same rule: super admin, GM, or a financial manager for 'review')
 await db.exec(`insert into admins values('${id(4)}','financial_manager',true) on conflict do nothing;
  create or replace function public.is_super() returns boolean language sql stable as $$select public.has_role('super_admin')$$;
  create schema if not exists clinic_finance;
  create or replace function clinic_finance.allowed(p text) returns boolean language sql stable as $$select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('general_manager') or (p='review' and public.has_role('financial_manager')))$$;
  grant usage on schema clinic_finance to authenticated;`);
 await as(1);await cmd('member',{admin_id:id(4),capabilities:['view']});
 const MIG=mig('20261214110000_prev_services_full.sql'),RB=fs.readFileSync('supabase/rollbacks/20261214110000_prev_services_full.rollback.sql','utf8');
 {const L=fs.readFileSync('tests/prev-services-full-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
 await db.exec('reset role');await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 // one executed service for A (KSF 300, doctor 20%)
 await as(1);const ap0=(await cmd('book',{patient_id:A,provider_id:provider,service_id:S('KSF'),starts_at:at()})).id;const v0=await visitOf(ap0);await cmd('execute',{id:(await orderOf(v0)).id});
 const full=p=>rpc('clinic_reception_previous_services_full',{p_workspace:w,p_patient:p});
 for(const who of [1,4]){await as(who);const r=await full(A);assert.equal(r.length,1,'one row for admin '+who);const x=r[0];
  assert.equal(x.service,'كشف أسنان');assert.equal(+x.list_price,300);assert.equal(+x.discount_amount,0);assert.equal(+x.paid,0);assert.equal(x.payer,'cash');
  assert.equal(+x.doctor_fee,60,'doctor fee recorded (20% of 300)');assert.equal(+x.due,300);assert.equal(x.collected,false);
  for(const k of ['patient','patient_id','name','phone','file_no','national_id'])assert(!(k in x),'no patient field '+k);}
 await as(3);await assert.rejects(()=>full(A),/للسوبر أدمن والمدير المالي بس/,'reception refused on the server');
 const plain=await rpc('clinic_reception_previous_services',{p_workspace:w,p_patient:A});assert.deepEqual(Object.keys(plain[0]).sort(),['date','doctor','service'],'reception strip unchanged');
 await as(4);assert.deepEqual(await full(B),[],'another patient: nothing');
 // exact rollback
 await db.exec('reset role');await db.exec(RB);assert.equal((await db.query("select to_regprocedure('public.clinic_reception_previous_services_full(uuid,uuid)') p")).rows[0].p,null);
 assert((await db.query("select to_regprocedure('public.clinic_reception_previous_services(uuid,uuid)') p")).rows[0].p,'the plain function stays');
 console.log('PASS previous services FULL: super admin + financial manager get list price / discount / paid + methods / payer / doctor fee / due (no patient field); reception refused on the server; plain strip unchanged; exact rollback');
})().catch(e=>{console.error(e);process.exit(1);});
