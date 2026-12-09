// ci:fast
// 20261209300000 — the six reception request kinds that did not reach the orange card (clinic_review_inbox) now do, each only for the
// roles its OWN review RPC accepts: legacy package (SA / FM), family legacy visits (config approver roles, minus ones I approved),
// patient note (reception manager / SA), follow-up extension (ACC / FM / GM / SA), pharmacy 'needs_approval' (inventory manager /
// finance reviewer), drawer (supplier pending → ACC / FM; others pending → GM / SA; first_ok → FM, not the step-1 approver).
// The requester sees «mine» (not counted). Earlier items + counts kept; invisible user unchanged; guard; rollback restores the chain.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG='supabase/migrations/20261209300000_review_inbox_reception_requests.sql',RB='supabase/rollbacks/20261209300000_review_inbox_reception_requests.rollback.sql';
const U=n=>'00000000-0000-4000-8000-0000000000'+String(n).padStart(2,'0');
const SA=U(1),GM=U(2),FM=U(3),ACC=U(4),REC=U(5),RMGR=U(6),INV=U(7),NOBODY=U(8),FM2=U(9);
const WS='11111111-1111-4111-8111-111111111111';
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p);
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;create schema clinic_finance;
  create table public.admins(id uuid primary key,name text,email text,active boolean default true);
  insert into public.admins(id,name) values('${SA}','سوبر'),('${GM}','مدير عام'),('${FM}','مدير مالي'),('${ACC}','محاسب'),('${REC}','استقبال'),('${RMGR}','مدير استقبال'),('${INV}','مخزن'),('${NOBODY}','حد'),('${FM2}','مالي 2');
  create table public.roles_t(admin_id uuid,role text);
  insert into public.roles_t values('${SA}','super_admin'),('${GM}','general_manager'),('${FM}','financial_manager'),('${FM2}','financial_manager'),('${ACC}','accountant'),('${REC}','reception'),('${RMGR}','reception'),('${INV}','inventory');
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
  create function public.has_role(r text) returns boolean language sql stable security definer as $$select exists(select 1 from public.roles_t where admin_id=public.my_admin_id() and role=r)$$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable as $$select public.has_role('super_admin') or public.has_role('financial_manager') or public.has_role('accountant') or public.has_role('general_manager')$$;
  create function public.inventory_is_manager() returns boolean language sql stable as $$select public.has_role('inventory')$$;
  create function clinic_reception.can_manage(p uuid) returns boolean language sql stable as $$select public.has_role('super_admin') or public.my_admin_id()='${RMGR}'$$;
  create function clinic_reception.follow_up_can_manage() returns boolean language sql stable as $$select public.has_role('accountant') or public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin')$$;
  create table clinic_reception.family_legacy_config(approver_roles text[] default array['super_admin','financial_manager'],required int default 2,distinct_roles boolean default true);insert into clinic_reception.family_legacy_config default values;
  create function clinic_reception.family_legacy_role() returns text language sql stable as $$select r from clinic_reception.family_legacy_config c, unnest(c.approver_roles) r where public.has_role(r) order by array_position(c.approver_roles, r) limit 1$$;
  create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),name text,file_no text);
  create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),name text);
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),patient_id uuid,appointment_id uuid,visit_no bigint generated always as identity);
  create table clinic_reception.legacy_package_requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,name text,paid_on date,total numeric,receipt_ref text default '',status text default 'pending',created_by uuid,created_at timestamptz default now());
  create table clinic_reception.family_legacy_visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,visits int,reason text,proof_note text,status text default 'pending',created_by uuid,created_at timestamptz default now());
  create table clinic_reception.family_legacy_approvals(request_id uuid,admin_id uuid,role text,at timestamptz default now());
  create table clinic_reception.patient_note_requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,old_note text,new_note text,reason text,requested_by uuid,requested_at timestamptz default now(),status text default 'pending');
  create table clinic_reception.visit_follow_ups(id uuid primary key default gen_random_uuid(),workspace_id uuid,origin_visit_id uuid,patient_id uuid,provider_id uuid,expires_on date default '2026-12-10');
  create table clinic_reception.follow_up_extensions(id uuid primary key default gen_random_uuid(),follow_up_id uuid,days int,reason text,requested_by uuid,requested_at timestamptz default now(),status text default 'pending');
  create table public.inventory_items(id uuid primary key default gen_random_uuid(),name text);
  create table public.inventory_suppliers(id uuid primary key default gen_random_uuid(),name text);
  create table clinic_reception.pharmacy_purchases(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,inventory_item_id uuid,total numeric,pharmacy text,paid_from text default 'drawer',approval_reason text,status text,created_by uuid,created_at timestamptz default now());
  create table clinic_finance.drawer_requests(id uuid primary key default gen_random_uuid(),kind text,subject_name text,supplier_id uuid,amount numeric,reason text,evidence text,requested_by uuid,requested_at timestamptz default now(),status text,first_by uuid);
  create function clinic_reception.correction_staff() returns boolean language sql stable as $$select public.has_role('accountant') or public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin')$$;
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),patient_id uuid,provider_id uuid,service_id uuid);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(),name text);
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),visit_id uuid,amount numeric,kind text default 'service');
  create table clinic_reception.error_reports(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,visit_id uuid,kind text,description text,reported_by uuid,reported_at timestamptz default now(),status text default 'open');
  create function clinic_reception.error_report_row(e clinic_reception.error_reports) returns jsonb language sql stable as $$select jsonb_build_object('id',e.id,'kind',e.kind,'appointment_id',e.appointment_id,'description',e.description)$$;
  create function public.clinic_review_inbox() returns jsonb language sql stable as $$select case when public.my_admin_id() in ('${REC}','${NOBODY}','${INV}','${RMGR}') then jsonb_build_object('visible',false,'requests','[]'::jsonb,'counts',jsonb_build_object('total',0))
    else jsonb_build_object('visible',true,'requests','[{"source":"source_fix","id":"x","mine":false}]'::jsonb,'counts',jsonb_build_object('requests',1,'total',3)) end$$;
  grant execute on function public.clinic_review_inbox() to authenticated;`);
 // fixtures
 const pat=(await q(`insert into clinic_reception.patients(name,file_no) values('مريض تجريبي','P-1') returning id`)).rows[0].id;
 const prov=(await q(`insert into clinic_reception.providers(name) values('د. تجريبي') returning id`)).rows[0].id;
 const vis=(await q(`insert into clinic_reception.visits(patient_id) values($1) returning id`,[pat])).rows[0].id;
 await q(`insert into clinic_reception.legacy_package_requests(workspace_id,patient_id,name,paid_on,total,receipt_ref,created_by) values($1,$2,'باكج ليزر 6 جلسات','2026-10-01',3000,'R-9',$3)`,[WS,pat,REC]);
 await q(`insert into clinic_reception.legacy_package_requests(workspace_id,patient_id,name,paid_on,total,created_by,status) values($1,$2,'قديم','2026-10-01',100,$3,'approved')`,[WS,pat,REC]);
 const fam=(await q(`insert into clinic_reception.family_legacy_visits(workspace_id,patient_id,visits,reason,proof_note,created_by) values($1,$2,7,'كارت قديم','صورة الكارت',$3) returning id`,[WS,pat,REC])).rows[0].id;
 await q(`insert into clinic_reception.patient_note_requests(workspace_id,patient_id,old_note,new_note,reason,requested_by) values($1,$2,'حساسية','',null,$3)`,[WS,pat,REC]).catch(()=>{});
 await q(`delete from clinic_reception.patient_note_requests`);
 await q(`insert into clinic_reception.patient_note_requests(workspace_id,patient_id,old_note,new_note,reason,requested_by) values($1,$2,'ملاحظة قديمة',null,'اتحلت',$3)`,[WS,pat,REC]);
 const fu=(await q(`insert into clinic_reception.visit_follow_ups(workspace_id,origin_visit_id,patient_id,provider_id) values($1,$2,$3,$4) returning id`,[WS,vis,pat,prov])).rows[0].id;
 await q(`insert into clinic_reception.follow_up_extensions(follow_up_id,days,reason,requested_by) values($1,2,'المريض مسافر',$2)`,[fu,REC]);
 const item=(await q(`insert into public.inventory_items(name) values('مرهم') returning id`)).rows[0].id;
 await q(`insert into clinic_reception.pharmacy_purchases(workspace_id,visit_id,inventory_item_id,total,pharmacy,approval_reason,status,created_by) values($1,$2,$3,650,'صيدلية تجريبية','فوق حد الاعتماد 500','needs_approval',$4),($1,$2,$3,50,'صيدلية تجريبية',null,'posted',$4)`,[WS,vis,item,REC]);
 const sup=(await q(`insert into public.inventory_suppliers(name) values('مورد تجريبي') returning id`)).rows[0].id;
 await q(`insert into clinic_finance.drawer_requests(kind,subject_name,amount,reason,requested_by,status) values('advance','موظف تجريبي',500,'سلفة',$1,'pending')`,[REC]);
 await q(`insert into clinic_finance.drawer_requests(kind,subject_name,amount,reason,requested_by,status,first_by) values('incentive','موظف تجريبي',300,'حافز',$1,'first_ok',$2)`,[REC,GM]);
 await q(`insert into clinic_finance.drawer_requests(kind,supplier_id,amount,reason,requested_by,status) values('supplier',$1,900,'فاتورة',$2,'pending')`,[sup,REC]);
 await q(`insert into clinic_finance.drawer_requests(kind,subject_name,amount,reason,requested_by,status) values('advance','x',1,'paid',$1,'paid')`,[REC]);
 const ap=(await q(`insert into clinic_reception.appointments(patient_id,provider_id) values($1,$2) returning id`,[pat,prov])).rows[0].id;
 await q(`update clinic_reception.visits set appointment_id=$1`,[ap]);await q(`insert into clinic_reception.invoices(visit_id,amount) values($1,800)`,[vis]);
 await q(`insert into clinic_reception.error_reports(workspace_id,appointment_id,visit_id,kind,description,reported_by) values($1,$2,$3,'source','بدل واتساب لترشيح',$4)`,[WS,ap,vis,REC]);
 await q(`insert into clinic_reception.error_reports(workspace_id,appointment_id,visit_id,kind,description,reported_by,status) values($1,$2,$3,'price','اتبعت',$4,'sent')`,[WS,ap,vis,REC]);
 const M=fs.readFileSync(MIG,'utf8');
 { const live=fs.readFileSync('tests/review-inbox-reception-requests-live-rollback.sql','utf8'),core=M.replace('\nbegin;\n','\n').replace(/commit;\s*$/,'').trim();
   assert.ok(live.includes(core),'live dry-run has the migration body verbatim (minus its own begin / commit)');assert.match(live,/rollback;\s*$/);assert.match(live,/admin_extra_roles xr_e/); }await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const inbox=async me=>{await q(`select set_config('t.me',$1,false)`,[me]);await db.exec('set role authenticated');try{return (await q('select public.clinic_review_inbox() v')).rows[0].v;}finally{await db.exec('reset role');}};
 const kinds=r=>r.requests.filter(x=>x.source!=='source_fix').map(x=>x.source+(x.source==='drawer'?':'+x.kind+':'+x.step:'')).sort();
 let r=await inbox(SA);
 assert.deepEqual(kinds(r),['drawer:advance:1','error_report','family_legacy','follow_up_ext','legacy_package','patient_note','pharmacy'],'super admin');
 const er=r.requests.find(x=>x.source==='error_report');assert.deepEqual([er.kind,Number(er.amount),er.visit_no!=null,er.reason,er.report.appointment_id,er.mine],['source',800,true,'بدل واتساب لترشيح',ap,false],'open report only, with its booking for the «تعديل» window');
 assert.ok(r.requests.some(x=>x.source==='source_fix'),'earlier items kept');assert.equal(r.counts.requests,8);assert.equal(r.counts.total,10);
 const lp=r.requests.find(x=>x.source==='legacy_package');
 assert.deepEqual([lp.amount,lp.patient,lp.by,lp.workspace_id,lp.mine],[3000,'مريض تجريبي','استقبال',WS,false]);assert.match(lp.reason,/باكج ليزر 6 جلسات — مدفوع 2026-10-01 · إيصال R-9/);
 assert.equal(r.requests.find(x=>x.source==='pharmacy').amount,650);assert.match(r.requests.find(x=>x.source==='patient_note').reason,/^مسح الملاحظة — اتحلت$/);
 assert.match(r.requests.find(x=>x.source==='follow_up_ext').reason,/^مدّ 2 أيام — المريض مسافر$/);
 assert.deepEqual(kinds(await inbox(GM)),['drawer:advance:1','error_report','follow_up_ext','pharmacy'],'GM: step-1 drawer + follow-up + pharmacy (finance reviewer in this stub)');
 assert.deepEqual(kinds(await inbox(FM)),['drawer:incentive:2','drawer:supplier:1','error_report','family_legacy','follow_up_ext','legacy_package','pharmacy'],'FM');
 assert.deepEqual(kinds(await inbox(ACC)),['drawer:supplier:1','error_report','follow_up_ext','pharmacy'],'accountant');
 for(const u of [REC,NOBODY,INV,RMGR]){const x=await inbox(u);assert.equal(x.visible,false);assert.equal(x.requests.length,0,'invisible users unchanged');}
 // step 2 never to the step-1 approver; family: not after I approved
 await q(`update clinic_finance.drawer_requests set first_by=$1 where kind='incentive'`,[FM]);
 assert.ok(!kinds(await inbox(FM)).includes('drawer:incentive:2'),'step-1 approver does not see step 2');assert.ok(kinds(await inbox(FM2)).includes('drawer:incentive:2'));
 await q(`insert into clinic_reception.family_legacy_approvals(request_id,admin_id,role) values($1,$2,'super_admin')`,[fam,SA]);
 assert.ok(!kinds(await inbox(SA)).includes('family_legacy'),'already approved by me');assert.ok(kinds(await inbox(FM)).includes('family_legacy'));
 // the requester sees their own as mine, not counted
 await q(`update public.roles_t set role='super_admin' where admin_id=$1`,[REC]);
 r=await inbox(REC);assert.equal(r.visible,false,'stub: still invisible');
 await q(`update clinic_reception.legacy_package_requests set created_by=$1 where status='pending'`,[SA]);
 r=await inbox(SA);assert.equal(r.requests.find(x=>x.source==='legacy_package').mine,true);assert.equal(r.counts.requests,6,'mine not counted');
 await q(`update clinic_reception.error_reports set status='sent'`);assert.ok(!kinds(await inbox(SA)).includes('error_report'),'sent → it is the usual rx_request / source_fix item now');
 // decided → gone
 await q(`update clinic_reception.pharmacy_purchases set status='approved'`);assert.ok(!kinds(await inbox(SA)).includes('pharmacy'));
 // a broken part adds nothing, the rest still comes
 await db.exec(`drop table clinic_reception.follow_up_extensions cascade`);r=await inbox(SA);assert.ok(!kinds(r).includes('follow_up_ext'));assert.ok(kinds(r).includes('patient_note'));
 // the JS sends each kind to its existing RPC with that RPC's own argument names
 const js=fs.readFileSync('assets/js/today/today-review-inbox.js','utf8'),all=fs.readdirSync('supabase/migrations').map(f=>fs.readFileSync('supabase/migrations/'+f,'utf8')).join('\n');
 for(const [src,sig] of [['legacy_package','public.clinic_reception_legacy_package_review(p_id uuid, p_approve boolean, p_note text'],['family_legacy','public.clinic_reception_family_legacy_review(p_id uuid, p_approve boolean, p_note text'],
   ['patient_note','public.clinic_reception_patient_extras(p_workspace uuid, p_action text, p_payload jsonb'],['follow_up_ext','public.clinic_reception_follow_up(p_workspace uuid, p_action text, p_payload jsonb'],
   ['pharmacy','public.clinic_reception_pharmacy_review(p_workspace uuid, p_action text, p_payload jsonb'],['drawer','public.clinic_finance_drawer_request(p_action text, p jsonb']]){
  assert.ok(all.includes(sig),'existing RPC '+sig);assert.match(js,new RegExp("case '"+src+"': return rpc\\('"+sig.split('(')[0].replace('public.','')+"'"),'JS → '+src);}
 assert.match(all,/elsif p_action = 'note_review'[\s\S]{0,900}p_payload->>'review_note'/,'note_review reads review_note');assert.match(all,/p_action = 'extend_review'[\s\S]{0,700}p->>'note'/);
 assert.match(all,/elsif p_action = 'review' then[\s\S]{0,400}ok := coalesce\(\(p->>'ok'\)::boolean, false\)/,'drawer reads ok');
 // rollback
 await db.exec(`create table clinic_reception.follow_up_extensions(id uuid primary key default gen_random_uuid(),follow_up_id uuid,days int,reason text,requested_by uuid,requested_at timestamptz default now(),status text default 'pending')`);
 await db.exec(fs.readFileSync(RB,'utf8'));r=await inbox(SA);assert.deepEqual(kinds(r),[]);assert.equal(r.counts.total,3);
 assert.equal((await q(`select to_regprocedure('clinic_reception.review_inbox_reception_requests()') x`)).rows[0].x,null);
 await db.exec(M);assert.ok(kinds(await inbox(SA)).length>0,'re-apply after rollback');
 console.log('PASS review inbox reception requests (mig 20261209300000): 7 kinds (6 requests + open error reports) per approver role (SA/GM/FM/ACC), invisible users unchanged, drawer 2 steps, family not twice, mine not counted, broken part isolated, existing RPCs + args, rollback + re-apply.');
})().catch(e=>{console.error(e);process.exit(1);});
