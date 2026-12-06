// ci:fast
// 20261206400000 «رجع بدري من الإجازة» (PGlite, real HR chain incl. the unpaid-leave payroll of 20261117020000): an HR request waits
// for another HR user; the requester can't approve it; a super admin's request applies at once; after the cut the balance, the
// leave days and hr_payroll_calculate's unpaid-leave deduction all follow the shortened leave; a salary already sent to finance
// gets a pending refund adjustment; non-HR is refused; the rollback drops the RPC and the columns.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception-bridge.cjs');
const M=f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8');
(async()=>{const {db,as,call,owner,id,fin,key}=await boot(['reception_canonical_catalog','reception_catalog_readiness','reception_catalog_lock_order']);try{
await db.exec("alter table admins add column if not exists email text;alter table contracting_entities add column category text default 'cash';alter table pricing_services add column created_by uuid;create or replace function public.is_super() returns boolean language sql stable as $$select has_role('super_admin')$$;");
for(const suffix of ['human_resources_workspace','price_lists_workspace','price_lists_booking_integration'])await db.exec(M(fs.readdirSync('supabase/migrations').find(n=>n.endsWith('_'+suffix+'.sql')).slice(0,-4)));
await db.exec(M('20261024183344_contract_price_imports_and_service_identity'));await db.exec(M('20261024183400_hr_attendance_import_and_calculated_payroll'));
for(const f of ['20261115100000_hr_pay_guaranteed_minimum','20261112100000_live_presence','20261113100000_shift_schedules','20261113110000_attendance_reports','20261115130000_hr_attendance_from_punches',
  '20261115200000_hr_shift_swaps','20261115210000_hr_shift_swap_rules_credit','20261115230000_center_closures','20261116100000_hr_leave_rules','20261116110000_hr_holiday_comp_day',
  '20261116120000_hr_double_shift_payroll','20261116160000_hr_exit_autoclose','20261117020000_hr_unpaid_leave_balance'])await db.exec(M(f));
// two HR users (2, 3) — neither is super admin; 1 is super admin; 4 is reception
await as(1);await owner('update admins set has_hr_access=true where id in ($1,$2)',[id(2),id(3)]);
const c=await fin('business_command',['request',{kind:'employment',subject:'EMP-LR',employee_name:'موظف رجع بدري',base:6000,from:'2026-01-01',to:'2026-12-31',reference:'CONTRACT-LR',note:'عقد اختبار'},key()]);
await as(3);await fin('business_command',['review',{id:c,approve:true,note:'اعتماد العقد'},key()]);
await as(1);const pp=await call('hr_command',['person',{full_name:'موظف رجع بدري',finance_subject:'EMP-LR'}]);
const rule=await call('hr_payroll_command',['rule',{person_id:pp,valid_from:'2026-01-01',valid_to:'2026-12-31',late_grace:15,late_minute:2,absence_day:200,overtime_hour:50,note:'قواعد اختبار'}]);
await as(3);await call('hr_payroll_command',['rule_review',{id:rule,decision:'approved',review_note:'اعتماد القواعد'}]);await as(1);
await owner("insert into clinic_people.attendance(person_id,day,scheduled_start,scheduled_end,actual_start,actual_end,note,status,created_by,reviewed_by) values($1,'2026-12-12'::date,'2026-12-12T09:00+02:00','2026-12-12T17:00+02:00','2026-12-12T09:00+02:00','2026-12-12T17:00+02:00','اختبار','approved',$2,$3)",[pp,id(1),id(3)]);
// approved leaves: L1 annual 1–10 Dec (10 days), L2 annual 15–20 Dec (6 days), L3 pending 25–26 Dec
const lv=async(f,t,u,type,status)=>(await owner("insert into clinic_people.requests(person_id,kind,from_date,to_date,units,note,status,created_by,reviewed_by,leave_type,notice_reason) values($1,'leave',$2,$3,$4,'اختبار',$5,$6,$7,$8,'اختبار — استثناء') returning id",[pp,f,t,u,status,id(2),id(3),type]))[0].id;
const L1=await lv('2026-12-01','2026-12-10',10,'annual','approved'),L2=await lv('2026-12-15','2026-12-20',6,'annual','approved'),L3=await lv('2026-12-25','2026-12-26',2,'annual','pending');
await as(1);const calc0=await call('hr_payroll_calculate',[pp,'2026-12-01']);
assert.equal(Number(calc0.unpaid_leave_days),16,'10 + 6 unpaid leave days before');
await db.exec('reset role');await db.exec(M('20261206400000_hr_leave_early_return'));
const R=(a,p)=>call('hr_leave_return',[a,p]);
const err=async(f,re,m)=>{let e=null;try{await f();}catch(x){e=x;}assert(e&&re.test(e.message),m+': '+(e&&e.message));};
await as(4);await err(()=>R('list',{}),/للموارد البشرية/,'reception refused');
// HR 2 asks: L1 back on 6 Dec → pending, nothing changes yet
await as(2);const r1=await R('request',{id:L1,return_date:'2026-12-06',reason:'رجع بطلب منه'});
assert.equal(r1.status,'pending');assert.equal(Number(r1.units_back),5,'default units back = 10..6 → 5');
let q=(await owner('select to_date::text t,units::numeric u,return_status s from clinic_people.requests where id=$1',[L1]))[0];
assert.deepEqual([q.t,Number(q.u),q.s],['2026-12-10',10,'pending'],'unchanged while pending');
await err(()=>R('review',{id:L1,decision:'approved'}),/حد تاني/,'requester cannot approve');
await err(()=>R('request',{id:L1,return_date:'2026-12-07',reason:'تاني'}),/مستني/,'one pending at a time');
await err(()=>R('request',{id:L2,return_date:'2026-12-15',reason:'xxx'}),/يوم الرجوع/,'return on the first day refused');
await err(()=>R('request',{id:L3,return_date:'2026-12-26',reason:'xxx'}),/معتمدة/,'pending leave refused');
await err(()=>R('request',{id:L2,return_date:'2026-12-18',reason:'xxx',units_back:4}),/للرصيد/,'units back over the remaining days');
const list=await R('list',{});const row=list.leaves.find(x=>x.id===L1);
assert(row&&row.return_status==='pending'&&row.can_cancel&&!row.can_review,'list: requester can cancel, not review');
// HR 3: reject needs a reason, approve cuts it
await as(3);await err(()=>R('review',{id:L1,decision:'rejected'}),/سبب الرفض/,'reject needs a reason');
await err(()=>R('cancel',{id:L1}),/يلغيه/,'only the requester cancels');
const ap=await R('review',{id:L1,decision:'approved',note:'تمام'});
assert.equal(ap.status,'approved');assert.equal(ap.to_date,'2026-12-05');assert.equal(Number(ap.refund),0,'no salary sent yet → no refund');
q=(await owner('select to_date::text t,units::numeric u,original_to_date::text o,original_units::numeric ou from clinic_people.requests where id=$1',[L1]))[0];
assert.deepEqual([q.t,Number(q.u),q.o,Number(q.ou)],['2026-12-05',5,'2026-12-10',10],'cut + originals kept');
assert((await owner("select count(*)::int n from clinic_people.audit where action='leave_return' and record_id=$1 and actor_id=$2",[L1,id(3)]))[0].n===1,'audited');
await as(1);const calc1=await call('hr_payroll_calculate',[pp,'2026-12-01']);
assert.equal(Number(calc1.unpaid_leave_days),11,'payroll follows the cut: 5 + 6');
assert.equal(Number(calc0.unpaid_leave_deduction)-Number(calc1.unpaid_leave_deduction),1000,'5 days × 6000/30 less deduction');
// salary of December sent to finance → super admin cuts L2 at once (back on 18 Dec, 3 days) → refund 3 × 200 pending
await db.exec('reset role');
await db.exec("alter table clinic_finance.business_requests disable trigger user");
await db.query("insert into clinic_finance.business_requests(kind,subject,reference,amount,payload,created_by,token,status) values('payroll','EMP-LR','PAY-LR-12',6000,'{\"month\":\"2026-12-01\"}'::jsonb,$1,gen_random_uuid(),'pending')",[id(1)]);
await db.exec("alter table clinic_finance.business_requests enable trigger user");
await as(1);const sup=await R('request',{id:L2,return_date:'2026-12-18',reason:'رجع',units_back:3});
assert.equal(sup.status,'approved','super admin applies at once');assert.equal(Number(sup.refund),600,'3 days × 200 refunded');
const adj=(await owner("select amount::numeric a,kind k,status s from clinic_people.pay_adjustments where reference like 'LEAVE-RETURN-'||$1||'-%'",[L2]))[0];
assert(adj&&Number(adj.a)===600&&adj.k==='bonus','pending refund adjustment');
// rollback: no pending → drops the RPC and the columns; cut leaves stay cut
await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261206400000_hr_leave_early_return.rollback.sql','utf8'));
const rb=(await db.query("select to_regprocedure('public.hr_leave_return(text,jsonb)') is null gone,(select count(*)::int from information_schema.columns where table_schema='clinic_people' and table_name='requests' and column_name like 'return_%') cols,(select to_date::text from clinic_people.requests where id=$1) t",[L1])).rows[0];
assert.deepEqual([rb.gone,rb.cols,rb.t],[true,0,'2026-12-05'],'rollback');
console.log('PASS hr leave return SQL: four-eyes + super admin direct, bounds, payroll follows the cut (16 → 11 unpaid days), refund 600 after salary sent, rollback.');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
