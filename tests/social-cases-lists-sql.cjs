// ci:fast
// «تقرير حالات السوشيال ميديا» — the two detail lists (migration 20261216130000) on a PGlite stand-in (the real chain is proven by tests/social-cases-lists-live-rollback.sql):
// service lines with price / discount / total / contract share, one row per booking incl. cancelled / no-show, «اتغيّر ميعاده» from the audit,
// same cohort as the summary (lead vs direct, unknown / non-social excluded), money + names gating, no phone, cap + real totals, read-only, rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite();
await db.exec(`create role authenticated;create role anon;create schema clinic_reception;
create table public.admins(id uuid primary key,name text);insert into public.admins values('00000000-0000-4000-8000-000000000001','موظفة تجريبية');
create table public.report_registry(code text primary key,title text,area text,sort int,sensitive boolean);
create table public.report_access(id uuid primary key default gen_random_uuid(),report_code text,role text,admin_id uuid);
create table settings(k text primary key,v text);insert into settings values('money','all'),('names','yes'),('meta','yes');
create function public.report_require(c text) returns void language sql as $$select 1$$;
create function public.report_check_period(a date,b date) returns void language sql as $$select 1$$;
create function public.money_scope() returns text language sql as $$select v from settings where k='money'$$;
create function public.can_access_leads() returns boolean language sql as $$select (select v from settings where k='names')='yes'$$;
create function public.has_archive_access() returns boolean language sql as $$select false$$;
create function public.default_branch_id() returns uuid language sql as $$select '00000000-0000-4000-8000-000000000002'::uuid$$;
create table clinic_reception.workspaces(id uuid primary key,mode text,branch_id uuid);insert into clinic_reception.workspaces values('10000000-0000-4000-8000-000000000001','live','00000000-0000-4000-8000-000000000002');
create function public.report_workspaces(b uuid) returns table(workspace_id uuid,branch_id uuid,branch_name text) language sql as $$select id,branch_id,'x'::text from clinic_reception.workspaces where mode='live' and (b is null or branch_id=b)$$;
create table clinic_reception.patients(id uuid primary key,workspace_id uuid,name text,file_no text);create table clinic_reception.services(id uuid primary key,name text,department text);create table clinic_reception.providers(id uuid primary key,name text);create table clinic_reception.audit(id bigint generated always as identity,action text,entity_id uuid);
create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,status text default 'booked',source text,starts_at timestamptz default now(),created_at timestamptz default now(),service_id uuid,provider_id uuid,created_by uuid);
create table clinic_reception.attributions(appointment_id uuid primary key,lead_id uuid,source text,campaign_id text,utm_campaign text,snapshot jsonb);
create table public.leads(id uuid primary key default gen_random_uuid(),customer_name text,source text,acquisition_type text,assigned_to uuid,current_status text default 'new',received_at timestamptz default now(),branch_id uuid default '00000000-0000-4000-8000-000000000002');
create table public.lead_attempts(id uuid primary key default gen_random_uuid(),lead_id uuid,attempt_date timestamptz);
create function public.lead_counts_booked(l uuid) returns boolean language sql as $$select exists(select 1 from clinic_reception.attributions where lead_id=l)$$;
create function public.lead_counts_attended(l uuid) returns boolean language sql as $$select exists(select 1 from clinic_reception.attributions t join clinic_reception.appointments a on a.id=t.appointment_id where t.lead_id=l and a.status in('arrived','completed'))$$;
create function clinic_reception.lead_sourced(a uuid) returns boolean language sql as $$select coalesce((select t.lead_id is not null from clinic_reception.attributions t where t.appointment_id=a),false)$$;
create function clinic_reception.platform_cut(o uuid,n numeric) returns numeric language sql as $$select 0::numeric$$;
create table public.meta_ads_daily(day date,campaign_id text,campaign_name text,spend numeric,msg_started int);
create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid);
create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),visit_id uuid,price numeric,quantity numeric default 1,discount numeric default 0,status text default 'completed',service_id uuid,provider_id uuid,created_at timestamptz default now());
create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,visit_id uuid,order_id uuid,amount numeric,payer_amount numeric default 0);
create table clinic_reception.payments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,amount numeric);
create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(),invoice_id uuid,payment_id uuid,amount numeric);
create table clinic_reception.requests(workspace_id uuid,subject_id uuid,kind text,status text,amount numeric);
create table clinic_reception.journal(id uuid primary key default gen_random_uuid(),workspace_id uuid,source text,source_id uuid);
create table clinic_reception.journal_lines(entry_id uuid,account text,debit numeric default 0,credit numeric default 0);
create table clinic_reception.movements(workspace_id uuid,source_id uuid,kind text,quantity numeric,unit_cost numeric);`);
await db.exec(fs.readFileSync('supabase/migrations/20261215800000_social_cases_report.sql','utf8'));
await db.exec(fs.readFileSync('supabase/migrations/20261216130000_social_cases_lists.sql','utf8'));
const W='10000000-0000-4000-8000-000000000001',ADM='00000000-0000-4000-8000-000000000001';
const SV=crypto.randomUUID(),PR=crypto.randomUUID(),PR2=crypto.randomUUID(),SV2=crypto.randomUUID();
await db.query("insert into clinic_reception.services values($1,'خدمة تجريبية ١','علاج طبيعي'),($2,'خدمة تجريبية ٢','أسنان')",[SV,SV2]);await db.query("insert into clinic_reception.providers values($1,'د. تجريبي ١'),($2,'د. تجريبي ٢')",[PR,PR2]);
const pat=async(i)=>{const id=crypto.randomUUID();await db.query('insert into clinic_reception.patients values($1,$2,$3,$4)',[id,W,'مريض تجريبي '+i,'F-'+(1000+i)]);return id;};
const lead=async()=>{const l=crypto.randomUUID();await db.query("insert into public.leads(id,customer_name,source,acquisition_type,current_status) values($1,'ليد تجريبي','whatsapp','ad','new')",[l]);return l;};
// a booking with a visit and service lines [{price,qty,disc,share,status}]
const book=async({src,leadId,status='booked',lines=[],old=false,resched=false,idx})=>{const p=await pat(idx),a=crypto.randomUUID();
 await db.query("insert into clinic_reception.appointments(id,workspace_id,patient_id,status,source,created_at,starts_at,service_id,provider_id,created_by) values($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)",[a,W,p,status,src,old?'2026-11-20T10:00:00Z':new Date().toISOString(),new Date(Date.now()+idx*3600e3).toISOString(),SV,PR,ADM]);
 if(leadId)await db.query('insert into clinic_reception.attributions values($1,$2,$3,null,null,$4)',[a,leadId,src,'{}']);
 const v=crypto.randomUUID();await db.query('insert into clinic_reception.visits values($1,$2,$3)',[v,W,a]);
 for(const [k,l] of lines.entries()){const o=crypto.randomUUID();await db.query('insert into clinic_reception.orders(id,visit_id,price,quantity,discount,status,service_id,provider_id,created_at) values($1,$2,$3,$4,$5,$6,$7,$8,now()+($9||\' seconds\')::interval)',[o,v,l.price,l.qty||1,l.disc||0,l.status||'completed',k%2?SV2:SV,k%2?PR2:PR,String(k)]);
  await db.query('insert into clinic_reception.invoices(workspace_id,patient_id,visit_id,order_id,amount,payer_amount) values($1,$2,$3,$4,$5,$6)',[W,p,v,o,l.price*(l.qty||1),l.share||0]);}
 if(resched)for(let i=0;i<(resched===true?1:resched);i++)await db.query("insert into clinic_reception.audit(action,entity_id) values('reschedule',$1)",[a]);
 return a;};
