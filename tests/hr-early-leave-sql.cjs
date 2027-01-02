// ci:fast
// 20261205130000 «الخروج بدري» (PGlite, real HR chain incl. flex shifts): payroll deducts greatest(0, early − 15) × late_minute
// from start_day, an approved permission waives it; live list / ack / mine / permission flow; notices to managers and the employee;
// owner-only settings with log; the rollback restores the exact bodies and payroll numbers.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception-bridge.cjs');
const M=f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8');
(async()=>{const {db,as,call,owner,id,fin,key}=await boot(['reception_canonical_catalog','reception_catalog_readiness','reception_catalog_lock_order']);try{
await db.exec("alter table admins add column if not exists email text;alter table contracting_entities add column category text default 'cash';alter table pricing_services add column created_by uuid;create or replace function public.is_super() returns boolean language sql stable as $$select has_role('super_admin')$$;");
for(const suffix of ['human_resources_workspace','price_lists_workspace','price_lists_booking_integration'])await db.exec(M(fs.readdirSync('supabase/migrations').find(n=>n.endsWith('_'+suffix+'.sql')).slice(0,-4)));
await db.exec(M('20261024183344_contract_price_imports_and_service_identity'));await db.exec(M('20261024183400_hr_attendance_import_and_calculated_payroll'));
for(const f of ['20261115100000_hr_pay_guaranteed_minimum','20261112100000_live_presence','20261113100000_shift_schedules','20261113110000_attendance_reports','20261115130000_hr_attendance_from_punches',
  '20261115200000_hr_shift_swaps','20261115210000_hr_shift_swap_rules_credit','20261115230000_center_closures','20261116100000_hr_leave_rules','20261116110000_hr_holiday_comp_day',
  '20261116120000_hr_double_shift_payroll','20261116160000_hr_exit_autoclose','20261118010000_hr_overtime_control','20261126150000_hr_external_mission'])await db.exec(M(f));
// nursing layer: the real nurse_presence + a stand-in of the layer that holds staff_today (same anchor as the live body)
const rt=M('20261122310000_nursing_attendance_routing');const np=rt.slice(rt.indexOf('create function clinic_reception.nurse_presence'),rt.indexOf('$$;',rt.indexOf('create function clinic_reception.nurse_presence'))+3);
await db.exec(`alter table clinic_reception.availability add column if not exists source text not null default 'manual';
create or replace function clinic_reception.is_nurse(p uuid) returns boolean language sql stable as $$select exists(select 1 from admins where id=p and role='nursing')$$;
${np}
create function clinic_reception.nursing_before_vitals(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $f$
declare me uuid := public.my_admin_id(); mgr boolean := public.has_role('super_admin'); day date := (now() at time zone 'Africa/Cairo')::date;
begin
  if p_action = 'staff_today' then
    return (with ns as (select a5.id, a5.name nm, clinic_reception.nurse_presence(a5.id, day) as pr from public.admins a5 where clinic_reception.is_nurse(a5.id))
      select jsonb_build_object('nurses', coalesce((select jsonb_agg(jsonb_build_object('admin_id', ns.id, 'state', ns.pr->>'state',
            'late_min', case when mgr or public.has_role('head_nursing') or ns.id = me then (ns.pr->>'late_min')::int end,
            'first_in', ns.pr->'first_in')) from ns), '[]'::jsonb)));
  end if;
  raise exception 'unknown';
end $f$;
create function public.clinic_reception_nursing(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb language sql security definer as $f$select clinic_reception.nursing_before_vitals(p_workspace,p_action,p_payload)$f$;
grant execute on function public.clinic_reception_nursing(uuid,text,jsonb) to authenticated;
create table if not exists public.personal_notice_reads(admin_id uuid not null,notice_key text not null,read_at timestamptz not null default now(),primary key(admin_id,notice_key));
create function clinic_finance.home_inbox_before_unread_daily() returns jsonb language sql stable security definer as $f$select jsonb_build_object('notices',jsonb_build_array(jsonb_build_object('key','task:x','type','task','id','x','at',now()-interval '1 hour','message','مهمة قديمة','read',false)),'unread',1,'limited',false)$f$;
create function public.personal_home_inbox() returns jsonb language plpgsql stable security definer as $f$begin return clinic_finance.home_inbox_before_unread_daily(); end$f$;
grant execute on function public.personal_home_inbox() to authenticated;`);
const snap=async()=>owner(`select string_agg(p.oid::regprocedure::text||':'||md5(pg_get_functiondef(p.oid)),',' order by p.oid::regprocedure::text) s from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where p.prokind='f' and (p.proname in ('hr_attendance_today','hr_attendance_range','hr_shifts_workspace','nurse_presence','nursing_before_vitals','hr_payroll_calculate','personal_home_inbox','home_inbox_before_unread_daily') or p.proname like 'attendance_eval%' or p.proname like 'payroll_before%')`);
const before=(await snap())[0].s;
await db.exec(M('20261127130000_hr_flex_shifts'));
const snapEL=async()=>(await owner(`select string_agg(p.oid::regprocedure::text||':'||md5(pg_get_functiondef(p.oid)),',' order by p.oid::regprocedure::text) s from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_people','clinic_finance') and p.prokind='f'`))[0].s;
if(!(await owner("select to_regprocedure('public.report_target_is_approver()') r"))[0].r){await db.exec('reset role');await db.exec(`create table public.report_target_approvers(admin_id uuid primary key);
create function public.report_target_is_approver() returns boolean language sql stable security definer set search_path=pg_catalog,public as $$select exists(select 1 from public.report_target_approvers where admin_id=public.my_admin_id())$$;
grant execute on function public.report_target_is_approver() to authenticated;`);}
await owner('insert into report_target_approvers(admin_id) values($1) on conflict do nothing',[id(2)]);
const T=(await owner("select ((now() at time zone 'Africa/Cairo')::date)::text d"))[0];const today=T.d;
const add=n=>{const d=new Date(today+'T00:00:00Z');d.setUTCDate(d.getUTCDate()+n);return d.toISOString().slice(0,10);};
const dow=s=>new Date(s+'T12:00:00Z').getUTCDay();
for(const n of [5,6,7])await owner("insert into admins(id,name,role) values($1,$2,'nursing')",[id(n),'ممرضة '+n]);
await as(1);await owner('update admins set has_hr_access=true where id=$1',[id(3)]);
// payroll fixture (December 2026, start_day 2026-12-06)
const c=await fin('business_command',['request',{kind:'employment',subject:'EMP-EL',employee_name:'ممرضة خروج بدري',base:6000,from:'2026-01-01',to:'2026-12-31',reference:'CONTRACT-EL',note:'عقد اختبار'},key()]);
await as(3);await fin('business_command',['review',{id:c,approve:true,note:'اعتماد العقد'},key()]);
await as(1);const pp=await call('hr_command',['person',{full_name:'ممرضة خروج بدري',finance_subject:'EMP-EL'}]);
const rule=await call('hr_payroll_command',['rule',{person_id:pp,valid_from:'2026-01-01',valid_to:'2026-12-31',late_grace:15,late_minute:2,absence_day:200,overtime_hour:50,note:'قواعد اختبار'}]);
await as(3);await call('hr_payroll_command',['rule_review',{id:rule,decision:'approved',review_note:'اعتماد القواعد'}]);await as(1);
const att=(d,end,status='approved')=>owner("insert into clinic_people.attendance(person_id,day,scheduled_start,scheduled_end,actual_start,actual_end,note,status,created_by,reviewed_by) values($1,$2::date,($2||'T09:00+02:00')::timestamptz,($2||'T17:00+02:00')::timestamptz,($2||'T09:00+02:00')::timestamptz,($2||'T'||$3||'+02:00')::timestamptz,'اختبار',$4,$5,$6)",[pp,d,end,status,id(1),id(3)]);
await att('2026-12-03','16:00');               // before start_day: 60 early, never counted
await att('2026-12-07','16:40');               // 20 early → 5
await att('2026-12-08','16:50');               // 10 early → 0 (grace)
await att('2026-12-09','15:37');               // 83 early, approved permission → 0
await att('2026-12-10','15:37');               // 83 early → 68
await att('2026-12-12','17:00');               // on time
await owner("insert into clinic_people.requests(person_id,kind,from_date,to_date,units,note,status,created_by,reviewed_by) values($1,'permission','2026-12-09','2026-12-09',1.4,'إذن مشوار','approved',$2,$3)",[pp,id(1),id(3)]);
const calc0=await call('hr_payroll_calculate',[pp,'2026-12-01']);
const beforeEL=await snapEL();
await db.exec('reset role');await db.exec(M('20261205130000_hr_early_leave'));await as(1);
const calc1=await call('hr_payroll_calculate',[pp,'2026-12-01']);
assert.equal(Number(calc1.early_leave_minutes),73,'5 + 68 minutes');assert.equal(Number(calc1.early_leave_days),2);
assert.equal(Number(calc1.early_leave_deduction),146,'73 × late_minute 2 × 1');
assert.equal(Number(calc1.salary_deduction),Number(calc0.salary_deduction)+146);
assert.equal(Number(calc1.pre_tax_net),Number(calc0.pre_tax_net)-146);
console.log('payroll before/after:',{salary_deduction:[Number(calc0.salary_deduction),Number(calc1.salary_deduction)],pre_tax_net:[Number(calc0.pre_tax_net),Number(calc1.pre_tax_net)]});

// live: a scheduled past weekday (not Friday = rest day here), start_day moved back for the test
let d=null;for(let k=1;k<=7;k++){if(dow(add(-k))!==5){d=add(-k);break;}}
await owner('update clinic_people.early_leave_settings set start_day=$1',[add(-10)]);
const tpl=(await owner("insert into clinic_people.shift_templates(name,start_time,end_time,grace_minutes,created_by) values('صباحي','09:00','17:00',10,$1) returning id",[id(1)]))[0].id;
const person=async(name,admin)=>{const p=await call('hr_command',['person',{full_name:name}]);await owner('update clinic_people.people set admin_id=$2 where id=$1',[p,admin]);return p;};
const pE=await person('ممرضة مشيت بدري',id(6)),pN=await person('ممرضة عشر دقايق',id(7));
for(const p of [pE,pN])for(let k=0;k<7;k++)await owner('insert into clinic_people.person_shifts(person_id,dow,template_id,valid_from,created_by) values($1,$2,$3,$4,$5)',[p,k,k===5?null:tpl,add(-30),id(1)]);
for(const [p,u] of [[pE,41],[pN,42]])await owner("insert into clinic_people.device_user_map(device_id,device_user_id,person_id) values('DEV1',$1,$2)",[u,p]);
const off=new Intl.DateTimeFormat('en-GB',{timeZone:'Africa/Cairo',timeZoneName:'longOffset'}).format(new Date(d+'T12:00:00Z')).slice(-6); // Cairo is +03:00 in summer
const punch=(u,ts,k)=>owner("insert into clinic_people.device_punches(device_id,device_user_id,ts,punch) values('DEV1',$1,$2::timestamptz,$3)",[u,ts,k]);
await punch(41,d+'T08:58:00'+off,0);await punch(41,d+'T12:00:00'+off,1);await punch(41,d+'T12:20:00'+off,0);await punch(41,d+'T15:37:00'+off,1);
await punch(42,d+'T08:55:00'+off,0);await punch(42,d+'T16:50:00'+off,1);
const el=(a,p)=>call('hr_early_leave',[a,p||{}]);
let L=await el('list',{from:d,to:d});
const rE=L.rows.find(r=>r.person_id===pE);assert.ok(rE,'83 min early is listed');
assert.deepEqual([rE.exp_end,rE.last_out,rE.early_min,rE.deduct_min,rE.permitted,rE.acked],['17:00','15:37',83,68,false,false],'last exit counts, not the 12:00 break');
assert.ok(!L.rows.some(r=>r.person_id===pN),'10 min early is forgiven and not listed');
// notices
const inbox=async()=>(await call('personal_home_inbox',[])).notices||[];
let nt=await inbox();const mgrN=nt.filter(n=>n.type==='hr_early');
if(add(-1)===d){assert.equal(mgrN.length,1,'one notice per day for the manager');assert.match(mgrN[0].message,/1 خرج بدري/);}
await as(6);nt=await inbox();
const meN=nt.filter(n=>n.type==='hr_early_me');if(d>=add(-2)){assert.equal(meN.length,1);assert.match(meN[0].message,/خرجت بدري 83 دقيقة/);}
await assert.rejects(el('list',{from:d,to:d}),/بس/,'an employee cannot list others');
await assert.rejects(el('ack',{person_id:pE,day:d}),/بس/);
await assert.rejects(el('settings_set',{grace_min:5}),/للمالك بس/);
let mine=await el('mine');let m=mine.rows.find(r=>r.day===d);assert.ok(m&&m.deduct_min===68&&!m.pending,'her own row');
await call('hr_command',['request',{person_id:pE,kind:'permission',from_date:d,to_date:d,units:1.38,note:'مشوار ضروري للدكتور'}]);
mine=await el('mine');m=mine.rows.find(r=>r.day===d);assert.equal(m.pending,true,'pending permission shows');
await as(1);await el('ack',{person_id:pE,day:d});L=await el('list',{from:d,to:d});assert.equal(L.rows.find(r=>r.person_id===pE).acked,true,'«اطّلعت» is remembered for this viewer');
await as(3);L=await el('list',{from:d,to:d});assert.equal(L.rows.find(r=>r.person_id===pE).acked,false,'… and only for this viewer');
const reqId=(await owner("select id from clinic_people.requests where person_id=$1 and kind='permission' and status='pending'",[pE]))[0].id;
await as(1);await call('hr_command',['request_review',{id:reqId,decision:'approved',review_note:'موافقة على الإذن'}]);
L=await el('list',{from:d,to:d});const r2=L.rows.find(r=>r.person_id===pE);assert.equal(r2.permitted,true);assert.equal(r2.deduct_min,0,'approved permission → no deduction');
nt=await inbox();assert.equal(nt.filter(n=>n.type==='hr_early').length,0,'no alert once a permission covers it');
// settings: owner only, logged
let S=await el('settings');assert.equal(S.grace_min,15);assert.equal(Number(S.rate_factor),1);assert.equal(S.can_edit,false);
await assert.rejects(el('settings_set',{grace_min:5}),/للمالك بس/,'HR cannot change the rule');
await as(2);await assert.rejects(el('settings_set',{grace_min:500}),/السماح/);S=await el('settings_set',{grace_min:20});assert.equal(S.grace_min,20);
assert.equal((await owner('select count(*)::int n from clinic_people.early_leave_settings_log'))[0].n,1);
await owner("update clinic_people.early_leave_settings set start_day='2026-12-06'");await as(1);const calc2=await call('hr_payroll_calculate',[pp,'2026-12-01']);assert.equal(Number(calc2.early_leave_minutes),63,'grace 20 → 0 + 63');
// second run refused; rollback restores bodies and payroll
await db.exec('reset role');await assert.rejects(()=>db.exec(M('20261205130000_hr_early_leave')),/من قبل/);await db.exec('rollback').catch(()=>{});
await db.exec(fs.readFileSync('supabase/rollbacks/20261205130000_hr_early_leave.rollback.sql','utf8'));
assert.equal(await snapEL(),beforeEL,'rollback restores the exact definitions');
await as(1);const calc3=await call('hr_payroll_calculate',[pp,'2026-12-01']);
assert.equal(Number(calc3.salary_deduction),Number(calc0.salary_deduction));assert.equal(calc3.early_leave_deduction,undefined);
await call('personal_home_inbox',[]);
await db.exec('reset role');await db.exec(M('20261205130000_hr_early_leave'));
console.log('PASS hr early leave: payroll (grace like lateness, permission waives, start_day), live list / ack / mine / permission, notices, owner-only settings, rollback, re-apply.');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1)});
