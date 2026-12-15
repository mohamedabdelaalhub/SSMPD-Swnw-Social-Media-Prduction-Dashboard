// ci:fast
// «تقرير حالات السوشيال ميديا» — migration 20261215800000 on a small PGlite stand-in (the real chain is proven by tests/social-cases-report-live-rollback.sql):
// lead-driven vs direct bookings kept apart, unknown-source-before-12-02 on its own line, pre-invoice cash on its own line (not in «collected»),
// Meta conversations next to recorded leads with the gap, money NULL without money_scope=all, names only with permission, read-only, rollback.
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
create table clinic_reception.patients(id uuid primary key,workspace_id uuid,name text);
create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,status text default 'booked',source text,starts_at timestamptz default now(),created_at timestamptz default now());
create table clinic_reception.attributions(appointment_id uuid primary key,lead_id uuid,source text,campaign_id text,utm_campaign text,snapshot jsonb);
create table public.leads(id uuid primary key default gen_random_uuid(),customer_name text,source text,acquisition_type text,assigned_to uuid,current_status text default 'new',received_at timestamptz default now(),branch_id uuid default '00000000-0000-4000-8000-000000000002');
create table public.lead_attempts(id uuid primary key default gen_random_uuid(),lead_id uuid,attempt_date timestamptz);
create function public.lead_counts_booked(l uuid) returns boolean language sql as $$select exists(select 1 from clinic_reception.attributions where lead_id=l)$$;
create function public.lead_counts_attended(l uuid) returns boolean language sql as $$select exists(select 1 from clinic_reception.attributions t join clinic_reception.appointments a on a.id=t.appointment_id where t.lead_id=l and a.status in('arrived','completed'))$$;
create function clinic_reception.lead_sourced(a uuid) returns boolean language sql as $$select coalesce((select t.lead_id is not null from clinic_reception.attributions t where t.appointment_id=a),false)$$;
create function clinic_reception.platform_cut(o uuid,n numeric) returns numeric language sql as $$select 0::numeric$$;
create table public.meta_ads_daily(day date,campaign_id text,campaign_name text,spend numeric,msg_started int);
create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid);
create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),visit_id uuid,price numeric,quantity numeric default 1,discount numeric default 0,status text default 'completed');
create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,visit_id uuid,order_id uuid,amount numeric);
create table clinic_reception.payments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,amount numeric);
create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(),invoice_id uuid,payment_id uuid,amount numeric);
create table clinic_reception.requests(workspace_id uuid,subject_id uuid,kind text,status text,amount numeric);
create table clinic_reception.journal(id uuid primary key default gen_random_uuid(),workspace_id uuid,source text,source_id uuid);
create table clinic_reception.journal_lines(entry_id uuid,account text,debit numeric default 0,credit numeric default 0);
create table clinic_reception.movements(workspace_id uuid,source_id uuid,kind text,quantity numeric,unit_cost numeric);`);
await db.exec(fs.readFileSync('supabase/migrations/20261215800000_social_cases_report.sql','utf8'));
const W='10000000-0000-4000-8000-000000000001',D=new Date().toISOString().slice(0,10);
const pat=async n=>{const id=crypto.randomUUID();await db.query('insert into clinic_reception.patients values($1,$2,$3)',[id,W,n]);return id;};
// a booking with a visit, one order, one invoice, some payment
const book=async({src,lead,tsrc,camp,status='booked',pay=0,price=1000,old=false,preCash=0})=>{const p=await pat('مريض '+src),a=crypto.randomUUID();
 await db.query("insert into clinic_reception.appointments(id,workspace_id,patient_id,status,source,created_at) values($1,$2,$3,$4,$5,$6)",[a,W,p,status,src,old?'2026-11-20T10:00:00Z':new Date().toISOString()]);
 if(lead||tsrc)await db.query('insert into clinic_reception.attributions values($1,$2,$3,$4,null,$5)',[a,lead||null,tsrc||src,camp||null,'{}']);
 const v=crypto.randomUUID(),o=crypto.randomUUID(),i=crypto.randomUUID();
 await db.query('insert into clinic_reception.visits values($1,$2,$3)',[v,W,a]);await db.query('insert into clinic_reception.orders(id,visit_id,price) values($1,$2,$3)',[o,v,price]);
 await db.query('insert into clinic_reception.invoices values($1,$2,$3,$4,$5,$6)',[i,W,p,v,o,price]);
 if(pay){const py=crypto.randomUUID();await db.query('insert into clinic_reception.payments values($1,$2,$3,$4)',[py,W,p,pay]);await db.query('insert into clinic_reception.allocations(invoice_id,payment_id,amount) values($1,$2,$3)',[i,py,pay]);}
 if(preCash)await db.query('insert into clinic_reception.payments values($1,$2,$3,$4)',[crypto.randomUUID(),W,p,preCash]);
 return a;};
const lead=async(st,src='whatsapp')=>{const l=crypto.randomUUID();await db.query("insert into public.leads(id,customer_name,source,acquisition_type,assigned_to,current_status) values($1,'ليد تجريبي',$2,'ad','00000000-0000-4000-8000-000000000001',$3)",[l,src,st]);return l;};
const l1=await lead('booked'),l2=await lead('new'),l3=await lead('new','messenger');
await db.query("insert into public.lead_attempts(lead_id,attempt_date) values($1,now())",[l1]);
await book({src:'whatsapp',lead:l1,status:'completed',pay:600,price:1000,camp:'C1'});            // lead-driven, attended, paid 600
await book({src:'instagram',status:'arrived',pay:0});                                             // direct social, attended, unpaid
await book({src:'facebook',preCash:300});                                                          // direct social, cash not on invoice
await book({src:'phone',status:'completed',pay:500});                                              // NOT social, not unknown → excluded
await book({src:'unknown',old:true,status:'completed',pay:400});                                   // unknown before 12-02 → own line
await db.query("insert into public.meta_ads_daily values(current_date,'C1','PHY1 | علاج',250,10)");
const run=async()=>(await db.query('select public.report_social_cases(current_date-3,current_date+1,null) r')).rows[0].r;
let r=await run();
assert.equal(r.messages.meta_conversations,10);assert.equal(r.messages.recorded_leads,3);assert.equal(r.messages.gap,7,'Meta conversations next to recorded leads + gap');
assert.equal(r.funnel.leads,3);assert.equal(r.funnel.leads_booked,1);assert.equal(r.funnel.leads_attended,1);
assert.equal(r.funnel.lead_bookings,1);assert.equal(r.funnel.direct_bookings,2,'direct social bookings kept apart from lead-driven');assert.equal(r.funnel.bookings,3);
assert.equal(r.funnel.attended,2);assert.equal(r.funnel.paid_cases,1);
assert.equal(r.funnel.unknown_old_bookings,0,'the old booking is outside the 3-day window');
const wide=(await db.query("select public.report_social_cases(date '2026-11-01',current_date+1,null) r")).rows[0].r;
assert.equal(wide.funnel.unknown_old_bookings,1);assert.equal(wide.funnel.unknown_old_attended,1);assert.equal(Number(wide.funnel.unknown_old_collected),400);assert.equal(wide.funnel.bookings,3,'unknown-source bookings never inflate the social count');
assert.equal(Number(r.money_lines.collected),600,'collected = paid on invoices only');assert.equal(Number(r.money_lines.pre_invoice_cash),300,'cash before invoice is its own line');
assert.equal(Number(r.money_lines.billed),3000);assert.equal(Number(r.money_lines.remaining),2400);assert.equal(Number(r.money_lines.ad_spend),250);
assert.equal(Number(r.money_lines.net_after_marketing),350);assert.equal(Number(r.money_lines.cost_per_paid_case),250);
assert.ok(r.by_source.some(s=>s.source==='whatsapp'&&s.kind==='lead')&&r.by_source.some(s=>s.source==='instagram'&&s.kind==='direct'));
assert.equal(r.by_campaign.find(c=>c.campaign==='C1').spend,250);
assert.equal(r.followup[0].leads,3);assert.equal(r.followup[0].contacted,1);assert.equal(r.followup[0].untouched,2);
assert.equal(r.unbooked_total,2);assert.equal(r.unbooked.length,2);assert.equal(r.unbooked[0].name,'ليد تجريبي');
assert.equal(r.cases_total,3);assert.ok(r.cases.every(c=>c.name&&/^مريض/.test(c.name)));
// no money scope → every money key is NULL, counts stay
await db.query("update settings set v='none' where k='money'");let n=await run();
assert.equal(n.money_lines,null);assert.equal(n.funnel.unknown_old_collected,null);assert.ok(n.cases.every(c=>c.collected===null&&c.billed===null));assert.equal(n.funnel.bookings,3);assert.ok(n.by_campaign.every(c=>c.spend===null&&c.collected===null));
// no name permission → no names
await db.query("update settings set v='no' where k='names'");n=await run();assert.ok(n.cases.every(c=>c.name===null)&&n.unbooked.every(u=>u.name===null));
// branch other than the default one: Meta spend/messages are not counted
const o=(await db.query("select public.report_social_cases(current_date-3,current_date+1,'00000000-0000-4000-8000-000000000009') r")).rows[0].r;assert.equal(o.messages.meta_conversations,null);assert.equal(o.funnel.bookings,0);
// read-only: no table changed by running the report
const before=(await db.query('select (select count(*) from clinic_reception.appointments)+(select count(*) from public.leads)+(select count(*) from clinic_reception.payments) n')).rows[0].n;await run();
assert.equal((await db.query('select (select count(*) from clinic_reception.appointments)+(select count(*) from public.leads)+(select count(*) from clinic_reception.payments) n')).rows[0].n,before);
// registry + access (management only), rollback removes the report
assert.equal((await db.query("select sensitive from public.report_registry where code='social_cases'")).rows[0].sensitive,true);
assert.deepEqual((await db.query("select role from public.report_access where report_code='social_cases' order by role")).rows.map(x=>x.role),['financial_manager','general_manager']);
await db.exec(fs.readFileSync('supabase/rollbacks/20261215800000_social_cases_report.rollback.sql','utf8'));
assert.equal((await db.query("select to_regprocedure('public.report_social_cases(date,date,uuid)') t")).rows[0].t,null);
console.log('PASS social cases report SQL: messages vs leads + gap, lead vs direct, unknown-before-12-02 line, pre-invoice cash line, money/name gating, Meta branch rule, read-only, rollback');
})().catch(e=>{console.error(e);process.exit(1);});