const L1=await lead();
const aLead=await book({src:'whatsapp',leadId:L1,status:'completed',idx:1,resched:2,lines:[{price:400},{price:300,qty:2,disc:10,share:100}]}); // lead-driven, 2 lines, rescheduled
const aDir=await book({src:'instagram',status:'no_show',idx:2,lines:[{price:350}]});                                                                   // direct social, no-show
const aCan=await book({src:'facebook',status:'cancelled',idx:3,lines:[{price:500}]});                                                                  // direct social, cancelled → in bookings, NOT in cases
await book({src:'phone',status:'completed',idx:4,lines:[{price:999}]});                                                                              // not social → nowhere
await book({src:'unknown',old:true,status:'completed',idx:5,lines:[{price:777}]});                                                                   // unknown old → nowhere
await book({src:'whatsapp',idx:6,lines:[{price:123,status:'cancelled'}]});                                                                          // cancelled order only → booking yes, line no
const run=async(f='current_date-3',t='current_date+1')=>(await db.query(`select public.report_social_cases_detail(${f},${t},null) r`)).rows[0].r;
let r=await run();
assert.equal(r.cases.length,3,'3 service lines: 2 of the lead booking + 1 direct (cancelled booking / cancelled order / non-social / unknown excluded)');
const byApp=id=>r.cases.filter(c=>c.appointment_id===id);
assert.deepEqual(byApp(aLead).map(c=>Number(c.total)),[400,540],'total = price*qty*(1-disc)');assert.equal(Number(byApp(aLead)[1].discount),60);assert.equal(Number(byApp(aLead)[1].share),100,'contract share = invoices.payer_amount');
assert.equal(byApp(aLead)[0].kind,'lead');assert.equal(byApp(aDir)[0].kind,'direct');assert.equal(byApp(aDir)[0].source,'instagram');assert.equal(byApp(aLead)[0].doctor,'د. تجريبي ١');assert.equal(byApp(aLead)[1].service,'خدمة تجريبية ٢');
assert.ok(r.cases.every(c=>/^F-1/.test(c.file)&&/^مريض/.test(c.name)),'file + name with permission');assert.equal(r.cases_total,3);
assert.equal(r.bookings.length,4,'4 social bookings: lead, direct no-show, cancelled, cancelled-order one');
const b=id=>r.bookings.find(x=>x.appointment_id===id);
assert.equal(b(aCan).status,'cancelled','cancelled booking is in the bookings list');assert.equal(b(aDir).status,'no_show');assert.equal(b(aLead).rescheduled,true);assert.equal(b(aLead).reschedule_count,2,'how many times');assert.equal(b(aDir).reschedule_count,0);assert.equal(b(aDir).rescheduled,false,'«اتغيّر ميعاده» only with an audit row');
assert.equal(b(aLead).booked_by,'موظفة تجريبية');assert.equal(b(aLead).specialty,'علاج طبيعي');assert.ok(b(aLead).starts_at&&b(aLead).booked_at);assert.equal(r.bookings_total,4);
assert.ok(r.bookings.every((x,i,a)=>i===0||Date.parse(a[i-1].starts_at)>=Date.parse(x.starts_at)),'newest visit first');
assert.ok(!JSON.stringify(r).match(/phone|01[0125][0-9]{8}/i),'no phone anywhere');
// the cohort is the summary's: counts agree with report_social_cases
const sum=(await db.query('select public.report_social_cases(current_date-3,current_date+1,null) r')).rows[0].r;assert.equal(sum.funnel.bookings+0,3,'summary cohort excludes the cancelled booking (kind lead/direct, not cancelled)');
// money gating
await db.query("update settings set v='none' where k='money'");let n=await run();assert.ok(n.cases.every(c=>c.price===null&&c.discount===null&&c.total===null&&c.share===null),'no money without money_scope=all');assert.equal(n.cases.length,3,'rows stay');
// names gating
await db.query("update settings set v='no' where k='names'");n=await run();assert.ok(n.cases.every(c=>c.name===null&&c.file===null)&&n.bookings.every(x=>x.name===null&&x.file===null),'no names/files without the data permission');
// branch other than the workspace's: nothing
const o=(await db.query("select public.report_social_cases_detail(current_date-3,current_date+1,'00000000-0000-4000-8000-000000000009') r")).rows[0].r;assert.equal(o.cases.length+o.bookings.length,0);
// cap + real totals
for(let i=0;i<1510;i++){const a=crypto.randomUUID();await db.query("insert into clinic_reception.appointments(id,workspace_id,patient_id,status,source,starts_at,service_id,provider_id,created_by) select $1,$2,patient_id,'booked','whatsapp',now()+($3||' minutes')::interval,$4,$5,$6 from clinic_reception.appointments limit 1",[a,W,String(i),SV,PR,ADM]);}
const big=await run();assert.equal(big.bookings.length,1500,'capped');assert.equal(big.bookings_total,1514,'real total reported');
// read-only
const cnt=async()=>(await db.query('select (select count(*) from clinic_reception.appointments)+(select count(*) from clinic_reception.orders)+(select count(*) from clinic_reception.audit) n')).rows[0].n;const c0=await cnt();await run();assert.equal(await cnt(),c0);
// rollback
await db.exec(fs.readFileSync('supabase/rollbacks/20261216130000_social_cases_lists.rollback.sql','utf8'));
assert.equal((await db.query("select to_regprocedure('public.report_social_cases_detail(date,date,uuid)') t")).rows[0].t,null);assert.notEqual((await db.query("select to_regprocedure('public.report_social_cases(date,date,uuid)') t")).rows[0].t,null,'the summary stays');
console.log('PASS social cases lists SQL: service lines (price/discount/total/share), bookings incl. cancelled/no-show, reschedule flag from the audit, same cohort as the summary, money/name gating, no phone, cap + real total, read-only, rollback');
})().catch(e=>{console.error(e);process.exit(1);});
